'use strict';
const {ServiceError} = require('./provider');
const identity = require('./catalog/schedule-identities.json');
const publications = require('./catalog/player-publications.json');
const OFFSET = 4e9;
const cache = new Map(), pending = new Map();
async function cachedJSON(url, maxAge = 24*3600e3) {
  const old = cache.get(url);
  if (old && Date.now()-old.at < maxAge) return old.data;
  if (pending.has(url)) return pending.get(url);
  const task = (async () => {
    const r = await fetch(url, {signal: AbortSignal.timeout(12000),headers:{accept:'application/json','user-agent':'FOTIQ/1.0 (football player profiles)'}});
    if (!r.ok) throw new ServiceError('PLAYER_PROVIDER_UNAVAILABLE');
    const data=await r.json();
    if (cache.size>=150) cache.delete(cache.keys().next().value);
    cache.set(url,{at:Date.now(),data}); return data;
  })().finally(()=>pending.delete(url));
  pending.set(url,task); return task;
}
const leagues=Object.values(identity.leagues);
function games(data) {
  const rows=new Map();
  for (const s of data.seasonTypes || []) for (const c of s.categories || []) for (const r of c.events || []) {
    const e=data.events?.[r.eventId]; if (!e?.opponent?.displayName || !e.gameDate) continue;
    const id=Number(e.id);
    if (!Number.isSafeInteger(id) || id<=0) continue;
    const value=k=>{
      const v=r.stats?.[data.names?.indexOf(k)]; return v!=null && String(v).trim()!=='' && Number.isFinite(Number(v)) ? Number(v) : undefined;
    };
    const ref=t=>({id:identity.teams[t.id] || OFFSET+Number(t.id),name:t.displayName||t.name||t.abbreviation,logo:t.logo});
    const home=String(e.homeTeamId)===String(e.team?.id) ? e.team:e.opponent;
    const away=home===e.team ? e.opponent:e.team;
    const league=leagues.find(l=>l[2]===e.leagueName);
    const score=s=> /^\d+$/.test(String(s)) ? Number(s):null;
    const h=score(e.homeTeamScore), a=score(e.awayTeamScore);
    const fixture=home && away && league && h!=null && a!=null ? {id:OFFSET+id,date:e.gameDate,ts:Date.parse(e.gameDate)/1000,status:{short:'FT'},league:{id:league[0],name:e.leagueName},
      home:ref(home),away:ref(away),goals:{home:h,away:a}} : undefined;
    const rating=value('averageRating') ?? value('rating');
    rows.set(id,{id:OFFSET+id,date:e.gameDate,opponent:e.opponent.displayName,opponentLogo:e.opponent.logo,league:e.leagueName,fixture,
      goals:value('totalGoals'),assists:value('goalAssists'),minutes:value('minutesPlayed'),rating:rating==null?undefined:String(rating),starter:typeof r.starter==='boolean'?r.starter:undefined});
  }
  return [...rows.values()].sort((a,b)=>b.date.localeCompare(a.date));
}
function publication(id) { return publications[id] || Object.values(publications).find(p=>p.canonicalId===id); }
async function externalDossier(id,section,query) {
  const article=publication(id);
  if (section==='updates') {
    const news=[...(article?.news || [])];
    try {
      const player=await require('./player-premier').premierRecord(id,null,null,cachedJSON,identity,require('./player-portraits'));
      const e=player?.element;
      if(e?.news && e.news_added) news.push({title:e.news,date:e.news_added,category:'news',source:'Premier League',url:'https://fantasy.premierleague.com/'});
    } catch { /* Keep any dated and independently verified publications. */ }
    return {news,injuries:article?.injuries,valuations:article?.valuations,heatmap:article?.heatmap};
  }
  if (section==='honours' || section==='career') {
    const local=article?.[section] || [];
    try {
      const remote=await require('./player-history').wikidataHistory(id,section);
      return {[section]:section==='honours' ? [...local,...remote] : local.length ? [...local,...remote.filter(r=>r.national && !local.some(s=>s.national))] : remote};
    } catch (e) { if (!local.length) throw e; return {[section]:local}; }
  }
  if (section!=='seasons' && section!=='matches') throw new ServiceError('SECTION_NOT_FOUND',404);
  const league=leagues.find(l=>l[0]===Number(query.league)), year=Number(query.season);
  if (!league || !Number.isInteger(year) || year<1900 || year>new Date().getUTCFullYear()+1) throw new ServiceError('PLAYER_SEASON_UNAVAILABLE',404);
  const log=await cachedJSON('https://site.web.api.espn.com/apis/common/v3/sports/soccer/'+league[1]+'/athletes/'+(id-OFFSET)+'/gamelog?season='+year,3600e3);
  if (!log.filters?.some(f=>f.name==='season' && Number(f.value)===year)) throw new ServiceError('PLAYER_SEASON_UNAVAILABLE',404);
  if(section==='matches') {
    const matches=new Map(games(log).map(g=>[g.id,g]));
    if(league[0]===39) try {
      const premier=require('./player-premier');
      const record=await premier.premierRecord(id,year,Number(query.team),cachedJSON,identity,require('./player-portraits'));
      if(record) {
        const history=await cachedJSON('https://fantasy.premierleague.com/api/element-summary/'+record.element.id+'/',1800e3);
        for(const row of premier.appearances(record,history,identity)) matches.set(row.id,{...matches.get(row.id),...row});
      }
    } catch { /* Appearances published in the game log are still confirmed. */ }
    return {matches:[...matches.values()].sort((a,b)=>Date.parse(b.date)-Date.parse(a.date)).slice(0,20)};
  }
  return {seasons:(log.filters?.find(f=>f.name==='season')?.options || []).map(v=>Number(v.value)).filter(Number.isInteger)};
}
module.exports={externalDossier,publication,games,cachedJSON};

