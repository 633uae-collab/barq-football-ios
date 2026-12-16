'use strict';
const normalize = require('./normalize');
const { ServiceError } = require('./provider');
const DAY = 86400000;
const positive = n => Number.isSafeInteger(n) && n > 0;

function registerPlayerDossier(app, get, id) {
  app.get('/api/player/:id/dossier/:section', async (req, res) => {
    const player = id(req.params.id), section = req.params.section;
    const {externalDossier,publication}=require('./player-external');
    if (player >= 4e9) return res.json({playerId:player,...await externalDossier(player,section,req.query)});
    const article=publication(player);
    const fetch = async (path, query, ttl = DAY) => (await get(path, query, ttl)).data;
    let payload;
    switch (section) {
    case 'seasons':
      payload = {seasons: (await fetch('/players/seasons', {player})).filter(Number.isInteger)};
      break;
    case 'career': {
      const [teams, transfers] = await Promise.all([fetch('/players/teams', {player}), fetch('/transfers', {player})]);
      const moves = transfers.filter(r => r.player?.id === player).flatMap(r => r.transfers || []);
      const career = await Promise.all(teams.filter(r => r.team?.name).map(async row => {
        const seasons = [...(row.seasons || [])].filter(Number.isInteger).sort((a,b)=>a-b);
        const arrivals = moves.filter(t => t.teams?.in?.id === row.team.id);
        let national = row.team.national;
        if (national == null && positive(row.team.id)) {
          try { national = (await fetch('/teams', {id: row.team.id}))[0]?.team?.national; } catch { /* identity is still useful */ }
        }
        return {team:row.team, seasons, national, arrivals:arrivals.map(t=>({date:t.date, type:t.type}))};
      }));
      payload = {career};
      break;
    }
    case 'stint': {
      const team=id(req.query.team);
      const membership=(await fetch('/players/teams',{player})).find(x=>x.team?.id===team);
      if(!membership) throw new ServiceError('TEAM_NOT_FOUND',404);
      const seasons=[...new Set(membership.seasons || [])].filter(Number.isInteger).sort();
      const sums={apps:0,goals:0,assists:0}, complete={apps:true,goals:true,assists:true};
      for(let i=0;i<seasons.length;i+=2) {
        const batch=await Promise.all(seasons.slice(i,i+2).map(season=>fetch('/players',{id:player,season})));
        for(const year of batch) {
          const stats=year.find(p=>p.player?.id===player)?.statistics?.filter(s=>s.team?.id===team) || [];
          const per=new Set();
          for(const s of stats) {
            const k=s.league?.id;
            if(k==null || per.has(k)) { for(const f in complete) complete[f]=false; continue; }
            per.add(k);
            const fields={apps:s.games?.appearences,goals:s.goals?.total,assists:s.goals?.assists};
            for(const [f,n] of Object.entries(fields)) {
              if(Number.isInteger(n)) sums[f]+=n;
              else complete[f]=false;
            }
          }
          if(!stats.length) for(const f in complete) complete[f]=false;
        }
      }
      const stats=Object.fromEntries(Object.entries(sums).filter(([f])=>seasons.length && complete[f]));
      payload={career:[{team:membership.team,seasons,scope:'البطولات التي يغطيها المصدر',...stats}]};
      break;
    }
    case 'honours': {
      const rows = await fetch('/trophies', {player});
      const groups = new Map();
      for (const row of rows) {
        if (!row.league || !row.season || !/^(winner|1st)$/i.test(row.place || '')) continue;
        const key = row.country + ':' + row.league;
        if (!groups.has(key)) groups.set(key,{name:row.league,country:row.country,seasons:[]});
        const values = groups.get(key).seasons;
        if (!values.includes(String(row.season))) values.push(String(row.season));
      }
      payload = {honours:[...groups.values()]};
      break;
    }
    case 'updates': {
      const [medical, moves] = await Promise.allSettled([fetch('/sidelined',{player}),fetch('/transfers',{player})]);
      if (medical.status === 'rejected' && moves.status === 'rejected') throw medical.reason;
      const news = moves.status === 'fulfilled' ? moves.value.filter(x=>x.player?.id===player).flatMap(x=>x.transfers||[])
        .filter(t=>t.date && t.teams?.in?.name && t.teams?.out?.name)
        .map(t=>({date:t.date,title:t.teams.out.name+' → '+t.teams.in.name,
          titleAr:require('./football-names').name('club',t.teams.out,'ar')+' ← '+require('./football-names').name('club',t.teams.in,'ar'),category:'transfer',detail:t.type,source:'API-Football'})) : [];
      news.push(...(article?.news || []).filter(a=>!news.some(x=>x.date===a.date && x.category===a.category)));
      const injuries=medical.status === 'fulfilled' ? medical.value.filter(x=>x.type && x.start && !/suspend|yellow card|red card|international duty/i.test(x.type))
        .map(x=>({type:x.type,start:x.start,end:x.end && x.end <= new Date().toISOString().slice(0,10)?x.end:undefined})) : undefined;
      payload = {news,injuries:injuries ?? article?.injuries,valuations:article?.valuations,heatmap:article?.heatmap};
      break;
    }
    case 'matches': {
      const team=id(req.query.team), season=id(req.query.season);
      if (season < 1900 || season > new Date().getUTCFullYear()+1) throw new ServiceError('INVALID_SEASON',400);
      const rows=(await fetch('/fixtures',{team,season,status:'FT-AET-PEN'},3600000))
        .sort((a,b)=>b.fixture.timestamp-a.fixture.timestamp).slice(0,20);
      const all=rows.length ? await fetch('/fixtures',{ids:rows.map(f=>f.fixture.id).join('-')},3600000) : [];
      const matches=[];
      for(const raw of all) {
        const g=raw.players?.find(t=>t.team?.id===team)?.players?.find(p=>p.player?.id===player)?.statistics?.[0];
        if (!g || !(g.games?.minutes > 0 || g.games?.substitute === false || raw.events?.some(e=>e.type==='subst' && (e.assist?.id===player || e.player?.id===player)))) continue;
        const f=normalize.fixture(raw);
        matches.push({id:f.id,date:f.date,opponent:(f.home.id===team?f.away:f.home).name,league:f.league.name, fixture:f,
          minutes:g.games?.minutes,rating:g.games?.rating,goals:g.goals?.total,assists:g.goals?.assists,starter:g.games?.substitute==null?undefined:!g.games.substitute});
      }
      payload={matches:matches.sort((a,b)=>b.date.localeCompare(a.date))};
      break;
    }
    default: throw new ServiceError('SECTION_NOT_FOUND',404);
    }
    res.json({playerId:player,...payload});
  });
}
module.exports={registerPlayerDossier};
