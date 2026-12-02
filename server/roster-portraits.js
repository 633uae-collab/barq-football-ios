'use strict';

// Both feeds must identify the same club. A shared shirt alone is never enough:
// require the same name (allowing the primary feed's initial + full surname).
const tokens = name => String(name || '').normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().match(/\p{L}+/gu) || [];
function rosterPortrait(player, clubPlayers) {
  if (player.photo || !Number.isInteger(player.number) || player.number <= 0) return player;
  const full = tokens(player.name);
  if (full.length === 0) return player;
  const matches = clubPlayers.filter(p => {
    if (p.number !== player.number || !p.id || !p.photo) return false;
    const short = tokens(p.name);
    return short.length === full.length && short.every((word, i) => word === full[i] ||
      (i === 0 && full.length > 1 && word.length === 1 && word === full[0][0]));
  });
  return matches.length === 1 ? { ...player, photo: matches[0].photo } : player;
}
module.exports = { rosterPortrait };
