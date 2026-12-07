import { randomBytes, randomUUID } from 'node:crypto';
import { createServer } from 'node:http';
import cors from 'cors';
import express from 'express';
import { rateLimit } from 'express-rate-limit';
import helmet from 'helmet';
import { WebSocket, WebSocketServer } from 'ws';
import { z } from 'zod';
import { createToken, requireAuth, type AuthenticatedRequest } from './auth.js';
import { collisionSimulationRequestSchema } from './collision-simulation.js';
import { config } from './config.js';
import { pool } from './db.js';
import { requestPhoneVerification, sendPhoneVerification, verifyPhoneCode } from './phone-otp.js';
import { matchRoad } from './road-matching.js';
import { findNearbyHelpers } from './sos-router.js';
import {
  calculateSameRoadCollisionRisk,
  resolveCurveRiskSource,
  type CurveRiskSource,
  type Telemetry,
} from './telemetry.js';
import { sendPushNotification } from './push.js';

const app = express();
const server = createServer(app);
const sockets = new WebSocketServer({ noServer: true, maxPayload: 4096 });
// These maps are for live connections; the database keeps the longer-term data.
const connections = new Map<string, WebSocket>();
const latestTelemetry = new Map<string, {
  telemetry: Telemetry;
  roadId: string | null;
  curveRiskSource: CurveRiskSource | null;
}>();
const socketTickets = new Map<string, { userId: string; expiresAt: number }>();

app.disable('x-powered-by');
app.use(helmet());
app.use(cors({ origin: config.NODE_ENV === 'production' ? false : true }));
app.use(express.json({ limit: '32kb' }));
app.use(rateLimit({
  windowMs: 60_000,
  limit: 120,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  handler: (_request, response) => {
    response.status(429).json({ error: 'Too many requests. Please try again shortly.' });
  },
}));

const coordinateSchema = z.object({
  latitude: z.number().min(-90).max(90),
  longitude: z.number().min(-180).max(180),
});
const telemetrySchema = coordinateSchema.extend({
  eventId: z.string().uuid(),
  speedMps: z.number().min(0).max(100),
  headingDegrees: z.number().min(0).lt(360),
  recordedAt: z.string().datetime(),
});

app.get('/health', async (_request, response) => {
  await pool.query('SELECT 1');
  response.json({ status: 'ok', service: 'Pahadi Maps' });
});

app.post(
  '/v1/auth/phone-verification',
  rateLimit({
    windowMs: 60 * 60_000,
    limit: config.NODE_ENV === 'development' ? 20 : 3,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    handler: (_request, response) => {
      response.status(429).json({
        error: 'Too many phone verification requests. Please wait before requesting another code.',
      });
    },
  }),
  async (request, response, next) => {
    try {
      const { phoneNumber } = z.object({
        phoneNumber: z.string().regex(/^\+[1-9]\d{7,14}$/),
      }).parse(request.body);
      const developmentCode = config.NODE_ENV === 'development'
        ? requestPhoneVerification(phoneNumber)
        : await sendPhoneVerification(phoneNumber);
      response.status(202).json({
        status: 'verification_sent',
        ...(config.NODE_ENV === 'development' ? { developmentCode } : {}),
      });
    } catch (error) {
      if (error instanceof Error && error.message === 'SMS OTP provider is not configured') {
        response.status(503).json({ error: error.message });
        return;
      }
      next(error);
    }
  },
);

