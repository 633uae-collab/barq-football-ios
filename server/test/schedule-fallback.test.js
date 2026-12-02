'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { ScheduleFallback, OFFSET } = require('../schedule-fallback');
const { createApp } = require('../app');
const { ServiceError, Provider } = require('../provider');

const arsenal = { id: '359', displayName: 'Arsenal' };
const brentford = { id: '337', displayName: 'Brentford' };
function event(id = '401878750', date = '2026-12-02T20:15Z') {
  return { id, uid: 's:600~l:700~e:' + id, competitions: [{ date, altGameNote: 'Premier League',
    status: { type: { state: 'pre', name: 'STATUS_SCHEDULED' } }, competitors: [
      { homeAway: 'away', team: arsenal, score: '0' }, { homeAway: 'home', team: brentford, score: '0' }
    ] }] };
}
test('two adjacent scoreboards produce one Dubai-local fixture and coalesce simultaneous iPhone requests', async () => {
  let calls = 0;
  const s = new ScheduleFallback({ fetchImpl: async url => {
    calls++;
    assert.match(url, /\?dates=2026120[23]&limit=250$/);
    return Response.json({ events: [event(), event('401876000','2026-12-02T19:59Z')] });
  } });
  const [list, other] = await Promise.all([s.fixtures('2026-12-03'), s.fixtures('2026-12-03')]);
  assert.equal(calls, 2); assert.deepEqual(list.fixtures, other.fixtures);
  assert.deepEqual(list.fixtures.map(m => m.id), [1557489]);
  assert.deepEqual(list.fixtures[0].goals, { home: null, away: null });
  assert.equal(list.fixtures[0].league.id, 39); assert.equal(list.fixtures[0].away.id, 42);
});
test('quota fallback restores the actual club and match routes and leaves successful primary results alone', async t => {
  let mode = 'quota', primaryCalls = 0, externalCalls = 0;
  const alternate = event('401888888');
  const s = new ScheduleFallback({ fetchImpl: async url => {
    externalCalls++;
    if (url.endsWith('/359/schedule?fixture=true')) return Response.json({ team: arsenal, events: [event(), alternate] });
    if (url.endsWith('/359/schedule')) return Response.json({ team: arsenal, events: [] });
    if (url.endsWith('event=401878750')) return Response.json({ header: event() });
    if (url.endsWith('event=401888888')) return Response.json({ header: alternate });
    return Response.json({ unexpected: true });
  } });
  const provider = { async get() {
    primaryCalls++;
    if (mode === 'quota') throw new ServiceError('PLAN_LIMIT', 429);
    if (mode === 'auth') throw new ServiceError('API_AUTH_FAILED', 503);
    return { data: [], fetchedAt: 1, stale: false };
  } };
  const server = createApp({ provider, schedules: s }).listen(0, '127.0.0.1');
  await new Promise(r => server.once('listening', r));
  t.after(() => new Promise(r => server.close(r)));
  const api = path => fetch('http://127.0.0.1:' + server.address().port + '/api/' + path);
  const club = await (await api('team/42')).json();
  assert.equal(club.team.id, 42); assert.deepEqual(club.next.map(m => m.id), [1557489, OFFSET + 401888888]);
  assert.deepEqual(club.last, []); assert.equal(club.squad, undefined);
  assert.deepEqual((await (await api('match/1557489')).json()).match, club.next[0]);
  assert.equal((await api('fixtures?date=2026-12-01')).status, 429);
  assert.equal((await api('fixtures?date=2026-02-31')).status, 400);
  mode = 'primary';
  const before = primaryCalls;
  assert.equal((await (await api('match/' + (OFFSET + 401888888))).json()).match.id, OFFSET + 401888888);
  assert.equal(primaryCalls, before);
  const count = externalCalls;
  assert.equal((await (await api('fixtures?date=2026-12-01')).json()).fetchedAt, 1);
  mode = 'auth';
  assert.equal((await (await api('team/42')).json()).team.id, 42);
  assert.equal((await (await api('match/1557489')).json()).match.id, 1557489);
  assert.equal(externalCalls, count);
  // If neither provider knows the fixture, preserve the actionable upstream error.
  assert.equal((await (await api('match/22')).json()).error, 'API_AUTH_FAILED');
});
test('quota cooldown is shared across paths, honours positive cache, and retries the primary', async () => {
  let now = 0, calls = 0;
  const p = new Provider({ key: 'test', now: () => now, fetchImpl: async () =>
    ++calls === 2 ? new Response(null, {status:429}) : Response.json({response:[1]}) });
  await p.get('/teams', 120000); await assert.rejects(p.get('/fixtures'), {code:'PLAN_LIMIT'});
  await assert.rejects(p.get('/leagues'), {code:'PLAN_LIMIT'}); await p.get('/teams', 120000);
  assert.equal(calls, 2); now += 60001; assert.deepEqual((await p.get('/fixtures')).data, [1]);
});

test('supplemental portraits require one same-shirt identity with the full surname', () => {
  const { rosterPortrait } = require('../roster-portraits');
  const person = {id: OFFSET + 90, name: 'Player Example', number: 7};
  const primary = {id: 22, name: 'P. Example', number: 7, photo: 'photo/22'};
  assert.equal(rosterPortrait(person, [primary]).photo, 'photo/22');
  assert.equal(rosterPortrait(person, [primary, {...primary, id: 88}]).photo, undefined);
  assert.equal(rosterPortrait(person, [{...primary, name: 'R. Example'}]).photo, undefined);
  assert.equal(rosterPortrait(person, [{...primary, number: 9}]).photo, undefined);
});

test('official portraits resolve compound names only within an unambiguous club and matching season', () => {
  const { portraitIndex, officialPhoto } = require('../premier-portraits');
  const player = {team: 1, first_name: 'Gabriel', second_name: 'dos Santos Magalhães', web_name: 'Gabriel', code: 100, photo: '100.jpg'};
  const source = {events: [{deadline_time: '2026-08-01T00:00:00Z'}], teams: [{id: 1, name: 'Arsenal'}], elements: [player]};
  assert.match(officialPhoto(portraitIndex(source, 2026), 'Arsenal', 'Gabriel Magalhães'), /100\.png$/);
  assert.equal(officialPhoto(portraitIndex(source, 2025), 'Arsenal', 'Gabriel Magalhães'), undefined);
  assert.equal(officialPhoto(portraitIndex(source, 2026), 'Liverpool', 'Gabriel Magalhães'), undefined);
  source.elements.push({...player, code: 200, photo: '200.jpg', second_name: 'Silva Magalhães'});
  assert.equal(officialPhoto(portraitIndex(source, 2026), 'Arsenal', 'Gabriel Magalhães'), undefined);
});

test('one failed club schedule leaves the other verified section available', async () => {
  const fallback = new ScheduleFallback({fetchImpl: async url =>
    url.endsWith('?fixture=true') ? Response.json({team: arsenal, events: [event()]}) : new Response(null, {status: 503})
  });
  const result = await fallback.team(42);
  assert.equal(result.team.id, 42);
  assert.deepEqual(result.next.map(m => m.id), [1557489]);
  assert.ok(result.missing.includes('last'));
  assert.ok(!result.missing.includes('next'));
});
