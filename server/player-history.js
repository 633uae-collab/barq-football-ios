'use strict';
const {cachedJSON}=require('./player-external');
const {ServiceError}=require('./provider');

// Wikidata CC0. Resolve only the exact registered ESPN identifier. Qualifier
// counts have the scope stated by Wikidata, often domestic league appearances.
async function wikidataHistory(id, section) {
  const number=id-4e9;
  if (!Number.isSafeInteger(number) || number<=0 || number>=1e9) throw new ServiceError('INVALID_ID',400);
  const select=section==='career' ?
    'SELECT ?team ?teamLabel ?start ?end ?apps ?goals ?national WHERE { ?person wdt:P3681 "'+number+'"; p:P54 ?st. ?st ps:P54 ?team. OPTIONAL {?st pq:P580 ?start} OPTIONAL {?st pq:P582 ?end} OPTIONAL {?st pq:P1350 ?apps} OPTIONAL {?st pq:P1351 ?goals} BIND(EXISTS {?team wdt:P31/wdt:P279* wd:Q6979593} AS ?national) SERVICE wikibase:label {bd:serviceParam wikibase:language "ar,en".} } LIMIT 90' :
    'SELECT ?award ?awardLabel ?date WHERE { ?person wdt:P3681 "'+number+'"; p:P166 ?st. ?st ps:P166 ?award; pq:P585 ?date. SERVICE wikibase:label {bd:serviceParam wikibase:language "ar,en".} } LIMIT 60';
  const data=await cachedJSON('https://query.wikidata.org/sparql?format=json&query='+encodeURIComponent(select));
  if (!Array.isArray(data.results?.bindings)) throw new ServiceError('PLAYER_PROVIDER_UNAVAILABLE');
  const rows=data.results.bindings;
  if(section==='career') return rows.filter(r=>r.teamLabel?.value && !/^Q\d+$/.test(r.teamLabel.value)).map(r=>{
    const years=[r.start,r.end].filter(Boolean).map(x=>Number(x.value.slice(0,4))).filter(Number.isInteger);
    const count=x=>x?.value && /^\d+$/.test(x.value) ? Number(x.value):undefined;
    return {team:{name:r.teamLabel.value},seasons:years,national:r.national?.value==='true',apps:count(r.apps),goals:count(r.goals),scope:'Wikidata'};
  });
  const groups=new Map();
  for(const r of rows) {
    if(!r.awardLabel?.value || !r.date?.value || /^Q\d+$/.test(r.awardLabel.value)) continue;
    const key=r.award.value;
    if (!groups.has(key)) groups.set(key,{name:r.awardLabel.value,individual:true,seasons:[]});
    const season=r.date.value.slice(0,4), seasons=groups.get(key).seasons;
    if (!seasons.includes(season)) seasons.push(season);
  }
  return [...groups.values()];
}
module.exports={wikidataHistory};