app.post('/v1/auth/register', rateLimit({
  windowMs: 60 * 60_000,
  limit: 5,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  handler: (_request, response) => {
    response.status(429).json({
      error: 'Too many registration attempts. Please wait before trying again.',
    });
  },
}), async (request, response, next) => {
  try {
    const input = z.object({
      name: z.string().trim().min(1).max(100),
      phoneNumber: z.string().regex(/^\+[1-9]\d{7,14}$/),
      role: z.enum(['traveler', 'helper']),
      phoneVerificationCode: z.string().regex(/^\d{6}$/),
    }).parse(request.body);
    if (!verifyPhoneCode(input.phoneNumber, input.phoneVerificationCode)) {
      response.status(400).json({ error: 'Phone number verification failed' });
      return;
    }
    const result = await pool.query<{ id: string; role: 'traveler' | 'helper' }>(
      `INSERT INTO users (name, phone_number, role, phone_verified)
       VALUES ($1, $2, $3, TRUE)
       ON CONFLICT (phone_number) DO UPDATE
         SET name = EXCLUDED.name, role = EXCLUDED.role, phone_verified = TRUE,
             updated_at = NOW()
       RETURNING id, role`,
      [input.name, input.phoneNumber, input.role],
    );
    const user = result.rows[0];
    if (!user) throw new Error('User registration did not return a user');
    response.status(201).json({ token: createToken(user), user });
  } catch (error) {
    if (error instanceof Error && error.message === 'SMS OTP provider is not configured') {
      response.status(503).json({ error: error.message });
      return;
    }
    next(error);
  }
});

app.post('/v1/auth/login', rateLimit({
  windowMs: 60 * 60_000,
  limit: 10,
  standardHeaders: 'draft-7',
  legacyHeaders: false,
  handler: (_request, response) => {
    response.status(429).json({
      error: 'Too many sign-in attempts. Please wait before trying again.',
    });
  },
}), async (request, response, next) => {
  try {
    const input = z.object({
      phoneNumber: z.string().regex(/^\+[1-9]\d{7,14}$/),
      phoneVerificationCode: z.string().regex(/^\d{6}$/),
    }).parse(request.body);
    if (!verifyPhoneCode(input.phoneNumber, input.phoneVerificationCode)) {
      response.status(400).json({ error: 'Phone number verification failed' });
      return;
    }
    const result = await pool.query<{
      id: string;
      role: 'traveler' | 'helper';
      name: string;
    }>(
      `SELECT id, role, name
         FROM users
        WHERE phone_number = $1 AND phone_verified = TRUE`,
      [input.phoneNumber],
    );
    const user = result.rows[0];
    if (!user) {
      response.status(404).json({
        error: 'No Pahadi Maps account was found for this phone number. Register first.',
      });
      return;
    }
    response.json({ token: createToken(user), user });
  } catch (error) {
    next(error);
  }
});

app.post('/v1/telemetry/ticket', requireAuth, (request: AuthenticatedRequest, response) => {
  const now = Date.now();
  // Toss old tickets and only let each new one be used once.
  for (const [ticket, entry] of socketTickets) {
    if (entry.expiresAt <= now) socketTickets.delete(ticket);
  }
  const ticket = randomBytes(32).toString('base64url');
  socketTickets.set(ticket, { userId: request.user!.id, expiresAt: now + 30_000 });
  response.status(201).json({ ticket, expiresInSeconds: 30 });
});

app.post('/v1/push/token', requireAuth, async (request: AuthenticatedRequest, response, next) => {
  try {
    const input = z.object({
      token: z.string().trim().min(20).max(4096),
      platform: z.enum(['android', 'ios', 'web']).default('android'),
    }).parse(request.body);
    await pool.query(
      `INSERT INTO push_tokens (user_id, token, platform, updated_at)
       VALUES ($1, $2, $3, NOW())
       ON CONFLICT (token) DO UPDATE
       SET user_id = EXCLUDED.user_id,
           platform = EXCLUDED.platform,
           updated_at = NOW()`,
      [request.user!.id, input.token, input.platform],
    );
    response.status(204).end();
  } catch (error) {
    next(error);
  }
});

