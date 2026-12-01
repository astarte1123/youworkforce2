#!/usr/bin/env bash
# Grafica «Essenziale» (direzione B, approvata il 01/12/2026 — docs/superpowers/specs/2026-12-01-grafica-essenziale-design.md).
# Controllo statico: i colori, gli angoli e le ombre di app.css sono quelli approvati, in chiaro e in scuro
# (entrambi i blocchi scuri: tema scelto a mano e tema di sistema), e ogni testo resta leggibile
# (contrasto WCAG >= 4,5:1). Il rosso del marchio non colora i bottoni.
# Non richiede il core: solo node.
set -uo pipefail
cd "$(dirname "$0")/.."
command -v node >/dev/null || { echo "SKIP: node non disponibile"; exit 0; }
node - <<'JS'
const fs = require('fs');
const css = fs.readFileSync('console/static/app.css', 'utf8');
let bad = 0, ok = 0;
const chk = (cond, msg) => { if (cond) ok++; else { bad++; console.log('FAIL  ' + msg); } };

// --- blocchi dei temi ---
const block = start => { const i = css.indexOf(start); if (i < 0) return ''; const j = css.indexOf('}', i); return css.slice(i, j); };
const THEMES = {
  chiaro: block(':root{'),
  'scuro (scelto)': block(':root[data-theme="dark"],:root.dark{'),
  'scuro (sistema)': block('@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){'),
};
const tok = (b, n) => { const m = b.match(new RegExp('(?:^|[\\s;{])--' + n + ':\\s*([^;]+);')); return m ? m[1].trim() : null; };

const LIGHT = { bg:'#F6F6F7', surface:'#FFFFFF', surface2:'#F0F1F4', line:'#E6E7EB', 'line-soft':'#ECEDF0', fg:'#111318',
  mut:'#646979', ink:'#111318', 'ink-fg':'#FFFFFF', bad:'#D92D3F', 'bad-ink':'#C2203A', 'bad-soft':'#FDECEE',
  warn:'#8A4B00', 'warn-soft':'#FEF4E6', ok:'#0F7B4F', 'ok-soft':'#E7F6EE', info:'#2459D6', 'info-soft':'#EAF0FD', brand:'#E2001A' };
const DARK = { bg:'#0E1015', surface:'#171A21', surface2:'#1F232C', line:'#2A2F3A', 'line-soft':'#232833', fg:'#ECEEF2',
  mut:'#A3A9B6', ink:'#ECEEF2', 'ink-fg':'#111318', bad:'#FF6B78', 'bad-ink':'#FF6B78', 'bad-soft':'#3A1A20',
  warn:'#F2B866', 'warn-soft':'#3A2A12', ok:'#4FCF9C', 'ok-soft':'#11301F', info:'#7FA6F5', 'info-soft':'#152647', brand:'#FF4257' };
const RADII = { 'r-sm':'10px', r:'16px', 'r-lg':'20px', 'r-pill':'999px' };

for (const [name, b] of Object.entries(THEMES)) {
  chk(b.length > 0, `blocco del tema ${name} non trovato`);
  const want = name === 'chiaro' ? LIGHT : DARK;
  for (const [k, v] of Object.entries(want)) {
    const got = tok(b, k);
    chk(got && got.toUpperCase() === v.toUpperCase(), `${name}: --${k} = ${got} (atteso ${v})`);
  }
}
for (const [k, v] of Object.entries(RADII)) chk(tok(THEMES.chiaro, k) === v, `--${k} = ${tok(THEMES.chiaro, k)} (atteso ${v})`);
chk(/0 1px 2px rgba\(16,\s*24,\s*40,\s*\.05\)/.test(tok(THEMES.chiaro, 'sh') || ''), '--sh chiaro non è l\'ombra B (0 1px 2px rgba(16,24,40,.05) + anello)');
chk(/var\(--line-soft\)/.test(tok(THEMES.chiaro, 'sh') || ''), '--sh chiaro senza anello var(--line-soft)');
chk(/0 12px 32px rgba\(16,\s*24,\s*40,\s*\.08\)/.test(tok(THEMES.chiaro, 'sh-lg') || ''), '--sh-lg chiaro non è 0 12px 32px rgba(16,24,40,.08)');

// --- contrasto WCAG ---
const lum = h => { h = h.replace('#', ''); const c = [0, 2, 4].map(i => parseInt(h.substr(i, 2), 16) / 255)
  .map(v => v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)); return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]; };
