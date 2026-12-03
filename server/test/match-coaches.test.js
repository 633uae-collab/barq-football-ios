'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const {openStorage} = require('../storage');
const {matchCoaches} = require('../match-coaches');

test('retains the manager for the same match and team, including when its source changes', t => {
  const storage = openStorage(':memory:');
  t.after(() => storage.close());
  const enrich = matchCoaches(storage);
  const match = {id: 1557453, league: {id: 39}, home: {id: 40}, away: {id: 42}};
  const sheet = {match, lineups: [{team: {id: 40}}, {team: {id: 42}}]};
  assert.deepEqual(enrich(sheet).lineups.map(t => t.coach.name), ['Andoni Iraola','Mikel Arteta']);
  const different = {...sheet, match: {...match, id: 22}};
  assert.equal(enrich(different).lineups[0].coach, undefined);
  const latest = {id: 205, name: 'Test manager', photo: 'https://example.test/205.png'};
  enrich({...different, lineups: [{team: {id: 40}, coach: latest}]});
  assert.equal(enrich(different).lineups[0].coach.photo, latest.photo);
  assert.equal(enrich(different).lineups[1].coach, undefined);
  const replacement = enrich({...different, lineups: [{team:{id:40},coach:{id:206,name:'Replacement'}}]});
  assert.equal(replacement.lineups[0].coach.photo, undefined);
});
