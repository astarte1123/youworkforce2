#!/usr/bin/env bash
# Grafica «Essenziale» (B, 01/12/2026): testata della Panoramica (dashHero/alarmSentence/dashChart in app.html).
# Verifica, senza core e senza browser, che la testata dica solo cose vere:
# - nessun allarme -> frase tranquilla; allarmi -> quanti e quanti critici; azienda senza Sicurezza -> niente allarmi;
# - mai numeri che oggi non esistono (presa in carico media, lavoratori protetti, squadre sul campo);
# - grafico dei 14 giorni solo se l'elenco degli allarmi copre davvero i 14 giorni.
set -uo pipefail
cd "$(dirname "$0")/.."
command -v node >/dev/null || { echo "SKIP: node non disponibile"; exit 0; }
node - <<'JS'
const fs = require('fs'), vm = require('vm');
const src = fs.readFileSync('console/static/app.html', 'utf8');
let bad = 0, ok = 0;
const chk = (c, m) => { if (c) ok++; else { bad++; console.log('FAIL  ' + m); } };
// estrae «function nome(...){...}» contando le graffe
function grab(name) {
  const i = src.indexOf('function ' + name + '(');
  if (i < 0) return null;
  let j = src.indexOf('{', i), d = 0;
  for (let k = j; k < src.length; k++) { if (src[k] === '{') d++; else if (src[k] === '}') { d--; if (!d) return src.slice(i, k + 1); } }
  return null;
}
const names = ['alarmSentence', 'dashHero', 'dashChart', 'dashGreetName', 'dashOpenAlarm', 'incCard', 'navMiniKey'];
const code = names.map(grab);
names.forEach((n, i) => chk(code[i], `${n} non definita in app.html`));
if (bad) { console.log(`FAIL  dash-hero: ${ok} ok, ${bad} problemi`); process.exit(1); }
const ctx = {
  esc: s => String(s == null ? '' : s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])),
  kpiTile: o => `<div class="kpi">${o.n}|${o.label}</div>`, sevBadge: v => `<span class="sev-b">${v}</span>`,
  sinceTxt: () => '02:14', etLab: e => ({ sos: 'SOS', mancato_checkin: 'Check-in mancato' }[e] || e), etypeLabel: e => e,
  incLoc: i => i.site || 'posizione non disponibile', escTxt: () => '', icon: k => `<svg data-i="${k}"></svg>`,
  UI_LOCALE: () => 'it-IT', t: (k, d) => d, Date, Math, Number, String, Array, Object, JSON, parseInt, isNaN,
  CEN: { tab: 'chiusi', q: 'mario', page: 3, sel: null }, location: { hash: '#/dashboard' },
  SEV_LAB: { crit: 'Critica', high: 'Alta', med: 'Media', low: 'Bassa' }, sevLevel: v => v >= 4 ? 'crit' : v >= 3 ? 'high' : v >= 2 ? 'med' : 'low',
  stateLabel: s => ({ aperto: 'Aperto', preso_in_carico: 'Preso in carico' }[s] || s), chip: s => `<span class="chip">${s}</span>`,
  etypeIcon: () => 'alert', incRef: c => String(c || '').slice(0, 8), ME: { id: 'u-42', email: 'op@x' },
};
vm.createContext(ctx);
vm.runInContext(code.join('\n'), ctx);
const me = { email: 'giulia.verdi@acme.example' };
const A = [{ tone: 'bad', n: 3, title: 'Allarmi da prendere in carico', link: 'centrale' }, { tone: 'bad', n: 1, title: 'Allarmi critici', link: 'centrale' }];
const W = [{ tone: 'warn', n: 7, title: 'Consuntivi da approvare', link: 'ore-spese/consuntivi' }];
const FAKE = ['Presa in carico media', 'Lavoratori protetti', 'Squadre sul campo'];
const noFake = (h, m) => FAKE.forEach(f => chk(!h.includes(f), `${m}: contiene «${f}» (dato che non esiste)`));

