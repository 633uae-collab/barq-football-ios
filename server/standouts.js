'use strict';

const finished = new Set(['FT', 'AET', 'PEN']);
const scoringDetails = new Set(['normal goal', 'penalty']);

function score(player) {
  return player.goals * 3 + player.assists * 2 + player.penaltiesSaved * 3
    + Math.min(player.saves, 6) / 2 + (player.rating || 0) / 2;
}

function rankStandouts(players) {
  return players.sort((a, b) => score(b) - score(a) || a.fixture - b.fixture || a.id - b.id);
}

function fixtureStandouts(fixture) {
  const players = new Map();
  const teamById = new Map([fixture.teams?.home, fixture.teams?.away]
    .filter(Boolean).map(team => [team.id, team]));
  function entry(person, team) {
    if (!person?.id || !person.name || !team?.id || !team.name) return null;
    const key = team.id + ':' + person.id;
    if (!players.has(key)) {
      players.set(key, { id: person.id, name: person.name, photo: person.photo || `https://media.api-sports.io/football/players/${person.id}.png`, team,
        fixture: fixture.fixture.id, league: fixture.league?.name,
        live: !finished.has(fixture.fixture.status.short), rating: null, minutes: null,
        goals: 0, assists: 0, saves: 0, penaltiesSaved: 0 });
    }
    return players.get(key);
  }

  for (const side of fixture.players || []) {
    for (const item of side.players || []) {
      const player = entry(item.player, side.team);
      const stats = item.statistics?.[0];
      if (!player || !stats) continue;
      player.goals = stats.goals?.total || 0;
      player.assists = stats.goals?.assists || 0;
      player.rating = Number(stats.games?.rating) || null;
      player.minutes = stats.games?.minutes ?? null;
      player.saves = stats.goals?.saves || 0;
      player.penaltiesSaved = stats.penalty?.saved || 0;
    }
  }

  // Events also cover leagues where fixture-level player statistics are unavailable.
  // An own goal or missed penalty never credits the named player with a scoring action.
  const seen = new Set();
  const recorded = new Map();
  for (const event of fixture.events || []) {
    if (event.type?.toLowerCase() !== 'goal' || !scoringDetails.has(event.detail?.toLowerCase())
      || /shoot[ -]?out/i.test(event.comments || '')) continue;
    const team = teamById.get(event.team?.id) || event.team;
    const key = JSON.stringify([team?.id, event.player?.id, event.time?.elapsed, event.time?.extra, event.detail]);
    if (seen.has(key)) continue;
    seen.add(key);
    for (const [person, countKey, timeKey] of [[event.player, 'goals', 'goalTime'], [event.assist, 'assists', 'assistTime']]) {
      const player = entry(person, team);
      if (!player) continue;
      const counter = team.id + ':' + player.id + ':' + countKey;
      const count = (recorded.get(counter) || 0) + 1;
      recorded.set(counter, count);
      player[countKey] = Math.max(player[countKey], count);
      const time = event.time;
      const previous = player[timeKey];
      if (Number.isInteger(time?.elapsed) && (!previous || time.elapsed > previous.elapsed
        || (time.elapsed === previous.elapsed && (time.extra || 0) > (previous.extra || 0)))) {
        player[timeKey] = { elapsed: time.elapsed, extra: time.extra ?? null };
      }
    }
  }
  return rankStandouts([...players.values()].filter(p => p.goals || p.assists || p.penaltiesSaved
    || p.saves >= 3 || p.rating >= 7.5));
}

module.exports = { fixtureStandouts, rankStandouts };
