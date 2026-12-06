# Pahadi Maps

Pahadi Maps is a mountain-safety and community-navigation project. The Android app is built with Flutter, the API and live telemetry service use Node.js and TypeScript, and PostgreSQL/PostGIS stores map and SOS data.

> **Development status:** This project is not yet a production emergency service. SOS delivery, maps, and safety alerts depend on working network services and external configuration. Do not rely on the app instead of emergency services or local road guidance.

## Project layout

```text
.
|-- backend/       Node.js API, WebSocket service, and tests
|   |-- src/
|   `-- test/
|-- database/      PostgreSQL/PostGIS schema and migrations
|-- docs/          Setup and service configuration guides
|-- frontend/      Flutter app, assets, tests, and platform projects
|   |-- android/
|   |-- assets/
|   |-- lib/
|   `-- test/
|-- run.ps1        Windows development launcher
`-- Start Pahadi Maps.bat
```

Generated dependency and build folders are not part of the maintained source layout.

## Run on Windows

After the one-time setup, double-click `Start Pahadi Maps.bat` to start the local services, emulator, and app. The launcher expects Node.js 22+, Flutter, Android SDK tools, and PostgreSQL 17 with PostGIS. Set up the database and `backend/.env` first.

Start here:

- [Development setup and run instructions](docs/DEVELOPMENT.md)
- [Optional integrations and production checklist](docs/INTEGRATIONS.md)
- [Backend commands and configuration](backend/README.md)
- [Database schema and maintenance files](database/README.md)
- [Flutter app notes](frontend/README.md)

The launcher is intended for local development. Do not start a second backend with `npm run dev` while the launcher has already started one on port 8080.

## Main parts

- **Flutter app:** MapLibre map, traveler/helper registration, community business submissions, SOS flow, and local cache.
- **Backend:** HTTP API, WebSocket telemetry, road matching, and nearby-helper routing.
- **Database:** PostgreSQL/PostGIS schema, spatial helpers, and scheduled retention SQL.

The project uses free/open-source components where available. Public map, search, routing, SMS, push, and hosting services may have usage limits, terms, or paid tiers; check their current terms before deployment.
