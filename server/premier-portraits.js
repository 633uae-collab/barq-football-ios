'use strict';

const normalize = value => String(value || '').normalize('NFD').replace(/\p{M}/gu, '')
  .toLowerCase().replace(/[^\p{L}]+/gu, ' ').trim();
const names = new Map(Object.entries({
  'Manchester City': 'Man City', 'Manchester United': 'Man Utd', 'Nottingham Forest': "Nott'm Forest",
  'Newcastle United': 'Newcastle', 'Tottenham Hotspur': 'Spurs', 'Brighton & Hove Albion': 'Brighton',
  'AFC Bournemouth': 'Bournemouth', 'Leeds United': 'Leeds'
}));
function portraitIndex(body, season) {
  const firstDeadline = body.events?.[0]?.deadline_time;
  if (!firstDeadline || new Date(firstDeadline).getUTCFullYear() !== season) return new Map();
  const clubs = new Map(body.teams.map(t => [t.id, normalize(t.name)]));
  const index = new Map();
  for (const p of body.elements) {
    if (!clubs.has(p.team) || !Number.isSafeInteger(p.code) || p.photo !== p.code + '.jpg') continue;
    const aliases = new Set([normalize(p.first_name + ' ' + p.second_name), normalize(p.first_name + ' ' + p.web_name)]);
    // Compound family names may be shortened in the lineup, e.g. Gabriel dos Santos Magalhães.
    const family = normalize(p.second_name).split(' ');
    if (family.length > 1 && family.at(-1)) aliases.add(normalize(p.first_name) + ' ' + family.at(-1));
    for (const name of aliases) {
      if (!name.includes(' ')) continue;
      const key = clubs.get(p.team) + '/' + name;
      const advanced={};
      for(const [name,field] of [['xG','expected_goals'],['xA','expected_assists'],['minutes','minutes']]) {
        if(p[field]!=null && /^\d+(\.\d+)?$/.test(String(p[field]))) advanced[name]=Number(p[field]);
      }
      index.set(key,index.has(key)?null:{photo:'https://resources.premierleague.com/premierleague25/photos/players/110x140/'+p.code+'.png',advanced});
    }
  }
  return index;
}
function officialPlayer(index, club, playerName) {
  return index?.get(normalize(names.get(club) || club) + '/' + normalize(playerName)) || undefined;
}
function officialPhoto(index,club,playerName) { return officialPlayer(index,club,playerName)?.photo; }
module.exports = {portraitIndex,officialPhoto,officialPlayer};
