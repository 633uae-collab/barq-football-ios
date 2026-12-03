'use strict';
const {ServiceError} = require('./provider');
const identity = require('./schedule-identities.json');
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
      const player=await require('./player-premier').premierRecord(id,null,null,cachedJSON,identity,require('./premier-portraits'));
      const e=player?.element;
      if(e?.news && e.news_added) news.push({title:e.news,titleAr:require('./notification-language').premierNews(e.news),date:e.news_added,category:'news',source:'Premier League',url:'https://fantasy.premierleague.com/'});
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
      const record=await premier.premierRecord(id,year,Number(query.team),cachedJSON,identity,require('./premier-portraits'));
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
