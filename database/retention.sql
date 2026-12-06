BEGIN;

-- Run this daily so old GPS pings and SOS records don't pile up.
DELETE FROM telemetry_logs
 WHERE received_at < NOW() - INTERVAL '7 days';

UPDATE sos_alerts
   SET status = 'cancelled', resolved_at = NOW()
 WHERE status = 'active'
   AND created_at < NOW() - INTERVAL '24 hours';

DELETE FROM sos_alerts
 WHERE resolved_at < NOW() - INTERVAL '90 days';

COMMIT;
