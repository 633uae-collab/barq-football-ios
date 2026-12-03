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
test('advanced counters require the exact team, year, competition, player and matching totals',()=>{
  const {detailedCounts}=require('../player-season-stats');
  const path='cup/seasons/2026/types/1/teams/8/athletes/1/statistics/0';
  const stats=Object.entries({minutes:180,appearances:2,totalPasses:80,passPct:0.825,penaltyKicksMissed:0,avgRatingFromDataFeed:0,totalGoals:2}).map(([name,value])=>({name,value}));
  const data={$ref:'http://sports.core.api.espn.com/v2/sports/soccer/leagues/'+path,splits:{categories:[{stats}]}};
  const result=detailedCounts(data,path,{goals:2});
  assert.equal(result.minutes,180);assert.equal(result.apps,2);assert.equal(result.accuracy,'82.5');
  assert.equal(result.penaltyMissed,0);assert.equal(result.rating,undefined);
  assert.deepEqual(detailedCounts(data,path,{goals:1}),{});
  assert.deepEqual(detailedCounts(data,path.replace('teams/8','teams/3'),{}),{});
});
test('portrait fallback retains creator, license and file page and rejects unverified hosts',()=>{
  const {portrait}=require('../player-portrait');
  const item={thumburl:'https://thumb.wikimedia.org/wikipedia/commons/photo.jpg',descriptionurl:'https://commons.wikimedia.org/wiki/File:Portrait.jpg',
    extmetadata:{Artist:{value:'<a>Original author</a>'},LicenseShortName:{value:'CC BY-SA 4.0'}}};
  assert.deepEqual(portrait({imageinfo:[item]}),{url:item.thumburl,page:item.descriptionurl,author:'Original author',license:'CC BY-SA 4.0'});
  assert.equal(portrait({imageinfo:[{...item,thumburl:'https://example.com/other.jpg'}]}),undefined);
});