const ratio = (a, b) => { const x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); };
for (const [name, b] of Object.entries(THEMES)) {
  const t = k => tok(b, k) || '#000000';
  const pairs = [['mut', 'surface'], ['mut', 'bg'], ['mut', 'surface2'], ['bad-ink', 'surface'], ['bad-ink', 'bad-soft'],
    ['warn', 'warn-soft'], ['ok', 'ok-soft'], ['info', 'info-soft'], ['ink-fg', 'ink'], ['fg', 'surface'], ['fg', 'bg']];
  for (const [f, g] of pairs) { const r = ratio(t(f), t(g)); chk(r >= 4.5, `${name}: --${f} su --${g} = ${r.toFixed(2)}:1 (< 4,5)`); }
  // pulsanti pieni verde/arancio/rosso e testata della finestra allarme: testo --ink-fg (bianco in chiaro, scuro in scuro)
  for (const g of ['ok', 'warn', 'bad']) { const r2 = ratio(t('ink-fg'), t(g)); chk(r2 >= 4.5, `${name}: --ink-fg su --${g} = ${r2.toFixed(2)}:1 (< 4,5)`); }
  const onBad = name === 'chiaro' ? '#FFFFFF' : '#1A0B0E';
  const r = ratio(onBad, t('bad')); chk(r >= 4.5, `${name}: testo ${onBad} su --bad = ${r.toFixed(2)}:1 (< 4,5)`);
}

// --- il marchio non colora le azioni ---
chk(/\.btn\{[^}]*background:var\(--ink\)/.test(css), '.btn non usa var(--ink) come fondo');
const rules = [...css.matchAll(/([^{}]+)\{([^{}]*)\}/g)];
for (const [, sel, body] of rules) {
  if (!/var\(--brand\)/.test(body)) continue;
  const s = sel.trim();
  chk(/side nav a\.active|\.logo|\.brand|login|nav-mini/.test(s), `var(--brand) usato fuori da logo/voce attiva: «${s.slice(0, 80)}»`);
}

