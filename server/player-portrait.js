'use strict';
const {cachedJSON} = require('./player-external');
const {ServiceError} = require('./provider');
const day = 86400000;
const missingTTL = 5 * 60 * 1000;
const cache = new Map(), waiting = new Map(), pending = new Map();
let running = false;
const plain = html => String(html || '').replace(/<[^>]*>/g,'').replace(/&amp;/g,'&').replace(/&quot;/g,'"').replace(/&#39;/g,"'").trim();
function portrait(page) {
  const image=page?.imageinfo?.[0], info=image?.extmetadata;
  const license=plain(info?.LicenseShortName?.value), author=plain(info?.Artist?.value);
  if (!/^(?:CC BY(?:-SA)? [1-4]\.0|CC0(?: 1\.0)?|Public domain)$/i.test(license) || !author || author.length>350) return;
  let thumb, source;
  try { thumb=new URL(image.thumburl); source=new URL(image.descriptionurl); } catch { return; }
  if (thumb.protocol!=='https:' || !['upload.wikimedia.org','thumb.wikimedia.org'].includes(thumb.hostname) ||
      source.origin!=='https://commons.wikimedia.org' || !source.pathname.startsWith('/wiki/File:')) return;
  thumb.search='';
  return {url:thumb.href,page:source.href,author,license};
}
async function resolve(ids) {
  const query='SELECT ?id ?person ?photo WHERE { VALUES ?id { '+ids.map(n=>'"'+n+'"').join(' ')+' } ?person wdt:P3681 ?id; wdt:P18 ?photo. }';
  const wd=await cachedJSON('https://query.wikidata.org/sparql?'+new URLSearchParams({query,format:'json'}),missingTTL);
  const byID=new Map();
  for (const row of wd.results?.bindings || []) {
    const id=Number(row.id?.value);
    if (!ids.includes(id) || !row.person?.value || !row.photo?.value) continue;
    let filename;
    try { filename=decodeURIComponent(new URL(row.photo.value).pathname.split('/').pop()).replaceAll('_',' '); } catch { continue; }
    if (!filename || filename.includes('|')) continue;
    const old=byID.get(id);
    if (old===undefined) byID.set(id,{person:row.person.value,title:'File:'+filename});
    else if (old?.person!==row.person.value) byID.set(id,null);
  }
  // Some players do not have an ESPN identifier on Wikidata. Match only an exact
  // registered name AND date of birth, and require a unique footballer.
  const missing=ids.filter(id=>!byID.has(id));
  const candidates=[];
  for (let i=0;i<missing.length;i+=4) {
    const bios=await Promise.allSettled(missing.slice(i,i+4).map(async id=>{
      const bio=await cachedJSON('https://sports.core.api.espn.com/v2/sports/soccer/athletes/'+id);
      const date=bio.dateOfBirth?.slice(0,10);
      if (Number(bio.id)!==id || !/^\d{4}-\d\d-\d\d$/.test(date || '')) return [];
      const names=[...new Set([bio.displayName,bio.fullName].filter(n=>typeof n==='string' && n.trim() && n.length<=120))];
      return names.flatMap(name=>['en','es'].map(lang=>'("'+id+'" '+JSON.stringify(name)+'@'+lang+' "'+date+'")'));
    }));
    for (const part of bios) candidates.push(...(part.value || []));
  }
  if (candidates.length) {
    const namesQuery='SELECT DISTINCT ?id ?person ?photo WHERE { VALUES (?id ?name ?birth) { '+candidates.join(' ')+
      ' } ?person rdfs:label ?name; wdt:P106 wd:Q937857; wdt:P569 ?dob. FILTER(SUBSTR(STR(?dob),1,10)=?birth) '+
      'FILTER NOT EXISTS {?person wdt:P3681 ?other FILTER(?other != ?id)} OPTIONAL {?person wdt:P18 ?photo} }';
    try {
      const named=await cachedJSON('https://query.wikidata.org/sparql?'+new URLSearchParams({query:namesQuery,format:'json'}),missingTTL);
      for (const row of named.results?.bindings || []) {
        const id=Number(row.id?.value), person=row.person?.value;
        if (!missing.includes(id) || !person) continue;
        const prior=byID.get(id);
        if (prior===null || (prior && prior.person!==person)) { byID.set(id,null);continue; }
        let title;
        if (row.photo?.value) {
          try {
            const file=decodeURIComponent(new URL(row.photo.value).pathname.split('/').pop()).replaceAll('_',' ');
            if (file && !file.includes('|')) title='File:'+file;
          } catch { /* Still count this identity when checking for ambiguous names. */ }
        }
        if (!prior || (!prior.title && title)) byID.set(id,{person,title});
      }
    } catch { /* Keep portraits already tied to a registered identifier. */ }
  }
  const titles=[...new Set([...byID.values()].filter(x=>x?.title && !x.title.includes('|')).map(x=>x.title))];
  if (!titles.length) return new Map();
  const data=await cachedJSON('https://commons.wikimedia.org/w/api.php?'+new URLSearchParams({
    action:'query',format:'json',prop:'imageinfo',titles:titles.join('|'),iiprop:'url|extmetadata',iiurlwidth:'250'
  }),missingTTL);
  const assets=new Map(Object.values(data.query?.pages || {}).map(p=>[p.title,portrait(p)]));
  for (const row of data.query?.normalized || []) if (assets.has(row.to)) assets.set(row.from,assets.get(row.to));
  return new Map([...byID].map(([id,item])=>[id,assets.get(item?.title)]));
}
async function flush() {
  try {
    while (waiting.size) {
      const batch=[...waiting].slice(0,20);
      for (const [id] of batch) waiting.delete(id);
      try {
        const images=await resolve(batch.map(([id])=>id));
        for (const [id,task] of batch) {
          const image=images.get(id);
          cache.set(id,{image,at:Date.now()});
          if (cache.size>3000) cache.delete(cache.keys().next().value);
          task.resolve(image);
        }
      } catch { for (const [,task] of batch) task.reject(new ServiceError('PLAYER_PROVIDER_UNAVAILABLE')); }
      finally { for (const [id] of batch) pending.delete(id); }
    }
  } finally { running=false; }
}
function playerPortrait(id) {
  const n=id-4e9;
  if (!Number.isSafeInteger(n) || n<=0 || n>=1e9) return;
  const old=cache.get(n);
  if (old && Date.now()-old.at < (old.image ? day : missingTTL)) return old.image;
  if (pending.has(n)) return pending.get(n);
  if (pending.size>=120) throw new ServiceError('PLAYER_PROVIDER_UNAVAILABLE');
  const task=new Promise((resolve,reject)=>waiting.set(n,{resolve,reject}));
  pending.set(n,task);
  if (!running) { running=true;setTimeout(flush,60); }
  return task;
}
module.exports={playerPortrait,portrait};
