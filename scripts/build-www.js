// Copies the website files into www/, which the iPhone app bundles.
const fs=require('fs'),path=require('path');
const root=path.join(__dirname,'..'),out=path.join(root,'www');
const files=['index.html','config.js','legal.css','terms.html','privacy.html','icon.svg','icon-192.png','icon-512.png','apple-touch-icon.png','og.png','manifest.webmanifest','sw.js'];
fs.rmSync(out,{recursive:true,force:true});fs.mkdirSync(out);
for(const f of files)fs.copyFileSync(path.join(root,f),path.join(out,f));
console.log('Copied',files.length,'files to www/');
