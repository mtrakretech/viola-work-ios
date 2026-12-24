// Gives the build the App Store profile of the reminder extension (Dynamic Island and Lock Screen).
// Looks both up at Apple first and creates only what is missing: its App ID and its profile.
//   node scripts/reminder_profile.mjs <file with the app's certificate, base64> <profile to write>
// Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8. Prints no key, certificate or profile: these logs are public.
import { readFileSync, writeFileSync } from 'node:fs';
import { apple } from './apple_api.mjs';

const APP_ID = 'com.violakrd.workspace.reminders';
const PROFILE = 'Viola Reminders App Store';
const [certificateFile, output] = process.argv.slice(2);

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