app.delete('/v1/account', requireAuth, async (request: AuthenticatedRequest, response, next) => {
  const client = await pool.connect();
  try {
    // Save the alert and its helper list together so they can't get out of sync.
    await client.query('BEGIN');
    await client.query('DELETE FROM push_tokens WHERE user_id = $1', [request.user!.id]);
    await client.query('DELETE FROM telemetry_logs WHERE user_id = $1', [request.user!.id]);
    await client.query(
      `DELETE FROM sos_recipients
        WHERE helper_id = $1
           OR alert_id IN (SELECT id FROM sos_alerts WHERE reporter_id = $1)`,
      [request.user!.id],
    );
    await client.query('DELETE FROM sos_alerts WHERE reporter_id = $1', [request.user!.id]);
    await client.query('DELETE FROM businesses WHERE owner_id = $1', [request.user!.id]);
    await client.query('DELETE FROM users WHERE id = $1', [request.user!.id]);
    await client.query('COMMIT');
    response.status(204).end();
  } catch (error) {
    await client.query('ROLLBACK');
    next(error);
  } finally {
    client.release();
  }
});

app.post('/v1/moderation/businesses/:businessId/verify',
  async (request, response, next) => {
    try {
      if (!config.MODERATOR_API_TOKEN ||
          request.header('x-moderator-token') !== config.MODERATOR_API_TOKEN) {
        response.status(401).json({ error: 'Moderator authentication required' });
        return;
      }
      const input = z.object({
        businessId: z.string().uuid(),
        verified: z.boolean(),
      }).parse({ businessId: request.params.businessId, verified: request.body.verified });
      const result = await pool.query(
        `UPDATE businesses SET verified = $2, updated_at = NOW()
          WHERE id = $1
         RETURNING id, name, category, verified`,
        [input.businessId, input.verified],
      );
      if (result.rowCount === 0) {
        response.status(404).json({ error: 'Business not found' });
        return;
      }
      response.json({ business: result.rows[0] });
    } catch (error) {
      next(error);
    }
  });

app.get('/v1/moderation/businesses/pending', async (request, response, next) => {
  try {
    if (!config.MODERATOR_API_TOKEN ||
        request.header('x-moderator-token') !== config.MODERATOR_API_TOKEN) {
      response.status(401).json({ error: 'Moderator authentication required' });
      return;
    }
    const result = await pool.query(
      `SELECT id, name, category, description, phone_number AS "phoneNumber",
              ST_Y(location) AS latitude, ST_X(location) AS longitude,
              created_at AS "createdAt"
         FROM businesses
        WHERE verified = FALSE
        ORDER BY created_at DESC
        LIMIT 500`,
    );
    response.json({ businesses: result.rows });
  } catch (error) {
    next(error);
  }
});

app.post('/v1/moderation/test/collision-alert', async (request, response, next) => {
  try {
    if (!config.MODERATOR_API_TOKEN ||
        request.header('x-moderator-token') !== config.MODERATOR_API_TOKEN) {
      response.status(401).json({ error: 'Moderator authentication required' });
      return;
    }
    if (!config.FIREBASE_PROJECT_ID || !config.FIREBASE_SERVICE_ACCOUNT_JSON) {
      response.status(503).json({ error: 'Firebase push notifications are not configured' });
      return;
    }
    z.object({
      confirmAllRecipientsAreTestDevices: z.literal(true),
    }).parse(request.body);
    const result = await pool.query<{ token: string }>(
      'SELECT token FROM push_tokens',
    );
    if (result.rows.length === 0) {
      response.status(409).json({ error: 'No registered push tokens are available' });
      return;
    }
    await sendPushNotification(
      result.rows.map((row) => row.token),
      'TEST: HIGH collision warning',
      'TEST ONLY: Simulated highest-level collision warning. No real collision is occurring.',
      { type: 'collision_risk_test', risk: 'high', test: 'true' },
    );
    response.status(202).json({
      status: 'test_broadcast_accepted',
      recipientCount: result.rows.length,
    });
  } catch (error) {
    next(error);
  }
});

