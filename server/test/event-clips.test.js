'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const {assignClips, crossProviderClips} = require('../event-clips');

const name = 'Raphinha';
const watch = 'https://www.espn.com/video/clip/_/id/50633942/raphinha-slots-goal-barcelona';
const video = () => ({
  id:50633942, headline:'Raphinha slots in the goal for Barcelona', description:"Raphinha scores in the 83'",
  tracking:{coverageType:'OnePlay'}, links:{web:{href:watch}},
});
const goals = () => [50,83,90].map((elapsed,index)=>({
  play:{id:String(index+10)}, event:{type:'Goal',detail:'Goal',team:{id:529},player:{name},time:{elapsed,extra:index===2?1:undefined}}
}));

test('a repeated scorer gets the clip only at the published minute; a general recap stays off the timeline',()=>{
  const plays=goals();
  assignClips(plays,[{...video(),description:''},{...video(),tracking:{coverageType:'Analysis'}}, video()]);
  assert.deepEqual(plays.filter(e=>e.event.clip).map(e=>e.event.time.elapsed),[83]);
  assert.equal(plays[1].event.clip.url,watch);
  const filtered=goals();
  assignClips(filtered,[{...video(),tracking:{coverageType:'Final Game Highlight'}}]);
  assert.ok(filtered.every(e=>!e.event.clip));
});
test('expired pages, future embargoes and unofficial destinations do not produce a play control',()=>{
  const plays=goals();
  assignClips(plays,[{...video(),timeRestrictions:{expirationDate:'2025-01-01'}},
    {...video(),timeRestrictions:{embargoDate:'2030-01-01'}},
    {...video(),links:{web:{href:watch.replace('www.espn.com','example.org')}}}],Date.UTC(2026,11,1));
  assert.ok(plays.every(e=>!e.event.clip));
});
test('cross-provider clips require the right player, team, decision and exact injury time',()=>{
  const original=goals(), other=goals();
  assignClips(other,[video()]);
  original[0].event.time.elapsed=83;
  original[0].event.team.id=1;
  original[2].event.time={elapsed:83,extra:1};
  let result=crossProviderClips(original.map(p=>p.event),other.map(p=>p.event));
  assert.equal(result.length,1);
  assert.equal(result[0].team.id,529);
  original[1].event.player.name='Pedri';
  assert.deepEqual(crossProviderClips(original.map(p=>p.event),other.map(p=>p.event)),[]);
});
