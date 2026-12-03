'use strict';
const endpoint = 'https://site.web.api.espn.com/apis/common/v3/sports/soccer/athletes/';
const offset = 4e9;
const fields = {
  starts:'starts', STRT:'starts', appearances:'apps', GP:'apps', minutesPlayed:'minutes', MIN:'minutes',
  totalGoals:'goals', G:'goals', goalAssists:'assists', A:'assists', totalShots:'shots', SHOT:'shots',
  shotsOnTarget:'sot', SOG:'sot', yellowCards:'yellow', YC:'yellow', redCards:'red', RC:'red',
  saves:'saves', SV:'saves', totalTackles:'tackles', keyPasses:'keyPasses',
  penaltyKickGoals:'penaltyScored', penaltyKickMissed:'penaltyMissed'
};
function counted(names, stats) {
  const result = {};
  for (const [i, name] of names.entries()) {
    const value = stats[i];
    if (fields[name] && value != null && /^\d+$/.test(String(value))) result[fields[name]] = Number(value);
  }
  return result;
}
async function seasonRows(s, athlete, season, position, providers, rosterRows) {
  const {leagueById, team} = providers;
  const leagues = new Map([...leagueById.values()].map(l => [l.slug,l]));
  const rows = new Map();
  const key = row => row.team.id + '/' + row.league.id;
  function add(raw, club, competition, names) {
    if (!club || !competition || !Array.isArray(raw.stats)) return;
    const stats = counted(names,raw.stats);
    if (!Object.keys(stats).length) return;
    const row = {team:club,league:{id:competition.id,name:competition.name,season},pos:position,...stats};
    rows.set(key(row),{...rows.get(key(row)),...row});
  }
  const read = (path) => s.cached('player-seasons/'+athlete+'/'+path,3600000,() => s.read(athlete+'/'+path,endpoint));
  const [overview, archive] = await Promise.allSettled([read('overview'),read('stats')]);
  const info = overview.value?.statistics;
  const clubs = new Map((info?.filters?.find(f=>f.name==='team')?.options || []).map(o=>[String(o.value),o]));
  for (const raw of info?.splits || []) {
    if (Number(/^(\d{4})(?:[- /]|$)/.exec(raw.displayName || '')?.[1]) !== season) continue;
    const club = clubs.get(String(raw.teamId));
    const competition = club?.menu?.options?.find(l=>String(l.value)===String(raw.leagueId));
    const league = leagues.get(raw.leagueSlug) || (competition && {id:offset+Number(raw.leagueId), name:competition.displayValue});
    if (club) add(raw,team({id:club.value,displayName:club.displayValue}),league,info.names || []);
  }
  function addArchive(body) {
    for (const cat of body?.categories || []) for (const raw of cat.statistics || []) {
      if (raw.season?.year !== season) continue;
      const club = body.teams?.[raw.teamSlug], league = body.leagues?.[raw.leagueSlug];
      if (String(club?.id)!==String(raw.teamId) || String(league?.id)!==String(raw.leagueId)) continue;
      add(raw,team(club),leagues.get(raw.leagueSlug) || {id:offset+Number(league.id),name:league.displayName},cat.names || []);
    }
  }
  addArchive(archive.value);
  // The overview spans the current competitions. Archived seasons use the provider's
  // own team and competition selectors, including previous clubs and national teams.
  const latest = Math.max(...(info?.splits || []).map(r=>Number(/^(\d{4})/.exec(r.displayName || '')?.[1]) || 0));
  if (archive.value && season !== latest) {
    const filters = archive.value.filters || [];
    const teamFilter = filters.find(f=>f.name==='team');
    const teams = (teamFilter?.options || []).filter(o=>/^\d+$/.test(o.value));
    const pages = [];
    for (let i=0;i<teams.length;i+=3) {
      const batch = await Promise.allSettled(teams.slice(i,i+3).map(async opt=>{
        const base = opt.value===teamFilter.value ? archive.value : await read('stats?team='+opt.value);
        addArchive(base);
        const filter = base?.filters?.find(f=>f.name==='league');
        return (filter?.options || []).filter(l=>l.value!==filter.value).map(l=>
          'stats?team='+opt.value+'&league='+encodeURIComponent(l.value));
      }));
      for (const item of batch) pages.push(...(item.value || []));
    }
    for (let i=0;i<pages.length;i+=4) {
      const result=await Promise.allSettled(pages.slice(i,i+4).map(read));
      for (const page of result) addArchive(page.value);
    }
  }
  // Keep the roster competition first and its independently published detailed metrics.
  const merged = new Map(rosterRows.map(row=>[key(row),row]));
  for (const [id,row] of rows) merged.set(id,{...row,...merged.get(id)});
  return [...merged.values()];
}
module.exports={seasonRows};
