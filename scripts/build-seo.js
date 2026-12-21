// Builds a static page for every neighborhood (apartments/<id>/index.html), a borough index
// (apartments/index.html) and sitemap.xml, from the data inside index.html, so search engines
// can find Hearth. Run after changing neighborhoods: node scripts/build-seo.js
// It loads index.html in the pre-installed Chromium (offline) to read the app's own data.
const fs = require('fs'), path = require('path');
const { chromium } = require('playwright');
const root = path.join(__dirname, '..'), SITE = 'https://hearth-nyc.netlify.app';

const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const money = n => '$' + Math.round(n).toLocaleString('en-US');
const slug = s => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');

(async () => {
  const b = await chromium.launch(); const p = await b.newPage();
  p.on('pageerror', e => console.error('page error:', e.message));
  await p.route(/^https?:/, r => r.abort());
  // The app's data lives inside a block in index.html, so load a temporary copy with one
  // line added at the end of that block that hands the data to this script.
  const src = fs.readFileSync(path.join(root, 'index.html'), 'utf8');
  const END = '\n}\n</script>';
  if (src.split(END).length !== 2) throw new Error('index.html changed shape; update build-seo.js');
  const tmp = path.join(require('os').tmpdir(), 'hearth-seo-' + process.pid + '.html');
  fs.writeFileSync(tmp, src.replace(END, '\nwindow.__D = ' + `(() => ({
    hoods: HOODS.map(h => ({
      id: h.id, name: h.name, boro: h.boro, blurb: h.blurb, lines: h.lines, lat: h.lat, lng: h.lng,
      rent: [0, 1, 2, 3].map(k => Math.round(h.base * BMULT[k] / 50) * 50),
      todo: (TODO[h.id] || []).map(([n, k]) => ({ n, k })),
      vibe: VIBE[h.id] || null,
      commute: ['midtown', 'fidi', 'dtbk'].filter(k => P[k]).map(k => ({ to: P[k].name, m: Math.round(mins(h, P[k], 'transit', true)) })),
    })),
    linec: LINEC,
  }))()` + ';' + END));
  await p.goto('file://' + tmp);
  fs.unlinkSync(tmp);
  const D = await p.evaluate(() => window.__D);
  await b.close();

  const byBoro = {};
  for (const h of D.hoods) (byBoro[h.boro] ||= []).push(h);
  const BORO_ORDER = ['Manhattan', 'Brooklyn', 'Queens', 'Bronx', 'The Bronx', 'Staten Island'].filter(x => byBoro[x]);
  for (const k of Object.keys(byBoro)) if (!BORO_ORDER.includes(k)) BORO_ORDER.push(k);

  const head = (title, desc, url) => `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(title)}</title>
<meta name="description" content="${esc(desc)}">
<link rel="canonical" href="${url}">
<meta property="og:type" content="website">
<meta property="og:site_name" content="Hearth">
<meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="${esc(desc)}">
<meta property="og:url" content="${url}">
<meta property="og:image" content="${SITE}/og.png">
<meta name="twitter:card" content="summary_large_image">
<link href="https://fonts.googleapis.com/css2?family=Outfit:wght@600;700&family=Nunito+Sans:opsz,wght@6..12,400;6..12,700&display=swap" rel="stylesheet">
<link rel="stylesheet" href="/legal.css">
<link rel="icon" href="/icon.svg" type="image/svg+xml">
<style>
.cta{display:flex;flex-wrap:wrap;gap:10px;margin:18px 0 6px}
.cta a{display:inline-flex;align-items:center;min-height:44px;padding:0 18px;border-radius:999px;font-weight:700;text-decoration:none;background:#f2694b;color:#fff}
.cta a.g{background:none;color:var(--ink);border:2px solid var(--line)}
.ln{display:inline-grid;place-items:center;width:26px;height:26px;border-radius:50%;color:#fff;font:700 14px Outfit,sans-serif;margin-right:4px}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(160px,1fr));gap:4px 16px;padding:0;list-style:none}
.bar{display:inline-block;height:9px;border-radius:5px;background:#f2694b;vertical-align:middle}
</style>
</head>
<body>
<header><div><a class="logo" href="/"><svg width="28" height="28" viewBox="0 0 30 30" aria-hidden="true"><path d="M4 14 15 4l11 10v12H4z" fill="#f2694b"/><path d="M15 25c-4-3-6.5-5-6.5-7.6a3.3 3.3 0 0 1 6.5-1 3.3 3.3 0 0 1 6.5 1C21.5 20 19 22 15 25z" fill="#fff"/></svg>Hearth</a><a href="/#list">List your building</a></div></header>
<main>`;
  const foot = `</main>
<footer><div><a href="/">Hearth</a> · <a href="/apartments/">All neighborhoods</a> · <a href="/#trust">How we stop scams</a> · <a href="/terms.html">Terms</a> · <a href="/privacy.html">Privacy</a></div></footer>
</body>
</html>
`;
  const dot = l => `<span class="ln" style="background:${D.linec[l] || '#808183'};${/[NQRW]/.test(l) ? 'color:#2b1a17' : ''}" aria-label="${esc(l)} train">${esc(l)}</span>`;
  const VL = ['Food', 'Nightlife', 'Parks', 'Quiet'];
  const BED = ['Studio', '1 bedroom', '2 bedrooms', '3 bedrooms'];

  const outDir = path.join(root, 'apartments');
  fs.rmSync(outDir, { recursive: true, force: true });
  const urls = [];
  for (const h of D.hoods) {
    const url = `${SITE}/apartments/${h.id}/`; urls.push(url);
    const near = byBoro[h.boro].filter(x => x.id !== h.id)
      .map(x => ({ x, d: Math.hypot(x.lat - h.lat, (x.lng - h.lng) * 0.76) })).sort((a, b) => a.d - b.d).slice(0, 8).map(a => a.x);
    const title = `${h.name} apartments for rent with no broker fee | Hearth`;
    const desc = `Rent in ${h.name}, ${h.boro} without a broker. Typical rents from ${money(h.rent[0])} for a studio, ${h.commute[0] ? h.commute[0].m + ' min to Midtown, ' : ''}subway lines, things to do and answers from neighbors.`;
    const ld = { '@context': 'https://schema.org', '@type': 'BreadcrumbList', itemListElement: [
      { '@type': 'ListItem', position: 1, name: 'Hearth', item: SITE + '/' },
      { '@type': 'ListItem', position: 2, name: 'Neighborhoods', item: SITE + '/apartments/' },
      { '@type': 'ListItem', position: 3, name: h.name, item: url }] };
    const html = head(title, desc, url) + `
<p class="meta"><a href="/apartments/">Neighborhoods</a> › ${esc(h.boro)}</p>
<h1>Apartments in ${esc(h.name)}, no broker fee</h1>
<p style="font-size:19px">${esc(h.blurb)}</p>
<div class="cta"><a href="/?hood=${h.id}#homes">See homes in ${esc(h.name)}</a><a class="g" href="/?hood=${h.id}#neighbors">Ask ${esc(h.name)} neighbors</a></div>
<p class="meta">On Hearth, every home is posted by the building itself. No brokers and no broker fees, and fake listings are reported and removed in public.</p>

<h2>What rent costs in ${esc(h.name)}</h2>
<div class="scroll"><table><thead><tr><th>Size</th><th>Typical asking rent</th></tr></thead><tbody>
${h.rent.map((r, i) => `<tr><td>${BED[i]}</td><td><b>${money(r)}</b>/month</td></tr>`).join('\n')}
</tbody></table></div>
<p class="meta">Hearth's estimate of typical asking rents for the neighborhood, not a specific apartment. A listing far below these numbers is a common sign of a scam. <a href="/?hood=${h.id}#history">See recent rentals</a></p>

<h2>Getting around</h2>
<p>${h.lines.length ? 'Subway: ' + h.lines.map(dot).join('') : 'No subway stop in the neighborhood; buses and ' + (h.boro === 'Staten Island' ? 'the Staten Island Railway and Ferry' : 'nearby lines') + ' connect it.'}</p>
<div class="scroll"><table><thead><tr><th>To</th><th>By transit at rush hour</th></tr></thead><tbody>
${h.commute.map(c => `<tr><td>${esc(c.to)}</td><td>about ${c.m} min</td></tr>`).join('\n')}
</tbody></table></div>
<p class="meta">Estimates. <a href="/?hood=${h.id}#commute">Add your own trips</a> to see times from every listing.</p>
${h.todo.length ? `
<h2>Things to do in ${esc(h.name)}</h2>
<ul>${h.todo.map(t => `<li><b>${esc(t.n)}</b> · ${esc(t.k)}</li>`).join('')}</ul>` : ''}
${h.vibe ? `
<h2>What it's like</h2>
<div class="scroll"><table><tbody>${h.vibe.map((v, i) => `<tr><td>${VL[i]}</td><td><span class="bar" style="width:${v * 22}px"></span> ${v} of 5</td></tr>`).join('')}</tbody></table></div>
<p class="meta">Hearth's own guide ratings.</p>` : ''}

<h2>Safety</h2>
<p>Hearth shows NYPD crime complaints within half a mile of ${esc(h.name)} this year, live from NYC Open Data, side by side with every other neighborhood. <a href="/?hood=${h.id}#safety">See ${esc(h.name)} safety numbers</a></p>

<h2>Renting in ${esc(h.name)} without getting scammed</h2>
<ul>
<li>Never pay a deposit or "holding fee" before you see the apartment in person.</li>
<li>Never wire money or pay with gift cards or crypto.</li>
<li>In New York City, application fees are capped at $20, and under the FARE Act you don't pay a broker the landlord hired.</li>
<li>Check the building's complaints and violations on HPD Online before you sign.</li>
</ul>

<h2>Neighborhoods near ${esc(h.name)}</h2>
<ul class="grid">${near.map(x => `<li><a href="/apartments/${x.id}/">${esc(x.name)}</a></li>`).join('')}</ul>
<div class="cta"><a href="/?hood=${h.id}#homes">See homes in ${esc(h.name)}</a><a class="g" href="/#list">List a building here for free</a></div>
<script type="application/ld+json">${JSON.stringify(ld)}</script>
` + foot;
    fs.mkdirSync(path.join(outDir, h.id), { recursive: true });
    fs.writeFileSync(path.join(outDir, h.id, 'index.html'), html);
  }

  // Index of every neighborhood, by borough.
  const idx = head('NYC apartments with no broker fee, by neighborhood | Hearth',
    `Rent an apartment in any of ${D.hoods.length} New York City neighborhoods without a broker. Typical rents, commutes, safety and things to do.`, SITE + '/apartments/') + `
<h1>NYC neighborhoods</h1>
<p style="font-size:19px">Rents, commutes, safety and things to do in all ${D.hoods.length} neighborhoods on Hearth. Every home is posted by the building itself, with no broker fee.</p>
<div class="cta"><a href="/#homes">See all homes</a><a class="g" href="/#match">Find neighborhoods that fit you</a></div>
${BORO_ORDER.map(bo => `<h2 id="${slug(bo)}">${esc(bo)}</h2>
<div class="scroll"><table><thead><tr><th>Neighborhood</th><th>1 bedroom, typical</th><th>To Midtown</th></tr></thead><tbody>
${byBoro[bo].slice().sort((a, b) => a.name.localeCompare(b.name)).map(h => `<tr><td><a href="/apartments/${h.id}/">${esc(h.name)}</a></td><td>${money(h.rent[1])}</td><td>${h.commute[0] ? 'about ' + h.commute[0].m + ' min' : ''}</td></tr>`).join('\n')}
</tbody></table></div>`).join('\n')}
` + foot;
  fs.writeFileSync(path.join(outDir, 'index.html'), idx);

  const all = [SITE + '/', SITE + '/apartments/', ...urls, SITE + '/terms.html', SITE + '/privacy.html'];
  fs.writeFileSync(path.join(root, 'sitemap.xml'), `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
${all.map(u => `<url><loc>${u}</loc></url>`).join('\n')}
</urlset>
`);
  console.log(`Wrote ${D.hoods.length} neighborhood pages, apartments/index.html and sitemap.xml (${all.length} URLs)`);
})();
