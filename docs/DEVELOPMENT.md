# Development setup

This guide covers running Pahadi Maps locally on Windows. The root `Start Pahadi Maps.bat` launcher is the easiest option after setup.

## Requirements

Install:

- Node.js 22 or newer
- Flutter and the Android SDK, including an emulator
- Android Studio
- PostgreSQL 17 with PostGIS

In Android Studio, create an emulator named `Pixel_9a` or plan to pass another emulator ID to the launcher. Accept the Android SDK licenses with `flutter doctor --android-licenses`, then check `flutter doctor`.

## Set up the database and API

1. Start the PostgreSQL 17 Windows service.
2. In pgAdmin, create a login role named `pahadi_maps_app` with a strong password and a database named `pahadi_maps` owned by that role.
3. Connect to `pahadi_maps` and run [`database/schema.sql`](../database/schema.sql) in pgAdmin's Query Tool.
4. Copy `backend/.env.example` to `backend/.env`. Set `DATABASE_URL` to the connection string for your database role and set `JWT_SECRET` to a random secret at least 32 characters long. Keep `NODE_ENV=development` for local testing.

Do not put database passwords in shell commands that will be saved in history. Never commit or share `backend/.env`.

## Launch the app

Double-click `Start Pahadi Maps.bat`, or run the launcher from PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\flutter app\pahadi_maps_app\run.ps1"
```

The launcher checks dependencies and API health, starts the backend if needed, starts an emulator if none is connected, waits for Android to finish booting, and runs the Flutter app. If an emulator is already connected, it uses that device. The terminal stays attached to `flutter run`: press `r` for hot reload, `R` for hot restart, or `q` to stop the app. Close the separate backend window to stop the backend.

Useful launcher options:

```powershell
# Check setup without starting the emulator or app.
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\flutter app\pahadi_maps_app\run.ps1" -CheckOnly

# Select an emulator ID shown by `flutter emulators`.
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\flutter app\pahadi_maps_app\run.ps1" -EmulatorId "Medium_Phone_API_37.0"
```

If you moved the project, replace the path with its new absolute path. Starting a stopped PostgreSQL Windows service may require administrator permission.

## Manual launch

If you prefer separate terminals:

1. Make sure PostgreSQL is running. In the backend folder, install dependencies and start the API:

   ```powershell
   Set-Location "C:\flutter app\pahadi_maps_app\backend"
   npm ci
   npm run dev
   ```

   Keep this terminal open. Check `http://localhost:8080/health`; a healthy API returns JSON with status `ok`.

   If this workspace is linked to Neon with `neon init`, start the backend from the repository root instead so the Neon CLI injects the linked database URL without printing or copying credentials:

   ```powershell
   Set-Location "C:\flutter app\pahadi_maps_app"
   .\node_modules\.bin\neon-env.cmd run -- cmd.exe /c npm.cmd --prefix backend run dev
   ```

   The root `Start Pahadi Maps.bat` launcher detects a linked Neon project and uses this command automatically. The CLI configuration and local connection file are ignored by Git; production deployments still need `DATABASE_URL` set in the hosting provider's secret settings.

2. Start an emulator from Android Studio's Device Manager, or run `flutter emulators --launch Pixel_9a`.
3. In another terminal, launch the app:

   ```powershell
   Set-Location "C:\flutter app\pahadi_maps_app\frontend"
   flutter pub get
   flutter run -d emulator-5554 --dart-define=API_BASE_URL=http://10.0.2.2:8080
   ```

   Substitute the device ID shown by `flutter devices` if it is not `emulator-5554`. Android emulators use `10.0.2.2` to reach services on the host computer. Physical devices need a reachable host address and suitable firewall configuration.

## First use and local service behavior

On first launch, choose **Traveler** or **Local community helper**, enter a name and an international phone number (for example, `+911234567890`), request a verification code, then continue. To use an existing account, choose **Already registered? Sign in** and enter its registered phone number.

In development mode, the backend generates a random six-digit verification code and returns it in its development response. It expires after five minutes and allows up to five attempts. The app displays and fills in the code for testing; no SMS is sent. This is not proof of phone ownership and must not be used in production.

### Demo on a physical Android phone without SMS

For a local demo, keep the backend in development mode and the phone on the same trusted Wi-Fi network as the PC. Find the PC's Wi-Fi IPv4 address with `ipconfig`, start the backend from the repository root, and build a debug APK with that address:

```powershell
Set-Location "C:\flutter app\pahadi_maps_app"
.\node_modules\.bin\neon-env.cmd run -- cmd.exe /c npm.cmd --prefix backend run dev
```

In another terminal:

```powershell
Set-Location "C:\flutter app\pahadi_maps_app\frontend"
flutter build apk --debug --dart-define=API_BASE_URL=http://PC-WIFI-IP:8080
```

Replace `PC-WIFI-IP` with the PC's IPv4 address, then install `frontend\build\app\outputs\flutter-apk\app-debug.apk` on the phone. The debug-only Android network policy allows the local HTTP connection; release builds continue to disallow cleartext traffic. Keep this development server and APK on a trusted network; the development OTP is returned by the API and is not real phone verification. The local API uses the linked Neon database, so accounts created during the demo are stored there.

Debug builds start near Rohtang Pass and show two clearly labeled development-only sample map markers. They are not real or verified businesses and are excluded from release builds.

## Troubleshooting

- **Port 8080 is already in use:** Check whether the launcher or another backend is already running. Don't start a second `npm run dev`; use the running API at `http://localhost:8080/health`.
- **Emulator is offline or still booting:** In Android Studio's Device Manager, choose **Cold Boot Now**, wait for `flutter devices` to show it as connected, then run the launcher again. The launcher also tries `adb reconnect offline` once.
- **The app cannot reach the API:** Confirm the backend health endpoint responds. For an Android emulator use `http://10.0.2.2:8080`; phones need a host address reachable over the network.
- **Flutter or Android tools are missing:** Run `flutter doctor` and install the Android SDK components it reports as missing.

## Run checks

From the relevant project folder:

```powershell
Set-Location "C:\flutter app\pahadi_maps_app\frontend"
flutter analyze
flutter test

Set-Location "C:\flutter app\pahadi_maps_app\backend"
npm test
```

`npm test` builds the TypeScript backend before running its tests.
