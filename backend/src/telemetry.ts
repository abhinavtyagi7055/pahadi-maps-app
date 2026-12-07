export interface Telemetry {
  latitude: number;
  longitude: number;
  speedMps: number;
  headingDegrees: number;
  recordedAt: string;
}

export type CurveRiskSource = 'verified_blind_curve' | 'estimated_sharp_curve';

export function resolveCurveRiskSource(
  own: CurveRiskSource | null,
  other: CurveRiskSource | null,
): CurveRiskSource | null {
  if (own === 'verified_blind_curve' || other === 'verified_blind_curve') {
    return 'verified_blind_curve';
  }
  if (own === 'estimated_sharp_curve' || other === 'estimated_sharp_curve') {
    return 'estimated_sharp_curve';
  }
  return null;
}

export interface CollisionRisk {
  risk: 'low' | 'elevated' | 'high';
  timeToConflictSeconds: number | null;
}

export function calculateSameRoadCollisionRisk(
  own: Telemetry,
  ownRoadId: string | null,
  other: Telemetry,
  otherRoadId: string | null,
  curveRiskZone: boolean,
): CollisionRisk | null {
  if (ownRoadId === null || ownRoadId !== otherRoadId) return null;
  const result = calculateCollisionRisk(own, other, curveRiskZone);
  return result.risk === 'low' ? null : result;
}

export function calculateCollisionRisk(
  own: Telemetry,
  other: Telemetry,
  curveRiskZone: boolean,
): CollisionRisk {
  const radians = Math.PI / 180;
  const latitude = ((own.latitude + other.latitude) / 2) * radians;
  // Work in meters around the two cars; that's close enough for this short range.
  const east = (other.longitude - own.longitude) * radians *
    6_371_000 * Math.cos(latitude);
  const north = (other.latitude - own.latitude) * radians * 6_371_000;
  const distanceMeters = Math.hypot(east, north);
  const ownHeading = own.headingDegrees * radians;
  const otherHeading = other.headingDegrees * radians;
  const relativeEast = other.speedMps * Math.sin(otherHeading) -
    own.speedMps * Math.sin(ownHeading);
  const relativeNorth = other.speedMps * Math.cos(otherHeading) -
    own.speedMps * Math.cos(ownHeading);
  const closingSpeed = distanceMeters > 0
    ? -(east * relativeEast + north * relativeNorth) / distanceMeters
    : 0;
  const headingDifference = Math.abs(((own.headingDegrees - other.headingDegrees + 540) % 360) - 180);
  const opposing = headingDifference >= 135;
  const timeToConflictSeconds = closingSpeed > 0
    ? distanceMeters / closingSpeed
    : null;

  let risk: 'low' | 'elevated' | 'high' = 'low';
  const convergingCourses = opposing || headingDifference <= 45;
  if (convergingCourses && closingSpeed > 0 && distanceMeters < 500) risk = 'elevated';
  if (convergingCourses && closingSpeed > 0 && distanceMeters < 100 &&
    timeToConflictSeconds !== null && timeToConflictSeconds < 10) risk = 'high';
  if (curveRiskZone && opposing && closingSpeed > 0 && distanceMeters < 250) {
    risk = 'elevated';
  }
  if (curveRiskZone && opposing && closingSpeed > 0 && distanceMeters < 150 &&
    timeToConflictSeconds !== null && timeToConflictSeconds < 15) risk = 'high';
  if (distanceMeters < 15 && opposing) risk = 'high';
  return { risk, timeToConflictSeconds };
}
