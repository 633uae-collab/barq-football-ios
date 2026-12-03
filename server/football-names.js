'use strict';
const { readFileSync } = require('node:fs');
const { gunzipSync } = require('node:zlib');
const { join } = require('node:path');
const key = s => s.normalize('NFKD').toLowerCase().replace(/[^\p{L}\p{N}]/gu,'').replace(/ى/g,'ي').replace(/ة/g,'ه');
let catalog;
function names() {
  if (catalog) return catalog;
  const ids = new Map(), lexical = new Map(), reverse = new Map(), verified = new Map();
  function put(map,k,v) { if (!map.has(k)) map.set(k,v); else if (map.get(k)!==v) map.set(k,null); }
  const rows=gunzipSync(readFileSync(join(__dirname,'catalog','football-names.tsv.gz'))).toString('utf8');
  for (const row of rows.trimEnd().split('\n')) {
    const [kind,id,en,ar]=row.split('\t');
    if (!ar || !en) continue;
    const ek=key(en), ak=key(ar);
    if (+id>0) { ids.set(kind+':'+id,{en,ar}); put(verified,ak,en); }
    put(lexical,kind+':'+ek,ar); put(reverse,ak,en);
  }
  return catalog={ids,lexical,reverse,verified};
}
function englishQuery(raw) {
  if (!/[ء-ي]/.test(raw)) return raw;
  const data=names(), k=key(raw);
  return data.verified.get(k) || data.reverse.get(k) || raw;
}
const sounds={sch:'ش',tch:'تش',sh:'ش',ph:'ف',kh:'خ',gh:'غ',ch:'تش',th:'ث',ck:'ك',qu:'ك',oo:'و',ee:'ي',ai:'اي',ng:'نغ',a:'ا',b:'ب',c:'ك',d:'د',e:'ي',f:'ف',g:'غ',h:'ه',i:'ي',j:'ج',k:'ك',l:'ل',m:'م',n:'ن',o:'و',p:'ب',q:'ق',r:'ر',s:'س',t:'ت',u:'و',v:'ف',w:'و',x:'كس',y:'ي',z:'ز'};
const matchSounds=new RegExp(Object.keys(sounds).join('|'),'g');
function name(kind, entity, lang) {
  const raw=typeof entity==='string' ? entity : entity?.name;
  if (!raw) return '';
  if (lang==='en') return englishQuery(raw);
  if (/[ء-ي]/.test(raw)) return raw;
  const data=names();
  return data.ids.get(kind+':'+entity?.id)?.ar || data.lexical.get(kind+':'+key(raw)) ||
    raw.normalize('NFKD').toLowerCase().replace(/\p{M}/gu,'').replace(matchSounds,s=>sounds[s]);
}
module.exports={name,englishQuery};

// Localize entity fields only. Scores, evidence keys, source citations and identity IDs stay intact.
function localizeEvidence(evidence,language) {
  const fields={team:'club',club:'club',opponent:'club',league:'league',coach:'coach',player:'player',profile:'player',creditedTeam:'club',playerIn:'player',playerOut:'player',goalAssist:'player',participants:'player',startingXI:'player',playerProfiles:'player',players:'player',scoringLeaders:'player'};
  function visit(value,kind,parentKey) {
    if (Array.isArray(value)) return value.map(item=>visit(item,kind,parentKey));
    if (!value || typeof value!=='object') return kind && typeof value==='string' ? name(kind,value,language) : value;
    return Object.fromEntries(Object.entries(value).map(([k,v])=>{
      if (k==='name' && kind && typeof v==='string') return [k,name(kind,value,language)];
      if (k==='sources' || k==='parameters') return [k,v];
      const teamSide=parentKey==='teams' && (k==='home' || k==='away');
      return [k,visit(v,teamSide?'club':fields[k],k)];
    }));
  }
  return visit(evidence);
}
module.exports.localizeEvidence=localizeEvidence;
