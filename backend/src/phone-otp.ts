import { randomInt } from 'node:crypto';

import { config } from './config.js';

const codeLifetimeMs = 5 * 60_000;
const maxAttempts = 5;
// These live in memory for now, so a restart clears any code that hasn't been used.
const codes = new Map<
  string,
  { code: string; expiresAt: number; attempts: number }
>();

export function requestPhoneVerification(phoneNumber: string): string {
  const now = Date.now();
  for (const [phone, entry] of codes) {
    if (entry.expiresAt <= now) codes.delete(phone);
  }

  const code = randomInt(100_000, 1_000_000).toString();
  if (
    config.NODE_ENV !== 'development' &&
    !config.TEXTBEE_API_KEY &&
    !config.SMS_PROVIDER_URL
  ) {
    throw new Error('SMS OTP provider is not configured');
  }
  if (config.NODE_ENV === 'development') {
    codes.set(phoneNumber, { code, expiresAt: now + codeLifetimeMs, attempts: 0 });
  }
  return code;
}

export async function sendPhoneVerification(phoneNumber: string): Promise<string> {
  if (config.NODE_ENV === 'development') {
    return requestPhoneVerification(phoneNumber);
  }
  if (!config.TEXTBEE_API_KEY && !config.SMS_PROVIDER_URL) {
    throw new Error('SMS OTP provider is not configured');
  }
  const now = Date.now();
  for (const [phone, entry] of codes) {
    if (entry.expiresAt <= now) codes.delete(phone);
  }
  const code = randomInt(100_000, 1_000_000).toString();
  codes.set(phoneNumber, {
    code,
    expiresAt: now + codeLifetimeMs,
    attempts: 0,
  });
  try {
    const message = `Your Pahadi Maps verification code is ${code}. It expires in 5 minutes.`;
    if (config.TEXTBEE_API_KEY) {
      const response = await fetch(
        'https://api.textbee.dev/api/v1/gateway/send-sms',
        {
          method: 'POST',
          headers: {
            'content-type': 'application/json',
            'x-api-key': config.TEXTBEE_API_KEY,
          },
          body: JSON.stringify({
            recipients: [phoneNumber],
            message,
            ...(config.TEXTBEE_DEVICE_ID
              ? { deviceId: config.TEXTBEE_DEVICE_ID }
              : {}),
          }),
        },
      );
      if (!response.ok) {
        throw new Error('TextBee SMS provider could not deliver the verification code');
      }
      const payload: unknown = await response.json();
      if (
        typeof payload !== 'object' ||
        payload === null ||
        !('data' in payload) ||
        typeof payload.data !== 'object' ||
        payload.data === null ||
        !('success' in payload.data) ||
        payload.data.success !== true
      ) {
        throw new Error('TextBee SMS provider did not accept the verification code');
      }
      return '';
    }

    if (!config.SMS_PROVIDER_URL) {
      throw new Error('SMS OTP provider is not configured');
    }
    const response = await fetch(config.SMS_PROVIDER_URL, {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        ...(config.SMS_PROVIDER_AUTH_TOKEN
          ? { authorization: `Bearer ${config.SMS_PROVIDER_AUTH_TOKEN}` }
          : {}),
      },
      body: JSON.stringify({ phoneNumber, message }),
    });
    if (!response.ok) {
      throw new Error('SMS OTP provider could not deliver the verification code');
    }
    return '';
  } catch (error) {
    codes.delete(phoneNumber);
    throw error;
  }
}

export function verifyPhoneCode(phoneNumber: string, code: string): boolean {
  const entry = codes.get(phoneNumber);
  if (!entry || entry.expiresAt <= Date.now() || entry.attempts >= maxAttempts) {
    codes.delete(phoneNumber);
    return false;
  }

  entry.attempts += 1;
  if (entry.code !== code) {
    if (entry.attempts >= maxAttempts) codes.delete(phoneNumber);
    return false;
  }

  codes.delete(phoneNumber);
  return true;
}
