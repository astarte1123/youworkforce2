// Revisione del lotto 5 AI: consegna delle note dell'app dell'operaio (console/static/worker/index.html), senza server:
// api() finta. Uso: node qa/lib/worker-notes-check.js console/static/worker/index.html
const fs = require('fs'); const src = fs.readFileSync(process.argv[2], 'utf8');
const a = src.indexOf('function noteTransient'), b = src.indexOf('// nota rifiutata:');
if (a < 0 || b < 0) { console.error('codice della consegna non trovato'); process.exit(2); }
const store = {}; global.localStorage = { getItem: k => (k in store ? store[k] : null), setItem: (k, v) => { store[k] = String(v); } };
let calls = [], plan = []; const toasts = [];
global.api = async (path, o) => { calls.push(JSON.parse(o.body)); const r = plan.shift(); if (r instanceof Error) throw r; return r || {}; };
let uid = 'u1'; global.qUid = () => uid; // persona collegata (PO 06/12: le note sono della persona)
global.toast = (m, t) => toasts.push([t, m]); global.friendlyError = e => String((e && e.message) || e); global.loadDiary = () => {};
const err = (s, m, net) => Object.assign(new Error(m), { status: s, network: !!net });
const ok = (c, m) => { if (!c) throw new Error('FALLITO: ' + m); };
(async () => {
  eval(src.slice(a, b) + '\n;global.T={sendNote,flushNotes,pend,rejNotes};');
  // 1) 403 sull'intervento collegato: UNA riprova senza intervento, salvata, avviso, nessuna coda
  plan = [err(403, 'non autorizzato su questo ordine'), { id: 'x' }]; calls = [];
  await sendNote({ body: 'b', work_order_id: 'W', kind: 'mancato_infortunio', idem_key: 'k1' });
  ok(calls.length === 2 && calls[1].work_order_id === null && calls[1].idem_key === 'k1-s' && calls[1].kind === 'mancato_infortunio', 'riprova senza intervento');
  ok(pend().length === 0 && rejNotes().length === 0 && toasts.some(t => t[0] === 'warn' && /senza collegamento/.test(t[1])), 'avviso «senza collegamento»');
  // 2) 400: non salvata, NON in coda, motivo in parole conservato
  plan = [err(400, 'tipo di nota non valido')]; await sendNote({ body: 'c', kind: 'nota', idem_key: 'k2' });
  ok(pend().length === 0 && rejNotes().length === 1 && /tipo di nota/.test(rejNotes()[0].reason) && toasts.some(t => t[0] === 'bad'), '400 = non salvata');
  // 3) senza rete: in coda
  plan = [err(0, 'Failed to fetch', true)]; await sendNote({ body: 'd', idem_key: 'k3' }); ok(pend().length === 1, 'rete = coda');
  // 4) invio della coda: 500 resta in coda; poi 403 (senza intervento) = non salvata, coda vuota (prima: in coda per sempre)
  plan = [err(500, 'errore del server')]; await flushNotes(); ok(pend().length === 1, '500 = resta in coda');
  plan = [err(403, 'modulo non abilitato')]; await flushNotes(); ok(pend().length === 0 && rejNotes().length === 2, '403 in coda = non salvata');
  // 5) 403 sull'intervento e 403 anche senza: una sola riprova, poi non salvata
  plan = [err(403, 'a'), err(403, 'b')]; calls = []; await sendNote({ body: 'e', work_order_id: 'W', idem_key: 'k5' });
  ok(calls.length === 2 && rejNotes().length === 3 && pend().length === 0, 'una sola riprova');
  // 6) 403 sull'intervento e rete caduta alla riprova: in coda SENZA intervento
  plan = [err(403, 'a'), err(0, 'Failed to fetch', true)]; await sendNote({ body: 'f', work_order_id: 'W', idem_key: 'k6' });
  ok(pend().length === 1 && pend()[0].work_order_id === null, 'coda senza intervento');
  // 7) sessione scaduta (401): in coda, non persa
  plan = [err(401, 'sessione')]; await sendNote({ body: 'g', idem_key: 'k7' }); ok(pend().length === 2, '401 = coda');
  // 8) PO 06/12: cambia la persona sullo stesso telefono: le note di u1 non partono e non si vedono per u2
  uid = 'u2'; calls = []; await flushNotes();
  ok(calls.length === 0 && pend().length === 0 && rejNotes().length === 0, 'note di un altro: non partono, non si vedono');
  uid = 'u1'; ok(pend().length === 2 && rejNotes().length === 3, 'note di u1 ancora sue');
  console.log('consegna delle note: 8 casi ok');
})().then(() => process.exit(0), e => { console.error(e.message || e); process.exit(1); });