app.post('/v1/moderation/test/collision-simulation', async (request, response, next) => {
  try {
    if (!config.MODERATOR_API_TOKEN ||
        request.header('x-moderator-token') !== config.MODERATOR_API_TOKEN) {
      response.status(401).json({ error: 'Moderator authentication required' });
      return;
    }

    const input = collisionSimulationRequestSchema.parse(request.body);
    const registeredDevices = await pool.query<{ userId: string }>(
      `SELECT user_id AS "userId"
         FROM collision_test_devices
        WHERE user_id = ANY($1::uuid[])`,
      [input.testUserIds],
    );
    if (registeredDevices.rows.length !== input.testUserIds.length) {
      response.status(403).json({
        error: 'Every recipient must be a registered collision test device',
      });
      return;
    }

    const recipientSockets: WebSocket[] = [];
    for (const userId of input.testUserIds) {
      const socket = connections.get(userId);
      if (socket?.readyState === WebSocket.OPEN) recipientSockets.push(socket);
    }
    if (recipientSockets.length === 0) {
      response.status(409).json({
        error: 'At least one test account must be connected with safety tracking active',
      });
      return;
    }

    const roadResult = await pool.query<{
      roadId: string;
      latitudeA: string;
      longitudeA: string;
      latitudeB: string;
      longitudeB: string;
      headingA: string;
      headingB: string;
    }>(
      `WITH candidates AS (
         SELECT road_id, geometry,
                40.0 / ST_Length(geometry::geography) AS fraction_delta
           FROM road_segments
          WHERE ST_Length(geometry::geography) >= 100
          ORDER BY road_id
          LIMIT 1
       ), positions AS (
         SELECT road_id,
                ST_LineInterpolatePoint(geometry, 0.5 - fraction_delta) AS point_a,
                ST_LineInterpolatePoint(geometry, 0.5 + fraction_delta) AS point_b
           FROM candidates
       )
       SELECT road_id AS "roadId",
              ST_Y(point_a)::text AS "latitudeA",
              ST_X(point_a)::text AS "longitudeA",
              ST_Y(point_b)::text AS "latitudeB",
              ST_X(point_b)::text AS "longitudeB",
              DEGREES(ST_Azimuth(point_a::geography, point_b::geography))::text AS "headingA",
              DEGREES(ST_Azimuth(point_b::geography, point_a::geography))::text AS "headingB"
         FROM positions`,
    );
    const road = roadResult.rows[0];
    if (!road) {
      response.status(409).json({ error: 'No suitable imported road is available for simulation' });
      return;
    }

    const recordedAt = new Date().toISOString();
    const risk = calculateSameRoadCollisionRisk(
      {
        latitude: Number(road.latitudeA),
        longitude: Number(road.longitudeA),
        speedMps: 20,
        headingDegrees: Number(road.headingA),
        recordedAt,
      },
      road.roadId,
      {
        latitude: Number(road.latitudeB),
        longitude: Number(road.longitudeB),
        speedMps: 20,
        headingDegrees: Number(road.headingB),
        recordedAt,
      },
      road.roadId,
      false,
    );
    if (risk?.risk !== 'high') {
      response.status(409).json({
        error: 'Could not produce a high-risk scenario from the loaded road geometry',
      });
      return;
    }

    const alert = JSON.stringify({
      type: 'collision_risk',
      ...risk,
      roadId: road.roadId,
      test: true,
    });
    for (const socket of recipientSockets) socket.send(alert);

    response.status(202).json({
      status: 'test_collision_alert_sent',
      recipientCount: recipientSockets.length,
      risk: risk.risk,
      roadId: road.roadId,
    });
  } catch (error) {
    next(error);
  }
});

app.get('/v1/businesses', async (request, response, next) => {
  try {
    const input = z.object({
      latitude: z.coerce.number().min(-90).max(90),
      longitude: z.coerce.number().min(-180).max(180),
      radiusMeters: z.coerce.number().positive().max(100_000).default(20_000),
      category: z.enum(['dhaba', 'mechanic', 'homestay', 'medical_shop']).optional(),
    }).parse(request.query);
    const result = await pool.query(
      `SELECT id, name, category, description, phone_number AS "phoneNumber",
              ST_Y(location) AS latitude, ST_X(location) AS longitude,
              ST_Distance(location::geography,
                ST_SetSRID(ST_MakePoint($1, $2), 4326)::geography) AS "distanceMeters"
         FROM businesses
        WHERE ST_DWithin(location::geography,
                ST_SetSRID(ST_MakePoint($1, $2), 4326)::geography, $3)
          AND ($4::business_category IS NULL OR category = $4)
        ORDER BY location <-> ST_SetSRID(ST_MakePoint($1, $2), 4326)
        LIMIT 100`,
      [input.longitude, input.latitude, input.radiusMeters, input.category ?? null],
    );
    response.json({ businesses: result.rows });
  } catch (error) {
    next(error);
  }
});

