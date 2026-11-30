import { createHash, createPrivateKey, sign } from 'node:crypto';
import { appendFileSync } from 'node:fs';
import { setTimeout as delay } from 'node:timers/promises';

const appId = '6840616070';
const buildNumber = '135.1';
const origin = 'https://api.appstoreconnect.apple.com';
const emailDigest = 'e7c2eacefeed42cccb92794f65823d179b0037fcc3624c8086bf2b60679d9d1a';
const key = createPrivateKey(process.env.ASC_KEY_P8);
const enc = value => Buffer.from(JSON.stringify(value)).toString('base64url');

async function api(path, body) {
  const url = new URL(path, origin);
  if (url.origin !== origin) throw new Error('Unexpected API origin');
  const now = Math.floor(Date.now() / 1000);
  const header = enc({ alg: 'ES256', kid: process.env.ASC_KEY_ID, typ: 'JWT' });
  const claims = enc({ iss: process.env.ASC_ISSUER_ID, iat: now, exp: now + 120, aud: 'appstoreconnect-v1' });
  const unsigned = header + '.' + claims;
  const signature = sign('sha256', Buffer.from(unsigned), {key, dsaEncoding: 'ieee-p1363'}).toString('base64url');
  const res = await fetch(url, { method: body ? 'POST' : 'GET', redirect: 'error', signal: AbortSignal.timeout(30000),
    headers: { Authorization: 'Bearer ' + unsigned + '.' + signature, 'Content-Type': 'application/json' },
    ...(body ? {body: JSON.stringify(body)} : {}) });
  if (!res.ok) {
    const info = await res.json().catch(() => ({}));
    const codes = (info.errors ?? []).map(e => String(e.code).replace(/[^A-Z0-9_.]/g, '')).join(',');
    throw new Error(res.status + ' ' + url.pathname.replace(/[0-9a-f-]{24,}/gi, '{id}') + ' ' + codes);
  }
  return res.status === 204 ? {} : res.json();
}

async function list(path) {
  const items = [];
  while (path) {
    const page = await api(path);
    items.push(...page.data);
    path = page.links?.next;
  }
  return items;
}

async function assertTester(groupId) {
  const testers = await list('/v1/betaGroups/' + groupId + '/betaTesters?fields[betaTesters]=email');
  const email = testers[0]?.attributes.email?.trim().toLowerCase() ?? '';
  if (testers.length !== 1 || createHash('sha256').update(email).digest('hex') !== emailDigest)
    throw new Error('Internal tester membership differs from the approved tester');
}
async function targetGroup() {
  const app = (await api('/v1/apps/' + appId)).data;
  if (app.attributes.bundleId !== 'ae.barq.football') throw new Error('Unexpected app bundle');
  const groups = await list('/v1/apps/' + appId + '/betaGroups');
  const chosen = groups.filter(g => g.attributes.name === 'FOTIQ Internal' && g.attributes.isInternalGroup);
  if (chosen.length !== 1) throw new Error('FOTIQ Internal group not uniquely identified');
  for (const g of groups.filter(g => g.id === chosen[0].id || (g.attributes.isInternalGroup && g.attributes.hasAccessToAllBuilds))) await assertTester(g.id);
  return chosen[0].id;
}
async function build() {
  const result = await api('/v1/builds?filter[app]=' + appId + '&filter[version]=' + buildNumber + '&include=preReleaseVersion');
  return result.data.find(b => result.included?.some(v => v.id === b.relationships.preReleaseVersion.data.id
    && v.attributes.version === '1.0.0' && v.attributes.platform === 'IOS'));
}
async function run() {
  const group = await targetGroup();
  const existing = await build();
  if (process.argv[2] === 'preflight') {
    console.log('Verified app, internal group and sole tester. Preview build already present: ' + Boolean(existing));
    appendFileSync(process.env.GITHUB_OUTPUT, 'upload=' + !existing + '\n');
    return;
  }
  if (process.argv[2] !== 'assign') throw new Error('Unknown operation');
  for (let attempt = 0; attempt < 60; attempt++) {
    const b = await build();
    if (b && (b.attributes.expired || ['INVALID','FAILED'].includes(b.attributes.processingState))) throw new Error('Apple rejected or expired this binary');
    if (b?.attributes.processingState === 'VALID') {
      if (b.attributes.buildAudienceType !== 'INTERNAL_ONLY') throw new Error('Build is not marked internal only');
      const state = (await api('/v1/builds/' + b.id + '/buildBetaDetail')).data.attributes.internalBuildState;
      if (['READY_FOR_BETA_TESTING','IN_BETA_TESTING'].includes(state)) {
        const groups = await list('/v1/builds/' + b.id + '/betaGroups');
        if (groups.some(g => g.id === group)) {
          await assertTester(group);
          console.log('Verified FOTIQ 1.0.0 (' + buildNumber + ') internal availability: ' + state + ', approved tester count: 1');
          return;
        }
        await assertTester(group);
        await api('/v1/betaGroups/' + group + '/relationships/builds', { data: [{type:'builds',id:b.id}] });
      } else if (state && state !== 'PROCESSING') throw new Error('Apple internal testing state: ' + state);
    }
    await delay(30000);
  }
  throw new Error('Apple is still processing or assigning the build; check the existing upload');
}
run().catch(error => { console.error(error.message); process.exitCode = 1; });
