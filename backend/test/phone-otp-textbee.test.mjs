import assert from 'node:assert/strict';
import test from 'node:test';

process.env.NODE_ENV = 'production';
process.env.DATABASE_URL = 'postgresql://localhost/pahadi_maps';
process.env.JWT_SECRET = 'production-only-test-secret-that-is-long-enough';
process.env.TEXTBEE_API_KEY = 'test-textbee-api-key';
process.env.TEXTBEE_DEVICE_ID = 'test-device-id';

const { sendPhoneVerification, verifyPhoneCode } =
  await import('../dist/phone-otp.js');

test('TextBee receives the OTP and production does not return it', async () => {
  const originalFetch = globalThis.fetch;
  let requestUrl;
  let requestOptions;
  globalThis.fetch = async (url, options) => {
    requestUrl = url;
    requestOptions = options;
    return new Response(JSON.stringify({ data: { success: true } }), {
      status: 200,
      headers: { 'content-type': 'application/json' },
    });
  };

  try {
    const phoneNumber = '+15555550123';
    assert.equal(await sendPhoneVerification(phoneNumber), '');
    assert.equal(requestUrl, 'https://api.textbee.dev/api/v1/gateway/send-sms');
    assert.equal(
      new Headers(requestOptions.headers).get('x-api-key'),
      process.env.TEXTBEE_API_KEY,
    );

    const payload = JSON.parse(requestOptions.body);
    assert.equal(payload.recipients[0], phoneNumber);
    assert.equal(payload.deviceId, process.env.TEXTBEE_DEVICE_ID);
    const code = payload.message.match(/\b\d{6}\b/)?.[0];
    assert.ok(code);
    assert.equal(verifyPhoneCode(phoneNumber, code), true);
    assert.equal(verifyPhoneCode(phoneNumber, code), false);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('a rejected TextBee request invalidates its pending OTP', async () => {
  const originalFetch = globalThis.fetch;
  let requestBody;
  globalThis.fetch = async (_url, options) => {
    requestBody = JSON.parse(options.body);
    return new Response(JSON.stringify({ error: 'rate limit' }), {
      status: 429,
      headers: { 'content-type': 'application/json' },
    });
  };

  try {
    const phoneNumber = '+15555550124';
    await assert.rejects(
      sendPhoneVerification(phoneNumber),
      /TextBee SMS provider could not deliver the verification code/,
    );
    const code = requestBody.message.match(/\b\d{6}\b/)?.[0];
    assert.ok(code);
    assert.equal(verifyPhoneCode(phoneNumber, code), false);
  } finally {
    globalThis.fetch = originalFetch;
  }
});
