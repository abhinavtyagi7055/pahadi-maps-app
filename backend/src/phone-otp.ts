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
  if (config.NODE_ENV !== 'development' && !config.SMS_PROVIDER_URL) {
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
  if (!config.SMS_PROVIDER_URL) {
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
  const response = await fetch(config.SMS_PROVIDER_URL, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      ...(config.SMS_PROVIDER_AUTH_TOKEN
        ? { authorization: `Bearer ${config.SMS_PROVIDER_AUTH_TOKEN}` }
        : {}),
    },
    body: JSON.stringify({
      phoneNumber,
      message: `Your Pahadi Maps verification code is ${code}. It expires in 5 minutes.`,
    }),
  });
  if (!response.ok) {
    codes.delete(phoneNumber);
    throw new Error('SMS OTP provider could not deliver the verification code');
  }
  return '';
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
