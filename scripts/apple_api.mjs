// App Store Connect API. Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8. Never prints a key: the logs are public.
import { createPrivateKey, sign } from 'node:crypto';

const { ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 } = process.env;
const part = value => Buffer.from(JSON.stringify(value)).toString('base64url');
function token() {
  const now = Math.floor(Date.now() / 1000);
  const unsigned = `${part({ alg: 'ES256', kid: ASC_KEY_ID, typ: 'JWT' })}.${part({ iss: ASC_ISSUER_ID, iat: now, exp: now + 600, aud: 'appstoreconnect-v1' })}`;
  return `${unsigned}.${sign('sha256', Buffer.from(unsigned), { key: createPrivateKey(ASC_KEY_P8), dsaEncoding: 'ieee-p1363' }).toString('base64url')}`;
}

// GitHub's Macs sometimes cannot reach Apple at once. Something is created again only when the first try never got there.
const NEVER_ARRIVED = ['UND_ERR_CONNECT_TIMEOUT', 'ECONNREFUSED', 'ENOTFOUND', 'EAI_AGAIN', 'ENETUNREACH', 'EHOSTUNREACH'];
async function reach(url, options) {
  for (let attempt = 1; ; attempt++) {
    try {
      return await fetch(url, options);
    } catch (error) {
      const safe = options.method === 'GET' || NEVER_ARRIVED.includes(error.cause?.code);
      if (!safe || attempt === 8) throw error;
      console.log(`Apple could not be reached (${error.cause?.code ?? error.message}), trying again (${attempt})`);
      await new Promise(done => setTimeout(done, attempt * 2000));
    }
  }
}

export async function apple(path, data, method = data ? 'POST' : 'GET') {
  const response = await reach(`https://api.appstoreconnect.apple.com/v1/${path}`, {
    method, headers: { Authorization: `Bearer ${token()}`, 'Content-Type': 'application/json' }, body: data && JSON.stringify({ data }),
  });
  const answer = response.status === 204 ? {} : await response.json();
  if (!response.ok) throw new Error(`Apple refused ${path.split('?')[0]}: ${(answer.errors ?? []).map(error => `${error.status} ${error.title}: ${error.detail}`).join('; ')}`);
  return answer.data;
}
