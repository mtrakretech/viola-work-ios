// Waits until Apple has processed a build and shows which tester groups have it. Reads only; prints no names of people.
//   node scripts/build_state.mjs <build number>
import { apple } from './apple_api.mjs';

const APP = '6838056416';
const number = process.argv[2];
for (let i = 0; ; i++) {
  const [build] = await apple(`builds?filter[app]=${APP}&filter[version]=${number}&limit=1`);
  const state = build?.attributes.processingState ?? 'not listed yet';
  console.log(`Build ${number}: ${state}`);
  if (state === 'VALID') {
    const [detail, groups] = [await apple(`builds/${build.id}/buildBetaDetail`), await apple(`apps/${APP}/betaGroups?limit=50`)];
    console.log(`Internal testers: ${detail.attributes.internalBuildState}. External testers: ${detail.attributes.externalBuildState}.`);
    for (const group of groups) {
      const [testers, builds] = [await apple(`betaGroups/${group.id}/betaTesters?limit=200`), await apple(`betaGroups/${group.id}/builds?limit=200`)];
      console.log(`${group.attributes.isInternalGroup ? 'Internal' : 'External'} group: ${testers.length} testers, has this build: ${group.attributes.hasAccessToAllBuilds || builds.some(item => item.id === build.id) ? 'yes' : 'no'}`);
    }
    break;
  }
  if (['FAILED', 'INVALID'].includes(state)) throw new Error('Apple did not accept this build. App Store Connect says why.');
  if (i === 40) throw new Error('Apple is still processing it after 20 minutes. It is uploaded; look again in App Store Connect.');
  await new Promise(done => setTimeout(done, 30_000));
}
