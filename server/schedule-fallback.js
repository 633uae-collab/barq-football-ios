'use strict';

const { ServiceError } = require('./provider');
const profiles = require('./player-profile');
const { assignClips, crossProviderClips } = require('./event-clips');
const {portraitIndex, officialPlayer, officialPhoto} = require('./premier-portraits');
const identities = require('./schedule-identities.json');
const OFFSET = 4_000_000_000;
const base = 'https://site.api.espn.com/apis/site/v2/sports/soccer/';
const unavailable = () => new ServiceError('SCHEDULE_UNAVAILABLE', 503);
const dubaiDay = ms => new Date(ms + 4 * 3600000).toISOString().slice(0, 10);
const shiftDay = (day, offset) => new Date(Date.parse(day) + offset * 86400000).toISOString().slice(0, 10);
const reverseTeams = new Map(Object.entries(identities.teams).map(([external, local]) => [local, external]));
const leagueById = new Map(Object.values(identities.leagues).map(([id, slug, name]) => [id, { id, slug, name }]));
// Keep previously shipped fixture links consistent across both provider namespaces.
const knownMatches = [
  {external: 401878750, id: 1557489, home: 55, away: 42, league: 39, day: '2026-12-02'},
  {external: 401879246, id: 1557453, home: 40, away: 42, league: 39, day: '2026-11-01'}
];
const sortTime = (a, b) => a.ts - b.ts || a.id - b.id;
const finalStatus = new Set(['FT', 'AET', 'PEN', 'AWD']);
function externalId(raw) {
  const n = Number(raw);
  return Number.isSafeInteger(n) && n > 0 && n < 1e9 ? n : null;
}
function team(raw) {
  const id = externalId(raw?.id);
  if (!id || !raw.displayName) return null;
  return { id: identities.teams[id] || OFFSET + id, name: raw.displayName,
    logo: raw.logo || raw.logos?.[0]?.href };
}
function statusCode(s) {
  const name = s.type?.name || '';
  if (/POSTPON/.test(name)) return 'PST';
  if (/CANCEL/.test(name)) return 'CANC';
  if (/ABANDON/.test(name)) return 'ABD';
  if (/SUSPEND/.test(name)) return 'SUSP';
  if (/HALFTIME|HALF_TIME/.test(name)) return 'HT';
  if (s.type?.state === 'pre') return 'NS';
  if (s.type?.state === 'post') return /PEN|SHOOTOUT/.test(name) ? 'PEN' : /EXTRA/.test(name) ? 'AET' : 'FT';
  if (s.type?.state === 'in') return s.period > 4 ? 'P' : s.period > 2 ? 'ET' : ({ 1: '1H', 2: '2H' }[s.period] || 'LIVE');
  return null;
}
function fixture(event) {
  const c = event?.competitions?.[0];
  const id = externalId(event?.id);
  const leagueId = externalId(event?.league?.id || /~l:(\d+)~/.exec(event?.uid || '')?.[1]);
  if (!c || !id || !leagueId) return null;
  const at = Date.parse(event.date || c.date);
  const teams = c.competitors || [];
  const home = teams.find(t => t.homeAway === 'home'), away = teams.find(t => t.homeAway === 'away');
  const homeRef = team(home?.team), awayRef = team(away?.team);
  const status = c.status || event.status || {}, short = statusCode(status);
  const league = identities.leagues[leagueId];
  const name = event.league?.name || league?.[2] || c.altGameNote;
  if (!name || !homeRef || !awayRef || !short || !Number.isFinite(at)) return null;
  const score = ({ score }) => {
    const n = typeof score === 'object' ? score?.value : score;
    return status.type?.state !== 'pre' && /^\d+$/.test(String(n)) ? Number(n) : null;
  };
  const match = { id: OFFSET + id, date: new Date(at).toISOString(), ts: at / 1000,
    status: { short, long: status.type.description }, venue: c.venue?.fullName,
    league: { id: league?.[0] || OFFSET + leagueId, name, season: Number.isInteger(event.season?.year) ? event.season.year : undefined,
      logo: event.league?.logos?.[0]?.href || (league && 'https://media.api-sports.io/football/leagues/' + league[0] + '.png') },
    home: homeRef, away: awayRef, goals: { home: score(home), away: score(away) } };
  if (status.type.state === 'in' && Number.isFinite(status.clock)) match.status.elapsed = Math.floor(status.clock / 60);
  const canonical = knownMatches.find(k => k.external === id && k.home === match.home.id && k.away === match.away.id &&
    k.league === match.league.id && match.date.startsWith(k.day));
  if (canonical) match.id = canonical.id;
  return match;
}
function rows(body) {
  if (!Array.isArray(body?.events)) throw unavailable();
  const matches = body.events.map(fixture).filter(Boolean);
  if (body.events.length && !matches.length) throw unavailable();
  return matches;
}
function lists(matches) {
  const sorted = [...new Map(matches.map(m => [m.id, m])).values()].sort(sortTime);
  return { next: sorted.filter(m => !finalStatus.has(m.status.short)), last: sorted.filter(m => finalStatus.has(m.status.short)).reverse() };
}
// ESPN formationPlace is a tactical role number, not an index in a pitch row.
function lineupGrid(starters, formation) {
  const widths = [1, ...String(formation || '').split('-').map(Number)];
  const rows = new Map();
  if (!widths.every(n => Number.isInteger(n) && n > 0) ||
      widths.reduce((a, b) => a + b, 0) !== starters.length) return rows;
  const placed = starters.map(player => {
    const role = player.position?.name || '';
    const depth = /Goalkeeper/i.test(role) ? 0 : /Defender|Back|Sweeper/i.test(role) ? 1 :
      /Defensive Midfield/i.test(role) ? 2 : /Attacking Midfield/i.test(role) ? 4 :
      /Midfield/i.test(role) ? 3 : /Forward|Striker|Wing/i.test(role) ? 5 : undefined;
    const side = /Left/i.test(role) ? (/Cent(er|re)/i.test(role) ? -1 : -2) :
      /Right/i.test(role) ? (/Cent(er|re)/i.test(role) ? 1 : 2) : 0;
    return { player, depth, side };
  });
  if (placed.some(p => p.depth == null)) return rows;
  placed.sort((a, b) => a.depth - b.depth);
  let start = 0;
  for (const [row, width] of widths.entries()) {
    const end = start + width;
    if (placed[end] && placed[end].depth === placed[end - 1].depth) return new Map();
    const line = placed.slice(start, end).sort((a, b) => a.side - b.side);
    line.forEach((p, index) => {
      if (!line.some(other => other !== p && other.side === p.side))
        rows.set(p.player, (row + 1) + ':' + (index + 1));
    });
    start = end;
  }
  return rows;
}
function details(body, expected, now) {
  const m = fixture(body.header);
  if (!m || (m.id !== expected && !(expected >= OFFSET && Number(body.header?.id) === expected - OFFSET))) throw unavailable();
  m.id = expected;
  m.venue ||= body.gameInfo?.venue?.fullName;
  m.referee = body.gameInfo?.officials?.find(o => /^referee$/i.test(o.position?.name || ''))?.displayName;
  const broadcasts = body.header?.competitions?.[0]?.broadcasts || [];
  m.broadcast = [...new Set(broadcasts.flatMap(b => b.names || [b.media?.shortName]).filter(Boolean))].join(' · ') || undefined;
  const ref = raw => [m.home, m.away].find(t => t.id === (identities.teams[raw?.id] || OFFSET + Number(raw?.id)));
  const entries = [];
  for (const e of body.keyEvents || []) {
    const type=e.type?.type || '', label=e.type?.text || '';
    const description=[type,label,e.shortText].filter(Boolean).join(' ').toLowerCase();
    const penalty=/penalty/.test(description) || /converts? the penalty|from the penalty spot/i.test(e.text || '');
    const missed=penalty && /miss|saved|woodwork|off target/.test(description) && !e.scoringPlay;
    const kind=e.scoringPlay || missed ? 'Goal' : /var[-_ ]|video[-_ ]review/i.test(type) ? 'Var' : /card/.test(type) ? 'Card' : /substitution/.test(type) ? 'subst' : null;
    const side=ref(e.team),clock=/^(\d+)'?(?:\+(\d+))?/.exec(e.clock?.displayValue || '');
    if(!kind || !side || !clock) continue;
    const persons=(e.participants || []).map(p=>p.athlete).map(p=>p?.displayName ? {name:p.displayName,id:externalId(p.id)?OFFSET+Number(p.id):undefined}:undefined);
    const confirmed=(e.text || '').split(/assisted by /i)[1];
    const simplify=s=>String(s || '').normalize('NFD').replace(/\p{M}/gu,'').toLowerCase();
    const assist=persons[1] && (kind==='subst' || (kind==='Goal' && !penalty && confirmed && simplify(confirmed).startsWith(simplify(persons[1].name)))) ? persons[1]:undefined;
    const detail=missed?'Missed Penalty':kind==='Goal' && penalty?'Penalty':label;
    const event = {type:kind,detail,team:side,time:{elapsed:+clock[1],extra:clock[2]?+clock[2]:undefined},player:persons[0],assist};
    entries.push({play:e,event});
  }
  assignClips(entries,body.videos,now);
  const events = entries.map(entry => entry.event);
  const lineups = [];
  for (const r of body.rosters || []) {
    const side = ref(r.team), players = (r.roster || []).filter(p => p.athlete?.displayName);
    const format = p => ({ player: { name: p.athlete.displayName,
      id: externalId(p.athlete.id) ? OFFSET + Number(p.athlete.id) : undefined,
      photo: externalId(p.athlete.id) ? (p.athlete.headshot?.href || p.media?.headshot?.href) : undefined,
      number: /^\d+$/.test(p.jersey) ? +p.jersey : undefined,
      pos: p.position?.abbreviation, matchStats: p.stats?.length ? profiles.values(p.stats) : undefined } });
    const starters = players.filter(p => p.starter === true);
    const grid = lineupGrid(starters, r.formation);
    const manager = r.headCoach || r.coach || r.coaches?.find(c => c.isHeadCoach === true);
    const coachName = manager?.displayName || manager?.fullName;
    const coach = coachName ? { name: coachName, id: externalId(manager.id) ? OFFSET + Number(manager.id) : undefined,
      photo: manager.headshot?.href } : undefined;
    if (side && starters.length === 11) lineups.push({ team: side, formation: r.formation, coach,
      status: r.confirmed === false ? 'expected' : (r.confirmed === true || m.status.short !== 'NS' ? 'official' : undefined),
      startXI: starters.map(p => {
        const entry = format(p);
        entry.player.grid = grid.get(p);
        return entry;
      }), substitutes: players.filter(p => p.starter === false).map(format) });
  }
  const statistics = (body.boxscore?.teams || []).filter(r => ref(r.team) && r.statistics?.length).map(r => ({
    team: ref(r.team), statistics: r.statistics.filter(s => s.label && s.displayValue != null).map(s => ({ type: s.label, value: s.displayValue }))
  }));
  return { match: m, events, lineups, statistics };
}
class ScheduleFallback {
  constructor({ fetchImpl = fetch, now = Date.now, premierPortraits = false } = {}) {
    this.fetch = fetchImpl; this.now = now; this.premierPortraits = premierPortraits; this.cache = new Map(); this.pending = new Map();
  }
  async cached(key, ttl, load) {
    const entry = this.cache.get(key);
    if (entry && entry.at + ttl > this.now()) return entry.value;
    if (this.pending.has(key)) return this.pending.get(key);
    if (this.pending.size >= 40) throw unavailable();
    const request = load().then(value => {
      this.cache.delete(key);
      this.cache.set(key, { value, at: this.now() });
      if (this.cache.size > 72) this.cache.delete(this.cache.keys().next().value);
      return value;
    }).finally(() => this.pending.delete(key));
    this.pending.set(key, request);
    return request;
  }
  async read(path, endpoint = base) {
    const response = await this.fetch(endpoint + path, { signal: AbortSignal.timeout(10500), redirect: 'error',
      headers: { accept: 'application/json' } });
    if (!response.ok) { await response.body?.cancel(); throw unavailable(); }
    return response.json();
  }
  meta() { return { source: 'ESPN', fetchedAt: this.now(), stale: false }; }
  board(slug, day) {
    return this.cached('board/' + slug + '/' + day, 45000, async () => {
      const body = await this.read(slug + '/scoreboard?dates=' + day.replaceAll('-', '') + '&limit=250');
      return { matches: rows(body), calendar: (body.leagues?.[0]?.calendar || []).filter(d => typeof d === 'string').map(d => d.slice(0, 10)) };
    });
  }
  async fixtures(day) {
    const boards = await Promise.all([shiftDay(day, -1), day].map(d => this.board('all', d)));
    const unique = new Map(boards.flatMap(b => b.matches).filter(m => dubaiDay(m.ts * 1000) === day).map(m => [m.id, m]));
    return { date: day, fixtures: [...unique.values()].sort(sortTime), ...this.meta() };
  }
  async team(id) {
    const external = reverseTeams.get(id) || externalId(id - OFFSET);
    if (!external) throw unavailable();
    return this.cached('team/' + id, 60000, async () => {
      const path = 'all/teams/' + external + '/schedule';
      const responses = await Promise.allSettled([path + '?fixture=true', path].map(async url => {
        const data = await this.read(url);
        const club = team(data?.team);
        if (club?.id !== id) throw unavailable();
        return { club, matches: rows(data) };
      }));
      const boards = responses.map(r => r.status === 'fulfilled' ? r.value : null);
      const club = boards.find(Boolean)?.club;
      if (!club) throw unavailable();
      const missing = ['next', 'last'].filter((key, i) => !boards[i]);
      const filtered = boards.filter(Boolean).flatMap(b => b.matches).filter(m => m.home.id === id || m.away.id === id);
      const { next, last } = lists(filtered);
      let squad;
      const competition = filtered.map(f => f.league).find(l => leagueById.has(l.id) && l.season);
      if (competition) {
        try {
          const roster = await this.roster(leagueById.get(competition.id).slug, external, competition.season);
          if (team(roster.team)?.id === id && roster.season?.year === competition.season && Array.isArray(roster.athletes)) {
            squad = roster.athletes.filter(a => externalId(a.id) && a.displayName).map(a => ({
              id: OFFSET + Number(a.id), name: a.displayName, photo: a.headshot?.href, age: a.age,
              number: /^\d+$/.test(a.jersey) ? Number(a.jersey) : undefined, pos: a.position?.displayName
            }));
          }
        } catch { missing.push('squad'); }
      }
      return { team: club, next: next.slice(0, 10), last: last.slice(0, 10), squad,
        squadLeague: squad ? competition : undefined, missing,
        unpublished: ['transfers', ...(!squad && !missing.includes('squad') ? ['squad'] : [])], ...this.meta() };
    });
  }
  async league(id, day) {
    const league = leagueById.get(id);
    if (!league) {
      if (!externalId(id - OFFSET)) throw unavailable();
      const days = [-1, 0, 1, 2].map(offset => shiftDay(day, offset));
      const daily = await Promise.all(days.map(d => this.fixtures(d)));
      const matches = daily.flatMap(d => d.fixtures).filter(m => m.league.id === id);
      if (!matches.length) throw unavailable();
      return { league: matches[0].league, ...lists(matches), coverage: { from: days[0], to: days.at(-1) }, ...this.meta() };
    }
    return this.cached('league/' + id + '/' + day, 60000, async () => {
      const first = await this.board(league.slug, day);
      const dates = [...new Set(first.calendar)].sort();
      const adjacent = [...dates.filter(d => d < day).slice(-3), ...dates.filter(d => d > day).slice(0, 3)];
      const boards = [first, ...await Promise.all(adjacent.map(d => this.board(league.slug, d)))];
      const all = boards.flatMap(b => b.matches).filter(m => m.league.id === id);
      if (!all.length && !dates.length) throw unavailable();
      return { league: { id, name: league.name }, ...lists(all), ...this.meta() };
    });
  }
  async portraits(leagueId, season) {
    if (!this.premierPortraits || leagueId !== 39 || !season) return;
    try {
      return await this.cached('portraits/' + season,3600000,async()=>{
        const response=await this.fetch('https://fantasy.premierleague.com/api/bootstrap-static/',{
          redirect:'error',signal:AbortSignal.timeout(12000)
        });
        if(!response.ok) { await response.body?.cancel(); throw unavailable(); }
        return portraitIndex(await response.json(),season);
      });
    } catch { return new Map(); }
  }
  roster(slug, club, season) {
    return this.cached('roster/'+slug+'/'+club+'/'+season,3600000, async () => {
      const [squad, photos] = await Promise.all([
        this.read(slug+'/teams/'+club+'/roster?enable=stats&season='+season),
        this.portraits(slug === 'eng.1' ? 39 : null, season)
      ]);
      for (const player of squad.athletes || []) {
        const official=officialPlayer(photos,squad.team?.displayName,player.displayName);
        if(official) {
          player.fotiqAdvanced=official.advanced;
          if(!player.headshot?.href) player.headshot={href:official.photo};
        }
      }
      return squad;
    });
  }
  currentSeason(id) {
    const league = leagueById.get(id);
    if (!league) throw unavailable();
    return this.cached('season/'+id,3600000,async () => {
      const data=await this.read(league.slug+'/scoreboard');
      const meta=data.leagues?.find(l=>identities.leagues[l.id]?.[0]===id);
      if (!Number.isInteger(meta?.season?.year)) throw unavailable();
      return meta.season.year;
    });
  }
  catalog() {
    const leagues=[...leagueById.values()].map(({id,name})=>({id,name,logo:'https://media.api-sports.io/football/leagues/'+id+'.png'}));
    return {total:leagues.length,leagues,order:leagues.map(l=>l.id),...this.meta()};
  }
  async search(query) {
    return this.cached('search/'+query,300000,async () => {
      const raw=await this.read(encodeURIComponent(query)+'&limit=20&sport=soccer','https://site.web.api.espn.com/apis/search/v2?query=');
      if (!Array.isArray(raw.results)) throw unavailable();
      const teams=[],players=[];
      for (const group of raw.results) for (const item of group.contents || []) {
        const m=/^s:600~(?:l:\d+~)?([at]):(\d+)$/.exec(item.uid || '');
        if (!m || !item.displayName) continue;
        const ref={id:m[2],displayName:item.displayName,logo:item.image?.default};
        if (m[1]==='t' && group.type==='team') teams.push(team(ref));
        if (m[1]==='a' && group.type==='player') players.push({id:OFFSET+Number(m[2]),name:item.displayName,photo:item.image?.default});
      }
      const leagues=this.catalog().leagues.filter(l=>l.name.toLowerCase().includes(query.toLowerCase()));
      return {teams:teams.filter(Boolean),players,leagues,matches:[],...this.meta()};
    });
  }
  player(id,context) { return profiles.playerProfile(this,id,context,{leagueById,reverseTeams,team}); }
  async recent(id, league, season) {
    const comp=leagueById.get(league);
    if (!comp || id<=OFFSET) throw unavailable();
    return this.cached('recent/'+id+'/'+league+'/'+season,900000,async () => {
      const data=await this.read(comp.slug+'/athletes/'+(id-OFFSET)+'/gamelog?season='+season,'https://site.web.api.espn.com/apis/common/v3/sports/soccer/');
      if (!data.filters?.some(f=>f.name==='season' && Number(f.value)===season)) throw unavailable();
      return profiles.recentGames(data);
    });
  }
  async leaders(teamId, leagueId, season) {
    const league = leagueById.get(leagueId), external = reverseTeams.get(teamId) || externalId(teamId - OFFSET);
    if (!league || !external) throw unavailable();
    return this.cached(`leaders/${teamId}/${leagueId}/${season}`, 3600000, async () => {
      const body = await this.roster(league.slug,external,season);
      if (team(body.team)?.id !== teamId || body.season?.year !== season || !Array.isArray(body.athletes)) throw unavailable();
      const leaders = {};
      for (const athlete of body.athletes) {
        const position = { F: 'attack', M: 'midfield', D: 'defence' }[athlete.position?.abbreviation];
        const id = externalId(athlete.id);
        if (!position || !id || !athlete.displayName) continue;
        const stats = (athlete.statistics?.splits?.categories || []).flatMap(c => c.stats || []);
        const value = name => stats.find(s => s.name === name && Number.isFinite(s.value))?.value;
        const apps = value('appearances');
        if (!(apps > 0)) continue;
        const candidate = { id: OFFSET + id, name: athlete.displayName, number: /^\d+$/.test(athlete.jersey) ? Number(athlete.jersey) : undefined, apps, goals: value('totalGoals'),
          assists: value('goalAssists'), rating: value('averageRating'),
          photo: athlete.headshot?.href };
        const score = p => position === 'attack' ? (p.goals ?? 0) : position === 'midfield' ? (p.assists ?? 0) : p.apps;
        const previous = leaders[position];
        if (!previous || score(candidate) > score(previous) || (score(candidate) === score(previous) && apps > previous.apps))
          leaders[position] = candidate;
      }
      return { team: teamId, league: leagueId, season, leaders, ...this.meta() };
    });
  }
  async topPlayers(leagueId, season, kind) {
    const league = leagueById.get(leagueId);
    if (!league) throw unavailable();
    const data = await this.cached('top/' + leagueId + '/' + season, 900000, () =>
      this.read(league.slug + '/statistics?season=' + season, 'https://site.web.api.espn.com/apis/site/v2/sports/soccer/'));
    if (data.league?.slug !== league.slug || data.season?.year !== season) throw unavailable();
    const category = data.stats?.find(r => r.name === (kind === 'topscorers' ? 'goalsLeaders' : 'assistsLeaders'));
    if (!Array.isArray(category?.leaders)) throw unavailable();
    return {players: category.leaders.flatMap(({athlete}) => externalId(athlete?.id) && athlete.displayName
      ? [{id: OFFSET + Number(athlete.id), name: athlete.displayName, photo: athlete.headshot?.href,
          team: team(athlete.team), ...profiles.values(athlete.statistics || [])}] : []), ...this.meta()};
  }
  async standings(leagueId, season) {
    const league = leagueById.get(leagueId);
    if (!league) throw unavailable();
    return this.cached(`standings/${leagueId}/${season}`, 900000, async () => {
      const body = await this.read(`${league.slug}/standings?season=${season}`, 'https://site.api.espn.com/apis/v2/sports/soccer/');
      const external = /~l:(\d+)$/.exec(body.uid || '')?.[1];
      if (identities.leagues[external]?.[0] !== leagueId || body.season?.year !== season) throw unavailable();
      const groups = (body.children || []).map(group => (group.standings?.entries || []).flatMap(entry => {
        const value = name => entry.stats?.find(s => s.name === name && Number.isFinite(s.value))?.value;
        const club = team(entry.team), rank = value('rank'), points = value('points');
        if (!club || !Number.isInteger(rank) || !Number.isInteger(points)) return [];
        return [{ team: club, rank, points, group: group.name, goalsDiff: value('pointDifferential'),
          all: { played: value('gamesPlayed'), goals: { for: value('pointsFor'), against: value('pointsAgainst') } } }];
      })).filter(group => group.length);
      return { league: { id: leagueId, name: league.name, season }, groups, ...this.meta() };
    });
  }
  async primaryClips(match, events) {
    const league = leagueById.get(match.league.id);
    if (!league || !events.length) return [];
    const key = ['clip-game',match.id,match.ts,match.home.id,match.away.id].join('/');
    const external = await this.cached(key, 300000, async () => {
      const day = new Date(match.ts * 1000).toISOString().slice(0,10);
      const {matches} = await this.board(league.slug, day);
      const candidates = matches.filter(other => other.league.id === match.league.id && other.ts === match.ts &&
        other.home.id === match.home.id && other.away.id === match.away.id);
      return candidates.length === 1 ? candidates[0].id : null;
    });
    if (!external) return [];
    const other = await this.match(external);
    if (other.match.ts !== match.ts || other.match.home.id !== match.home.id || other.match.away.id !== match.away.id) return [];
    return crossProviderClips(events,other.events);
  }
  async match(id) {
    const external = knownMatches.find(k => k.id === id)?.external || externalId(id - OFFSET);
    if (!external) throw unavailable();
    return this.cached('match/' + id, 30000, async () => {
      const summary = details(await this.read('all/summary?event=' + external), id, this.now());
      const photos = await this.portraits(summary.match.league.id, summary.match.league.season);
      for (const side of summary.lineups) for (const {player} of [...side.startXI, ...side.substitutes]) {
        player.photo ||= officialPhoto(photos, side.team.name, player.name);
      }
      return {...summary, ...this.meta()};
    });
  }
}
module.exports = { ScheduleFallback, OFFSET };
