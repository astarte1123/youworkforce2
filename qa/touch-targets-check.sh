#!/usr/bin/env bash
# PO 01/12/2026: «link come "← torna all'elenco" su telefono non si usano e sono brutti». Comandi adatti al telefono:
#  1) STATICO (sempre, serve solo node) nelle pagine della console, superadmin, app del lavoratore e invito:
#     - nessun <a> con onclick senza indirizzo vero (href mancante o href="#"): un'azione è un <button>
#     - nessun elemento di testo (span, b, small, i, em, strong) con onclick: un'azione è un <button>
#     - nessun link di testo «← torna…» / «torna all'elenco»: si usa backBtn() (pulsante .btn-back)
#  2) MISURA (se console e core rispondono e c'è playwright-core + Chrome): tenant usa-e-getta, schermo da
#     telefono 390×844 con tocco; in Centrale, scheda di un allarme, Assegnati a me, Dispositivi + scheda
#     dispositivo, Interventi + scheda intervento, Mappa cantieri + «Torna all'elenco», app del lavoratore
#     (Oggi, Interventi, Mappa) ogni comando visibile (a[href], button, [onclick], [role=button|tab]) deve
#     essere almeno 44×44 px. Eccezioni (documentate, regola WCAG 2.5.8 «inline»): un <a> dentro una frase
#     di testo (display inline con testo accanto); segnaposto e attribuzione delle mappe Leaflet.
#     Verifica anche che «Torna all'elenco» funzioni al tocco e con Invio da tastiera. Il tenant viene eliminato.
# Variabili: BASE (core, :8080), CONSOLE (:8081), PLAYWRIGHT_CORE (cartella del modulo), CHROME (eseguibile).
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
cd "$(dirname "$0")/.."
command -v node >/dev/null || { echo "SKIP: node non disponibile"; exit 0; }
BASE="${BASE:-http://localhost:8080}"; CONSOLE="${CONSOLE:-http://localhost:8081}"
FAIL=0

node - <<'JS' || FAIL=1
const fs = require('fs');
const files = ['console/static/app.html', 'console/static/app.js', 'console/static/superadmin.html',
  'console/static/worker/index.html', 'console/static/index.html', 'console/static/invite.html'];
