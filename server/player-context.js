'use strict';
const seeds = require('./catalog/player-contexts.json');
const offset = 4e9;
// Only identity records from upstream lineups, club squads, and player profiles
// enter this table. Query parameters may help a request but are never saved.
function playerContexts(storage) {
  function remember(player,team,league,season) {
    if (!(player?.id>0 && player.id<offset && player.name)) return;
    const scoped = Number.isInteger(team) && Number.isInteger(league) && Number.isInteger(season);
    if (!scoped && !player.birth?.date) return;
    const row = {name:player.name, ...(player.birth?.date && {birth:player.birth.date}),
      ...(scoped && {team,league,season,number:player.number || undefined})};
    const old = lookup(player.id);
    if (old?.season > season && scoped) return;
    const json = JSON.stringify({...old,...row});
    if (JSON.stringify(old)!==json) storage.db.run('INSERT INTO player_context(id,context) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET context=excluded.context',[player.id,json]);
  }
  function lookup(id) {
    const saved = storage.q('SELECT context FROM player_context WHERE id=?',[id])[0];
    return saved ? JSON.parse(saved.context) : seeds[id];
  }
  function observe(path,query,rows) {
    if (path==='/fixtures' && (query.id || query.ids)) for (const f of rows) for (const l of f.lineups || []) {
      for (const r of [...(l.startXI || []),...(l.substitutes || [])]) remember(r.player,l.team?.id,f.league?.id,f.league?.season);
    }
    if (['/players','/players/topscorers','/players/topassists','/players/profiles'].includes(path)) for (const p of rows) {
      const s = p.statistics?.find(s=>s.team?.id && s.league?.id && s.league?.season);
      remember({...p.player,number:s?.games?.number || p.player?.number},s?.team?.id,s?.league?.id,s?.league?.season);
    }
  }
  return {lookup,remember,observe};
}
module.exports={playerContexts};
