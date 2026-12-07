import assert from 'node:assert/strict';
import test from 'node:test';
import {
  calculateCollisionRisk,
  resolveCurveRiskSource,
} from '../dist/telemetry.js';

const own = (overrides = {}) => ({
  latitude: 0,
  longitude: 0,
  speedMps: 15,
  headingDegrees: 0,
  recordedAt: new Date().toISOString(),
  ...overrides,
});

test('detects high TTC risk for approaching vehicles on a blind curve', () => {
  const result = calculateCollisionRisk(
    own(),
    own({ latitude: 0.0005, speedMps: 15, headingDegrees: 180 }),
    true,
  );
  assert.equal(result.risk, 'high');
  assert.ok(result.timeToConflictSeconds !== null && result.timeToConflictSeconds < 3);
});

test('warns about an approaching vehicle on an ordinary shared road segment', () => {
  const result = calculateCollisionRisk(
    own(),
    own({ latitude: 0.0018, speedMps: 15, headingDegrees: 180 }),
    false,
  );
  assert.equal(result.risk, 'elevated');
  assert.ok(result.timeToConflictSeconds !== null);
});

test('does not warn about vehicles that are moving apart', () => {
  const result = calculateCollisionRisk(
    own(),
    own({ latitude: 0.0005, speedMps: 15, headingDegrees: 0 }),
    false,
  );
  assert.deepEqual(result, { risk: 'low', timeToConflictSeconds: null });
});

test('does not elevate opposing vehicles moving apart in an estimated curve zone', () => {
  const result = calculateCollisionRisk(
    own({ headingDegrees: 180 }),
    own({ latitude: 0.0005, headingDegrees: 0 }),
    true,
  );
  assert.equal(result.risk, 'low');
});

test('resolves curve risk from either vehicle and prefers verified data', () => {
  assert.equal(
    resolveCurveRiskSource(null, 'estimated_sharp_curve'),
    'estimated_sharp_curve',
  );
  assert.equal(
    resolveCurveRiskSource('estimated_sharp_curve', 'verified_blind_curve'),
    'verified_blind_curve',
  );
  assert.equal(resolveCurveRiskSource(null, null), null);
});

test('detects a faster following vehicle as a rear-end TTC risk', () => {
  const result = calculateCollisionRisk(
    own({ speedMps: 25 }),
    own({ latitude: 0.0004, speedMps: 5, headingDegrees: 0 }),
    false,
  );
  assert.equal(result.risk, 'high');
  assert.ok(result.timeToConflictSeconds !== null);
});