app.get('/v1/roads/nearby', async (request, response, next) => {
  try {
    const input = z.object({
      latitude: z.coerce.number().min(-90).max(90),
      longitude: z.coerce.number().min(-180).max(180),
      radiusMeters: z.coerce.number().positive().max(100_000).default(20_000),
    }).parse(request.query);
    const result = await pool.query(
      `SELECT road_id AS id, name, narrow, blind_curve AS "blindCurve", advisory,
              ST_AsGeoJSON(geometry)::json AS geometry
         FROM road_segments
        WHERE ST_DWithin(geometry::geography,
              ST_SetSRID(ST_MakePoint($1, $2), 4326)::geography, $3)
        ORDER BY geometry <-> ST_SetSRID(ST_MakePoint($1, $2), 4326)
        LIMIT 500`,
      [input.longitude, input.latitude, input.radiusMeters],
    );
    response.json({ roads: result.rows });
  } catch (error) {
    next(error);
  }
});

app.post('/v1/businesses', requireAuth, async (request: AuthenticatedRequest, response, next) => {
  try {
    if (request.user?.role !== 'helper') {
      response.status(403).json({ error: 'Community helper account required' });
      return;
    }
    const input = z.object({
      name: z.string().trim().min(2).max(120),
      category: z.enum(['dhaba', 'mechanic', 'homestay', 'medical_shop']),
      description: z.string().trim().max(1000).optional(),
      phoneNumber: z.string().regex(/^\+[1-9]\d{7,14}$/).optional(),
      ...coordinateSchema.shape,
    }).parse(request.body);
    const result = await pool.query(
      `INSERT INTO businesses
        (owner_id, name, category, description, phone_number, location, verified)
       VALUES ($1, $2, $3, $4, $5, ST_SetSRID(ST_MakePoint($6, $7), 4326), FALSE)
       RETURNING id, name, category, ST_Y(location) AS latitude, ST_X(location) AS longitude`,
      [request.user.id, input.name, input.category, input.description ?? null,
        input.phoneNumber ?? null, input.longitude, input.latitude],
    );
    response.status(201).json({ business: result.rows[0], status: 'published' });
  } catch (error) {
    next(error);
  }
});

app.post('/v1/helpers/location', requireAuth, async (request: AuthenticatedRequest, response, next) => {
  try {
    if (request.user?.role !== 'helper') {
      response.status(403).json({ error: 'Community helper account required' });
      return;
    }
    const input = coordinateSchema.extend({ available: z.boolean() }).parse(request.body);
    await pool.query(
      `UPDATE users
          SET location = CASE
                WHEN $3 THEN ST_SetSRID(ST_MakePoint($1, $2), 4326)
                ELSE NULL
              END,
              available_for_sos = $3, updated_at = NOW()
        WHERE id = $4 AND phone_verified = TRUE`,
      [input.longitude, input.latitude, input.available, request.user.id],
    );
    response.status(204).end();
  } catch (error) {
    next(error);
  }
});