let s = ctx.alarmSentence([], true);
chk(/Nessuna azione urgente/.test(s), 'nessuna voce -> «Nessuna azione urgente»');
s = ctx.alarmSentence(A, true);
chk(s.includes('3 allarmi da gestire'), 'allarmi -> «3 allarmi da gestire»: ' + s);
chk(s.includes('uno critico'), 'un critico -> «uno critico»: ' + s);
s = ctx.alarmSentence(W, true);
chk(!/allarm/i.test(s) && s.includes('7'), 'solo consuntivi -> niente allarmi, c\'è il 7: ' + s);
s = ctx.alarmSentence(A.concat(W), false);
chk(!/allarm/i.test(s), 'senza Sicurezza -> nessuna frase sugli allarmi: ' + s);

chk(ctx.dashGreetName({ email: 'giulia.verdi@x' }) === 'Giulia', 'nome dal email -> Giulia');
chk(ctx.dashGreetName({ email: 'x@y', full_name: 'Mario Rossi' }) === 'Mario', 'nome dal nome completo -> Mario');

let h = ctx.dashHero(A.concat(W), [], me);
chk(h.includes('Giulia'), 'saluto con il nome');
chk(!h.includes('dash-alarm'), 'nessun allarme aperto -> nessuna scheda allarme');
noFake(h, 'senza allarmi');
const inc = [{ id: '1', state: 'aperto', priority: 4, etype: 'sos', worker: 'Mario Rossi', opened_at: new Date().toISOString(), site: 'Cantiere Nord' },
  { id: '2', state: 'preso_in_carico', priority: 5, etype: 'sos', worker: 'Luca Bianchi', opened_at: new Date().toISOString() }];
h = ctx.dashHero(A, inc, me);
chk(h.includes('Mario Rossi') && h.includes('dash-alarm'), 'allarme aperto -> scheda con Mario Rossi');
chk(!h.includes('Luca Bianchi'), 'la scheda mostra il non preso in carico, non quello già in carico');
noFake(h, 'con allarmi');
h = ctx.dashHero(W, null, me);
chk(!h.includes('dash-alarm') && !/allarmi da gestire/i.test(h), 'senza Sicurezza (incidents null) -> niente scheda né frase allarmi');
noFake(h, 'senza Sicurezza');

// grafico: solo se i chiusi elencati coprono i 14 giorni (il core ne elenca al massimo 300)
const now = Date.now(), day = 864e5;
const few = Array.from({ length: 20 }, (_, k) => ({ state: 'chiuso', opened_at: new Date(now - (k % 14) * day).toISOString() }))
  .concat([{ state: 'chiuso', opened_at: new Date(now - 20 * day).toISOString() }]); // l'elenco arriva oltre i 14 giorni: è completo
chk(/<svg/.test(ctx.dashChart(few)), 'pochi allarmi -> grafico');
const full = Array.from({ length: 300 }, () => ({ state: 'chiuso', opened_at: new Date(now - 3600e3).toISOString() }));
chk(ctx.dashChart(full) === '', 'elenco troncato (300 chiusi tutti di oggi) -> niente grafico');
chk(ctx.dashChart(null) === '' && ctx.dashChart([]) === '', 'nessun dato -> niente grafico');
// operatore limitato ad alcune sedi: il core taglia a 300 chiusi PRIMA del filtro sedi, quindi ne arrivano meno di 300
// anche se l'elenco è troncato. Se nessun chiuso arriva a 14 giorni fa il conteggio non è completo: niente grafico.
const recent = Array.from({ length: 40 }, (_, k) => ({ state: 'chiuso', opened_at: new Date(now - (k % 3) * day).toISOString() }));
chk(ctx.dashChart(recent) === '', '40 chiusi tutti negli ultimi 3 giorni (sedi filtrate) -> niente grafico (sarebbero zeri inventati)');

