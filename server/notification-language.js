'use strict';
const { name }=require('./football-names');
function fixtureLabels(f,language) {
  return { home:name('club',f.teams.home,language), away:name('club',f.teams.away,language), league:name('league',f.league,language) };
}
function eventText(event, f, language='ar') {
  const en=language==='en', {home,away,league}=fixtureLabels(f,language);
  const words=en ? {kickoff:'Kick-off',ht:'Half-time',second:'Second half',ft:'Full-time',goal:'Goal',red:'Red card'} :
    {kickoff:'انطلاق المباراة',ht:'الاستراحة',second:'الشوط الثاني',ft:'نهاية المباراة',goal:'هدف',red:'بطاقة حمراء'};
  if (!words[event.type]) return en && event.english ? event.english : {title:event.title,body:event.body};
  const score=(f.goals.home ?? '–')+'–'+(f.goals.away ?? '–');
  const actor=event.source;
  const minute=actor?.time?.elapsed==null ? '' : ' '+actor.time.elapsed+(actor.time.extra?'+'+actor.time.extra:'')+'′';
  const title=words[event.type]+minute+' · '+home+' '+(event.type==='kickoff'?'×':score)+' '+away;
  if (!actor) return {title,body:league};
  const detail=actor.detail==='Own Goal' ? (en?'Own goal':'هدف عكسي') : actor.detail==='Penalty' ? (en?'Penalty':'ركلة جزاء') : '';
  return {title,body:[name('player',actor.player,language),name('club',actor.team,language),detail].filter(Boolean).join(' · ')};
}
function lastEventText(e,language='ar') {
  if (!e) return null;
  const en=language==='en', missed=/missed penalty/i.test(e.detail || '');
  const kind=e.type==='Goal' ? (missed ? (en?'Missed penalty':'ركلة جزاء ضائعة') : (en?'Goal':'هدف')) :
    (/red/i.test(e.detail || '') ? (en?'Red card':'بطاقة حمراء') : /yellow/i.test(e.detail || '') ? (en?'Yellow card':'بطاقة صفراء') : (en?'Card':'بطاقة'));
  return [kind,name('player',e.player,language) || name('club',e.team,language),e.time?.elapsed!=null ? e.time.elapsed+(e.time.extra?'+'+e.time.extra:'')+'′':''].filter(Boolean).join(' · ');
}
// Translate the structured FPL status only when the complete published template matches.
function premierNews(raw) {
  const template=/^([a-z ]+?)\s*[-–]\s*(\d{1,3})% chance of playing\.?$/i.exec(raw);
  if (!template || Number(template[2])>100) return undefined;
  const terms={'muscle injury':'إصابة عضلية','hamstring injury':'إصابة في العضلة الخلفية','knee injury':'إصابة في الركبة','ankle injury':'إصابة في الكاحل','knock':'كدمة','illness':'وعكة صحية','groin injury':'إصابة في العضلة الضامة','thigh injury':'إصابة في الفخذ','calf injury':'إصابة في عضلة الساق','foot injury':'إصابة في القدم','back injury':'إصابة في الظهر','shoulder injury':'إصابة في الكتف','lack of match fitness':'نقص الجاهزية البدنية'};
  const reason=terms[template[1].trim().toLowerCase()];
  return reason ? reason+' · احتمال المشاركة '+template[2]+'٪' : undefined;
}
module.exports={eventText,lastEventText,fixtureLabels,premierNews};
