#!/usr/bin/env bash
# UX fase 0 (01/12/2026): ogni stato di STATE_LABELS (console/static/app.js) deve avere un tono di colore
# in app.css (.s-<stato>). Prima 22 stati su 39 uscivano come chip grigie neutre, anche «In escalation»
# e «Non riuscito». Controlla anche le classi di stato usate a mano nel markup (s-critico, s-ok, s-bad…)
# e i livelli z-index salva-vita (toast e avvisi SOS sopra barre e pannelli).
# Non richiede il core: solo node.
set -uo pipefail
cd "$(dirname "$0")/.."
command -v node >/dev/null || { echo "SKIP: node non disponibile"; exit 0; }
node - <<'JS'
const fs = require('fs');
const css = fs.readFileSync('console/static/app.css', 'utf8');
const js = fs.readFileSync('console/static/app.js', 'utf8');
let bad = 0, ok = 0;
const has = cls => new RegExp('\\.' + cls.replace(/[-_]/g, m => '\\' + m) + '(?![A-Za-z0-9_-])').test(css);
const blk = js.match(/const STATE_LABELS=\{([\s\S]*?)\};/);
if (!blk) { console.log('FAIL  STATE_LABELS non trovato in app.js'); process.exit(1); }
const states = [...blk[1].matchAll(/([a-z_]+):'/g)].map(m => m[1]);
for (const s of states) { if (has('s-' + s)) ok++; else { bad++; console.log(`FAIL  stato «${s}» senza tono: manca .s-${s} in app.css`); } }
// classi di stato scritte a mano nelle pagine
for (const f of ['console/static/app.html', 'console/static/superadmin.html', 'console/static/worker/index.html']) {
  const h = fs.readFileSync(f, 'utf8');
  const used = new Set([...h.matchAll(/class="chip ([^"$]*)"/g)].flatMap(m => m[1].split(/\s+/)).filter(c => /^s-[a-z_]+$/.test(c)));
  for (const c of used) {
    if (has(c) || new RegExp('\\.' + c + '(?![A-Za-z0-9_-])').test(h)) { ok++; continue; }   // in app.css o nello <style> della pagina
    bad++; console.log(`FAIL  ${f}: classe «${c}» usata ma non definita`); }
}
// livelli: toast e avvisi salva-vita devono stare sopra pannelli, menu e barre
const z = n => { const m = css.match(new RegExp('--' + n + ':(\\d+)')); return m ? +m[1] : NaN; };
const chk = (cond, msg) => { if (cond) ok++; else { bad++; console.log('FAIL  ' + msg); } };
chk(z('z-toast') > z('z-nav') && z('z-toast') > z('z-drawer') && z('z-toast') > z('z-dialog'), 'z-toast non sopra menu/pannelli/finestre');
chk(z('z-critical') > z('z-fullscreen') && z('z-critical') > z('z-alarm'), 'z-critical non è il livello più alto');
chk(/#toasts\{[^}]*z-index:var\(--z-toast\)/.test(css), '#toasts non usa --z-toast');
const w = fs.readFileSync('console/static/worker/index.html', 'utf8');
chk(/\.sos-pend\{[^}]*z-index:var\(--z-critical\)/.test(w), 'worker: .sos-pend («Chiama 112») non usa --z-critical');
chk(/\.imm-ov\{[^}]*z-index:var\(--z-critical\)/.test(w), 'worker: «Stai bene?» non usa --z-critical');
console.log(`${bad ? 'FAIL' : 'OK'}  toni di stato e livelli: ${ok} controlli ok, ${bad} problemi (${states.length} stati)`);
process.exit(bad ? 1 : 0);
JS