let bad = 0, n = 0;
for (const f of files) {
  if (!fs.existsSync(f)) continue;
  const t = fs.readFileSync(f, 'utf8'); const line = i => t.slice(0, i).split('\n').length;
  const re = /<(a|span|b|small|i|em|strong)(\s[^>]*?)?>/g; let m;
  while ((m = re.exec(t))) {
    const tag = m[1], at = m[2] || ''; const oc = /\bonclick=/.test(at);
    const href = (at.match(/\bhref=(["'])(.*?)\1/) || [])[2];
    const txt = t.slice(m.index + m[0].length, m.index + m[0].length + 60).split('<')[0];
    if (tag === 'a') { n++;
      if (oc && (href == null || href === '#')) { bad++; console.log(`FAIL  ${f}:${line(m.index)} <a> con onclick senza indirizzo vero («${txt.trim()}»): usa <button type="button">`); }
      if (/←|torna all/i.test(txt)) { bad++; console.log(`FAIL  ${f}:${line(m.index)} link di testo «${txt.trim()}»: usa backBtn() (pulsante .btn-back)`); }
    } else if (oc) { bad++; console.log(`FAIL  ${f}:${line(m.index)} <${tag}> cliccabile («${txt.trim()}»): usa <button type="button">`); }
  }
  for (const mm of t.matchAll(/←\s*torna/gi)) { bad++; console.log(`FAIL  ${f}:${line(mm.index)} testo «← torna…»: usa backBtn()`); }
}
console.log(`${bad ? 'FAIL' : 'OK'}  comandi nel codice: ${n} link controllati, ${bad} problemi`);
process.exit(bad ? 1 : 0);
JS

up(){ curl -s -o /dev/null -m 3 -w "%{http_code}" "$1" 2>/dev/null; }
if [ "$(up "$BASE/health")" != "200" ] || [ "$(up "$CONSOLE/app.html")" != "200" ]; then
  echo "SKIP  misura a 390 px: core ($BASE) o console ($CONSOLE) non in esecuzione"; exit $FAIL; fi
PWC=$(node -e '
const c=[process.env.PLAYWRIGHT_CORE,"playwright-core",(process.env.HOME||"")+"/node_modules/playwright-core",(process.env.USERPROFILE||"")+"/node_modules/playwright-core"].filter(Boolean);
for(const x of c){ try{ console.log(require.resolve(x)); process.exit(0);}catch(e){} }' 2>/dev/null)
CHR="${CHROME:-}"
for c in "/c/Program Files/Google/Chrome/Application/chrome.exe" "C:/Program Files/Google/Chrome/Application/chrome.exe" /usr/bin/google-chrome /usr/bin/chromium /usr/bin/chromium-browser; do
  [ -z "$CHR" ] && [ -f "$c" ] && CHR="$c"; done
if [ -z "$PWC" ] || [ -z "$CHR" ]; then echo "SKIP  misura a 390 px: manca playwright-core o Chrome"; exit $FAIL; fi

export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="tt$R"
TID=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG\",\"name\":\"Tocco $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"plan\":\"sicurezza\"}" | py "d.get('id','')")
cleanup(){ SA DELETE "/api/superadmin/tenants/$TID" "{\"slug\":\"$SLUG\"}" >/dev/null; rm -rf "$J"; }
trap cleanup EXIT
[ -n "$TID" ] || { echo "FAIL  crea tenant usa-e-getta"; exit 1; }
for m in gps interventi workforce cantieri loneworker; do SA POST "/api/superadmin/tenants/$TID/modules" "{\"module_code\":\"$m\",\"state\":\"attivo\"}" >/dev/null; done
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
login A "a@$SLUG.test" DirectPass9
S1=$(call A POST /api/sites '{"name":"Stabilimento Nord","lat":45.4851,"lon":9.2042}' | py "d['id']")
mk(){ call A POST /api/users "{\"email\":\"$1@$SLUG.test\",\"role\":\"$2\",\"password\":\"WorkPass9\"}" | py "d.get('id','')"; }
UW=$(mk mario lavoratore); mk op operatore >/dev/null; mk rep reperibile >/dev/null; mk plan pianificatore >/dev/null
call A POST "/api/users/$UW" "{\"full_name\":\"Mario Rossi\",\"phone\":\"+390200000001\",\"site_id\":\"$S1\"}" >/dev/null
call A POST /api/devices "{\"external_id\":\"BADGE-$R\",\"label\":\"Badge di Mario\",\"source\":\"gps\",\"model_code\":\"osmand\",\"enabled\":true,\"site_id\":\"$S1\",\"assigned_user\":\"$UW\"}" >/dev/null
login W "mario@$SLUG.test" WorkPass9; login P "plan@$SLUG.test" WorkPass9
for k in 1 2; do call W POST /api/sos "{\"lat\":45.485$k,\"lon\":9.2045,\"accuracy\":14,\"client_key\":\"tt-$R-$k\"}" >/dev/null; done
O=$(call P POST /api/orders "{\"title\":\"Sostituzione quadro\",\"site_id\":\"$S1\"}"); OID=$(echo "$O" | py "d['id']"); OV=$(echo "$O" | py "d.get('version',1)")
call P POST "/api/orders/$OID/assign" "{\"version\":$OV,\"user_id\":\"$UW\"}" >/dev/null
CID=$(call P POST /api/commesse "{\"code\":\"C-$R\",\"name\":\"Ristrutturazione uffici\",\"client_name\":\"Globex\"}" | py "d.get('id','')")
call P POST "/api/commesse/$CID" '{"address":"Piazza Duomo, Milano","lat":45.4642,"lon":9.19}' >/dev/null

PWC="$PWC" CHR="$CHR" SLUG="$SLUG" OID="$OID" CONSOLE="$CONSOLE" node - <<'JS' || FAIL=1
const { chromium } = require(process.env.PWC);
const C = process.env.CONSOLE, S = process.env.SLUG, MIN = 44;
let bad = 0, okn = 0;
const ok = (c, m, x) => { if (c) { okn++; console.log('PASS  ' + m); } else { bad++; console.log('FAIL  ' + m + (x ? '\n      ' + x : '')); } };
// comandi visibili più piccoli di 44×44 dentro le radici date
const small = (p, roots) => p.evaluate(({ roots, MIN }) => {
  const vw = innerWidth, out = []; let n = 0;
  for (const rs of roots) { const r = document.querySelector(rs); if (!r) continue;
    for (const el of r.querySelectorAll('a[href],button,[onclick],[role=button],[role=tab]')) {
      if (el.closest('[hidden],.leaflet-marker-pane,.leaflet-control-attribution')) continue;   // eccezione: mappe
      const cs = getComputedStyle(el); if (cs.visibility === 'hidden' || cs.pointerEvents === 'none') continue;
      const rc = el.getBoundingClientRect(); if (!rc.width || !rc.height || rc.right <= 0 || rc.left >= vw) continue;
      // eccezione: link dentro una frase (WCAG 2.5.8 «inline»)
      if (el.tagName === 'A' && cs.display === 'inline' && [...el.parentNode.childNodes].some(x => x.nodeType === 3 && x.nodeValue.trim())) continue;
      n++;
      if (rc.width < MIN - 0.5 || rc.height < MIN - 0.5)
        out.push(`${el.tagName.toLowerCase()}${el.className && typeof el.className === 'string' ? '.' + el.className.trim().replace(/\s+/g, '.') : ''} «${(el.innerText || el.getAttribute('aria-label') || '').trim().slice(0, 30)}» ${Math.round(rc.width)}×${Math.round(rc.height)}`);
    } }
  return { n, out }; }, { roots, MIN });
const check = async (p, name, roots) => { const r = await small(p, roots);
  ok(r.n > 0 && r.out.length === 0, `${name}: ${r.n} comandi, tutti almeno ${MIN}×${MIN}`, r.n ? r.out.slice(0, 12).join('\n      ') : 'nessun comando trovato'); };
const quiet = p => p.evaluate(() => { try { almClose(); } catch (e) {} try { closeDrawer(); } catch (e) {} });
async function login(p, email, pw) { await p.goto(C + '/app.html?console=1'); await p.fill('#slug', S); await p.fill('#email', email); await p.fill('#pw', pw);
  await p.click('#go'); await p.waitForSelector('#nav a[data-k]', { timeout: 20000 }); await p.waitForTimeout(1200); await quiet(p); }
const go = async (p, h, w = 2200) => { await p.evaluate(h => { location.hash = h; }, h); await p.waitForTimeout(w); await quiet(p); };
(async () => {
  const b = await chromium.launch({ headless: true, executablePath: process.env.CHR });
  const mob = { viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true };
  const errs = []; const page = async () => { const ctx = await b.newContext(mob); const p = await ctx.newPage(); p.on('pageerror', e => errs.push(e.message)); return p; };
  try {
    let p = await page(); await login(p, `op@${S}.test`, 'WorkPass9');
    await go(p, '#/centrale'); await check(p, 'Centrale', ['.topbar', '#view']);
    await p.evaluate(() => openIncident(CEN.all[0].id)); await p.waitForTimeout(1800);
    await check(p, 'Scheda allarme (pannello)', ['#drawer']);
    const back = await p.$('#drawer .dh-back'); ok(back && await back.isVisible(), 'Scheda allarme: «Indietro» in alto (pulsante vero) su telefono');
    if (back) { await back.tap(); await p.waitForTimeout(500); }
    ok(!(await p.evaluate(() => document.querySelector('#drawer').classList.contains('open'))), '«Indietro» al tocco chiude la scheda e torna all\'elenco');
    await p.context().close();
    p = await page(); await login(p, `rep@${S}.test`, 'WorkPass9');
    await go(p, '#/centrale/assegnati', 3000); await check(p, 'Assegnati a me', ['.topbar', '#view']);
    const txt = await p.evaluate(() => document.querySelector('#view').innerText);
    ok(!/n\/d/.test(txt) && /Aperto da (meno di 1 min|\d+ min)/.test(txt), 'Assegnati a me: niente «n/d», tempo a parole («Aperto da … min»)');
    await p.context().close();
    p = await page(); await login(p, `a@${S}.test`, 'DirectPass9');
    await go(p, '#/apparati/inventario'); await check(p, 'Dispositivi', ['.topbar', '#view']);
    await p.tap('#devTable tbody tr.clk'); await p.waitForTimeout(1500); await check(p, 'Scheda dispositivo', ['#drawer']); await quiet(p);
    await go(p, '#/interventi'); await check(p, 'Interventi', ['.topbar', '#view']);
    await p.evaluate(id => openOrder(id), process.env.OID); await p.waitForTimeout(1500); await check(p, 'Scheda intervento', ['#drawer']); await quiet(p);
    await go(p, '#/mappa/cantieri', 3000);
    await p.tap('#cantSide .clk-card'); await p.waitForTimeout(800);
    await check(p, 'Mappa cantieri, dettaglio', ['#cantSide']);
    const bb = await p.$('#cantSide .btn-back'); ok(!!bb, 'Mappa cantieri: «Torna all’elenco dei cantieri» è un pulsante');
    if (bb) { await bb.focus(); await p.keyboard.press('Enter'); await p.waitForTimeout(2500); }
    ok(await p.evaluate(() => !!document.querySelector('#cantSide .clk-card') && !document.querySelector('#cantSide .btn-back')), 'Invio da tastiera su «Torna all’elenco» riporta all\'elenco');
    await p.context().close();
    p = await page(); await p.goto(C + '/worker/'); await p.waitForSelector('#go', { timeout: 15000 });
    await p.fill('#slug', S); await p.fill('#email', `mario@${S}.test`); await p.fill('#pw', 'WorkPass9'); await p.click('#go');
    await p.waitForSelector('.tabbar button[data-k]', { timeout: 20000 }); await p.waitForTimeout(1500);
    await check(p, 'App lavoratore, Oggi', ['body']);
    for (const k of ['interventi', 'mappa']) { const t = await p.$(`.tabbar button[data-k="${k}"]`); if (!t) continue;
      await t.tap(); await p.waitForTimeout(1500); await check(p, `App lavoratore, ${k}`, [`#pane_${k}`, '.tabbar']); }
    await p.context().close();
  } catch (e) { bad++; console.log('FAIL  misura interrotta: ' + e.message.split('\n')[0]); }
  ok(errs.length === 0, 'nessun errore JavaScript nelle pagine', errs.slice(0, 3).join(' | '));
  await b.close();
  console.log(`${bad ? 'FAIL' : 'OK'}  bersagli al tocco a 390 px: ${okn} ok, ${bad} problemi`);
  process.exit(bad ? 1 : 0);
})();
JS
exit $FAIL
