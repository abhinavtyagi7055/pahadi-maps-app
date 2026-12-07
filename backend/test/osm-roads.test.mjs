import assert from 'node:assert/strict';
import test from 'node:test';
import { parseDehradunOsmRoads } from '../dist/osm-roads.js';

test('parses drivable Dehradun roads and ignores restricted or non-road ways', () => {
  const roads = parseDehradunOsmRoads({
    elements: [
      {
        type: 'way',
        id: 17,
        tags: { highway: 'secondary', name: 'Test Road' },
        geometry: [{ lat: 30.3, lon: 78.0 }, { lat: 30.31, lon: 78.01 }],
      },
      {
        type: 'way',
        id: 18,
        tags: { highway: 'footway' },
        geometry: [{ lat: 30.3, lon: 78.0 }, { lat: 30.31, lon: 78.01 }],
      },
      {
        type: 'way',
        id: 19,
        tags: { highway: 'residential', access: 'private' },
        geometry: [{ lat: 30.3, lon: 78.0 }, { lat: 30.31, lon: 78.01 }],
      },
    ],
  });

  assert.deepEqual(roads, [{
    roadId: 'osm:dehradun:17',
    name: 'Test Road',
    geometryWkt: 'LINESTRING(78 30.3,78.01 30.31)',
  }]);
});

test('rejects malformed OSM road geometry rather than importing a partial dataset', () => {
  assert.throws(
    () => parseDehradunOsmRoads({
      elements: [{
        type: 'way',
        id: 17,
        tags: { highway: 'secondary' },
        geometry: [{ lat: 30.3, lon: 78.0 }],
      }],
    }),
    /missing line geometry/,
  );
});
