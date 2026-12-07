BEGIN;

CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS pgcrypto;

DO $$
BEGIN
  CREATE TYPE user_role AS ENUM ('traveler', 'helper');
EXCEPTION WHEN duplicate_object THEN NULL;
END
$$;

DO $$
BEGIN
  CREATE TYPE business_category AS ENUM ('dhaba', 'mechanic', 'homestay', 'medical_shop');
EXCEPTION WHEN duplicate_object THEN NULL;
END
$$;

DO $$
BEGIN
  CREATE TYPE sos_status AS ENUM ('active', 'resolved', 'cancelled');
EXCEPTION WHEN duplicate_object THEN NULL;
END
$$;

-- A helper only shows up for SOS after their phone is verified.
CREATE TABLE IF NOT EXISTS users (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name VARCHAR(100) NOT NULL,
  phone_number VARCHAR(16) NOT NULL UNIQUE,
  role user_role NOT NULL,
  phone_verified BOOLEAN NOT NULL DEFAULT FALSE,
  available_for_sos BOOLEAN NOT NULL DEFAULT FALSE,
  location geometry(Point, 4326),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT helper_phone_must_be_verified CHECK (
    role <> 'helper' OR NOT available_for_sos OR phone_verified
  )
);
CREATE INDEX IF NOT EXISTS users_location_gist ON users USING GIST (location);
CREATE INDEX IF NOT EXISTS users_location_geog_gist
  ON users USING GIST ((location::geography));
CREATE INDEX IF NOT EXISTS users_helper_availability ON users (role, available_for_sos)
  WHERE phone_verified = TRUE;

-- Load trusted road lines here; map matching uses these rows.
CREATE TABLE IF NOT EXISTS road_segments (
  road_id VARCHAR(128) PRIMARY KEY,
  name VARCHAR(200),
  geometry geometry(LineString, 4326) NOT NULL,
  narrow BOOLEAN NOT NULL DEFAULT FALSE,
  blind_curve BOOLEAN NOT NULL DEFAULT FALSE,
  advisory TEXT,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS road_segments_geometry_gist ON road_segments USING GIST (geometry);
CREATE INDEX IF NOT EXISTS road_segments_geography_gist
  ON road_segments USING GIST ((geometry::geography));

-- Geometry-derived curve zones are estimates, not verified blindspots.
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
CREATE INDEX IF NOT EXISTS road_curve_zones_road_id ON road_curve_zones (road_id);

-- Review status is tracked separately; it does not control listing visibility.
CREATE TABLE IF NOT EXISTS businesses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id UUID NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  name VARCHAR(120) NOT NULL,
  category business_category NOT NULL,
  description VARCHAR(1000),
  phone_number VARCHAR(16),
  location geometry(Point, 4326) NOT NULL,
  verified BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS businesses_location_gist ON businesses USING GIST (location);
CREATE INDEX IF NOT EXISTS businesses_location_geog_gist
  ON businesses USING GIST ((location::geography));
CREATE INDEX IF NOT EXISTS businesses_verified_category ON businesses (verified, category);

CREATE TABLE IF NOT EXISTS sos_alerts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  reporter_id UUID NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  location geometry(Point, 4326) NOT NULL,
  details VARCHAR(1000),
  status sos_status NOT NULL DEFAULT 'active',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  resolved_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS sos_alerts_location_gist ON sos_alerts USING GIST (location);
CREATE INDEX IF NOT EXISTS sos_alerts_location_geog_gist
  ON sos_alerts USING GIST ((location::geography));
CREATE INDEX IF NOT EXISTS sos_alerts_reporter_created ON sos_alerts (reporter_id, created_at DESC);

-- Keep the helper list with each alert; contact sharing is tracked separately.
CREATE TABLE IF NOT EXISTS sos_recipients (
  alert_id UUID NOT NULL REFERENCES sos_alerts(id) ON DELETE CASCADE,
  helper_id UUID NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  notified_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  contact_shared_at TIMESTAMPTZ,
  PRIMARY KEY (alert_id, helper_id)
);
CREATE INDEX IF NOT EXISTS sos_recipients_helper ON sos_recipients (helper_id, notified_at DESC);

-- One row per device token, so we can send a push to the right phone.
CREATE TABLE IF NOT EXISTS push_tokens (
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  token TEXT PRIMARY KEY,
  platform VARCHAR(32) NOT NULL DEFAULT 'android',
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS push_tokens_user ON push_tokens (user_id, updated_at DESC);

CREATE TABLE IF NOT EXISTS telemetry_logs (
  id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  event_id UUID NOT NULL DEFAULT gen_random_uuid(),
  location geometry(Point, 4326) NOT NULL,
  speed_mps REAL NOT NULL CHECK (speed_mps BETWEEN 0 AND 100),
  heading_degrees REAL NOT NULL CHECK (heading_degrees >= 0 AND heading_degrees < 360),
  recorded_at TIMESTAMPTZ NOT NULL,
  matched_road_id VARCHAR(128) REFERENCES road_segments(road_id) ON DELETE SET NULL,
  received_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE UNIQUE INDEX IF NOT EXISTS telemetry_logs_user_event ON telemetry_logs (user_id, event_id);
CREATE INDEX IF NOT EXISTS telemetry_logs_user_recorded ON telemetry_logs (user_id, recorded_at DESC);
CREATE INDEX IF NOT EXISTS telemetry_logs_location_gist ON telemetry_logs USING GIST (location);
CREATE INDEX IF NOT EXISTS telemetry_logs_location_geog_gist
  ON telemetry_logs USING GIST ((location::geography));
CREATE INDEX IF NOT EXISTS telemetry_logs_received_at ON telemetry_logs (received_at);

-- Only explicitly listed test accounts can receive simulated collision alerts.
CREATE TABLE IF NOT EXISTS collision_test_devices (
  user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  added_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

COMMIT;
