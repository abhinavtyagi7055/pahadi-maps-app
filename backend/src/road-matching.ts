import { pool } from './db.js';

export interface MatchedRoad {
  roadId: string;
  name: string | null;
  distanceMeters: number;
  latitude: number;
  longitude: number;
  blindCurve: boolean;
  estimatedSharpCurve: boolean;
}

export async function matchRoad(
  latitude: number,
  longitude: number,
): Promise<MatchedRoad | null> {
  const result = await pool.query<MatchedRoad>(
    `SELECT road_id AS "roadId",
            name,
            ST_Distance(geometry::geography, point::geography) AS "distanceMeters",
            ST_Y(point) AS latitude,
            ST_X(point) AS longitude,
            narrow,
            blind_curve AS "blindCurve",
            EXISTS (
              SELECT 1
                FROM road_curve_zones AS curve_zone
               WHERE curve_zone.road_id = candidate.road_id
                 AND ST_DWithin(
                   curve_zone.geometry::geography,
                   candidate.point::geography,
                   10
                 )
            ) AS "estimatedSharpCurve"
       FROM (
         SELECT road_id, name, narrow, blind_curve, geometry,
                ST_ClosestPoint(geometry,
                  ST_SetSRID(ST_MakePoint($1, $2), 4326)) AS point
           FROM road_segments
          -- This is only a GPS snap, so don't match a road from far away.
          WHERE ST_DWithin(geometry::geography,
                  ST_SetSRID(ST_MakePoint($1, $2), 4326)::geography, 100)
          ORDER BY geometry <-> ST_SetSRID(ST_MakePoint($1, $2), 4326)
          LIMIT 1
       ) AS candidate`,
    [longitude, latitude],
  );
  return result.rows[0] ?? null;
}
