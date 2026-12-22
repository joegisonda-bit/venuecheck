const {chromium}=require('playwright'),fs=require('fs');(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:1080,height:1920}});const errs=[];p.on('pageerror',e=>errs.push(e.message));
await p.addInitScript(`window.DATA=${fs.readFileSync(__dirname+'/data.json','utf8')};window.MAP=${fs.readFileSync(__dirname+'/map.json','utf8')};`);
await p.goto('file://'+__dirname+'/cover.html');await p.evaluate(()=>document.fonts.ready);await p.waitForTimeout(500);await p.evaluate(()=>coverMode());
await p.screenshot({path:'/home/user/venuecheck/marketing/hearth-instagram-cover.jpg',type:'jpeg',quality:95});console.log('errs',errs);await b.close()})();