async function profile(id,query) {
  const external=id-OFFSET;
  if(!Number.isSafeInteger(external) || external<=0 || external>=1e9) throw new ServiceError('INVALID_ID',400);
  const p=await cachedJSON('https://sports.core.api.espn.com/v2/sports/soccer/athletes/'+external,3600e3);
  if (Number(p.id)!==external || !p.displayName) throw new ServiceError('PLAYER_NOT_FOUND',404);
  const scope=/\/leagues\/([\w.-]+)\/seasons\/(20\d\d)\/teams\/(\d+)/.exec(p.team?.$ref || '');
  const requestedYear=query.season ?? scope?.[2];
  let year=requestedYear==null?undefined:Number(requestedYear);
  const slug=scope?.[1] || /\/leagues\/([\w.-]+)(?:\?|$)/.exec(p.defaultLeague?.$ref || '')?.[1];
  const club=scope?.[3] || /\/teams\/(\d+)(?:\?|$)/.exec(p.defaultTeam?.$ref || '')?.[1];
  const league=leagues.find(l=>l[1]===slug);
  const person={id,sourceId:id,name:p.displayName,birthDate:p.dateOfBirth,age:p.age,photo:p.headshot?.href,
    height:p.displayHeight,weight:p.displayWeight,nationality:p.citizenship,position:p.position?.displayName,
    foot:p.preferredFoot?.displayName,number:p.jersey && /^\d+$/.test(p.jersey)?Number(p.jersey):undefined};
  const output={player:person,stats:[],season:Number.isInteger(year)?year:undefined,source:'ESPN'};
  if (!league || !club || (year!=null && (!Number.isInteger(year) || year<1900 || year>new Date().getUTCFullYear()+1))) return output;
  let roster;
  try { roster=await cachedJSON('https://site.api.espn.com/apis/site/v2/sports/soccer/'+slug+'/teams/'+club+'/roster?enable=stats'+(year?'&season='+year:''),3600e3); }
  catch { return output; }
  if (year==null && Number.isInteger(roster.season?.year)) { year=roster.season.year; output.season=year; }
  const athlete=roster.athletes?.find(a=>Number(a.id)===external);
  if(!athlete || String(roster.team?.id)!==club || roster.season?.year!==year) return output;
  const team={id:identity.teams[club] || OFFSET+Number(club),name:roster.team.displayName,logo:roster.team.logo || roster.team.logos?.[0]?.href};
  if(!team.name) return output;
  person.team=team; person.photo=person.photo || athlete.headshot?.href;
  const metrics={apps:'appearances',minutes:'minutesPlayed',goals:'totalGoals',assists:'goalAssists',shots:'totalShots',sot:'shotsOnTarget',yellow:'yellowCards',red:'redCards',saves:'saves',tackles:'totalTackles',keyPasses:'keyPasses',rating:'averageRating',dribbles:'successfulDribbles',penaltyScored:'penaltyKickGoals',penaltyMissed:'penaltyKickMissed',xG:'expectedGoals',xA:'expectedAssists',accuracy:'passPercentage'};
  const stats=(athlete.statistics?.splits?.categories || []).flatMap(c=>c.stats || []);
  const fields={};
  for(const [k,n] of Object.entries(metrics)) {
    const value=stats.find(s=>s.name===n)?.value;
    if(Number.isFinite(value)) fields[k]=k==='rating'||k==='accuracy'?String(value):value;
  }
  if (league[0]===39) {
    try {
      const feed=await cachedJSON('https://fantasy.premierleague.com/api/bootstrap-static/',3600e3);
      const {portraitIndex,officialPhoto}=require('./player-portraits');
      const photo=officialPhoto(portraitIndex(feed,year),team.name,person.name);
      if(photo) {
        if(!person.photo) person.photo=photo;
        const code=Number(/\/(\d+)\.png$/.exec(photo)?.[1]);
        const row=feed.elements.find(e=>e.code===code);
        for(const [key,field] of [['xG','expected_goals'],['xA','expected_assists'],['minutes','minutes']]) {
          if(row?.[field]!=null && /^\d+(\.\d+)?$/.test(String(row[field]))) fields[key]=Number(row[field]);
        }
      }
    } catch { /* A separate portrait/stat source may be unavailable. */ }
  }
  if(Object.keys(fields).length) output.stats.push({team,league:{id:league[0],name:league[2],season:year},pos:person.position,...fields});
  return output;
}
module.exports.profile=profile;