app.post('/v1/sos', requireAuth, async (request: AuthenticatedRequest, response, next) => {
  try {
    const input = coordinateSchema.extend({
      details: z.string().trim().max(1000).optional(),
    }).parse(request.body);
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      const alertResult = await client.query<{ id: string }>(
        `INSERT INTO sos_alerts (reporter_id, location, details, status)
         VALUES ($1, ST_SetSRID(ST_MakePoint($2, $3), 4326), $4, 'active')
         RETURNING id`,
        [request.user!.id, input.longitude, input.latitude, input.details ?? null],
      );
      const alertId = alertResult.rows[0]?.id;
      if (!alertId) throw new Error('SOS alert creation returned no identifier');
      const helpers = await findNearbyHelpers(client, alertId, config.SOS_RADIUS_METERS);
      for (const helper of helpers) {
        await client.query(
          `INSERT INTO sos_recipients (alert_id, helper_id) VALUES ($1, $2)
           ON CONFLICT (alert_id, helper_id) DO NOTHING`,
          [alertId, helper.userId],
        );
      }
      await client.query('COMMIT');
      // The SOS is saved now. Push can fail without turning it into a 500.
      let notifiedHelpers = 0;
      for (const helper of helpers) {
        const socket = connections.get(helper.userId);
        if (socket?.readyState === WebSocket.OPEN) {
          socket.send(JSON.stringify({
            type: 'sos_alert',
            alertId,
            latitude: input.latitude,
            longitude: input.longitude,
            distanceMeters: Math.round(helper.distanceMeters),
          }));
          notifiedHelpers += 1;
        }
      }
      if (config.FIREBASE_PROJECT_ID && config.FIREBASE_SERVICE_ACCOUNT_JSON) {
        try {
          const tokenResult = await pool.query<{ token: string }>(
            `SELECT token
               FROM push_tokens
              WHERE user_id = ANY($1::uuid[])`,
            [helpers.map((helper) => helper.userId)],
          );
          if (tokenResult.rows.length > 0) {
            void sendPushNotification(
              tokenResult.rows.map((row) => row.token),
              'Pahadi Maps emergency SOS',
              'A traveler needs help nearby.',
              { type: 'sos_alert', alertId },
            ).catch((error: unknown) => {
              console.error('SOS push notification failed', error);
            });
          }
        } catch (error) {
          console.error('Could not load SOS push tokens', error);
        }
      }
      response.status(201).json({
        alertId,
        notifiedHelpers,
        helpersInRange: helpers.length,
        notificationMode: 'connected_helpers_only',
      });
    } catch (error) {
      await client.query('ROLLBACK');
      throw error;
    } finally {
      client.release();
    }
  } catch (error) {
    next(error);
  }
});

app.post(
  '/v1/sos/:alertId/share-contact',
  requireAuth,
  async (request: AuthenticatedRequest, response, next) => {
    try {
      const { alertId } = z.object({ alertId: z.string().uuid() }).parse(request.params);
      if (request.user?.role !== 'helper') {
        response.status(403).json({ error: 'Community helper account required' });
        return;
      }
      const client = await pool.connect();
      try {
        await client.query('BEGIN');
        const result = await client.query<{
          helperPhone: string;
          reporterId: string;
        }>(
          `UPDATE sos_recipients recipient
              SET contact_shared_at = COALESCE(contact_shared_at, NOW())
             FROM sos_alerts alert, users helper
            WHERE recipient.alert_id = $1
              AND recipient.helper_id = $2
              AND alert.id = recipient.alert_id
              AND alert.status = 'active'
              AND helper.id = recipient.helper_id
              AND helper.role = 'helper'
              AND helper.phone_verified = TRUE
          RETURNING helper.phone_number AS "helperPhone",
                    alert.reporter_id AS "reporterId"`,
          [alertId, request.user.id],
        );
        const share = result.rows[0];
        if (!share) {
          await client.query('ROLLBACK');
          response.status(404).json({ error: 'No active SOS response invitation found' });
          return;
        }
        await client.query('COMMIT');
        const reporterSocket = connections.get(share.reporterId);
        if (reporterSocket?.readyState === WebSocket.OPEN) {
          reporterSocket.send(JSON.stringify({
            type: 'helper_contact_shared',
            alertId,
            phoneNumber: share.helperPhone,
          }));
        }
        response.json({ phoneNumber: share.helperPhone, shared: true });
      } catch (error) {
        await client.query('ROLLBACK');
        throw error;
      } finally {
        client.release();
      }
    } catch (error) {
      next(error);
    }
  },
);

