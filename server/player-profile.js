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
  return (number > 0 && Number(a.jersey) === number && full.length === short.length && short.length >= 1 &&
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
  let external = requested >= OFFSET ? requested-OFFSET : null;
  let competition = leagueById.get(context.league);
  let roster, athlete;
  const clubID = reverseTeams.get(context.team) || (context.team > OFFSET && context.team-OFFSET);
  if (competition && clubID && context.season) {
    try { roster = await s.roster(competition.slug,clubID,context.season); } catch(e) { if (!external) throw e; }
    if (roster && (team(roster.team)?.id !== context.team || roster.season?.year !== context.season)) roster=undefined;
    if (roster) {
      if (external) athlete = roster.athletes?.find(a => Number(a.id) === external);
      else {
        const matches = (roster.athletes || []).filter(a => samePlayer(a,context.name,context.number));
        if (matches.length === 1) { athlete=matches[0]; external=Number(athlete.id); }
      }
    }
  }
  if (!external) throw new ServiceError('PLAYER_IDENTITY_UNCONFIRMED',404);
  let bio=athlete;
  if (!bio) bio=await s.cached('bio/'+external,3600000,() => s.read(String(external),'https://sports.core.api.espn.com/v2/sports/soccer/athletes/'));
  if (Number(bio?.id)!==external || !bio.displayName) throw new ServiceError('PLAYER_NOT_FOUND',404);
  const ref=bio.team?.$ref || '';
  const scope=/\/leagues\/([\w.-]+)\/seasons\/(20\d\d)\/teams\/(\d+)(?:\?|$)/.exec(ref);
  const defaultLeague = /\/leagues\/([\w.-]+)(?:\?|$)/.exec(bio.defaultLeague?.$ref || '')?.[1];
  const teamRef = scope?.[3] || /\/teams\/(\d+)(?:\?|$)/.exec(bio.defaultTeam?.$ref || '')?.[1];
  if (!competition) competition = [...leagueById.values()].find(l => l.slug === (scope?.[1] || defaultLeague));
  let season = context.season || (scope && Number(scope[2]));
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
  const player={id:requested, sourceId:OFFSET+external, birthDate:p.dateOfBirth || bio.dateOfBirth, name:p.displayName, photo:p.headshot?.href || bio.headshot?.href || (requested < OFFSET ? `https://media.api-sports.io/football/players/${requested}.png` : undefined),
    number:/^\d+$/.test(p.jersey) ? Number(p.jersey):undefined, position:p.position?.displayName, age:p.age,
    nationality:p.citizenship,height:p.displayHeight,weight:p.displayWeight, foot:p.preferredFoot?.displayName, team:club};
  const categories=athlete?.statistics?.splits?.categories;
  const stats=categories?.length && competition && club ? [{team:club,league:{id:competition.id,name:competition.name,season},
    pos:p.position?.displayName,...values(categories.flatMap(c=>c.stats || [])),...athlete.fotiqAdvanced}] : [];
  return {player,stats,season,source:'ESPN'};
}
module.exports={values,recentGames,playerProfile};
