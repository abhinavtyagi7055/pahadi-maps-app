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

Load licensed road data into `road_segments` before enabling map matching or collision warnings. To import the Dehradun district road network from OpenStreetMap, first apply [`database/migrations/20261207_estimated_curve_zones.sql`](../database/migrations/20261207_estimated_curve_zones.sql) to an existing database, then run `npm run roads:dehradun` in `backend` for a dry run and `npm run roads:dehradun -- --apply` with the target `DATABASE_URL` set. The importer refreshes its `osm:dehradun:` rows and creates estimated sharp-curve zones where the road heading changes by at least 35 degrees over roughly 100 metres. This geometric proxy is not a verified blindspot or sight-distance measurement; the app labels related warnings as estimated. To recompute estimates from already imported road geometry without querying Overpass again, use `npm run roads:dehradun:curves` for a dry run and `npm run roads:dehradun:curves -- --apply` to update the zone table. Both import paths leave manually verified `narrow` and `blind_curve` flags unchanged. OpenStreetMap data is made available under the ODbL; attribute © OpenStreetMap contributors. Nearby road geometries are overlaid from PostGIS. Community business submissions appear to travelers immediately; they are not independently verified, so users should confirm details before relying on them.

## SMS and phone verification

Set `SMS_PROVIDER_URL` and `SMS_PROVIDER_AUTH_TOKEN` in `backend/.env` to connect a provider endpoint that accepts `{ phoneNumber, message }` and returns a successful HTTP status.

To use TextBee, install and connect its Android gateway app to an online phone with an active SIM, then create an API key in the TextBee dashboard. Set `TEXTBEE_API_KEY` in the Render service environment (or `backend/.env` for local production testing). Optionally set `TEXTBEE_DEVICE_ID` to select a specific gateway phone; otherwise TextBee uses its default device. The backend sends OTPs through TextBee's `POST /api/v1/gateway/send-sms` API and keeps the API key on the server.

TextBee's current Free plan includes up to 300 messages per month and 50 per day for one active device. Messages are sent through that phone's SIM, so the phone must remain online; carrier plan charges may still apply. TextBee accepting a message means it is queued, not guaranteed delivered. See the [TextBee send API](https://textbee.dev/docs/sending-sms/sending-sms) and [current plan limits](https://textbee.dev/docs/pricing).

Production OTP requests fail until an SMS provider is configured. Never put the TextBee API key in the Flutter app, source control, or chat. After setting it in Render, save and redeploy; the public API will send real SMS and will not return the OTP in its response.

## Free hosted demo

The root [`render.yaml`](../render.yaml) can deploy the API as a Render web service. Use a Neon Postgres project for the database:

1. Create a Neon project and enable PostGIS by running `CREATE EXTENSION IF NOT EXISTS postgis;` in its SQL editor.
2. Run [`database/schema.sql`](../database/schema.sql) against that database.
3. In Render, create a Blueprint from this repository and provide the Neon connection string for `DATABASE_URL`. Render generates `JWT_SECRET`.
4. After the API deploys, use its HTTPS URL as `API_BASE_URL` when building the Android app:

   ```powershell
   Set-Location "C:\flutter app\pahadi_maps_app\frontend"
   flutter build apk --release --dart-define=API_BASE_URL=https://your-api.onrender.com
   ```

This is a demo setup, not production hosting. Render's free web service spins down after 15 minutes without traffic and can take about a minute to start again. Neon Free suspends compute after inactivity. These cold starts can delay SOS requests, and free tiers have no uptime guarantee. Render's free Postgres expires after 30 days, so use an external database such as Neon rather than Render's free database.

The production server deliberately does not return OTP codes in API responses. Real SMS OTP cannot be enabled without configuring an SMS provider and its credentials in the Render dashboard; don't use development mode or put secrets in source control. Firebase Phone Auth also requires a billing-enabled Firebase plan for SMS. Firebase Cloud Messaging can be configured separately for helper push notifications; without it, SOS reaches only helpers currently connected to the live service. Apply [`database/migrations/20261129_push_tokens.sql`](../database/migrations/20261129_push_tokens.sql) before configuring push.

## Push notifications

1. Create a Firebase project and register the Android app.
2. Register the Android package `com.pahadimaps.app`, then place its `google-services.json` file in `frontend/android/app/`. The Google Services Gradle plugin is configured in the Android Gradle files.
3. Run [`database/migrations/20261129_push_tokens.sql`](../database/migrations/20261129_push_tokens.sql) as the database owner.
4. Create a service account with permission to send Firebase Cloud Messaging messages. Set `FIREBASE_PROJECT_ID` and the complete service-account JSON as `FIREBASE_SERVICE_ACCOUNT_JSON` in the Render service's environment. Keep the JSON secret and out of source control.
5. Set a random `MODERATOR_API_TOKEN` of at least 32 characters in Render, and put the same value in your private local `backend/.env` when you need to call the test endpoint.
6. Rebuild and install the Android app on each test phone, sign in, and allow notifications. Push tokens are registered after a session is restored or a user signs in.

Check that the `push_tokens` table contains only the intended test devices before broadcasting. Firebase Messaging has a free usage tier, subject to Firebase's current terms and quotas.

## Business review and account deletion

Business submissions are visible immediately and do not require approval. New rows start with `businesses.verified = FALSE`; this flag tracks whether a moderator has reviewed the listing, but does not hide it from traveler searches. To review listings, set a strong `MODERATOR_API_TOKEN` in `backend/.env`. The optional review API uses `GET /v1/moderation/businesses/pending` and `POST /v1/moderation/businesses/:id/verify`, authenticated with the `x-moderator-token` header.

For controlled testing only, `POST /v1/moderation/test/collision-alert` sends a clearly labeled high-priority test notification to every registered push token. It requires `MODERATOR_API_TOKEN`, `FIREBASE_PROJECT_ID`, and `FIREBASE_SERVICE_ACCOUNT_JSON`. Only call it when every registered device is a test device. Send `{"confirmAllRecipientsAreTestDevices":true}` in the JSON body with the moderator token in `x-moderator-token`.

For a connected-device collision simulation, apply [`database/migrations/20261207_collision_test_devices.sql`](../database/migrations/20261207_collision_test_devices.sql), then add exactly two test accounts to `collision_test_devices` using their user IDs. For example, run this in the database SQL console, replacing the values with the two test accounts' phone numbers; do not share the numbers in chat:

```sql
INSERT INTO collision_test_devices (user_id)
SELECT id FROM users
WHERE phone_number IN ('+<test-phone-1>', '+<test-phone-2>')
ON CONFLICT (user_id) DO NOTHING;

SELECT user_id FROM collision_test_devices;
```

One or two allowlisted test accounts can receive the simulation. Each recipient must be connected with **Start safety tracking** active. Call `POST /v1/moderation/test/collision-simulation` with `{"testUserIds":["<user-id-1>"],"confirmRecipientsAreTestDevices":true}` (or include a second ID) and the moderator token in `x-moderator-token`. The endpoint selects a loaded Dehradun road, generates transient synthetic telemetry, and sends a visibly labeled TEST warning only to the listed connected accounts; it does not persist the simulated locations or send push notifications. The app must be connected to the deployed backend for this test. Never use real accounts as test devices.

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
