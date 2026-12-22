const {chromium}=require('playwright'),fs=require('fs');(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:1080,height:1920}});const errs=[];p.on('pageerror',e=>errs.push(e.message));
await p.addInitScript(`window.DATA=${fs.readFileSync(__dirname+'/data.json','utf8')};window.MAP=${fs.readFileSync(__dirname+'/map.json','utf8')};`);
await p.goto('file://'+__dirname+'/ad.html');await p.evaluate(()=>document.fonts.ready);await p.waitForTimeout(800);
const FPS=30,NF=900;for(let i=0;i<NF;i++){await p.evaluate(t=>frame(t),i/FPS);await p.screenshot({path:`${__dirname}/fr/f${String(i).padStart(4,'0')}.jpg`,type:'jpeg',quality:95})}
console.log('frames',NF,'errs',errs);await b.close()})();
