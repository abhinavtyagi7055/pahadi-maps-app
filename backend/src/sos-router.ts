import type { PoolClient } from 'pg';

export async function findNearbyHelpers(
  client: PoolClient,
  alertId: string,
  radiusMeters: number,
): Promise<Array<{ userId: string; distanceMeters: number }>> {
  const result = await client.query<{
    userId: string;
    distanceMeters: number;
  }>(
    `SELECT u.id AS "userId",
            ST_Distance(u.location::geography, alert.location::geography) AS "distanceMeters"
       FROM users u
       JOIN sos_alerts alert ON alert.id = $1
      WHERE u.role = 'helper'
        AND u.phone_verified = TRUE
        AND u.available_for_sos = TRUE
        AND u.location IS NOT NULL
        -- Don't route to helpers whose location hasn't been refreshed lately.
        AND u.updated_at >= NOW() - INTERVAL '10 minutes'
        AND ST_DWithin(u.location::geography, alert.location::geography, $2)`,
    [alertId, radiusMeters],
  );
  return result.rows;
}
