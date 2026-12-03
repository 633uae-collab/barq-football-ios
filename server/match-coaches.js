'use strict';
const archive = require('./catalog/match-coaches.json');

// A coach belongs to the matchday team sheet. A club roster cannot identify who
// managed a historical fixture. Keep primary and secondary person IDs intact.
function matchCoaches(storage) {
  storage?.db?.run('CREATE TABLE IF NOT EXISTS match_coaches (sheet TEXT PRIMARY KEY, coach TEXT NOT NULL)');
  return function withMatchCoaches(detail) {
    const m = detail.match;
    if (!m?.id || !m.league?.id || !m.home?.id || !m.away?.id || !Array.isArray(detail.lineups)) return detail;
    const lineups = detail.lineups.map(lineup => {
      const team = lineup.team?.id;
      if (team !== m.home.id && team !== m.away.id) return lineup;
      const key = [m.id, m.league.id, m.home.id, m.away.id, team].join('/');
      const entry = storage?.q('SELECT coach FROM match_coaches WHERE sheet=?', [key])?.[0];
      const previous = entry ? JSON.parse(entry.coach) : archive[key];
      const current = lineup.coach;
      if (!current?.name?.trim()) {
        if (current?.id && current.id !== previous?.id) return lineup;
        return previous ? {...lineup, coach: previous} : lineup;
      }
      const samePerson = current.id ? current.id === previous?.id : current.name === previous?.name;
      const coach = samePerson ? {...previous, ...current, photo: current.photo || previous.photo} : current;
      const encoded = JSON.stringify(coach);
      if (lineup.status !== 'expected' && !detail.stale && encoded !== (entry?.coach || JSON.stringify(archive[key]))) {
        storage?.db?.run('INSERT INTO match_coaches(sheet,coach) VALUES(?,?) ON CONFLICT(sheet) DO UPDATE SET coach=excluded.coach', [key, encoded]);
      }
      return {...lineup, coach};
    });
    return {...detail, lineups};
  };
}
module.exports = {matchCoaches};
