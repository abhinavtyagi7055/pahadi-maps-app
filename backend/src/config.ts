import 'dotenv/config';
import { z } from 'zod';

const schema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().int().min(1).max(65535).default(8080),
  DATABASE_URL: z.string().min(1),
  JWT_SECRET: z.string().min(32),
  SOS_RADIUS_METERS: z.coerce.number().positive().max(10000).default(10000),
  SMS_PROVIDER_URL: z.string().url().optional(),
  SMS_PROVIDER_AUTH_TOKEN: z.string().optional(),
  TEXTBEE_API_KEY: z.string().optional(),
  TEXTBEE_DEVICE_ID: z.string().optional(),
  FIREBASE_PROJECT_ID: z.string().optional(),
  FIREBASE_SERVICE_ACCOUNT_JSON: z.string().optional(),
  MODERATOR_API_TOKEN: z.string().min(32).optional(),
});

export const config = schema.parse(process.env);
