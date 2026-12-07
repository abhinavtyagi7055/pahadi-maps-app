import 'dotenv/config';
import pg from 'pg';
import { parseDehradunOsmRoads } from '../dist/osm-roads.js';

const overpassUrl = process.env.OVERPASS_URL ??
  'https://overpass-api.de/api/interpreter';
const query = `[out:json][timeout:180];
area["name"="Dehradun"]["boundary"="administrative"]["admin_level"="6"]->.dehradun;
way(area.dehradun)
  ["highway"~"^(motorway|motorway_link|trunk|trunk_link|primary|primary_link|secondary|secondary_link|tertiary|tertiary_link|unclassified|residential|living_street|service|road)$"]
  ["access"!="private"]["access"!="no"]
  ["motor_vehicle"!="private"]["motor_vehicle"!="no"]
  ["service"!="parking_aisle"];
out geom;`;

const apply = process.argv.slice(2).includes('--apply');
const unknownArguments = process.argv.slice(2).filter((argument) => argument !== '--apply');
if (unknownArguments.length > 0) {
  throw new Error('Usage: node scripts/import-dehradun-roads.mjs [--apply]');
}

const response = await fetch(
  `${overpassUrl}?data=${encodeURIComponent(query)}`,
  {
    headers: {
      accept: 'application/json',
      'user-agent': 'PahadiMapsRoadImporter/1.0',
    },
    signal: AbortSignal.timeout(180_000),
  },
);
if (!response.ok) {
  const details = (await response.text()).slice(0, 500);
  throw new Error(`Overpass request failed (${response.status}): ${details}`);
}

const roads = parseDehradunOsmRoads(await response.json());
if (roads.length === 0) {
  throw new Error('Overpass returned no Dehradun road geometries; database was not changed');
}
const curveZones = roads.flatMap((road) => road.estimatedCurveZones);
console.log(
  `Fetched ${roads.length} road geometries and ${curveZones.length} estimated sharp-curve zones ` +
  'for Dehradun district from OpenStreetMap.',
);

if (!apply) {
  console.log('Dry run only. Re-run with --apply to import these roads.');
  process.exit(0);
}

if (!process.env.DATABASE_URL) {
  throw new Error('DATABASE_URL is required when importing roads');
}

const pool = new pg.Pool({
  connectionString: process.env.DATABASE_URL,
  connectionTimeoutMillis: 10_000,
});
const client = await pool.connect();
try {
  await client.query('BEGIN');
  const tables = await client.query(
    `SELECT to_regclass('public.road_segments') AS road_table,
            to_regclass('public.road_curve_zones') AS curve_table`,
  );
  if (!tables.rows[0]?.road_table) {
    throw new Error('road_segments is missing; apply database/schema.sql first');
  }
  if (!tables.rows[0]?.curve_table) {
    throw new Error('road_curve_zones is missing; apply its migration first');
  }
  await client.query(`
    CREATE TEMP TABLE imported_dehradun_road_ids (
      road_id VARCHAR(128) PRIMARY KEY
    ) ON COMMIT DROP
  `);
  await client.query(`
    CREATE TEMP TABLE imported_dehradun_curve_ids (
      curve_id VARCHAR(180) PRIMARY KEY
    ) ON COMMIT DROP
  `);

  const batchSize = 300;
  for (let start = 0; start < roads.length; start += batchSize) {
    const batch = roads.slice(start, start + batchSize);
    await client.query(
      `INSERT INTO road_segments (road_id, name, geometry)
       SELECT imported.road_id, imported.name, ST_GeomFromText(imported.wkt, 4326)
         FROM UNNEST($1::varchar[], $2::varchar[], $3::text[])
           AS imported(road_id, name, wkt)
       ON CONFLICT (road_id) DO UPDATE
         SET name = EXCLUDED.name,
             geometry = EXCLUDED.geometry,
             updated_at = NOW()`,
      [
        batch.map((road) => road.roadId),
        batch.map((road) => road.name),
        batch.map((road) => road.geometryWkt),
      ],
    );
    await client.query(
      `INSERT INTO imported_dehradun_road_ids (road_id)
       SELECT unnest($1::varchar[])
       ON CONFLICT (road_id) DO NOTHING`,
      [batch.map((road) => road.roadId)],
    );
  }

  for (let start = 0; start < curveZones.length; start += batchSize) {
    const batch = curveZones.slice(start, start + batchSize);
    await client.query(
      `INSERT INTO road_curve_zones (curve_id, road_id, geometry, turn_degrees, source)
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

  const removedCurves = await client.query(
    `DELETE FROM road_curve_zones AS existing
      WHERE existing.curve_id LIKE 'osm:dehradun:%'
        AND NOT EXISTS (
          SELECT 1
            FROM imported_dehradun_curve_ids AS imported
           WHERE imported.curve_id = existing.curve_id
        )`,
  );
  const removed = await client.query(
    `DELETE FROM road_segments AS existing
      WHERE existing.road_id LIKE 'osm:dehradun:%'
        AND NOT EXISTS (
          SELECT 1
            FROM imported_dehradun_road_ids AS imported
           WHERE imported.road_id = existing.road_id
        )`,
  );
  const count = await client.query(
    `SELECT count(*)::int AS road_count
       FROM road_segments
      WHERE road_id LIKE 'osm:dehradun:%'`,
  );
  const curveCount = await client.query(
    `SELECT count(*)::int AS curve_count
       FROM road_curve_zones
      WHERE curve_id LIKE 'osm:dehradun:%'`,
  );
  await client.query('COMMIT');
  console.log(
    `Imported ${roads.length} Dehradun roads and ${curveZones.length} estimated curve zones; ` +
    `removed ${removed.rowCount ?? 0} stale roads and ${removedCurves.rowCount ?? 0} stale curve zones. ` +
    `Current counts: ${count.rows[0]?.road_count} roads, ${curveCount.rows[0]?.curve_count} estimated curve zones.`,
  );
} catch (error) {
  await client.query('ROLLBACK');
  throw error;
} finally {
  client.release();
  await pool.end();
}
