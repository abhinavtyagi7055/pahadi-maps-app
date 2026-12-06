# Flutter app

This folder contains the Pahadi Maps mobile client. The app uses Flutter and MapLibre, with Android and iOS platform projects, shared assets, and Flutter tests.

## Run from this folder

```powershell
flutter pub get
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080
```

The default API address is for an Android emulator. Use an API URL reachable from your device; public deployments should use HTTPS. The app also supports a configurable map style through `MAP_STYLE_URL`.

From the project root, `Start Pahadi Maps.bat` starts the local services and runs the app. For database setup, emulator details, checks, and troubleshooting, see the [development guide](../docs/DEVELOPMENT.md) and [project overview](../README.md).
