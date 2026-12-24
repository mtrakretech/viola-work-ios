// Gives the build the App Store profile of the reminder extension (Dynamic Island and Lock Screen).
// Looks both up at Apple first and creates only what is missing: its App ID and its profile.
//   node scripts/reminder_profile.mjs <file with the app's certificate, base64> <profile to write>
// Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8. Prints no key, certificate or profile: these logs are public.
import { createPrivateKey, sign } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';

const APP_ID = 'com.violakrd.workspace.reminders';
const PROFILE = 'Viola Reminders App Store';
const { ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 } = process.env;
const [certificateFile, output] = process.argv.slice(2);

const part = value => Buffer.from(JSON.stringify(value)).toString('base64url');
const now = Math.floor(Date.now() / 1000);
const unsigned = `${part({ alg: 'ES256', kid: ASC_KEY_ID, typ: 'JWT' })}.${part({ iss: ASC_ISSUER_ID, iat: now, exp: now + 600, aud: 'appstoreconnect-v1' })}`;
const token = `${unsigned}.${sign('sha256', Buffer.from(unsigned), { key: createPrivateKey(ASC_KEY_P8), dsaEncoding: 'ieee-p1363' }).toString('base64url')}`;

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

async function apple(path, data) {
  const response = await reach(`https://api.appstoreconnect.apple.com/v1/${path}`, {
    method: data ? 'POST' : 'GET', headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, body: data && JSON.stringify({ data }),
  });
  const answer = await response.json();
  if (!response.ok) throw new Error(`Apple refused ${path.split('?')[0]}: ${(answer.errors ?? []).map(error => `${error.status} ${error.title}: ${error.detail}`).join('; ')}`);
  return answer.data;
}
const same = value => value.replace(/\s/g, '');

let appId = (await apple(`bundleIds?filter[identifier]=${APP_ID}&limit=200`)).find(item => item.attributes.identifier === APP_ID);
if (!appId) {
  appId = await apple('bundleIds', { type: 'bundleIds', attributes: { identifier: APP_ID, name: 'Viola Reminders', platform: 'IOS' } });
  console.log(`Created App ID ${APP_ID}`);
}

const profiles = (await apple(`profiles?filter[name]=${encodeURIComponent(PROFILE)}&filter[profileType]=IOS_APP_STORE&limit=200`)).filter(item => item.attributes.name === PROFILE);
let profile = profiles.find(item => item.attributes.profileState === 'ACTIVE' && Date.parse(item.attributes.expirationDate) > Date.now() + 86_400_000);
if (!profile) {
  if (profiles.length) throw new Error(`The profile "${PROFILE}" is expired or invalid. Delete it on developer.apple.com, then run this again.`);
  // The same distribution certificate the app itself is signed with.
  const used = same(readFileSync(certificateFile, 'utf8'));
  const certificate = (await apple('certificates?limit=200')).find(item => same(item.attributes.certificateContent ?? '') === used);
  if (!certificate) throw new Error("The app's distribution certificate was not found in this Apple team.");
  profile = await apple('profiles', { type: 'profiles', attributes: { name: PROFILE, profileType: 'IOS_APP_STORE' }, relationships: {
    bundleId: { data: { type: 'bundleIds', id: appId.id } }, certificates: { data: [{ type: 'certificates', id: certificate.id }] } } });
  console.log(`Created profile "${PROFILE}"`);
}
writeFileSync(output, Buffer.from(profile.attributes.profileContent, 'base64'));
console.log(`Profile "${PROFILE}" is ready, valid until ${profile.attributes.expirationDate.slice(0, 10)}`);
