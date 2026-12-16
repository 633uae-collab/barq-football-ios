'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');

function setup() {
  let now=0, calls=0;
  const mod={exports:{}};
  const cachedJSON=async (url,age)=>{
    if(url.includes('espn.com')) return {id:10,displayName:'Example',dateOfBirth:'2000-01-01'};
    if(age !== undefined) assert.equal(age,300000);
    if(url.includes('commons.wikimedia.org')) return {query:{pages:{1:{title:'File:One.jpg',imageinfo:[{
      thumburl:'https://upload.wikimedia.org/One.jpg',descriptionurl:'https://commons.wikimedia.org/wiki/File:One.jpg',
      extmetadata:{LicenseShortName:{value:'CC0'},Artist:{value:'Example'}}
    }]}}}};
    calls++;
    const row=(person,photo)=>({id:{value:'10'},person:{value:person},photo:{value:photo}});
    const valid=row('A','https://example.org/One.jpg');
    if(now>=300000) return {results:{bindings:[valid]}};
    const named=new URL(url).searchParams.get('query').includes('?birth');
    return {results:{bindings:named ? [valid,row('A','bad'),row('B','https://example.org/Two.jpg')] : []}};
  };
  vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../player-portrait.js'),'utf8'),{
    module:mod,require:()=>({cachedJSON,ServiceError:Error}),URL,URLSearchParams,setTimeout,Date:{now:()=>now}
  });
  return {get:()=>mod.exports.playerPortrait(4000000010),advance:n=>now+=n,calls:()=>calls};
}
test('ambiguous identity stays hidden despite malformed photo, then recovers after short negative TTL',async()=>{
  const fixture=setup();
  assert.equal(await fixture.get(),undefined);
  assert.equal(fixture.calls(),2);
  fixture.advance(299999);
  assert.equal(await fixture.get(),undefined);
  assert.equal(fixture.calls(),2);
  fixture.advance(1);
  const [a,b]=await Promise.all([fixture.get(),fixture.get()]);
  assert.equal(a.url,'https://upload.wikimedia.org/One.jpg');
  assert.equal(b,a);
  fixture.advance(3600000);
  assert.equal(await fixture.get(),a);
  assert.equal(fixture.calls(),3);
});
