import assert from 'node:assert/strict';
import test from 'node:test';

process.env.NODE_ENV = 'development';
process.env.DATABASE_URL = 'postgresql://localhost/pahadi_maps';
process.env.JWT_SECRET = 'development-only-test-secret-that-is-long-enough';

const { requestPhoneVerification, verifyPhoneCode } =
  await import('../dist/phone-otp.js');

test('development OTP is returned for local testing and is single-use', () => {
  const phoneNumber = '+911234567890';
  const code = requestPhoneVerification(phoneNumber);
  const incorrectCode = code === '000000' ? '000001' : '000000';

  assert.match(code, /^\d{6}$/);
  assert.equal(verifyPhoneCode(phoneNumber, incorrectCode), false);
  assert.equal(verifyPhoneCode(phoneNumber, code), true);
  assert.equal(verifyPhoneCode(phoneNumber, code), false);
});

test('development OTP is invalidated after five incorrect attempts', () => {
  const phoneNumber = '+919876543210';
  requestPhoneVerification(phoneNumber);

  for (let attempt = 0; attempt < 5; attempt += 1) {
    assert.equal(verifyPhoneCode(phoneNumber, '000000'), false);
  }
  assert.equal(verifyPhoneCode(phoneNumber, '000000'), false);
});
