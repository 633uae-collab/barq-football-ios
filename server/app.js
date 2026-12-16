'use strict';
const express = require('express');
const { ServiceError } = require('./provider');
const N = require('./normalize');
const { OFFSET } = require('./schedule-fallback');
const { rosterPortrait } = require('./roster-portraits');
const TZ = 'Asia/Dubai';
const today = () => new Intl.DateTimeFormat('en-CA', { timeZone: TZ }).format(new Date());
const pathFor = (path, query) => path + '?' + new URLSearchParams(query);
const scheduleFallbackErrors = new Set(['PLAN_LIMIT', 'LOCAL_REQUEST_BUDGET', 'API_AUTH_FAILED', 'UPSTREAM_REJECTED_REQUEST', 'UPSTREAM_UNAVAILABLE', 'UPSTREAM_TIMEOUT', 'API_KEY_NOT_CONFIGURED']);
const id = value => {
  if (!/^[1-9]\d{0,9}$/.test(String(value))) throw new ServiceError('INVALID_ID', 400);
  return Number(value);
};
const date = value => {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || !Number.isFinite(Date.parse(value))
    || new Date(value).toISOString().slice(0, 10) !== value) throw new ServiceError('INVALID_DATE', 400);
  return value;
};
function createApp({ provider, storage, storageMode = 'persistent', observations, analyst, schedules, pushEnabled = false }) {
  const app = express(); app.disable('x-powered-by');
  // Random per-install device ID is the existing client's capability. Never enumerate it.
  // No proxy headers trusted here: prevents spoofed addresses bypassing the budget.
  const windows = new Map();
  app.use((req, res, next) => {
    res.set('Cache-Control', 'no-store');
    res.set('X-Content-Type-Options', 'nosniff');
    const now = Date.now(), ip = req.socket.remoteAddress;
    for (const [key, w] of windows) if (now >= w.until) windows.delete(key);
    const w = windows.get(ip) || { count: 0, until: now + 60000 };
    windows.set(ip, w);
    if (++w.count > 600) { res.set('Retry-After', '60'); return res.status(429).json({ error: 'RATE_LIMITED' }); }
    next();
  });
  app.use(express.json({ limit: '32kb' }));
  const contexts = require('./player-context').playerContexts(storage);
  const withMatchCoaches = require('./match-coaches').matchCoaches(storage);
  const get = async (path, query, ttl = 30000) => {
    // IDs from the secondary schedule have no meaning in primary-only endpoints.
    for (const key of ['id', 'team', 'league', 'fixture', 'h2h', 'ids']) {
      if (query[key] && String(query[key]).split('-').some(value => Number(value) >= OFFSET))
        throw new ServiceError('PRIMARY_DATA_UNAVAILABLE', 404);
    }
    const result = await provider.get(pathFor(path, query), ttl);
    contexts.observe(path,query,result.data);
    return result;
  };
  const catalog = () => get('/leagues', { current: 'true' }, 86400000);
  const currentSeason = async (leagueId, raw) => {
    if (raw !== undefined) {
      if (!/^20\d{2}$/.test(String(raw)) || Number(raw) > new Date().getUTCFullYear() + 1)
        throw new ServiceError('INVALID_SEASON', 400);
      return Number(raw);
    }
    let c;
    try { c = await catalog(); }
    catch (e) { if (schedules?.currentSeason && scheduleFallbackErrors.has(e.code)) return schedules.currentSeason(leagueId); throw e; }
    const year = c.data.find(r => r.league.id === leagueId)?.seasons?.find(s => s.current)?.year;
    if (!year) throw new ServiceError('CURRENT_SEASON_UNAVAILABLE', 404);
    return year;
  };
  const clubPhotos = async team => {
    if (team >= OFFSET) return [];
    try {
      const squad = await get('/players/squads', { team }, 86400000);
      return squad.data.find(entry => entry.team?.id === team)?.players || [];
    } catch { return []; }
  };
  const loadSecondary = async (kind, id) => {
    const result = await schedules[kind](id, today());
    if (kind !== 'match' || !result.lineups?.length) return result;
    const lineups = await Promise.all(result.lineups.map(async lineup => {
      const club = await clubPhotos(lineup.team.id);
      const enrich = entries => entries?.map(entry => ({ player: rosterPortrait(entry.player, club) }));
      return { ...lineup, startXI: enrich(lineup.startXI), substitutes: enrich(lineup.substitutes) };
    }));
    return withMatchCoaches({ ...result, lineups });
  };
  const secondaryLeaders = async (team, league, season) => {
    const [data, club] = await Promise.all([schedules.leaders(team, league, season), clubPhotos(team)]);
    return { ...data, leaders: Object.fromEntries(Object.entries(data.leaders).map(([role, p]) =>
      [role, rosterPortrait(p, club)])) };
  };
  // Secondary IDs must stay resolvable even after the primary provider recovers.
  if (schedules) app.use(async (req, res, next) => {
    if (req.method !== 'GET') return next();
    const route = /^\/api\/(match|team|league)\/([1-9]\d{0,9})\/?$/.exec(req.path);
    if (route && Number(route[2]) >= OFFSET) {
      try { return res.json(await loadSecondary(route[1], Number(route[2]))); }
      catch { throw new ServiceError('SCHEDULE_UNAVAILABLE'); }
    }
    next();
  });
  app.get('/healthz', (_req, res) => {
    storage.q('SELECT 1');
    res.json({ ok: true, service: 'fotiq-backend', storageMode, preferencesSync: storageMode === 'persistent', providerConfigured: !!provider.key,
      providerVerified: false, analyst: observations ? 'statistical-rules-v1' : 'original_engine_missing',
      replay: observations ? 'observed_snapshots_only' : 'original_recordings_missing', replayPersistent: !!observations && storageMode === 'persistent' });
  });
  app.get('/api/catalog', async (_req, res) => {
    let r;
    try { r = await catalog(); }
    catch (e) { if (schedules?.catalog && scheduleFallbackErrors.has(e.code)) return res.json(schedules.catalog()); throw e; }
    const leagues = r.data.map(N.league);
    res.json({ total: leagues.length, leagues, order: leagues.map(l => l.id), fetchedAt: r.fetchedAt, stale: r.stale });
  });
  app.get('/api/fixtures', async (req, res) => {
    const day = date(req.query.date || today());
    const r = await get('/fixtures', { date: day, timezone: TZ });
    res.json({ date: day, fixtures: r.data.map(N.fixture), fetchedAt: r.fetchedAt, stale: r.stale });
  });
  const matchDetail = async fixtureId => {
    const r = await get('/fixtures', { id: fixtureId, timezone: TZ });
    const f = r.data[0]; if (!f) throw new ServiceError('MATCH_NOT_FOUND', 404);
    const detail = { match: N.fixture(f), events: f.events || [], lineups: (f.lineups || []).map(l => {
      const ratings=f.players?.find(t=>t.team?.id===l.team?.id)?.players || [];
      const withStats=entries=>entries?.map(entry=>{
        const row=ratings.find(p=>p.player?.id && p.player.id===entry.player?.id);
        return row?.statistics?.[0] ? {player:{...entry.player,photo:entry.player.photo || row.player.photo,
          matchStats:N.playerStat(row.statistics[0])}} : entry;
      });
      return {...l,startXI:withStats(l.startXI),substitutes:withStats(l.substitutes),status:l.status ?? 'official'};
    }),
      statistics: f.statistics || [], fetchedAt: r.fetchedAt, stale: r.stale };
    const resolved = withMatchCoaches(detail);
    observations?.record(resolved);
    return resolved;
  };
  app.get('/api/match/:id', async (req, res) => {
    res.json(await matchDetail(id(req.params.id)));
  });
  app.get('/api/match/:id/votes', (req, res) => {
    const fixture = id(req.params.id);
    const counts = { home: 0, draw: 0, away: 0 };
    for (const row of storage.q('SELECT choice, count(*) AS n FROM match_votes WHERE fixture=? GROUP BY choice', [fixture]))
      counts[row.choice] = row.n;
    res.json({ counts, sessionOnly: storageMode === 'preview' });
  });
  app.put('/api/match/:id/votes', async (req, res) => {
    const fixture = id(req.params.id);
    const { voter, choice } = req.body || {};
    if (typeof voter !== 'string' || !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(voter) ||
        !['home','draw','away'].includes(choice)) throw new ServiceError('INVALID_VOTE', 400);
    let detail;
    try {
      detail = await matchDetail(fixture);
    } catch (err) {
      if (!schedules || !(fixture >= OFFSET || scheduleFallbackErrors.has(err.code))) throw err;
      detail = await schedules.match(fixture, today());
    }
    if (detail.match.id !== fixture || detail.match.status.short !== 'NS' || detail.match.ts * 1000 <= Date.now())
      throw new ServiceError('VOTING_CLOSED', 409);
    storage.db.run('INSERT INTO match_votes(fixture,voter,choice) VALUES(?,?,?) ON CONFLICT(fixture,voter) DO UPDATE SET choice=excluded.choice',
      [fixture, voter.toLowerCase(), choice]);
    res.json({ ok: true });
  });
  app.get('/api/match-leaders/:team', async (req, res) => {
    const team = id(req.params.team), league = id(req.query.league);
    const season = await currentSeason(league, req.query.season);
    const leaders = {};
    let pages = 1;
    for (let page = 1; page <= pages; page++) {
      let result;
      try { result = await get('/players', { team, league, season, page }, 21600000); }
      catch (error) {
        if (!schedules?.leaders || !(error instanceof ServiceError)) throw error;
        return res.json(await secondaryLeaders(team, league, season));
      }
      pages = Number.isInteger(result.pages) ? result.pages : 1;
      for (const entry of result.data) {
        const stat = entry.statistics?.find(s => s.team?.id === team && s.league?.id === league && s.league?.season === season);
        const games = stat?.games, player = entry.player;
        const position = { Attacker: 'attack', Midfielder: 'midfield', Defender: 'defence' }[games?.position];
        if (!position || !player?.id || !player.name || !(games.appearences > 0)) continue;
        const rating = games.rating == null ? null : Number(games.rating);
        const item = { id: player.id, name: player.name, photo: player.photo, rating: Number.isFinite(rating) ? rating : null,
          goals: stat.goals?.total, assists: stat.goals?.assists, apps: games.appearences };
        const old = leaders[position];
        if (!old || (item.rating ?? -1) > (old.rating ?? -1) ||
            (item.rating === old.rating && item.apps > old.apps)) leaders[position] = item;
      }
    }
    if (Object.keys(leaders).length < 3 && schedules?.leaders) {
      try {
        const other = await secondaryLeaders(team, league, season);
        return res.json({ team, league, season, leaders: { ...other.leaders, ...leaders } });
      } catch (error) {
        if (!Object.keys(leaders).length) throw error;
      }
    }
    res.json({ team, league, season, leaders });
  });
  app.get('/api/h2h/:home/:away', async (req, res) => {
    const r = await get('/fixtures/headtohead', { h2h: `${id(req.params.home)}-${id(req.params.away)}`, last: 10 }, 3600000);
    res.json({ fixtures: r.data.map(N.fixture), fetchedAt: r.fetchedAt, stale: r.stale });
  });
  app.get('/api/predictions/:id', async (req, res) => {
    const r = await get('/predictions', { fixture: id(req.params.id) }, 900000);
    const p = r.data[0]; if (!p) throw new ServiceError('PREDICTION_NOT_AVAILABLE', 404);
    res.json({ percent: p.predictions?.percent, advice: p.predictions?.advice,
      comparison: p.comparison, teams: p.teams, fetchedAt: r.fetchedAt, stale: r.stale });
  });
  app.get('/api/standings/:id', async (req, res) => {
    const leagueId = id(req.params.id), season = await currentSeason(leagueId, req.query.season);
    let r;
    try { r = await get('/standings', { league: leagueId, season }, 3600000); }
    catch (error) {
      if (!schedules?.standings || !(error instanceof ServiceError)) throw error;
      return res.json(await schedules.standings(leagueId, season));
    }
    res.json({ league: r.data[0]?.league, groups: r.data[0]?.league?.standings || [], stale: r.stale });
  });
  for (const kind of ['topscorers', 'topassists']) app.get(`/api/${kind}/:id`, async (req, res) => {
    const leagueId = id(req.params.id), season = await currentSeason(leagueId, req.query.season);
    let r;
    try { r = await get(`/players/${kind}`, { league: leagueId, season }, 3600000); }
    catch (error) {
      if (!(error instanceof ServiceError) || !schedules?.topPlayers) throw error;
      return res.json(await schedules.topPlayers(leagueId, season, kind));
    }
    res.json({ players: r.data.map(N.topPlayer), stale: r.stale });
  });
  app.get('/api/league/:id', async (req, res) => {
    const leagueId = id(req.params.id), season = await currentSeason(leagueId, req.query.season);
    const results = await Promise.all(['next', 'last'].map(k => get('/fixtures', { league: leagueId, season, [k]: 20, timezone: TZ }, 300000)));
    res.json({ next: results[0].data.map(N.fixture), last: results[1].data.map(N.fixture), stale: results.some(r => r.stale) });
  });
  app.get('/api/team/:id', async (req, res) => {
    const team = id(req.params.id);
    const info = await get('/teams', { id: team }, 86400000);
    if (!info.data[0]) throw new ServiceError('TEAM_NOT_FOUND', 404);
    const parts = await Promise.allSettled([get('/fixtures',{team,next:10,timezone:TZ},300000),
      get('/fixtures',{team,last:10,timezone:TZ},300000),get('/players/squads',{team},86400000),get('/transfers',{team},86400000)]);
    const [next,last,squad,transfers]=parts.map(p=>p.status==='fulfilled'?p.value:undefined);
    const league = (next?.data[0] || last?.data[0])?.league;
    for (const p of squad?.data[0]?.players || []) contexts.remember(p,team,league?.id,league?.season);
    res.json({...info.data[0],next:next?.data.map(N.fixture),last:last?.data.map(N.fixture),
      squad:squad?.data[0]?.players?.map(p=>({...p,pos:p.position})),
      transfers:transfers?.data.flatMap(p=>(p.transfers || []).map(t=>({player:p.player,date:t.date,
        type:t.type,in:t.teams?.in || {},out:t.teams?.out || {}}))),missing:['next','last','squad','transfers'].filter((_,i)=>parts[i].status==='rejected'),
      stale:[info,next,last,squad,transfers].some(r=>r?.stale)});
  });
  require('./player-dossier').registerPlayerDossier(app,get,id);
  app.get('/api/player/:id', async (req,res) => {
    const player=id(req.params.id);
    const raw=req.query;
    if (raw.season!==undefined && (!/^20\d{2}$/.test(raw.season) || +raw.season>new Date().getUTCFullYear()+1)) throw new ServiceError('INVALID_SEASON',400);
    const context={season:raw.season && Number(raw.season),team:raw.team && id(raw.team),league:raw.league && id(raw.league),
      name:typeof raw.name==='string'?raw.name.slice(0,120):'',number:Number(raw.number)};
    const known = player < OFFSET ? contexts.lookup(player) : undefined;
    const published = player < OFFSET ? require('./player-external').publication(player) : undefined;
    const alternate=async()=>{
      const origin = known?.team ? known : context;
      const alternateContext = {...origin,season:context.season,
        identitySeason:origin.season, birth:known?.birth, name:known?.name || context.name};
      if (published?.canonicalId===player) {
        const source=Object.entries(require('./catalog/player-publications.json')).find(([,p])=>p===published);
        if (source) alternateContext.verifiedSource=Number(source[0])-OFFSET;
      }
      return schedules.player(player,alternateContext);
    };
    if (schedules?.player && player>=OFFSET) return res.json(await alternate());
    try {
      let season=context.season;
      if (!season) {
        const seasons=await get('/players/seasons',{player},86400000);
        season=Math.max(...seasons.data.filter(Number.isInteger));
        if (!Number.isInteger(season)) throw new ServiceError('PLAYER_SEASON_UNAVAILABLE',404);
      }
      const result=await get('/players',{id:player,season},3600000);
      const data=result.data.find(p=>p.player?.id===player);
      if (!data) throw new ServiceError('PLAYER_NOT_FOUND',404);
      const stats=(data.statistics || []).map(N.playerStat);
      if (schedules?.player && !stats.some(row=>Object.keys(row).some(k=>!['team','league','pos'].includes(k) && row[k]!=null))) {
        try {
          const other=await alternate();
          if (other.stats?.length && other.season===season) return res.json({...other,player:{...other.player,...data.player}});
        } catch { /* Retain the primary source's verified profile. */ }
      }
      res.json({player:data.player,stats,season,stale:result.stale});
    } catch (e) {
      if (!schedules?.player || !(known || published || (context.team && context.league && context.name))) throw e;
      res.json(await alternate());
    }
  });
  app.get('/api/player/:id/portrait', async(req,res)=>{
    const player=id(req.params.id);
    let source = player;
    if (player < OFFSET && schedules?.player) {
      const known = contexts.lookup(player);
      if (known?.team) {
        const profile=await schedules.player(player, {...known,identitySeason:known.season});
        source=profile.player.sourceId;
      }
    }
    res.json({id:player,portrait:await require('./player-portrait').playerPortrait(source) ?? null});
  });
  app.get('/api/player/:id/recent', async(req,res)=>{
    const player=id(req.params.id),league=id(req.query.league),season=await currentSeason(league,req.query.season);
    if (player>=OFFSET && schedules?.recent) return res.json({matches:await schedules.recent(player,league,season)});
    const team=id(req.query.team);
    const games=await get('/fixtures',{team,league,season,last:8,timezone:TZ},900000);
    const ids=games.data.map(g=>g.fixture.id);
    if (!ids.length) return res.json({matches:[]});
    const details=await get('/fixtures',{ids:ids.join('-'),timezone:TZ},900000);
    const matches=details.data.flatMap(g=>{
      const side=g.players?.find(t=>t.team?.id===team);
      const stats=side?.players?.find(p=>p.player?.id===player)?.statistics?.[0];
      if (!(stats?.games?.minutes>0)) return [];
      return [{id:g.fixture.id,date:g.fixture.date,opponent:(g.teams.home.id===team?g.teams.away:g.teams.home).name,
        league:g.league.name,...N.playerStat(stats)}];
    }).sort((a,b)=>Date.parse(b.date)-Date.parse(a.date));
    res.json({matches});
  });
  app.get('/api/search', async (req, res) => {
    if (typeof req.query.q !== 'string' || req.query.q.trim().length > 80) throw new ServiceError('INVALID_QUERY', 400);
    const q = req.query.q.trim();
    if (q.length < 3) return res.json({ q, teams: [], leagues: [], players: [], matches: [], notes: ['Enter at least 3 characters'] });
    const aliases = { 'هافرتز':'Havertz','هالاند':'Haaland','مبابي':'Mbappe','يامال':'Yamal','أرسنال':'Arsenal','آرسنال':'Arsenal','ارسنال':'Arsenal','صلاح':'Mohamed Salah','دوري أبطال أوروبا':'UEFA Champions League','برشلونة': 'Barcelona', 'ريال مدريد': 'Real Madrid', 'ليفربول': 'Liverpool', 'مانشستر سيتي': 'Manchester City', 'باريس': 'Paris Saint Germain', 'الهلال': 'Al Hilal', 'النصر': 'Al Nassr', 'العين': 'Al Ain' };
    const search = aliases[q] || require('./football-names').englishQuery(q);
    const sections=await Promise.allSettled([get('/teams',{search},3600000),get('/leagues',{search},3600000),
      search.length>=4?get('/players/profiles',{search},86400000):Promise.resolve({data:[]})]);
    const [teams,leagues,players]=sections.map(p=>p.value);
    let other;
    if (sections.some(p=>p.status==='rejected')) {
      if (!schedules?.search) throw sections.find(p=>p.status==='rejected').reason;
      try { other=await schedules.search(search); }
      catch (e) { if (!sections.some(p=>p.value?.data?.length)) throw e; }
    }
    res.json({q,translated:search!==q?search:undefined, teams:teams?.data.map(t=>t.team) ?? other?.teams ?? [],
      leagues:leagues?.data.map(N.league) ?? other?.leagues ?? [],players:players?.data.map(p=>p.player) ?? other?.players ?? [],matches:[],
      missing:other?[]:['teams','leagues','players'].filter((_,i)=>sections[i].status==='rejected')});
  });
  app.put('/api/prefs/:device', (req, res) => {
    // Never acknowledge a snapshot we cannot retain. iOS keeps its durable outbox on 503.
    if (storageMode === 'preview') throw new ServiceError('PREFERENCES_SYNC_REQUIRES_PERSISTENT_STORAGE');
    if (!/^[a-z0-9-]{8,64}$/i.test(req.params.device)) throw new ServiceError('INVALID_DEVICE', 400);
    const b = req.body;
    if (!b || typeof b !== 'object' || Array.isArray(b)) throw new ServiceError('INVALID_PREFERENCES', 400);
    // Require all fields to prevent partial/invalid requests from erasing a durable snapshot.
    for (const name of ['favTeams', 'favLeagues', 'saved', 'muted']) {
      if (!Array.isArray(b[name]) || b[name].length > 500 || b[name].some(x => !Number.isSafeInteger(x) || x <= 0))
        throw new ServiceError('INVALID_PREFERENCES', 400);
    }
    if (![0, 1, 2].includes(b.level)) throw new ServiceError('INVALID_PREFERENCES', 400);
    if (b.followedPlayers != null && (!Array.isArray(b.followedPlayers) || b.followedPlayers.length > 500 ||
        b.followedPlayers.some(x => !x || !Number.isSafeInteger(x.id) || x.id <= 0 || (x.team != null && (!Number.isSafeInteger(x.team) || x.team <= 0))))) throw new ServiceError('INVALID_PREFERENCES',400);
    const body = Object.fromEntries(['favTeams', 'favLeagues', 'saved', 'muted', 'level'].map(k => [k, b[k]]));
    if (b.language !== undefined && !['ar','en'].includes(b.language)) throw new ServiceError('INVALID_PREFERENCES',400);
    const previousLang = b.language ?? JSON.parse(storage.q('SELECT body FROM prefs WHERE device=?',[req.params.device])[0]?.body || '{}').language;
    if (previousLang) body.language=previousLang;
    if (Array.isArray(b.followedPlayers)) body.followedPlayers = b.followedPlayers.map(({id,team})=>({id,team}));
    storage.db.run('INSERT INTO prefs(device,body,at) VALUES(?,?,?) ON CONFLICT(device) DO UPDATE SET body=excluded.body,at=excluded.at',
      [req.params.device, JSON.stringify(body), Date.now()]);
    res.json({ ok: true });
  });
  // Optional module: absent dependencies must still fail explicitly, never report fake success.
  if (observations) {
    const observedMatch=async fixture=>{
      try { return await matchDetail(fixture); }
      catch(e) { if (schedules && (fixture>=OFFSET || scheduleFallbackErrors.has(e.code))) return schedules.match(fixture,today()); throw e; }
    };
    app.get('/api/insights/:id', async (req, res) => res.json(observations.analyze(await observedMatch(id(req.params.id)))));
    app.get('/api/feed', async (_req, res) => {
      let r;
      try { r=await get('/fixtures',{live:'all',timezone:TZ},60000); }
      catch(e) {
        if (!schedules || !scheduleFallbackErrors.has(e.code)) throw e;
        const day=await schedules.fixtures(today());
        r={...day,data:day.fixtures.filter(f=>require('./observations').live.has(f.status.short)).map(f=>({fixture:{id:f.id}}))};
      }
      if (r.stale) throw new ServiceError('ANALYST_DATA_STALE');
      // Bound API usage. Tracking reports only matches actually sampled, not all live matches.
      const selected = r.data.slice(0, 5);
      const checks=await Promise.allSettled(selected.map(f=>observedMatch(f.fixture.id).then(d=>observations.analyze(d))));
      const results=checks.filter(p=>p.status==='fulfilled').map(p=>p.value);
      if (checks.length && !results.length) throw checks[0].reason;
      res.json({ tracking: results.filter(r => r.status === 'tracking').length,
        insights: results.flatMap(r => r.insights).sort((a, b) => b.at - a.at),
        engine: 'statistical-rules-v1', liveTotal: r.data.length, fetchedAt: r.fetchedAt });
    });
    app.get('/api/replay', (_req, res) => res.json(observations.list()));
    app.get('/api/replay/:id/:step', (req, res) => {
      if (!/^(0|[1-9]\d{0,5})$/.test(req.params.step)) throw new ServiceError('INVALID_REPLAY_STEP', 400);
      res.json(observations.replay(id(req.params.id), Number(req.params.step)));
    });
  }
  // Original recordings are not fabricated when the recording module is unavailable.
  for (const route of ['/api/feed', '/api/insights/:id']) app.get(route, (_req, res) => res.status(503).json({ error: 'ANALYST_ENGINE_NOT_RESTORED' }));
  for (const route of ['/api/replay', '/api/replay/:id/:step']) app.get(route, (_req, res) => res.status(503).json({ error: 'REPLAY_RECORDINGS_NOT_RESTORED' }));
  if (pushEnabled && storageMode === 'persistent') {
    const resolveScorer=schedules?.player && (async(player,fixture)=>{
      for(const side of fixture.lineups || []) {
        const entry=[...(side.startXI || []),...(side.substitutes || [])].find(p=>p.player?.id===player)?.player;
        if(!entry?.name || !(entry.number>0)) continue;
        // The roster adapter requires a unique name, shirt number, club and season match.
        const bio=await schedules.player(player,{name:entry.name,number:entry.number,team:side.team.id,
          season:fixture.league.season,league:fixture.league.id});
        if(bio.player?.id===player && bio.player.sourceId>OFFSET) return bio.player.sourceId;
      }
    });
    require('./notify').start(app,{...storage,cached:(path,ttl)=>provider.get(path,ttl),todayStr:today,TZ,resolveScorer});
  }
  for (const method of ['post', 'delete']) app[method](method === 'post' ? '/api/push/register' : '/api/push/:device', (_req, res) =>
    res.status(503).json({ error: 'PUSH_INTEGRATION_NOT_RESTORED' }));
  app.get('/api/stars', async (req, res) => {
    const day = date(req.query.date || today());
    const daily = await get('/fixtures', { date: day, timezone: TZ });
    const started = daily.data.filter(f => ['1H', 'HT', '2H', 'ET', 'BT', 'P', 'LIVE', 'FT', 'AET', 'PEN'].includes(f.fixture.status.short))
      .sort((a, b) => b.fixture.timestamp - a.fixture.timestamp).slice(0, 20);
    if (!started.length) return res.json({ date: day, fetchedAt: daily.fetchedAt, stale: daily.stale, players: [] });
    const r = await get('/fixtures', { ids: started.map(f => f.fixture.id).sort((a, b) => a - b).join('-'), timezone: TZ }, 90000);
    const players = [];
    for (const f of r.data) for (const team of f.players || []) for (const p of team.players || []) {
      const s = p.statistics?.[0] || {}, rating = Number(s.games?.rating) || null;
      const goals = s.goals?.total || 0, assists = s.goals?.assists || 0;
      if (goals || assists || rating >= 7.5) players.push({ ...p.player, team: team.team, fixture: f.fixture.id,
        league: f.league.name, live: !['FT', 'AET', 'PEN'].includes(f.fixture.status.short), rating, goals, assists, minutes: s.games?.minutes || 0 });
    }
    const score = p => p.goals * 3 + p.assists * 2 + (p.rating || 0) / 2;
    players.sort((a, b) => score(b) - score(a) || a.id - b.id);
    res.json({ date: day, fetchedAt: r.fetchedAt, stale: r.stale || daily.stale, players: players.slice(0, 10) });
  });
  if (analyst) require('./groq').mountGroq(app, { analyst, provider, schedules });
  app.use((_req, res) => res.status(404).json({ error: 'NOT_FOUND' }));
  if (schedules) app.use(async (err, req, res, next) => {
    if (req.method !== 'GET' || !scheduleFallbackErrors.has(err.code)) return next(err);
    try {
      if (req.route?.path === '/api/fixtures') return res.json(await schedules.fixtures(date(req.query.date || today())));
      const route = /^\/api\/(match|team|league)\/([1-9]\d{0,9})\/?$/.exec(req.path);
      // A season-specific query must never return a different season's schedule.
      if (route && !(route[1] === 'league' && req.query.season !== undefined))
        return res.json(await loadSecondary(route[1], Number(route[2])));
    } catch { /* Preserve the primary error when the secondary cannot verify the schedule. */ }
    // Older iOS clients globally disable schedules on LOCAL_REQUEST_BUDGET until UTC midnight.
    // Only the primary provider is out of requests when the fallback is installed.
    next(err.code === 'LOCAL_REQUEST_BUDGET' ? new ServiceError('PLAN_LIMIT', 429) : err);
  });
  app.use((err, _req, res, _next) => {
    const code = err instanceof ServiceError ? err.code : err.type === 'entity.too.large' ? 'BODY_TOO_LARGE' : err.type === 'entity.parse.failed' ? 'INVALID_JSON' : 'INTERNAL_ERROR';
    const status = err instanceof ServiceError ? err.status : err.type === 'entity.too.large' ? 413 : err.type === 'entity.parse.failed' ? 400 : 500;
    // An unknown AI quota reset must remain unknown at the HTTP boundary.
    if (status === 429 || status === 503) {
      const retry = Number(err.retryAfter);
      if (Number.isFinite(retry) && retry > 0) res.set('Retry-After', String(Math.ceil(retry)));
      else if (code !== 'AI_FREE_QUOTA_REACHED') res.set('Retry-After', '30');
    }
    res.status(status).json({ error: code });
  });
  return app;
}
module.exports = { createApp };
