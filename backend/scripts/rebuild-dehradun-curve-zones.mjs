import 'dotenv/config';
import pg from 'pg';
import { estimateSharpCurveZonesForLine } from '../dist/osm-roads.js';

const apply = process.argv.slice(2).includes('--apply');
const unknownArguments = process.argv.slice(2).filter((argument) => argument !== '--apply');
if (unknownArguments.length > 0) {
  throw new Error('Usage: node scripts/rebuild-dehradun-curve-zones.mjs [--apply]');
}
if (!process.env.DATABASE_URL) {
  throw new Error('DATABASE_URL is required to estimate curve zones');
}

const pool = new pg.Pool({
  connectionString: process.env.DATABASE_URL,
  connectionTimeoutMillis: 10_000,
});
try {
  const roads = await pool.query(
    `SELECT road_id, ST_AsGeoJSON(geometry)::json AS geometry
       FROM road_segments
      WHERE road_id LIKE 'osm:dehradun:%'`,
  );
  if (roads.rows.length === 0) {
    throw new Error('No imported Dehradun roads found; no curve zones were changed');
  }

  const zones = roads.rows.flatMap((road) => {
    const coordinates = road.geometry?.coordinates;
    if (!Array.isArray(coordinates)) {
      throw new Error(`Road ${road.road_id} has invalid GeoJSON coordinates`);
    }
    return estimateSharpCurveZonesForLine(
      road.road_id,
      coordinates.map(([longitude, latitude]) => ({
        lon: longitude,
        lat: latitude,
      })),
    );
  });
  if (zones.length === 0) {
    throw new Error(
      'No sharp curves met the estimate threshold; database was not changed',
    );
  }
  console.log(
    `Estimated ${zones.length} sharp-curve zones across ${roads.rows.length} Dehradun roads.`,
  );

  if (!apply) {
    console.log('Dry run only. Re-run with --apply to store these estimates.');
  } else {
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      const table = await client.query(
        "SELECT to_regclass('public.road_curve_zones') AS table_name",
      );
      if (!table.rows[0]?.table_name) {
        throw new Error('road_curve_zones is missing; apply its migration first');
      }
      await client.query(`
        CREATE TEMP TABLE imported_dehradun_curve_ids (
          curve_id VARCHAR(180) PRIMARY KEY
        ) ON COMMIT DROP
      `);

      const batchSize = 300;
      for (let start = 0; start < zones.length; start += batchSize) {
        const batch = zones.slice(start, start + batchSize);
        await client.query(
          `INSERT INTO road_curve_zones
             (curve_id, road_id, geometry, turn_degrees, source)
           SELECT imported.curve_id, imported.road_id,
                  ST_GeomFromText(imported.wkt, 4326), imported.turn_degrees,
                  'osm_geometry_estimate'
             FROM UNNEST($1::varchar[], $2::varchar[], $3::text[], $4::real[])
               AS imported(curve_id, road_id, wkt, turn_degrees)
           ON CONFLICT (curve_id) DO UPDATE
             SET road_id = EXCLUDED.road_id,
                 geometry = EXCLUDED.geometry,
                 turn_degrees = EXCLUDED.turn_degrees,
                 source = EXCLUDED.source,
                 updated_at = NOW()`,
          [
            batch.map((zone) => zone.curveId),
            batch.map((zone) => zone.roadId),
            batch.map((zone) => zone.geometryWkt),
            batch.map((zone) => zone.turnDegrees),
          ],
        );
        await client.query(
          `INSERT INTO imported_dehradun_curve_ids (curve_id)
           SELECT unnest($1::varchar[])
           ON CONFLICT (curve_id) DO NOTHING`,
          [batch.map((zone) => zone.curveId)],
        );
      }

      const removed = await client.query(
        `DELETE FROM road_curve_zones AS existing
          WHERE existing.curve_id LIKE 'osm:dehradun:%'
            AND NOT EXISTS (
              SELECT 1
                FROM imported_dehradun_curve_ids AS imported
               WHERE imported.curve_id = existing.curve_id
            )`,
      );
      const count = await client.query(
        `SELECT count(*)::int AS curve_count
           FROM road_curve_zones
          WHERE curve_id LIKE 'osm:dehradun:%'`,
      );
      await client.query('COMMIT');
      console.log(
        `Stored ${count.rows[0]?.curve_count} estimated curve zones; ` +
        `removed ${removed.rowCount ?? 0} stale zones.`,
      );
    } catch (error) {
      await client.query('ROLLBACK');
      throw error;
    } finally {
      client.release();
    }
  }
} finally {
  await pool.end();
}
