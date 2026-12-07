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

const curveWindowMeters = 100;
const curveSampleStepMeters = 50;
const estimatedCurveTurnThresholdDegrees = 35;
const earthRadiusMeters = 6_371_000;

export interface Coordinate {
  lat: number;
  lon: number;
}

interface CurveZoneRange {
  startMeters: number;
  endMeters: number;
  turnDegrees: number;
}

export interface EstimatedCurveZone {
  curveId: string;
  roadId: string;
  geometryWkt: string;
  turnDegrees: number;
}

export interface OsmRoad {
  roadId: string;
  name: string | null;
  geometryWkt: string;
  estimatedCurveZones: EstimatedCurveZone[];
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function distanceMeters(first: Coordinate, second: Coordinate): number {
  const radians = Math.PI / 180;
  const latitudeDelta = (second.lat - first.lat) * radians;
  const longitudeDelta = (second.lon - first.lon) * radians;
  const latitude1 = first.lat * radians;
  const latitude2 = second.lat * radians;
  const haversine = Math.sin(latitudeDelta / 2) ** 2 +
    Math.cos(latitude1) * Math.cos(latitude2) *
    Math.sin(longitudeDelta / 2) ** 2;
  return earthRadiusMeters * 2 *
    Math.atan2(Math.sqrt(haversine), Math.sqrt(1 - haversine));
}

function bearingDegrees(first: Coordinate, second: Coordinate): number {
  const radians = Math.PI / 180;
  const latitude1 = first.lat * radians;
  const latitude2 = second.lat * radians;
  const longitudeDelta = (second.lon - first.lon) * radians;
  const east = Math.sin(longitudeDelta) * Math.cos(latitude2);
  const north = Math.cos(latitude1) * Math.sin(latitude2) -
    Math.sin(latitude1) * Math.cos(latitude2) * Math.cos(longitudeDelta);
  return (Math.atan2(east, north) * 180 / Math.PI + 360) % 360;
}

function angleDifference(first: number, second: number): number {
  return Math.abs(((first - second + 540) % 360) - 180);
}

function interpolateCoordinate(
  first: Coordinate,
  second: Coordinate,
  fraction: number,
): Coordinate {
  return {
    lat: first.lat + (second.lat - first.lat) * fraction,
    lon: first.lon + (second.lon - first.lon) * fraction,
  };
}

export function estimateSharpCurveZonesForLine(
  roadId: string,
  coordinates: Coordinate[],
): EstimatedCurveZone[] {
  const cumulativeDistances = [0];
  for (let index = 1; index < coordinates.length; index += 1) {
    cumulativeDistances.push(
      cumulativeDistances[index - 1]! +
        distanceMeters(coordinates[index - 1]!, coordinates[index]!),
    );
  }
  const totalDistance = cumulativeDistances[cumulativeDistances.length - 1]!;
  if (totalDistance < curveWindowMeters) return [];

  const coordinateAt = (distance: number): Coordinate => {
    if (distance <= 0) return coordinates[0]!;
    if (distance >= totalDistance) return coordinates[coordinates.length - 1]!;
    let low = 1;
    let high = cumulativeDistances.length - 1;
    while (low < high) {
      const middle = Math.floor((low + high) / 2);
      if (cumulativeDistances[middle]! < distance) low = middle + 1;
      else high = middle;
    }
    const startDistance = cumulativeDistances[low - 1]!;
    const segmentDistance = cumulativeDistances[low]! - startDistance;
    const fraction = segmentDistance === 0
      ? 0
      : (distance - startDistance) / segmentDistance;
    return interpolateCoordinate(coordinates[low - 1]!, coordinates[low]!, fraction);
  };

  const ranges: CurveZoneRange[] = [];
  for (
    let center = curveSampleStepMeters;
    center + curveSampleStepMeters <= totalDistance;
    center += curveSampleStepMeters
  ) {
    const before = coordinateAt(center - curveSampleStepMeters);
    const midpoint = coordinateAt(center);
    const after = coordinateAt(center + curveSampleStepMeters);
    const turnDegrees = angleDifference(
      bearingDegrees(before, midpoint),
      bearingDegrees(midpoint, after),
    );
    if (turnDegrees < estimatedCurveTurnThresholdDegrees) continue;

    const startMeters = center - curveSampleStepMeters;
    const endMeters = center + curveSampleStepMeters;
    const previousRange = ranges[ranges.length - 1];
    if (previousRange && startMeters <= previousRange.endMeters) {
      previousRange.endMeters = endMeters;
      previousRange.turnDegrees = Math.max(previousRange.turnDegrees, turnDegrees);
    } else {
      ranges.push({ startMeters, endMeters, turnDegrees });
    }
  }

  return ranges.map((range, index) => {
    const points = [coordinateAt(range.startMeters)];
    for (let pointIndex = 1; pointIndex < coordinates.length - 1; pointIndex += 1) {
      const pointDistance = cumulativeDistances[pointIndex]!;
      if (pointDistance > range.startMeters && pointDistance < range.endMeters) {
        points.push(coordinates[pointIndex]!);
      }
    }
    points.push(coordinateAt(range.endMeters));
    const curveId = `${roadId}:curve:${index + 1}`;
    return {
      curveId,
      roadId,
      geometryWkt: `LINESTRING(${points.map((point) => `${point.lon} ${point.lat}`).join(',')})`,
      turnDegrees: range.turnDegrees,
    };
  });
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
      return { lat: point.lat, lon: point.lon };
    });
    const lineCoordinates = coordinates.filter((point, index) =>
      index === 0 ||
      point.lat !== coordinates[index - 1]!.lat ||
      point.lon !== coordinates[index - 1]!.lon);
    if (lineCoordinates.length < 2) {
      throw new Error(`OSM way ${element.id} has no usable line geometry`);
    }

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
      geometryWkt: `LINESTRING(${lineCoordinates.map((point) => `${point.lon} ${point.lat}`).join(',')})`,
      estimatedCurveZones: estimateSharpCurveZonesForLine(roadId, lineCoordinates),
    });
  }
  return [...roads.values()];
}
