'use strict';
const OFFSET=4e9;
async function premierRecord(player,year,clubId,read,identity,portraits) {
  const id=player-OFFSET;
  if (!Number.isSafeInteger(id) || id<=0 || id>=1e9) return;
  const bio=await read('https://sports.core.api.espn.com/v2/sports/soccer/athletes/'+id,3600e3);
  if (Number(bio.id)!==id || !bio.displayName) return;
  const club=/\/teams\/(\d+)(?:\?|$)/.exec(bio.defaultTeam?.$ref || bio.team?.$ref || '')?.[1];
  if (!club || (clubId && (identity.teams[club] || OFFSET+Number(club))!==clubId) ||
      !/\/leagues\/eng\.1(?:\/|\?|$)/.test(bio.defaultLeague?.$ref || bio.team?.$ref || '')) return;
  const feed=await read('https://fantasy.premierleague.com/api/bootstrap-static/',3600e3);
  const season=new Date(feed.events?.[0]?.deadline_time || '').getUTCFullYear();
  if (!Number.isInteger(season) || (year!=null && season!==year)) return;
  const schedule=await read('https://site.api.espn.com/apis/site/v2/sports/soccer/eng.1/teams/'+club+'/schedule?season='+season,1800e3);
  if (String(schedule.team?.id)!==club) return;
  const photo=portraits.officialPhoto(portraits.portraitIndex(feed,season),schedule.team.displayName,bio.displayName);
  const code=/\/(\d+)\.png$/.exec(photo || '')?.[1];
  const element=code && feed.elements.find(e=>String(e.code)===code);
  if (!element || !Number.isSafeInteger(element.id)) return;
  return {element,schedule,club};
}
function appearances(record,detail,identity) {
  const {schedule,club}=record;
  const history=new Map((detail.history || []).filter(h=>h.minutes>0 && Number.isFinite(Date.parse(h.kickoff_time))).map(h=>[Date.parse(h.kickoff_time),h]));
  const ref=t=>({id:identity.teams[t.id] || OFFSET+Number(t.id),name:t.displayName,logo:t.logo || t.logos?.[0]?.href});
  const rows=[];
  for(const e of schedule.events || []) {
    const c=e.competitions?.[0],date=e.date,h=history.get(Date.parse(date));
    if (!h || c?.status?.type?.state!=='post' || !Number.isSafeInteger(Number(e.id))) continue;
    const home=c.competitors?.find(t=>t.homeAway==='home'),away=c.competitors?.find(t=>t.homeAway==='away');
    if (!home?.team?.displayName || !away?.team?.displayName || String((h.was_home?home:away).team.id)!==club) continue;
    const score=t=>String(t.score?.value ?? t.score);
    if (score(home)!==String(h.team_h_score) || score(away)!==String(h.team_a_score)) continue;
    const rival=h.was_home?away:home;
    const fixture={id:OFFSET+Number(e.id),date,ts:Date.parse(date)/1000,status:{short:'FT'},league:{id:39,name:'English Premier League'},home:ref(home.team),away:ref(away.team),goals:{home:h.team_h_score,away:h.team_a_score}};
    rows.push({id:fixture.id,date,fixture,opponent:rival.team.displayName,opponentLogo:ref(rival.team).logo,league:fixture.league.name,
      minutes:h.minutes,goals:h.goals_scored,starter:h.starts===1?true:h.starts===0?false:undefined});
  }
  return rows;
}
module.exports={premierRecord,appearances};
