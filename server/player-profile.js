'use strict';
const {ServiceError} = require('./provider');
const OFFSET = 4_000_000_000;
const metrics = {apps:'appearances', minutes:'minutesPlayed', goals:'totalGoals', assists:'goalAssists',
  shots:'totalShots', sot:'shotsOnTarget', yellow:'yellowCards', red:'redCards', saves:'saves', tackles:'totalTackles',
  keyPasses:'keyPasses', rating:'averageRating', dribbles:'successfulDribbles',accuracy:'passPercentage',penaltyScored:'penaltyKickGoals',penaltyMissed:'penaltyKickMissed'};
function values(stats) {
  const result = {};
  for (const [key,name] of Object.entries(metrics)) {
    const value = stats.find(stat => stat.name === name)?.value;
    if (Number.isFinite(value)) result[key] = ['rating','accuracy'].includes(key) ? String(value) : value;
  }
  return result;
}
const tokens = name => String(name || '').normalize('NFD').replace(/\p{M}/gu,'').toLowerCase().match(/\p{L}+/gu) || [];
function samePlayer(a, name, number) {
  const full = tokens(a.displayName), short = tokens(name);
  if (!(number > 0)) return short.length >= 2 && short.every(word=>word.length>1) && full.join(' ')===short.join(' ');
  return (Number(a.jersey) === number && full.length === short.length && short.length >= 1 &&
    short.every((word,i) => word === full[i] || (i === 0 && short.length >= 2 && word.length === 1 && word === full[i][0])));
}
function recentGames(body) {
  const output = new Map();
  for (const type of body.seasonTypes || []) for (const category of type.categories || []) for (const row of category.events || []) {
    const e = body.events?.[row.eventId];
    if (!e?.opponent?.displayName || !e.gameDate || !Array.isArray(row.stats)) continue;
    const stats = (body.names || []).flatMap((name,i) => /^\d+(\.\d+)?$/.test(row.stats[i]) ? [{name,value:Number(row.stats[i])}] : []);
    output.set(e.id,{id: OFFSET + Number(e.id), date:e.gameDate, opponent:e.opponent.displayName, league:e.leagueName, ...values(stats)});
  }
  return [...output.values()].sort((a,b) => Date.parse(b.date)-Date.parse(a.date)).slice(0,8);
}
async function playerProfile(s, requested, context, providers) {
  const {leagueById,reverseTeams,team} = providers;
  let external = requested >= OFFSET ? requested-OFFSET : context.verifiedSource;
  let competition = leagueById.get(context.league);
  let roster, athlete;
  const clubID = reverseTeams.get(context.team) || (context.team > OFFSET && context.team-OFFSET);
  const identitySeason = context.identitySeason || context.season;
  if (competition && clubID && identitySeason) {
    try { roster = await s.roster(competition.slug,clubID,identitySeason); } catch(e) { if (!external && !context.birth) throw e; }
    if (roster && (team(roster.team)?.id !== context.team || roster.season?.year !== identitySeason)) roster=undefined;
    if (roster) {
      if (external) athlete = roster.athletes?.find(a => Number(a.id) === external);
      else {
        const matches = (roster.athletes || []).filter(a => samePlayer(a,context.name,context.number));
        if (matches.length === 1) { athlete=matches[0]; external=Number(athlete.id); }
      }
    }
  }
  if (!external && context.birth && context.name) {
    const found=await s.search(context.name);
    const matches=(found.players || []).filter(p=>tokens(p.name).join(' ')===tokens(context.name).join(' '));
    if (matches.length>0 && matches.length<=4) {
      const verified=await Promise.all(matches.map(async p=>{
        const n=p.id-OFFSET;
        try {
          const b=await s.cached('bio/'+n,3600000,()=>s.read(String(n),'https://sports.core.api.espn.com/v2/sports/soccer/athletes/'));
          return Number(b.id)===n && b.dateOfBirth?.slice(0,10)===context.birth ? n : null;
        } catch { return null; }
      }));
      const ids=verified.filter(Boolean);
      if (ids.length===1) external=ids[0];
    }
  }
  if (!external) throw new ServiceError('PLAYER_IDENTITY_UNCONFIRMED',404);
  const published=require('./player-season-stats');
  // Fetch scope and biography independently. Other callers share the same promises.
  const publications=published.reports(s,external);
  if (context.season && roster?.season?.year !== context.season) { athlete=undefined; roster=undefined; }
  let bio=athlete;
  if (!bio) bio=await s.cached('bio/'+external,3600000,() => s.read(String(external),'https://sports.core.api.espn.com/v2/sports/soccer/athletes/'));
  if (Number(bio?.id)!==external || !bio.displayName) throw new ServiceError('PLAYER_NOT_FOUND',404);
  const ref=bio.team?.$ref || '';
  const scope=/\/leagues\/([\w.-]+)\/seasons\/(20\d\d)\/teams\/(\d+)(?:\?|$)/.exec(ref);
  const defaultLeague = /\/leagues\/([\w.-]+)(?:\?|$)/.exec(bio.defaultLeague?.$ref || '')?.[1];
  const teamRef = scope?.[3] || /\/teams\/(\d+)(?:\?|$)/.exec(bio.defaultTeam?.$ref || '')?.[1];
  if (!competition || (!athlete && scope)) competition = [...leagueById.values()].find(l => l.slug === (scope?.[1] || defaultLeague));
  let season = context.season || (scope && Number(scope[2]));
  if (!season && athlete && roster?.season?.year) season=roster.season.year;
  if (!season && competition) {
    try { season = await s.currentSeason(competition.id); } catch { /* Keep the verified biography. */ }
  }
  if (!athlete && competition && season && teamRef && (!clubID || Number(clubID) === Number(teamRef))) {
    try {
      const found = await s.roster(competition.slug,teamRef,season);
      if (String(found.team?.id)===teamRef && found.season?.year===season) {
        athlete=found.athletes?.find(a=>Number(a.id)===external); if (athlete) roster=found;
      }
    } catch { /* The verified biography remains available. */ }
  }
  const p=athlete || bio, club=athlete && team(roster.team);
  const player={id:requested, sourceId:OFFSET+external, birthDate:p.dateOfBirth || bio.dateOfBirth, name:p.displayName, photo:p.headshot?.href || bio.headshot?.href || (requested < OFFSET ? `https://media.api-sports.io/football/players/${requested}.png` : `https://a.espncdn.com/i/headshots/soccer/players/full/${external}.png`),
    number:/^\d+$/.test(p.jersey) ? Number(p.jersey):undefined, position:p.position?.displayName, age:p.age,
    nationality:p.citizenship,height:p.displayHeight,weight:p.displayWeight, foot:p.preferredFoot?.displayName, team:club};
  const categories=athlete?.statistics?.splits?.categories;
  const rosterRows=categories?.length && competition && club ? [{team:club,league:{id:competition.id,name:competition.name,season},
    pos:p.position?.displayName,...values(categories.flatMap(c=>c.stats || [])),...athlete.fotiqAdvanced}] : [];
  await publications;
  if (!season) season=await published.latestSeason(s,external);
  let stats=season ? await published.seasonRows(s,external,season,player.position,providers,rosterRows) : [];
  if (!context.season && !stats.length && season) {
    const previous=await published.latestSeason(s,external);
    if (previous && previous!==season) {
      const history=await published.seasonRows(s,external,previous,player.position,providers,[]);
      if (history.length) { season=previous; stats=history; }
    }
  }
  return {player,stats,season,source:'ESPN'};
}
module.exports={values,recentGames,playerProfile};
