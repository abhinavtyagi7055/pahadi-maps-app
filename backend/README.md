# Backend

This folder contains the Node.js and TypeScript API, WebSocket telemetry service, and automated tests. Use Node.js 22 or newer.

## Setup

```powershell
npm ci
Copy-Item .env.example .env
```

Edit `.env` with the local PostgreSQL connection string and a random `JWT_SECRET` of at least 32 characters. Keep `.env` private and do not commit it. The development OTP response is for local testing only; configure an SMS provider before production use.

## Commands

```powershell
npm run dev
npm test
npm run build
npm start
```

`npm run dev` starts the API with a file watcher. `npm test` builds TypeScript and runs the backend tests. `npm start` runs the compiled build and expects `npm run build` to have completed.

The health endpoint is `http://localhost:8080/health` by default. The project-root [development guide](../docs/DEVELOPMENT.md) explains the full local setup and emulator launch.
