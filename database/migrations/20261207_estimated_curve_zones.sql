BEGIN;

CREATE TABLE IF NOT EXISTS road_curve_zones (
  curve_id VARCHAR(180) PRIMARY KEY,
  road_id VARCHAR(128) NOT NULL REFERENCES road_segments(road_id) ON DELETE CASCADE,
  geometry geometry(LineString, 4326) NOT NULL,
  turn_degrees REAL NOT NULL CHECK (turn_degrees BETWEEN 0 AND 180),
  source VARCHAR(64) NOT NULL DEFAULT 'osm_geometry_estimate',
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS road_curve_zones_geometry_gist
  ON road_curve_zones USING GIST (geometry);
CREATE INDEX IF NOT EXISTS road_curve_zones_geography_gist
  ON road_curve_zones USING GIST ((geometry::geography));
CREATE INDEX IF NOT EXISTS road_curve_zones_road_id
  ON road_curve_zones (road_id);

COMMIT;
