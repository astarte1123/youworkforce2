#!/usr/bin/env bash
# UX fase 1 (01/12/2026): la deriva visiva non deve più crescere. Conta, nelle pagine della console,
# superadmin e app del lavoratore: stili scritti a mano (style="…"), colori esadecimali, emoji usate
# come icone, font-size in px scritti a mano, e il rosso del marchio in app.css. Fallisce se un numero
# supera quello registrato in qa/ui-drift-baseline.json. Quando un numero scende (pagine migrate ai
# componenti di app.css/app.js) si abbassa la soglia con:  bash qa/ui-drift-check.sh --update
# Statico: serve solo node.
set -uo pipefail
cd "$(dirname "$0")/.."
command -v node >/dev/null || { echo "SKIP: node non disponibile"; exit 0; }
UPDATE="${1:-}" node - <<'JS'
const fs = require('fs');
const files = ['console/static/app.html', 'console/static/superadmin.html', 'console/static/worker/index.html', 'console/static/app.js'];
const BASE = 'qa/ui-drift-baseline.json';
const emojiRe = /\p{Extended_Pictographic}/gu;
const cur = {};
for (const f of files) {
  const t = fs.readFileSync(f, 'utf8'); const k = f.split('/').pop();
  cur[k + ' · style inline'] = (t.match(/style="/g) || []).length + (t.match(/\.style\.cssText\s*=/g) || []).length;
  cur[k + ' · colori esadecimali'] = (t.match(/#[0-9a-fA-F]{3}(?:[0-9a-fA-F]{3})?(?:[0-9a-fA-F]{2})?\b(?![\w-]*=)/g) || []).length;
  cur[k + ' · emoji'] = (t.match(emojiRe) || []).length;
  cur[k + ' · font-size px a mano'] = (t.match(/font-size:\s*\d+(?:\.\d+)?px/g) || []).length;
}
const css = fs.readFileSync('console/static/app.css', 'utf8');
cur['app.css · rosso del marchio (var(--brand))'] = (css.match(/var\(--brand\)/g) || []).length;
// regola dura: i bottoni non sono mai del rosso del marchio (il rosso è pericolo)
const btn = css.match(/\n\.btn\{[^}]*\}/); const hard = [];
if (!btn || /var\(--brand\)/.test(btn[0])) hard.push('.btn in app.css deve usare --ink, non --brand');
if (process.env.UPDATE === '--update') { fs.writeFileSync(BASE, JSON.stringify(cur, null, 1) + '\n'); console.log('soglie aggiornate in ' + BASE); process.exit(0); }
let base = {}; try { base = JSON.parse(fs.readFileSync(BASE, 'utf8')); } catch (e) { console.log('FAIL  manca ' + BASE + ' (crealo con --update)'); process.exit(1); }
let bad = 0, down = 0;
for (const [k, v] of Object.entries(cur)) {
  const b = base[k]; if (b == null) { console.log(`FAIL  ${k}: nessuna soglia registrata`); bad++; continue; }
  if (v > b) { console.log(`FAIL  ${k}: ${v} (soglia ${b}): usa i componenti e i token di app.css/app.js`); bad++; }
  else if (v < b) { down++; console.log(`giù   ${k}: ${v} (soglia ${b})`); }
}
for (const h of hard) { console.log('FAIL  ' + h); bad++; }
console.log(`${bad ? 'FAIL' : 'OK'}  deriva visiva: ${Object.keys(cur).length} misure, ${bad} oltre soglia${down ? `, ${down} in calo (abbassa le soglie con --update)` : ''}`);
process.exit(bad ? 1 : 0);
JS
