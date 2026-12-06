# Integrations and deployment

Pahadi Maps has adapter points for optional services. Some providers offer free usage tiers, but quotas, availability, and terms can change. Confirm the current terms and choose services that permit your intended traffic.

## Map, search, and routing

The app uses the OpenFreeMap Liberty style by default. Search can use OpenStreetMap places through Photon, and driving route previews use the public OSRM demo service. These public endpoints have usage limits and no availability guarantee.

Set a different map style with:

```powershell
Set-Location "C:\flutter app\pahadi_maps_app\frontend"
flutter run --dart-define=MAP_STYLE_URL=https://your-map-style/style.json
```

For production, use a map style, vector tiles, geocoding, and routing provider that permits your expected traffic, or host suitable services yourself. Public OpenStreetMap tile servers are not a production tile service. Route previews are not turn-by-turn navigation and do not guarantee mountain roads are open or safe.

Load licensed road data into `road_segments` before enabling map matching or blind-curve alerts. Nearby road geometries are overlaid from PostGIS, and verified community businesses appear as map pins. Review submitted businesses before setting `businesses.verified = TRUE`.

## SMS and phone verification

Set `SMS_PROVIDER_URL` and `SMS_PROVIDER_AUTH_TOKEN` in `backend/.env` to connect a provider endpoint that accepts `{ phoneNumber, message }` and returns a successful HTTP status.

No SMS provider is configured by default. Production OTP requests fail until a provider-backed SMS adapter is configured. Real SMS delivery is not guaranteed to be free.

## Push notifications

1. Create a Firebase project and register the Android app.
2. Place the Firebase `google-services.json` file in `frontend/android/app/`.
3. Run [`database/migrations/20261129_push_tokens.sql`](../database/migrations/20261129_push_tokens.sql) as the database owner.
4. Set `FIREBASE_PROJECT_ID` and `FIREBASE_SERVICE_ACCOUNT_JSON` in `backend/.env`.

Keep the service-account JSON private. Firebase Messaging has a free usage tier, subject to Firebase's current terms and quotas.

## Moderation and account deletion

Set a strong `MODERATOR_API_TOKEN` in `backend/.env`. The moderation API uses `GET /v1/moderation/businesses/pending` and `POST /v1/moderation/businesses/:id/verify`, authenticated with the `x-moderator-token` header.

The authenticated `DELETE /v1/account` endpoint removes the user and associated SOS, telemetry, push, and business records.

## Android release signing

Copy `frontend/android/key.properties.example` to `frontend/android/key.properties`, create a local JKS keystore, and keep both files private. Do not commit signing keys or passwords.

## Before public deployment

- Configure HTTPS and WSS, strong secrets, database backups, and monitoring.
- Use a permitted map/tile service and production-ready search and routing services.
- Configure real phone verification and a durable push-notification provider.
- Review privacy, retention, moderation, account deletion, and applicable app-store requirements.
- Do not expose a development backend to public networks.

Collision alerts and cached trajectories are advisory only, not a replacement for road signs, safe driving, emergency services, or verified road closures. SOS WebSocket notifications reach connected helpers; disconnected or backgrounded helpers will not receive mobile push until a push provider is integrated. Do not treat an unverified phone number as a reachable community helper.

The repository does not create external provider accounts or credentials. Public geocoding, routing, map styles, SMS, push, and hosting services may have fees or usage limits; verify before relying on them.
