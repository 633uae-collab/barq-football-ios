'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {seasonRows} = require('../player-season-stats');
test('competition rows retain published zeros and separate starts, appearances, teams and years',async()=>{
  const stat = {teamId:'8',leagueId:'2',leagueSlug:'cup',displayName:'2026-27 Cup',stats:['2','0','-']};
  const info = {filters:[{name:'team',options:[{value:'8',displayValue:'Club',menu:{options:[{value:'2',displayValue:'Cup'}]}}]}],
    splits:[stat,{...stat,displayName:'2025-26 Cup',stats:['9','8','7']}],names:['starts','totalGoals','goalAssists']};
  const source = {cached:(_k,_t,load)=>load(),read:async path=>{if(path.endsWith('overview')) return {statistics:info}; throw Error('unavailable');}};
  const providers={leagueById:new Map([[10,{id:10,slug:'cup',name:'Cup'}]]),team:t=>({id:+t.id,name:t.displayName})};
  const [row]=await seasonRows(source,1,2026,'Forward',providers,[{team:{id:8},league:{id:10,season:2026},apps:5}]);
  assert.equal(row.starts,2); assert.equal(row.apps,5); assert.equal(row.goals,0); assert.equal(row.assists,undefined);
});