app.get(
  '/v1/sos/:alertId',
  requireAuth,
  async (request: AuthenticatedRequest, response, next) => {
    try {
      const { alertId } = z.object({ alertId: z.string().uuid() }).parse(request.params);
      const result = await pool.query(
        `SELECT alert.id, alert.status, alert.details, alert.created_at AS "createdAt",
                ST_Y(alert.location) AS latitude, ST_X(alert.location) AS longitude,
                (alert.reporter_id = $2) AS "isReporter",
                CASE WHEN alert.reporter_id = $2 THEN (
                  SELECT json_agg(json_build_object(
                    'helperId', helper.id,
                    'distanceMeters', ST_Distance(helper.location::geography,
                                                   alert.location::geography),
                    'phoneNumber', CASE WHEN recipient.contact_shared_at IS NOT NULL
                                        THEN helper.phone_number END
                  ))
                    FROM sos_recipients recipient
                    JOIN users helper ON helper.id = recipient.helper_id
                   WHERE recipient.alert_id = alert.id
                ) END AS helpers
           FROM sos_alerts alert
          WHERE alert.id = $1
            AND (alert.reporter_id = $2 OR EXISTS (
              SELECT 1 FROM sos_recipients recipient
               WHERE recipient.alert_id = alert.id AND recipient.helper_id = $2
            ))`,
        [alertId, request.user!.id],
      );
      if (!result.rows[0]) {
        response.status(404).json({ error: 'SOS alert not found' });
        return;
      }
      response.json({ alert: result.rows[0] });
    } catch (error) {
      next(error);
    }
  },
);

app.post(
  '/v1/sos/:alertId/resolve',
  requireAuth,
  async (request: AuthenticatedRequest, response, next) => {
    try {
      const { alertId } = z.object({ alertId: z.string().uuid() }).parse(request.params);
      const result = await pool.query(
        `UPDATE sos_alerts alert
            SET status = 'resolved', resolved_at = NOW()
          WHERE alert.id = $1 AND alert.status = 'active'
            AND (alert.reporter_id = $2 OR EXISTS (
              SELECT 1 FROM sos_recipients recipient
               WHERE recipient.alert_id = alert.id AND recipient.helper_id = $2
            ))
        RETURNING alert.id`,
        [alertId, request.user!.id],
      );
      if (result.rowCount === 0) {
        response.status(404).json({ error: 'Active SOS alert not found' });
        return;
      }
      response.status(204).end();
    } catch (error) {
      next(error);
    }
  },
);

server.on('upgrade', (request, socket, head) => {
  const url = new URL(request.url ?? '/', 'http://localhost');
  if (url.pathname !== '/v1/telemetry') {
    socket.write('HTTP/1.1 404 Not Found\r\n\r\n');
    socket.destroy();
    return;
  }
  const ticket = url.searchParams.get('ticket');
  const entry = ticket === null ? undefined : socketTickets.get(ticket);
  if (ticket === null || entry === undefined || entry.expiresAt <= Date.now()) {
    socket.write('HTTP/1.1 401 Unauthorized\r\n\r\n');
    socket.destroy();
    return;
  }
  socketTickets.delete(ticket);
  sockets.handleUpgrade(request, socket, head, (webSocket) => {
    sockets.emit('connection', webSocket, entry.userId);
  });
});

