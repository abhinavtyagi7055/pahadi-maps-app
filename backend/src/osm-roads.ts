const supportedHighways = new Set([
  'motorway',
  'motorway_link',
  'trunk',
  'trunk_link',
  'primary',
  'primary_link',
  'secondary',
  'secondary_link',
  'tertiary',
  'tertiary_link',
  'unclassified',
  'residential',
  'living_street',
  'service',
  'road',
]);

export interface OsmRoad {
  roadId: string;
  name: string | null;
  geometryWkt: string;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

export function parseDehradunOsmRoads(data: unknown): OsmRoad[] {
  if (!isRecord(data) || !Array.isArray(data.elements)) {
    throw new Error('Overpass response is missing its elements array');
  }

  const roads = new Map<string, OsmRoad>();
  for (const element of data.elements) {
    if (!isRecord(element) || element.type !== 'way') continue;
    if (!Number.isSafeInteger(element.id) || typeof element.id !== 'number') {
      throw new Error('Overpass returned a road without a valid way ID');
    }

    const tags = isRecord(element.tags) ? element.tags : {};
    const highway = tags.highway;
    if (typeof highway !== 'string' || !supportedHighways.has(highway)) continue;
    if (tags.access === 'private' || tags.access === 'no' ||
        tags.motor_vehicle === 'private' || tags.motor_vehicle === 'no' ||
        tags.service === 'parking_aisle') {
      continue;
    }
    if (!Array.isArray(element.geometry) || element.geometry.length < 2) {
      throw new Error(`OSM way ${element.id} is missing line geometry`);
    }

    const coordinates = element.geometry.map((point) => {
      if (!isRecord(point) ||
          typeof point.lat !== 'number' || !Number.isFinite(point.lat) ||
          typeof point.lon !== 'number' || !Number.isFinite(point.lon) ||
          point.lat < -90 || point.lat > 90 ||
          point.lon < -180 || point.lon > 180) {
        throw new Error(`OSM way ${element.id} has invalid coordinates`);
      }
      return `${point.lon} ${point.lat}`;
    });

    const name = typeof tags.name === 'string'
      ? tags.name
      : typeof tags.ref === 'string' ? tags.ref : null;
    if (name !== null && name.length > 200) {
      throw new Error(`OSM way ${element.id} has a name longer than 200 characters`);
    }

    const roadId = `osm:dehradun:${element.id}`;
    roads.set(roadId, {
      roadId,
      name,
      geometryWkt: `LINESTRING(${coordinates.join(',')})`,
    });
  }
  return [...roads.values()];
}
