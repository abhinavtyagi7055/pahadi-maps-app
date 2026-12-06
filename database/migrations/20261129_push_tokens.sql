BEGIN;

-- Run this as the database owner when turning on Firebase push.
CREATE TABLE IF NOT EXISTS push_tokens (
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  token TEXT PRIMARY KEY,
  platform VARCHAR(32) NOT NULL DEFAULT 'android',
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS push_tokens_user
  ON push_tokens (user_id, updated_at DESC);

COMMIT;
