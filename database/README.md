# Database

These PostgreSQL/PostGIS files define the application's spatial data and maintenance steps.

## Files

- [`schema.sql`](schema.sql) creates the base schema. Run it when setting up a new local database.
- [`migrations/`](migrations/) contains additive changes for databases that already use the base schema. Apply only the migrations required by the features you enable, using a database owner where required. `20261207_collision_test_devices.sql` creates the allowlist required by the targeted collision simulator; `20261207_estimated_curve_zones.sql` stores geometry-derived curve estimates separately from verified blind-curve flags.
- [`nearby_helpers.sql`](nearby_helpers.sql) contains the spatial helper query used for nearby SOS routing.
- [`retention.sql`](retention.sql) contains cleanup statements to schedule regularly. The application does not schedule this file automatically.

For local database setup, see the [development guide](../docs/DEVELOPMENT.md). For the optional push-token migration and other integrations, see the [integration guide](../docs/INTEGRATIONS.md).
