import assert from 'node:assert/strict';
import test from 'node:test';
import { collisionSimulationRequestSchema } from '../dist/collision-simulation.js';
import { calculateSameRoadCollisionRisk } from '../dist/telemetry.js';

const firstVehicle = {
  latitude: 30.3165,
  longitude: 78.0322,
  speedMps: 15,
  headingDegrees: 0,
  recordedAt: new Date().toISOString(),
};

test('simulation request can target a single allowlisted account', () => {
  const request = collisionSimulationRequestSchema.parse({
    testUserIds: ['00000000-0000-4000-8000-000000000001'],
    confirmRecipientsAreTestDevices: true,
  });

  assert.equal(request.testUserIds.length, 1);
});

test('simulated approaching vehicles on the same road produce a high-risk warning', () => {
  const secondVehicle = {
    ...firstVehicle,
    latitude: 30.3171,
    headingDegrees: 180,
  };

  const result = calculateSameRoadCollisionRisk(
    firstVehicle,
    'osm:dehradun:17',
    secondVehicle,
    'osm:dehradun:17',
    false,
  );

  assert.equal(result?.risk, 'high');
  assert.ok(result !== null && result.timeToConflictSeconds !== null);
});

test('the simulator does not warn for separate roads or vehicles moving apart', () => {
  assert.equal(
    calculateSameRoadCollisionRisk(
      firstVehicle,
      'osm:dehradun:17',
      { ...firstVehicle, latitude: 30.3171, headingDegrees: 180 },
      'osm:dehradun:18',
      false,
    ),
    null,
  );
  assert.equal(
    calculateSameRoadCollisionRisk(
      firstVehicle,
      'osm:dehradun:17',
      { ...firstVehicle, latitude: 30.3171, headingDegrees: 0 },
      'osm:dehradun:17',
      false,
    ),
    null,
  );
});
