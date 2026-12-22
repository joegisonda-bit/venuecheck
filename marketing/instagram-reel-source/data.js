// Pull real data from Hearth's index.html (same trick as scripts/build-seo.js).
const fs=require('fs'),path=require('path'),{chromium}=require('playwright');
(async()=>{const src=fs.readFileSync('/home/user/venuecheck/index.html','utf8');const END='\n}\n</script>';
const tmp=path.join(__dirname,'tmp-index.html');
fs.writeFileSync(tmp,src.replace(END,`
window.__D=(()=>{MQ={max:3000,beds:'1',place:'midtown',mins:'35',boros:[],pri:{safety:0,food:2,night:1,green:1,quiet:0,subway:1}};
 const r=HOODS.map(h=>scoreHood(h,{})).filter(x=>!x.out).sort((a,b)=>b.sc-a.sc).slice(0,10)
  .map(x=>({id:x.h.id,name:x.h.name,boro:x.h.boro,lat:x.h.lat,lng:x.h.lng,x:x.h.x,y:x.h.y,pct:x.pct,est:x.est,m:x.m,why:x.why,lines:x.h.lines}));
 const pick=id=>{const h=H[id];return{id,name:h.name,boro:h.boro,x:h.x,y:h.y,lines:h.lines,blurb:h.blurb,rent:[0,1,2,3].map(k=>Math.round(h.base*BMULT[k]/50)*50),mid:Math.round(mins(h,P.midtown,'transit',true)),todo:TODO[id]||[],vibe:VIBE[id]}};
 return{matches:r,astoria:pick('astoria'),hoods:HOODS.map(h=>({id:h.id,name:h.name,x:h.x,y:h.y})),linec:LINEC,midtown:{x:P.midtown.x,y:P.midtown.y},
  apts:['astoria','bush','crown','wh','gpt','jh'].filter(i=>H[i]).map(pick)}})();`+END));
const b=await chromium.launch();const p=await b.newPage();await p.route(/^https?:/,r=>r.abort());
await p.goto('file://'+tmp);const D=await p.evaluate(()=>window.__D);fs.unlinkSync(tmp);await b.close();
fs.writeFileSync(path.join(__dirname,'data.json'),JSON.stringify(D));
console.log(D.matches.map(m=>`${m.pct}% ${m.name} $${m.est} ${m.m}min`).join('\n'));console.log(D.apts.map(a=>a.id+' '+a.name+' '+a.rent.join('/')).join('\n'))})();
