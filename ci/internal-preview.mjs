import { createHash, createPrivateKey, sign, X509Certificate } from 'node:crypto';
import { appendFileSync, readFileSync, writeFileSync } from 'node:fs';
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
async function matchingDistributionCert() {
  const certs = await list('/v1/certificates?filter[certificateType]=DISTRIBUTION');
  const expected = readFileSync(process.env.RUNNER_TEMP + '/fotiq-signing/public.der');
  return certs.find(c => {
    const cert = new X509Certificate(Buffer.from(c.attributes.certificateContent, 'base64'));
    return cert.publicKey.export({ type: 'spki', format: 'der' }).equals(expected);
  });
}
async function distributionMaterials() {
  const directory = process.env.RUNNER_TEMP + '/fotiq-signing';
  console.log('Waiting for distribution certificate matching this runner’s CSR');
  let cert;
  for (let i = 0; i < 80; i++) {
    cert = await matchingDistributionCert();
    if (cert) break;
    await delay(30000);
  }
  if (!cert) throw new Error('Matching distribution certificate not found');
  writeFileSync(directory + '/apple.cer', Buffer.from(cert.attributes.certificateContent, 'base64'));
  console.log('Matched the distribution certificate to this runner');
  for (const [bundle, suffix] of [['ae.barq.football','App'],['ae.barq.football.widgets','Widgets']]) {
    const ids = await list('/v1/bundleIds?filter[identifier]=' + bundle);
    const target = ids.find(b => b.attributes.identifier === bundle);
    if (!target) throw new Error('Missing Apple bundle registration for ' + bundle);
    const name = 'FOTIQ Internal 135.1 ' + suffix;
    const query = '/v1/profiles?filter[name]=' + encodeURIComponent(name) + '&include=certificates,bundleId';
    async function matchingProfile() {
      const result = await api(query);
      return result.data.find(p => p.attributes.profileState === 'ACTIVE' && p.attributes.profileType === 'IOS_APP_STORE'
        && p.relationships.bundleId.data.id === target.id && p.relationships.certificates.data.some(c => c.id === cert.id));
    }
    let profile = await matchingProfile();
    if (!profile) {
      try {
        await api('/v1/profiles', {data: {type: 'profiles', attributes: {name, profileType:'IOS_APP_STORE'},
          relationships: {bundleId:{data:{type:'bundleIds',id:target.id}}, certificates:{data:[{type:'certificates',id:cert.id}]}}}});
      } catch (e) {
        if (!/^(403|409) /.test(e.message)) throw e;
        console.log('Waiting for account holder to create the App Store profile: ' + name);
      }
      for (let i = 0; i < 55; i++) {
        profile = await matchingProfile();
        if (profile) break;
        await delay(30000);
      }
    }
    if (!profile) throw new Error('Matching profile unavailable for ' + bundle);
    const full = (await api('/v1/profiles/' + profile.id)).data;
    writeFileSync(directory + '/' + suffix + '.mobileprovision', Buffer.from(full.attributes.profileContent, 'base64'));
    console.log('Matched distribution profile for ' + bundle);
  }
}

async function run() {
  if (process.argv[2] === 'signing') return distributionMaterials();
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
