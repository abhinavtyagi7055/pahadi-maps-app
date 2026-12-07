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
console.log(`Fetched ${roads.length} road geometries for Dehradun district from OpenStreetMap.`);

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
  const table = await client.query(
    "SELECT to_regclass('public.road_segments') AS table_name",
  );
  if (!table.rows[0]?.table_name) {
    throw new Error('road_segments is missing; apply database/schema.sql first');
  }
  await client.query(`
    CREATE TEMP TABLE imported_dehradun_road_ids (
      road_id VARCHAR(128) PRIMARY KEY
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
  await client.query('COMMIT');
  console.log(
    `Imported ${roads.length} Dehradun roads; removed ${removed.rowCount ?? 0} stale OSM rows. ` +
    `Current Dehradun road count: ${count.rows[0]?.road_count}.`,
  );
} catch (error) {
  await client.query('ROLLBACK');
  throw error;
} finally {
  client.release();
  await pool.end();
}
