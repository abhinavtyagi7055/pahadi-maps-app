-- Run this in the SOS transaction so it uses the alert's saved location.
SELECT u.id AS helper_id,
       u.phone_number,
       ST_Distance(u.location::geography, alert.location::geography) AS distance_meters
  FROM users AS u
  JOIN sos_alerts AS alert ON alert.id = $1
 WHERE u.role = 'helper'
   AND u.phone_verified = TRUE
   AND u.available_for_sos = TRUE
   AND u.location IS NOT NULL
   AND u.updated_at >= NOW() - INTERVAL '10 minutes'
   AND ST_DWithin(u.location::geography, alert.location::geography, $2);
