import { GoogleAuth } from 'google-auth-library';
import { config } from './config.js';

export async function sendPushNotification(
  tokens: string[],
  title: string,
  body: string,
  data: Record<string, string> = {},
): Promise<void> {
  if (tokens.length === 0) return;
  if (!config.FIREBASE_PROJECT_ID || !config.FIREBASE_SERVICE_ACCOUNT_JSON) return;

  const credentials = JSON.parse(config.FIREBASE_SERVICE_ACCOUNT_JSON);
  const auth = new GoogleAuth({
    credentials,
    scopes: ['https://www.googleapis.com/auth/firebase.messaging'],
  });
  const client = await auth.getClient();
  // FCM wants a Google access token for each batch of messages.
  const accessToken = await client.getAccessToken();
  if (!accessToken.token) throw new Error('Could not obtain Firebase access token');

  await Promise.all(tokens.map(async (token) => {
    const response = await fetch(
      `https://fcm.googleapis.com/v1/projects/${config.FIREBASE_PROJECT_ID}/messages:send`,
      {
        method: 'POST',
        headers: {
          authorization: `Bearer ${accessToken.token}`,
          'content-type': 'application/json',
        },
        body: JSON.stringify({
          message: {
            token,
            notification: { title, body },
            data,
            android: { priority: 'high' },
          },
        }),
      },
    );
    if (!response.ok) {
      const text = await response.text();
      throw new Error(`FCM push failed: ${response.status} ${text}`);
    }
  }));
}
