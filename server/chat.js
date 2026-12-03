'use strict';
const { ServiceError } = require('./provider');
const { collectEvidence } = require('./chat-evidence');
function mountChat(app, { analyst, provider, schedules }) {
  // Global conservative budget: not bypassable with spoofed device/IP headers.
  // No shared administrator capability is shipped to the iOS client.
  let active = false, nextAt = 0, day = '', count = 0;
  app.post('/api/analyst/chat', async (req, res) => {
    if (!analyst.chatEnabled || !analyst.freePlanConfirmed || !analyst.key) throw new ServiceError('AI_CHAT_DISABLED');
    const { question, context = {}, history = [], language } = req.body || {};
    if (typeof question !== 'string' || !question.trim() || question.length > 1000 || !context || typeof context !== 'object') throw new ServiceError('INVALID_ANALYSIS_REQUEST', 400);
    if (language!==undefined && !['ar','en'].includes(language)) throw new ServiceError('INVALID_ANALYSIS_LANGUAGE',400);
    for (const key of Object.keys(context)) if (!['fixtureId', 'teamIds', 'playerIds'].includes(key)) throw new ServiceError('INVALID_ANALYSIS_CONTEXT', 400);
    const validID = n => Number.isSafeInteger(n) && n > 0 && n < 1000000000;
    const externalID=n=>Number.isSafeInteger(n) && n>4e9 && n<5e9;
    const profileContext=schedules && Array.isArray(context.playerIds) && context.playerIds.some(externalID);
    const supportedID=n=>validID(n) || (profileContext && externalID(n));
    if (context.fixtureId !== undefined && !supportedID(context.fixtureId)) throw new ServiceError('INVALID_ANALYSIS_CONTEXT', 400);
    for (const key of ['teamIds', 'playerIds']) if (context[key] !== undefined && (!Array.isArray(context[key]) || context[key].length > 2 || !context[key].every(supportedID))) throw new ServiceError('INVALID_ANALYSIS_CONTEXT', 400);
    if (!Array.isArray(history) || history.length > 8 || history.some(m =>
      !m || !['user', 'assistant'].includes(m.role) || typeof m.content !== 'string' || m.content.length > 1000 || Object.keys(m).some(k => !['role', 'content'].includes(k))) ||
      Buffer.byteLength(JSON.stringify(history)) > 18000) throw new ServiceError('INVALID_ANALYSIS_HISTORY', 400);
    const now = analyst.now(), today = new Date(now).toISOString().slice(0,10);
    if (day !== today) { day = today; count = 0; }
    if (active) throw new ServiceError('AI_BUSY', 429);
    if (count >= 20 || now < nextAt || now < analyst.blockedUntil) {
      const e = new ServiceError('AI_FREE_QUOTA_REACHED', 429);
      // Local spacing is not evidence of the provider's unknown reset time.
      const unknownProviderReset = now < analyst.blockedUntil && !analyst.quotaResetKnown;
      if (!unknownProviderReset && (count >= 20 || now < nextAt || analyst.quotaResetKnown)) e.retryAfter = count >= 20 ? Math.ceil((Date.parse(today) + 86400000-now)/1000) : Math.max(1, Math.ceil((Math.max(nextAt, analyst.blockedUntil)-now)/1000));
      throw e;
    }
    active = true; count++; nextAt = now + 65000;
    try {
      const evidence = profileContext ? await playerEvidence(provider,schedules,question.trim(),context,history) : await collectEvidence(provider, question.trim(), context, history);
      const result = await analyst.answer(question.trim(), evidence, history, language);
      // Do not expose account quota, usage, prompts, or internal capabilities to clients.
      res.json({ answer: result.answer, model: result.model, fetchedAt: evidence.fetchedAt,
        generatedAt: result.generatedAt, sources: evidence.sources, missing: evidence.missing, context: evidence.followUpContext });
    } finally { active = false; }
  });
}
async function playerEvidence(provider,schedules,question,context,history) {
  const sources=[], missing=[], playerProfiles=[];
  for (const id of context.playerIds) {
    if (id<4e9) {
      const part=await collectEvidence(provider,question,{playerIds:[id]},history);
      playerProfiles.push(...(part.playerProfiles || [])); sources.push(...part.sources); missing.push(...part.missing);
      continue;
    }
    const response=await schedules.player(id,{});
    if (response.player?.id!==id || !response.player.name) throw new ServiceError('PLAYER_IDENTITY_UNCONFIRMED',404);
    const {name,age,position,number,nationality,team}=response.player;
    const row={playerId:id,profile:name,age,position,number,nationality,team:team?.name,season:response.season,statistics:response.stats};
    const league=response.stats?.[0]?.league?.id;
    if (league && response.season) {
      try { row.lastFiveAppearances=(await schedules.recent(id,league,response.season)).filter(x=>x.minutes>0).slice(0,5); }
      catch { missing.push('Recent appearances unavailable for '+name); }
    }
    sources.push({name:'ESPN',url:'https://www.espn.com/soccer/player/_/id/'+(id-4e9),fetchedAt:Date.now()});
    playerProfiles.push(row);
  }
  return {schema:'fotiq-player-evidence-v1',fetchedAt:Date.now(),events:[],sources,missing,playerProfiles,followUpContext:context};
}
module.exports = { mountChat };
