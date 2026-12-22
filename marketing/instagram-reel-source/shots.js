const {chromium}=require('playwright'),http=require('http'),fs=require('fs'),path=require('path');(async()=>{
const srv=http.createServer((q,s)=>{let f=path.join('/home/user/venuecheck',decodeURIComponent(q.url.split('?')[0]));if(f.endsWith('/'))f+='index.html';fs.readFile(f,(e,d)=>{if(e){s.writeHead(404);return s.end()}s.writeHead(200,{'content-type':f.endsWith('.css')?'text/css':f.endsWith('.js')?'application/javascript':f.endsWith('.svg')?'image/svg+xml':'text/html'});s.end(d)})}).listen(8128);
const b=await chromium.launch();const p=await b.newPage({viewport:{width:390,height:844},deviceScaleFactor:2});
for(const h of ['cdn.jsdelivr.net','cdnjs.cloudflare.com','tile.openstreetmap.org','data.cityofnewyork.us'])await p.route('**/'+h+'/**',r=>r.abort());
await p.goto('http://localhost:8128/apartments/astoria/');await p.evaluate(()=>document.fonts.ready);await p.waitForTimeout(800);
await p.screenshot({path:path.join(__dirname,'astoria-page.png'),fullPage:true});
srv.close();await b.close()})();
