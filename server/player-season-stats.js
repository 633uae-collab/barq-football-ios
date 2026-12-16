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
const seasonYear = raw => Number(/^(\d{4})(?:[- /]|$)/.exec(raw?.displayName || '')?.[1]) || undefined;
const report = (s,athlete,path) => s.cached('player-seasons/'+athlete+'/'+path,3600000,() => s.read(athlete+'/'+path,endpoint));
const reports = (s,athlete) => Promise.allSettled([report(s,athlete,'overview'),report(s,athlete,'stats')]);
async function latestSeason(s,athlete) {
  const [overview,archive] = await reports(s,athlete);
  const years = [...(overview.value?.statistics?.splits || []).map(seasonYear),
    ...(archive.value?.categories || []).flatMap(c=>(c.statistics || []).map(r=>r.season?.year))].filter(Number.isInteger);
  return years.length ? Math.max(...years) : undefined;
}
function detailedCounts(payload, route, row) {
  const source='https://sports.core.api.espn.com/v2/sports/soccer/leagues/';
  try {
    const u = new URL(payload.$ref);
    if (u.hostname!==new URL(source).hostname || u.pathname!==new URL(route,source).pathname) return {};
  } catch { return {}; }
  const stats = Object.fromEntries((payload.splits?.categories || []).flatMap(c=>(c.stats || [])
    .filter(s=>Number.isFinite(s.value)).map(s=>[s.name,s.value])));
  if ([['starts','starts'],['totalGoals','goals'],['goalAssists','assists']].some(([key,field])=>
    row[field]!=null && stats[key]!=null && row[field]!==stats[key])) return {};
  const names={...fields,minutes:'minutes',totalPasses:'passes',shotAssists:'keyPasses',successfulDribbles:'dribbles',
    penaltyKicksMissed:'penaltyMissed'};
  const result={};
  for (const key of Object.keys(names)) {
    if (Number.isSafeInteger(stats[key]) && stats[key]>=0) result[names[key]]=stats[key];
  }
  if (stats.totalPasses>0 && stats.passPct>=0 && stats.passPct<=1) result.accuracy=String(Math.round(stats.passPct*1000)/10);
  if (stats.avgRatingFromDataFeed>0 && stats.avgRatingFromDataFeed<=10) result.rating=String(stats.avgRatingFromDataFeed);
  if (stats.appearances>0 && !stats.minutes) delete result.minutes;
  return result;
}
async function seasonRows(s, athlete, season, position, providers, rosterRows) {
  const {leagueById, team} = providers;
  const leagues = new Map([...leagueById.values()].map(l => [l.slug,l]));
  const rows = new Map(), scopes = new Map();
  const key = row => row.team.id + '/' + row.league.id;
  function add(raw, club, competition, names) {
    if (!club || !competition || !Array.isArray(raw.stats)) return;
    const stats = counted(names,raw.stats);
    if (!Number.isSafeInteger(Number(raw.teamId)) || !/^[a-z0-9._-]+$/i.test(raw.leagueSlug)) return;
    const id=club.id+'/'+competition.id;
    scopes.set(id,raw.leagueSlug+'/seasons/'+season+'/types/1/teams/'+Number(raw.teamId)+'/athletes/'+athlete+'/statistics/0');
    const row = {team:club,league:{id:competition.id,name:competition.name,season},pos:position,...stats};
    rows.set(key(row),{...rows.get(key(row)),...row});
  }
  const read = path => report(s,athlete,path);
  const [overview, archive] = await reports(s,athlete);
  const info = overview.value?.statistics;
  const clubs = new Map((info?.filters?.find(f=>f.name==='team')?.options || []).map(o=>[String(o.value),o]));
  for (const raw of info?.splits || []) {
    if (seasonYear(raw) !== season) continue;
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
  const targets=[...scopes];
  for (let i=0;i<targets.length;i+=3) {
    await Promise.allSettled(targets.slice(i,i+3).map(async ([id,path])=>{
      const row=merged.get(id);
      const counts=await s.cached('player-detail/'+path,3600000,async()=>{
        const body=await s.read(path,'https://sports.core.api.espn.com/v2/sports/soccer/leagues/');
        return detailedCounts(body,path,row);
      });
      merged.set(id,{...counts,...row});
    }));
  }
  return [...merged.values()].filter(row=>Object.keys(row).some(k=>!['team','league','pos'].includes(k) && row[k]!=null));
}
module.exports={seasonRows,latestSeason,reports,detailedCounts};