// --- componenti (solo regole di primo livello, fuori dalle @media) ---
const top = []; { let d = 0, buf = '', sel = '';
  for (const ch of css.replace(/\/\*[\s\S]*?\*\//g, '')) {
    if (ch === '{') { if (d === 0) { sel = buf.trim(); buf = ''; } else buf += ch; d++; }
    else if (ch === '}') { d--; if (d === 0) { if (!sel.startsWith('@')) top.push([sel, buf]); buf = ''; } else buf += ch; }
    else buf += ch; } }
const rule = s => top.filter(([sel]) => sel.split(',').map(x => x.trim()).includes(s)).map(r => r[1]).join(';');
const has = (s, re, msg) => chk(re.test(rule(s)), `${s}: ${msg} (trovato «${rule(s).slice(0, 120)}»)`);
has('.btn', /border-radius:12px/, 'raggio 12px');
has('.btn', /min-height:40px/, 'altezza minima 40px');
has('.btn.lg', /min-height:48px/, 'altezza minima 48px');
has('.seg', /border-radius:var\(--r-pill\)/, 'filtri a pillola');
has('.seg-btn', /border-radius:var\(--r-pill\)/, 'filtro a pillola');
has('.seg-btn.on', /background:var\(--ink\)/, 'filtro attivo inchiostro');
has('.seg-btn.on', /color:var\(--ink-fg\)/, 'testo del filtro attivo');
has('.chip', /border-radius:var\(--r-pill\)/, 'chip a pillola');
has('.card', /border-radius:var\(--r\)/, 'raggio var(--r)');
has('.card', /box-shadow:var\(--sh\)/, 'ombra var(--sh)');
chk(!/border:1px solid var\(--line\)/.test(rule('.card')), '.card: niente bordo grigio pieno (l\'anello è nell\'ombra)');
// bordo trasparente, non border:0: gli avvisi che colorano il bordo (style="border-color:var(--bad)") devono restare visibili
has('.card', /border:1px solid transparent/, 'bordo 1px trasparente (gli avvisi colorano border-color)');
has('.btn.ok', /color:var\(--ink-fg\)/, 'testo --ink-fg (in scuro il bianco su verde chiaro non si legge)');
has('.btn.warn', /color:var\(--ink-fg\)/, 'testo --ink-fg (in scuro il bianco su arancio chiaro non si legge)');
{ const html = fs.readFileSync('console/static/app.html', 'utf8'); const m = html.match(/class="alm-hd" style="([^"]*)"/);
  chk(m && /color:var\(--ink-fg\)/.test(m[1]), 'finestra «NUOVO ALLARME»: testata con testo var(--ink-fg) (in scuro il bianco su --bad non si legge)'); }
{ const w = fs.readFileSync('console/static/worker/index.html', 'utf8');
  chk(/\.bigbtn\.ok\{background:var\(--ok\);color:var\(--ink-fg\)/.test(w), 'app: .bigbtn.ok con testo var(--ink-fg)');
  chk(/\.pwrap>div:empty:not\(\[aria-live\]\)/.test(w) && !/\.pwrap>div:empty\{/.test(w), 'app: i contenitori vuoti si nascondono ma non le regioni aria-live (#myday)');
  chk(!/Check-in sicurezza</.test(w), 'app: titolo unico «Check-in di sicurezza» (anche durante la verifica)');
  chk(/\.btn\.ci-go\{[^}]*border:1px solid var\(--line\)/.test(w), 'app: «Avvia check-in» con contorno (in scuro si confondeva con la scheda)'); }
// --- tutte le pagine (02/12/2026): niente vecchio stile scritto a mano nelle pagine già convertite ---
{ const html = fs.readFileSync('console/static/app.html', 'utf8');
  // riquadri con bordo grigio: ammessi solo firma (canvas), miniature (img) e selettore colore (input)
  const boxes = [...html.matchAll(/<(\w+)[^<>]*style="[^"]*border:1px solid var\(--line\);border-radius:\d+px[^"]*"/g)].filter(m => !['canvas', 'img', 'input'].includes(m[1]));
  chk(boxes.length === 0, `riquadri con bordo grigio scritti a mano: ${boxes.length} (usa .b-box) — ${boxes.slice(0, 3).map(m => m[0].slice(0, 70)).join(' | ')}`);
  const notes = html.match(/class="card pad[^"]*"[^>]*style="[^"]*border(?:-left)?(?:-color)?:\s*(?:\d+px solid )?var\(--(?:bad|warn|info|ok)/g) || [];
  chk(notes.length === 0, `avvisi con bordo colorato: ${notes.length} (usa .card.note bad|warn|info|ok)`);
  const grab = name => { const i = html.search(new RegExp('(?:async )?function ' + name + '\\(')); if (i < 0) return '';
    let j = html.indexOf('{', i), d = 0; for (let k = j; k < html.length; k++) { if (html[k] === '{') d++; else if (html[k] === '}') { d--; if (!d) return html.slice(i, k + 1); } } return ''; };
  const EMO = /[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B06}\u{2B07}\u{2B50}]/u;
  // aree convertite: Lavoro sul campo (pagine e schede di dettaglio)
  const FIELD = ['vRichieste', 'vOrdini', 'vCalendario', 'vDispatch', 'vTurni', 'renderTurni', 'vAutoplan', 'apRunHtml', 'pilotHtml', 'vMeteo', 'vRonde', 'ronView',
    'vVigilanza', 'vConsuntivi', 'openTimesheet', 'vOre', 'vClienti', 'vContratti', 'vCantieri', 'openCommessa', 'vListino', 'openOrder', 'vioHtml', 'vioBadge', 'genTurni', 'spSubs'];
  // Sicurezza: centrale, mappa e piantine, dispositivi, regole, reperibilità
  const SAFETY = ('incidentAlert almWho vCentrale incCard incLoc vMieiAllarmi aiIncidentSummary runAlarmReport alarmIcon alarmPopup alarmTip loadAlarmsOnMap renderDevices '
    + 'beaconIcon deviceIndoorIcon devicePlacedIcon renderIndoor fpOpen configIndoor gfNewForm geofencePanel gfEditShape gfAssoc popupHtml vDispositivi wizardStart '
    + 'wizardStep2 scanDevice iotActivateStart iotActivateRun dokBulkRun dokKitShow devEdit devReadiness devLinkBody devReport devTrail vConnettori renderSensorRules '
    + 'vProfili vGruppi hbLoad ocCalendar ocContacts ocUserRules ocAbsences srcBox grpAssignLoad grpCalendar vIotMonitor').split(' ');
  // tutta la console (02/12/2026): nessuna emoji usata come icona in app.html
  { const all = html.match(new RegExp(EMO.source, 'gu')) || []; chk(all.length === 0, `app.html: ${all.length} emoji usate come icone (${[...new Set(all)].slice(0, 8).join(' ')})`); }
  for (const f of FIELD.concat(SAFETY)) { const b = grab(f); chk(b, `funzione ${f} non trovata`); const e = b && b.match(EMO);
    chk(!e, `${f}: emoji usata come icona «${e && e[0]}» (usa icon()/ii())`); } }
has('.table th', /color:var\(--mut\)/, 'intestazioni grigie');
has('.table th', /text-transform:uppercase/, 'intestazioni maiuscole');
has('.table td', /padding:(var\(--s-1[2-9]\)|1[2-9]px)/, 'righe alte (padding verticale >= 12px)');
has('input', /border-radius:var\(--r-sm\)/, 'campi raggio var(--r-sm)');
has('input', /min-height:40px/, 'campi alti almeno 40px');
has('.shell', /grid-template-columns:232px/, 'menu largo 232px');
has('body.nav-mini .shell', /grid-template-columns:72px/, 'menu ridotto largo 72px');
has('body.nav-mini .side nav a .lbl', /display:none/, 'menu ridotto: solo icone');

console.log(`${bad ? 'FAIL' : 'OK'}  look-b: ${ok} controlli ok, ${bad} problemi`);
process.exit(bad ? 1 : 0);
JS