sockets.on('connection', (socket: WebSocket, userId: string) => {
  // Keep the latest socket so updates go to the current session.
  connections.set(userId, socket);
  let lastMessageAt = 0;
  socket.on('message', async (data) => {
    try {
      const now = Date.now();
      if (now - lastMessageAt < 250) {
        socket.send(JSON.stringify({
          type: 'error',
          message: 'Telemetry update rate is limited to four messages per second',
        }));
        return;
      }
      lastMessageAt = now;
      const telemetry = telemetrySchema.parse(JSON.parse(data.toString()));
      const matchedRoad = await matchRoad(telemetry.latitude, telemetry.longitude);
      const currentCurveRiskSource: CurveRiskSource | null = matchedRoad?.blindCurve
        ? 'verified_blind_curve'
        : matchedRoad?.estimatedSharpCurve ? 'estimated_sharp_curve' : null;
      await pool.query(
        `INSERT INTO telemetry_logs
          (user_id, event_id, location, speed_mps, heading_degrees, recorded_at, matched_road_id)
         VALUES ($1, $2, ST_SetSRID(ST_MakePoint($3, $4), 4326), $5, $6, $7, $8)
         ON CONFLICT (user_id, event_id) DO NOTHING`,
        [userId, telemetry.eventId, telemetry.longitude, telemetry.latitude,
          telemetry.speedMps, telemetry.headingDegrees, telemetry.recordedAt,
          matchedRoad?.roadId ?? null],
      );
      // Ignore old pings for live warnings, even if they just arrived now.
      const isFresh = Date.now() - Date.parse(telemetry.recordedAt) < 30_000 &&
        Date.parse(telemetry.recordedAt) <= Date.now() + 5_000;
      const previousTelemetry = latestTelemetry.get(userId)?.telemetry;
      if (isFresh && (previousTelemetry === undefined ||
        Date.parse(telemetry.recordedAt) > Date.parse(previousTelemetry.recordedAt))) {
        latestTelemetry.set(userId, {
          telemetry,
          roadId: matchedRoad?.roadId ?? null,
          curveRiskSource: currentCurveRiskSource,
        });
      }
      const nearby = matchedRoad && isFresh
        ? [...latestTelemetry.entries()].filter(([id, peer]) =>
          id !== userId && peer.roadId === matchedRoad.roadId &&
          Date.now() - Date.parse(peer.telemetry.recordedAt) < 30_000)
        : [];
      for (const [peerId, peer] of nearby) {
        const curveRiskSource = resolveCurveRiskSource(
          currentCurveRiskSource,
          peer.curveRiskSource,
        );
        const risk = calculateSameRoadCollisionRisk(
          telemetry,
          matchedRoad?.roadId ?? null,
          peer.telemetry,
          peer.roadId,
          curveRiskSource !== null,
        );
        if (risk !== null) {
          const ownSocket = connections.get(userId);
          const peerSocket = connections.get(peerId);
          const alert = JSON.stringify({
            type: 'collision_risk', risk, timeToConflictSeconds: risk.timeToConflictSeconds,
            roadId: matchedRoad?.roadId,
            ...(curveRiskSource ? { curveRiskSource } : {}),
          });
          if (ownSocket?.readyState === WebSocket.OPEN) ownSocket.send(alert);
          if (peerSocket?.readyState === WebSocket.OPEN) peerSocket.send(alert);
        }
      }
      socket.send(JSON.stringify({
        type: 'telemetry_ack',
        eventId: telemetry.eventId,
        matchedRoad,
        nearbyVehicles: nearby.map(([peerId, peer]) => ({
          userId: peerId,
          curveRiskSource: peer.curveRiskSource,
          ...peer.telemetry,
        })),
      }));
    } catch (error) {
      socket.send(JSON.stringify({
        type: 'error',
        message: error instanceof z.ZodError ? 'Invalid telemetry payload' : 'Telemetry processing failed',
      }));
      if (!(error instanceof z.ZodError)) console.error('Telemetry processing failed', error);
    }
  });
  socket.on('close', () => {
    if (connections.get(userId) === socket) {
      connections.delete(userId);
      latestTelemetry.delete(userId);
      // A disconnected helper shouldn't keep showing as available.
      void pool.query(
        `UPDATE users
            SET available_for_sos = FALSE, location = NULL, updated_at = NOW()
          WHERE id = $1 AND role = 'helper'`,
        [userId],
      ).catch((error: unknown) => {
        console.error('Could not clear disconnected helper availability', error);
      });
    }
  });
});

app.use((error: unknown, _request: express.Request, response: express.Response, _next: express.NextFunction) => {
  if (error instanceof z.ZodError) {
    response.status(400).json({ error: 'Invalid request', details: error.flatten() });
    return;
  }
  console.error('Request failed', error);
  response.status(500).json({ error: 'Internal server error', requestId: randomUUID() });
});

server.listen(config.PORT, () => {
  console.log(`Pahadi Maps API listening on port ${config.PORT}`);
});