// «Apri» sulla scheda dell'allarme: in Centrale l'allarme deve vedersi e aprirsi anche sotto i 1200 px
ctx.dashOpenAlarm('abc');
chk(ctx.CEN.sel === 'abc' && ctx.location.hash === '#/centrale', "Apri -> Centrale con l'allarme scelto");
chk(ctx.CEN.tab === 'aperti' && ctx.CEN.q === '' && ctx.CEN.page === 1, "Apri -> scheda Aperti, ricerca vuota, pagina 1 (altrimenti l'allarme può non essere in vista)");
chk(ctx.CEN.openSel === true, 'Apri -> chiede di aprire il dettaglio anche su schermo stretto (CEN.openSel)');
chk(/CEN\.openSel[\s\S]{0,200}openIncident\(CEN\.sel\)/.test(src), 'vCentrale apre il dettaglio di CEN.sel quando CEN.openSel è vero');

// scheda allarme: il nome accessibile dice anche gravità e da quanto aspetta (prima solo tipo · lavoratore · stato)
{ const c = ctx.incCard({ id: 'i1', etype: 'sos', worker: 'Mario Rossi', state: 'aperto', priority: 5, opened_at: new Date().toISOString() }, false);
  const al = (c.match(/aria-label="([^"]*)"/) || [])[1] || '';
  chk(/Critica/.test(al) && /02:14/.test(al), 'scheda allarme: aria-label con gravità e tempo: «' + al + '»'); }
// «Apri» senza id dentro onclick: data-open-alarm + gestore collegato dopo il disegno
{ const h2 = ctx.dashHero(A, inc, me); chk(!/onclick="dashOpenAlarm\(/.test(h2) && /data-open-alarm="1"/.test(h2), 'scheda allarme: «Apri» con data-open-alarm, senza id in onclick');
  chk(/\[data-open-alarm\][\s\S]{0,160}dashOpenAlarm\(/.test(src), 'renderDash collega [data-open-alarm] a dashOpenAlarm'); }
// Centrale: l'aggiornamento live non deve far perdere il fuoco della tastiera
{ const cr = grab('cenRender') || ''; chk(/document\.activeElement/.test(cr) && /\.focus\(/.test(cr), 'cenRender ricorda e ripristina la scheda con il fuoco'); }
// menu ridotto ricordato per persona (postazione condivisa in centrale)
chk(ctx.navMiniKey() === 'yw_nav_mini:u-42', 'menu ridotto: chiave per utente (yw_nav_mini:<id>)');
chk(!/localStorage\.(get|set)Item\('yw_nav_mini'/.test(src), 'menu ridotto: niente chiave unica per tutto il browser');

// traduzioni inglesi dei testi nuovi (il traduttore lavora per nodo di testo e per attributo)
{ const ictx = { localStorage: { getItem: () => 'en' }, navigator: { language: 'en' }, document: { addEventListener() {}, readyState: 'loading' }, console };
  ictx.window = ictx; vm.createContext(ictx);
  try { vm.runInContext(fs.readFileSync('console/static/i18n-en.js', 'utf8'), ictx); vm.runInContext(fs.readFileSync('console/static/i18n.js', 'utf8'), ictx); } catch (e) { console.log('nota: ' + e.message); }
  const tr = ictx.ywI18n && ictx.ywI18n.tr;
  chk(typeof tr === 'function', 'traduttore i18n.js caricato');
  if (tr) for (const [it, re] of [['Check-in mancato · aperto alle 14:32', /opened at 14:32/], ['in carico a Mario Rossi', /^handled by Mario Rossi$/],
      ['Allarmi negli ultimi 14 giorni, 5 in tutto, massimo 2 in un giorno', /^Alarms in the last 14 days, 5 in total, at most 2 in one day$/],
      ['5 in tutto · massimo 2 in un giorno', /5.*2/]]) {
    const v = tr(it); chk(re.test(v) && !/aperto alle|in carico a|in tutto/.test(v), `inglese: «${it}» -> «${v}»`); } }

console.log(`${bad ? 'FAIL' : 'OK'}  dash-hero: ${ok} controlli ok, ${bad} problemi`);
process.exit(bad ? 1 : 0);
JS
