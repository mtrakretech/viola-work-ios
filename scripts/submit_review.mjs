// Gives a build to the external testers: "What to test", the external groups, then Apple's beta review.
// Safe to run again: what is already done is left alone. Prints no names of people.
//   node scripts/submit_review.mjs <build number>
import { apple } from './apple_api.mjs';

const APP = '6838056416';
const number = process.argv[2];
const WHATS_NEW = 'Chats: the team in one chat and a group for every client, with photos, files, voice messages, places and checklists. Viola AI now opens from the top of the chats.';

const [build] = await apple(`builds?filter[app]=${APP}&filter[version]=${number}&limit=1`);
if (build?.attributes.processingState !== 'VALID') throw new Error(`Build ${number} is not ready: ${build?.attributes.processingState ?? 'not found'}`);
const state = async () => (await apple(`builds/${build.id}/buildBetaDetail`)).attributes.externalBuildState;
console.log(`Build ${number}, external testers: ${await state()}`);

const contact = (await apple(`apps/${APP}/betaAppReviewDetail`)).attributes;
const missing = ['contactFirstName', 'contactLastName', 'contactPhone', 'contactEmail'].filter(field => !contact[field]);
if (contact.demoAccountRequired) missing.push(...['demoAccountName', 'demoAccountPassword'].filter(field => !contact[field]));
console.log(`Review contact: ${missing.length ? `missing ${missing.join(', ')}` : 'complete'}. Test account for Apple: ${contact.demoAccountRequired ? 'yes' : 'no'}.`);
if (missing.length) throw new Error('Fill these in App Store Connect > TestFlight > Test Information.');

const notes = await apple(`builds/${build.id}/betaBuildLocalizations`);
if (!notes.some(note => note.attributes.whatsNew)) {
  if (notes.length) await apple(`betaBuildLocalizations/${notes[0].id}`, { type: 'betaBuildLocalizations', id: notes[0].id, attributes: { whatsNew: WHATS_NEW } }, 'PATCH');
  else await apple('betaBuildLocalizations', { type: 'betaBuildLocalizations', attributes: { locale: 'en-US', whatsNew: WHATS_NEW }, relationships: { build: { data: { type: 'builds', id: build.id } } } });
  console.log('"What to test" written.');
}
for (const group of (await apple(`apps/${APP}/betaGroups?limit=50`)).filter(item => !item.attributes.isInternalGroup)) {
  const has = (await apple(`betaGroups/${group.id}/builds?limit=200`)).some(item => item.id === build.id);
  if (!has) await apple(`betaGroups/${group.id}/relationships/builds`, [{ type: 'builds', id: build.id }]);
  console.log(`External group: ${has ? 'had this build already' : 'build added'}.`);
}
if (await state() === 'READY_FOR_BETA_SUBMISSION') {
  await apple('betaAppReviewSubmissions', { type: 'betaAppReviewSubmissions', relationships: { build: { data: { type: 'builds', id: build.id } } } });
  console.log('Sent to Apple for beta review.');
}
console.log(`Build ${number}, external testers now: ${await state()}`);
