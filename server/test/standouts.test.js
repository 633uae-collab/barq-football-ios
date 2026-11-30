'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { fixtureStandouts } = require('../standouts');
const match = require('./real-fixture.json');

test('the recorded match identifies the scorer, creator and their event times', () => {
  const rows = fixtureStandouts(match);
  const scorer = rows.find(p => p.id === 544474);
  assert.equal(scorer.goals, 2);
  assert.equal(scorer.goalTime.elapsed, 21);
  const creator = rows.find(p => p.name === 'D. Gjengaar');
  assert.equal(creator.assists, 2);
  assert.equal(creator.assistTime.elapsed, 50);
  assert.ok(rows.every(p => p.fixture === match.fixture.id));
  assert.ok(rows.every(p => p.photo));
});

test('event-only coverage skips own, missed and shootout goals and identifies the actual assister', () => {
  const goal = { type: 'Goal', detail: 'Normal Goal', time: { elapsed: 90, extra: 3 },
    team: match.teams.home, player: { id: 4, name: 'Scorer' }, assist: { id: 9, name: 'Maker' } };
  const events = [goal, goal, { ...goal, detail: 'Missed Penalty' }, { ...goal, detail: 'Own Goal' },
    { ...goal, detail: 'Penalty', comments: 'Penalty Shootout' }];
  const players = fixtureStandouts({ ...match, players: [], events });
  assert.deepEqual(players.map(p => [p.id, p.goals, p.assists]), [[4, 1, 0], [9, 0, 1]]);
  assert.deepEqual(players[0].goalTime, { elapsed: 90, extra: 3 });
  assert.deepEqual(players[1].assistTime, players[0].goalTime);
  assert.deepEqual(fixtureStandouts({ ...match, players: [], events: [] }), []);
});

test('attributes saves only when credited to a specific goalkeeper by match statistics', () => {
  const item = { player: { id: 1, name: 'Keeper' }, statistics: [{ goals: { saves: 4 }, penalty: { saved: 1 } }] };
  const team = { team: match.teams.away, players: [item] };
  const [keeper] = fixtureStandouts({ ...match, players: [team], events: [] });
  assert.deepEqual([keeper.goals, keeper.saves, keeper.penaltiesSaved, keeper.goalTime], [0, 4, 1, undefined]);
});
