'use strict';

// Only public watch pages are returned. The publisher's player enforces availability.
function watchPage(video, now) {
  if (!video || video.tracking?.coverageType !== 'OnePlay') return;
  const opens = Date.parse(video.timeRestrictions?.embargoDate);
  const closes = Date.parse(video.timeRestrictions?.expirationDate);
  if (opens > now || closes <= now) return;
  let url;
  try { url = new URL(video.links?.web?.href); } catch { return; }
  const id = /^\/video\/clip\/_\/id\/(\d+)(?:\/|$)/.exec(url.pathname)?.[1];
  if (url.origin !== 'https://www.espn.com' || url.username || url.password || id !== String(video.id)) return;
  return {url:url.href, expiresAt:Number.isFinite(closes) ? closes / 1000 : undefined};
}
const plain = text => String(text || '').normalize('NFD').replace(/\p{M}/gu,'').toLowerCase().replace(/[’‘]/g,"'").trim();
function category(event) {
  const label = plain(event.detail);
  switch (plain(event.type)) {
  case 'goal': return /miss|saved/.test(label) ? 'missed' : /own/.test(label) ? 'own' : 'goal';
  case 'card': return /red/.test(label) ? 'red' : /yellow/.test(label) ? 'yellow' : '';
  default: return plain(event.type);
  }
}
function describes(action, kind) {
  switch (kind) {
  case 'goal': return /^(?:scores\b|gets on the scoresheet|finds the back of the net|slots in the goal|heads in\b|equalizes\b|converts (?:the |a )?penalty)/.test(action) && !/disallow|ruled out|overturn|own goal/.test(action);
  case 'missed': return /^(?:misses|fails to convert) (?:a |the |his )?penalty/.test(action);
  case 'red': return /^(?:sees red|sent off|is sent off|receives (?:a )?red card)/.test(action);
  case 'yellow': return /^(?:receives (?:a )?yellow card|gets booked|is booked)/.test(action);
  default: return false;
  }
}
function assignClips(entries, videos, now = Date.now()) {
  for (const video of videos || []) {
    const clip = watchPage(video,now);
    if (!clip) continue;
    const linked = entries.filter(({play}) => String(play.id) === String(video.playId ?? '') ||
      [play.video, ...(Array.isArray(play.videos) ? play.videos : [])].some(v => v && String(v.id) === String(video.id)));
    let matches = linked;
    if (!linked.length) {
      const captions = [video.headline,video.description,video.tracking?.trackingName?.match(/One-Play \((.+)\)/i)?.[1]].filter(Boolean).map(plain);
      const minutes = captions.flatMap(s => [...s.matchAll(/\b(\d{1,3})(?:\s*\+\s*(\d+))?\s*(?:'|′|(?:st|nd|rd|th)[- ]minute\b)/g)].map(m => [Number(m[1]),Number(m[2] || 0)]));
      matches = entries.filter(({event}) => {
        const name = plain(event.player?.name);
        if (!name || !captions.some(s => s.startsWith(name+' ') && describes(s.slice(name.length+1),category(event)))) return false;
        return minutes.every(([minute,extra]) => event.time.elapsed === minute && (event.time.extra || 0) === extra);
      });
    }
    if (matches.length === 1) matches[0].event.clip ??= clip;
  }
}
function crossProviderClips(primary, secondary) {
  const same = (a,b) => a.team.id === b.team.id && a.time.elapsed === b.time.elapsed &&
    (a.time.extra || 0) === (b.time.extra || 0) && category(a) === category(b) &&
    (category(a) !== 'var' || plain(a.detail) === plain(b.detail)) && sameName(a.player?.name,b.player?.name);
  return primary.flatMap(event => {
    const matches = secondary.filter(other => same(event,other));
    if (matches.length !== 1 || !matches[0].clip || primary.filter(p => same(p,matches[0])).length !== 1) return [];
    return [{...event, clip:matches[0].clip}];
  });
}
function sameName(left,right) {
  const a=plain(left), b=plain(right);
  if (!a || !b) return false;
  if (a === b) return true;
  const abbreviated=/^([a-z])\. (.+)$/.exec(a);
  return Boolean(abbreviated && b.startsWith(abbreviated[1]) && b.endsWith(' '+abbreviated[2]));
}
module.exports = {assignClips, crossProviderClips};
