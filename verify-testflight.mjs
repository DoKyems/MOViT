import { createPrivateKey, sign } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { setTimeout as delay } from 'node:timers/promises';

const app = '6842790304';
const previousVersion = '45';
const nextVersion = process.argv[2];
if (!/^\d+$/.test(nextVersion || '') || Number(nextVersion) <= Number(previousVersion)) {
  throw new Error('Pass the confirmed version of the new MOViT build');
}

function setting(name) {
  const value = process.env[name]?.trim();
  if (!value) throw new Error(`Missing Codemagic integration setting ${name}`);
  if (value.startsWith('@env:')) return setting(value.slice(5));
  if (value.startsWith('@file:')) return readFileSync(value.slice(6), 'utf8').trim();
  return value;
}

const key = createPrivateKey(setting('APP_STORE_CONNECT_PRIVATE_KEY').replace(/\\n/g, '\n'));
const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url');
const header = encode({ alg: 'ES256', kid: setting('APP_STORE_CONNECT_KEY_IDENTIFIER'), typ: 'JWT' });
const issuer = setting('APP_STORE_CONNECT_ISSUER_ID');

async function apple(path, { query, data } = {}) {
  const url = new URL(`https://api.appstoreconnect.apple.com/v1/${path}`);
  if (query) url.search = new URLSearchParams(query);
  const body = encode({ iss: issuer, exp: Math.floor(Date.now() / 1000) + 600, aud: 'appstoreconnect-v1' });
  const signature = sign('sha256', Buffer.from(`${header}.${body}`), { key, dsaEncoding: 'ieee-p1363' });
  const response = await fetch(url, {
    method: data ? 'POST' : 'GET',
    headers: { Authorization: `Bearer ${header}.${body}.${signature.toString('base64url')}`, 'Content-Type': 'application/json' },
    body: data ? JSON.stringify({ data }) : undefined,
    signal: AbortSignal.timeout(15_000),
  });
  if (!response.ok) throw new Error(`Apple returned HTTP ${response.status} for ${path.split('/')[0]}`);
  return response.status === 204 ? undefined : (await response.json()).data;
}

async function findBuild(version) {
  const builds = await apple('builds', { query: { 'filter[app]': app, 'filter[version]': version } });
  if (builds.length > 1) throw new Error('Apple returned multiple versions for the target build');
  return builds[0];
}

const previous = await findBuild(previousVersion);
if (!previous) throw new Error('Cannot identify the existing internal TestFlight build');
const groups = await apple(`builds/${previous.id}/betaGroups`);
const internalGroups = groups.filter(group => group.attributes.isInternalGroup === true);
if (internalGroups.length !== 1) throw new Error('Cannot identify one existing internal TestFlight group');
const [group] = internalGroups;
let newBuild = await findBuild(nextVersion);
for (let attempt = 0; attempt < 15 && (!newBuild || newBuild.attributes.processingState === 'PROCESSING'); attempt++) {
  await delay(20_000);
  newBuild = await findBuild(nextVersion);
}
if (newBuild?.attributes.processingState !== 'VALID' || newBuild.attributes.expired) {
  throw new Error(`Build ${nextVersion} is ${newBuild?.attributes.processingState ?? 'not yet listed'}`);
}

let assigned = await apple(`builds/${newBuild.id}/betaGroups`);
if (!assigned.some(item => item.id === group.id)) {
  await apple(`builds/${newBuild.id}/relationships/betaGroups`, { data: [{ type: 'betaGroups', id: group.id }] });
  assigned = await apple(`builds/${newBuild.id}/betaGroups`);
}
if (!assigned.some(item => item.id === group.id && item.attributes.isInternalGroup === true)) {
  throw new Error('Did not verify the intended TestFlight internal test group');
}
console.log(`MOViT iOS build ${nextVersion} is valid and assigned to the prior internal group.`);
