// Shared helpers for all YouWorkforce pages.
// In produzione il tenant deriva dal SOTTODOMINIO (acme.dominio -> "acme"), come
// farà il prodotto rilasciato. Su localhost nudo si ricade sul campo manuale /
// localStorage (comodità dev). "tenants"/"www" = control plane, nessun tenant.
function hostSlug(){
  try{
    const parts = location.hostname.split('.');
    const first = (parts[0]||'').toLowerCase();
    if(parts.length>=2 && first && !['tenants','www','localhost'].includes(first)) return first;
  }catch(e){}
  return null;
}
const store = {
  get slug(){ const h=hostSlug(); if(h) return h; try{return localStorage.getItem('yw_slug')||'acme'}catch(e){return 'acme'} },
  set slug(v){ try{localStorage.setItem('yw_slug',v)}catch(e){} },
  get slugFromHost(){ return hostSlug()!=null; },
};
// tenant slug header is needed only at /api/login; everything else uses the cookie.
function csrfToken(){ const m=document.cookie.match(/(?:^|;\s*)yw_csrf=([^;]+)/); return m?decodeURIComponent(m[1]):''; }
async function api(path, opts={}){
  // Lotto 1 AI (P1-6): lingua dell'interfaccia (IT/EN) per le risposte dell'AI
  const headers = {'content-type':'application/json','x-tenant-slug':store.slug,'x-yw-lang':((window.ywI18n&&ywI18n.lang())||'it'), ...(opts.headers||{})};
  const method=(opts.method||'GET').toUpperCase();
  if(!['GET','HEAD','OPTIONS'].includes(method)){ const t=csrfToken(); if(t) headers['x-csrf-token']=t; }
  let r;
  // le intestazioni unite (slug, CSRF, più quelle del chiamante, es. «x-force») vanno DOPO opts: prima
  // opts.headers le sostituiva e una chiamata con «Forza» partiva senza azienda né token CSRF
  try{ r = await fetch('/api'+path, {credentials:'include', ...opts, headers}); }
  catch(ne){ const e=new Error('Failed to fetch'); e.status=0; e.network=true; e.cause=ne; throw e; }
  let body=null; const ct=r.headers.get('content-type')||'';
  if(ct.includes('json')) body = await r.json().catch(()=>null);
  else body = await r.text().catch(()=>null);
  if(!r.ok){ const msg=(body&&body.error)||(typeof body==='string'&&body)||('HTTP '+r.status);
    const e=new Error(msg); e.status=r.status; e.body=body;
    if(r.status===401) sessionExpired(path);
    throw e; }
  // UI-06: con la sessione aperta si leggono i servizi di mappe e indirizzi (senza sessione: 401)
  if(path==='/me' && !_MAPSVC){ try{ mapServices(); }catch(_){} }
  return body;
}
// Sessione scaduta durante l'uso (401 su una chiamata normale): avviso e ritorno alla pagina di
// accesso, una volta sola. Escluse le chiamate di accesso/verifica, che rispondono 401 per scelta.
let _sessExp=false;
function sessionExpired(path){
  if(_sessExp || /^\/(login|me|logout|superadmin\/login|superadmin\/mfa|invite\/)/.test(path||'')) return;
  _sessExp=true;
  try{ toast('Sessione scaduta: accedi di nuovo','bad'); }catch(e){}
  setTimeout(()=>{ try{ location.reload(); }catch(e){} }, 1500);
}
const $  = (s,r=document)=>r.querySelector(s);
const $$ = (s,r=document)=>[...r.querySelectorAll(s)];
function el(html){ const t=document.createElement('template'); t.innerHTML=html.trim(); return t.content.firstElementChild; }
function esc(s){ return String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])); }
// IO-2 (25/11/2026): oggetto da passare a un gestore inline (onclick='f(${jattr(o)})').
// Escape HTML COMPLETO del JSON: il browser lo decodifica e il JS riceve esattamente il JSON.
// Prima si sostituiva solo l'apice: un dato con &quot; usciva dalla stringa ed eseguiva codice.
function jattr(o){ return esc(JSON.stringify(o)); }
// Ripiego per codici tecnici senza etichetta (regola PO: mai codici grezzi in UI):
// «order_complete» → «Order complete». Le pagine usano prima le proprie mappe *_LABELS.
function humanizeCode(k){ const t=String(k??'').replace(/[_.:-]+/g,' ').replace(/\s+/g,' ').trim(); return t?t.charAt(0).toUpperCase()+t.slice(1):''; }
// Lotto 1 AI (P1-6, 01/12/2026): risposte dell'AI nelle pagine. Il nome è quello reale del fornitore
// (provider_label del core, es. «server interno 10.20.10.24»); errore o risposta vuota = messaggio in
// parole, mai un riquadro vuoto. Classi in app.css (.ai-card/.ai-text/.ai-err/.ai-wait/.ai-note).
const AI_PROV_LAB={youworker:'youworker.ai (YouCo)',openai:'OpenAI',deepseek:'DeepSeek',anthropic:'Anthropic (Claude)',custom:'fornitore personalizzato',
  SIMULATO:'risposta calcolata senza AI',deterministico:'senza AI (regole fisse)',none:'senza AI (regole fisse)'};
function aiProvLab(r){ const p=(r&&typeof r==='object')?r.provider:r; return (r&&typeof r==='object'&&r.provider_label)||AI_PROV_LAB[p]||humanizeCode(p)||'AI'; }
const AI_EMPTY='L’AI non ha restituito una risposta: riprova tra poco.';
function aiWaitHtml(t){ return `<div class="ai-wait small mut" role="status">${esc(t||'Attendo la risposta dell’AI…')}</div>`; }
// Gli errori dei processi AI (502/504) sono già frasi in parole del core («risposta vuota», «troncata»,
// «non ha risposto entro N secondi»): si mostrano così, non come «Errore del server» generico.
function aiErrText(e){ if(typeof e==='string') return e; const st=Number(e&&e.status)||0, m=String((e&&e.message)||'').trim();
  return ((st===502||st===504)&&!looksTechnical(m))?_cap(m):friendlyError(e); }
function aiErrHtml(e){ return `<div class="ai-err small" role="alert">${esc(aiErrText(e))}</div>`; }
function aiNoteHtml(n){ return n?`<div class="ai-note small mut">${esc(n)}</div>`:''; }
function aiCardHtml(head,text,extra){ const t=String(text??'').trim(); if(!t) return aiErrHtml(AI_EMPTY);
  return `<div class="ai-card"><div class="small mut">✦ ${esc(head)}</div><div class="ai-text">${esc(t)}</div>${extra||''}</div>`; }
// Esegue una richiesta AI da un pulsante: attesa, poi risposta (campo `field`) o errore in parole.
async function aiRun(btn,box,path,opts,field,head){ if(!box) return null; if(btn) btn.disabled=true; box.innerHTML=aiWaitHtml();
  try{ const r=await api(path,opts); box.innerHTML=aiCardHtml(head?head(r):aiProvLab(r), r&&r[field]); return r; }
  catch(e){ box.innerHTML=aiErrHtml(e); return null; } finally{ if(btn) btn.disabled=false; } }

// FE-11: errori comprensibili. Il testo del server si mostra solo se è già una frase leggibile
// (ha spazi, nessun SQL/stack/sigla tecnica); altrimenti si traduce per codice HTTP.
function looksTechnical(m){
  const s=String(m??'').trim();
  if(!s||s.length>300) return true;
  if(/^HTTP \d+$/.test(s)) return true;
  if(!/\s/.test(s)) return true; // codice singolo: "db", "forbidden", "not_found"…
  return /sqlx|error returned from database|database|SQLSTATE|violates|constraint|duplicate key|relation "|column "|syntax error|panick|stack|traceback|deserializ|serde|invalid type|missing field|unknown variant|expected .* at line|unexpected token|json|failed to fetch|networkerror|load failed|typeerror|referenceerror|cannot read propert|is not a function|is not defined|bundefinedb|bnullb|bNaNb|<html|<!doctype|internal server error|econn|\bat [\w.$]+ \(|::|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|^(bad|no|missing|invalid|not|unauthorized|forbidden|tenant not)\b/i.test(s);
}
function _cap(s){ s=String(s||'').trim(); return s?s.charAt(0).toUpperCase()+s.slice(1):s; }
function friendlyError(e){
  if(e==null) return 'Operazione non riuscita: riprova';
  const raw=String(typeof e==='string'?e:(e.message||'')).trim();
  let st=(typeof e==='object'&&e)?(Number(e.status)||0):0;
  const hm=/^HTTP (\d{3})$/.exec(raw); if(!st&&hm) st=Number(hm[1]);
  const human=!looksTechnical(raw);
  if((typeof e==='object'&&e&&e.network)||/failed to fetch|networkerror|load failed|network request failed/i.test(raw))
    return 'Connessione al server non riuscita: riprova tra poco';
  if(st===401) return 'Sessione scaduta: accedi di nuovo';
  if(st>=500||/internal server error|sqlx|error returned from database/i.test(raw)||raw==='db')
    return 'Errore del server: l’operazione non è stata completata';
  if(st===403) return human?_cap(raw):'Non hai il permesso per questa operazione';
  if(st===404) return human?_cap(raw):'Elemento non trovato (forse è stato eliminato)';
  if(st===409) return human?_cap(raw):'Operazione in conflitto con una modifica recente: ricarica e riprova';
  if(st===413) return 'File o dati troppo grandi per essere inviati';
  if(st===429) return 'Troppe richieste ravvicinate: attendi qualche secondo e riprova';
  if(human) return _cap(raw);
  if(st>=400) return 'Operazione non riuscita: controlla i dati inseriti e riprova';
  return 'Operazione non riuscita: riprova';
}
// Errori della pagina di accesso: 401 = credenziali errate (non "sessione scaduta").
function loginErrorText(e,slug){
  const st=(e&&e.status)||0, raw=String((e&&e.message)||'');
  // collaudo 27/11: dire in quale azienda si è cercato (il campo Tenant ricorda l'ultima usata)
  if(st===401||(st===400&&/credential/i.test(raw))) return slug?`Email o password non valide per l’azienda «${slug}». Controlla anche il nome dell’azienda.`:'Credenziali non valide';
  // AC-22 (decisione PO 30/11/2026): il blocco sull'utenza ferma solo le password sbagliate
  if(st===429&&e.body&&e.body.scope==='account') return 'Troppi tentativi sbagliati su questa utenza: controlla la password. Con la password giusta entri comunque.';
  if(st===429&&e.body&&e.body.scope==='ip') return 'Troppi tentativi sbagliati da questo dispositivo: attendi qualche minuto e riprova.';
  if(st===403&&!looksTechnical(raw)) return _cap(raw);
  if(st===404&&/tenant/i.test(raw)) return 'Azienda non trovata: controlla il nome del tenant';
  return friendlyError(e);
}
// FE-12: la pagina di accesso mostra password e accessi rapidi di prova SOLO in ambiente demo.
// Se l'informazione non arriva si assume produzione (nessun dato di prova visibile).
async function loginInfo(){
  try{ const r=await fetch('/api/login-info',{credentials:'omit'}); if(!r.ok) return {demo:false};
    const j=await r.json().catch(()=>null); return {demo:!!(j&&j.demo===true)}; }catch(e){ return {demo:false}; }
}
// FE-11b: stato di errore per un caricamento principale (mai mostrato come «nessun dato»).
// retry: nome di funzione globale o espressione JS da eseguire al click su «Riprova».
function errorBox(e, retry){
  const msg=friendlyError(e);
  return `<div class="card pad load-err" role="alert" style="border-left:3px solid var(--bad)">
    <div class="row" style="gap:var(--s-8,8px);align-items:center;flex-wrap:wrap">${ICON.alert||''}
      <div class="grow"><b>Impossibile caricare i dati</b><div class="small mut">${esc(msg)}</div></div>
      ${retry?`<button class="btn ghost small" onclick="${esc(retry)}">Riprova</button>`:''}</div></div>`;
}
function errorRow(colspan, e, retry){
  return `<tr><td colspan="${Number(colspan)||1}" style="padding:0">${errorBox(e,retry)}</td></tr>`;
}

function toast(msg, kind=''){ let w=$('#toasts'); if(!w){w=el('<div id="toasts" role="status" aria-live="polite"></div>');document.body.append(w);}
  // Error passato direttamente → messaggio comprensibile; stringhe tecniche negli avvisi d'errore → idem.
  if(msg&&typeof msg==='object') msg=friendlyError(msg);
  else if(kind==='bad'&&/sqlx|error returned from database|SQLSTATE|failed to fetch|networkerror|load failed|^HTTP \d+$|^db$|<html|<!doctype|internal server error|panick|traceback/i.test(String(msg??'').trim())) msg=friendlyError(String(msg));
  const t=el(`<div class="toast ${kind}">${ICON[kind==='bad'?'alert':kind==='ok'?'check':'info']||''}<div>${esc(msg)}</div></div>`);
  w.append(t); setTimeout(()=>{t.style.opacity='0';t.style.transition='.3s';setTimeout(()=>t.remove(),300)}, 4200); }

const fmtEUR = c => (c==null?'—':new Intl.NumberFormat((window.ywI18n?ywI18n.locale():'it-IT'),{style:'currency',currency:'EUR'}).format(c/100));
const fmtMin = m => { const h=Math.floor(m/60), mm=m%60; return (h?h+'h ':'')+(mm||!h?mm+'m':''); };
const fmtTime = s => new Date(s).toLocaleString((window.ywI18n?ywI18n.locale():'it-IT'),{day:'2-digit',month:'2-digit',hour:'2-digit',minute:'2-digit'});
// FE-5: etichette degli stati mostrati con chip() (incidenti, interventi, consuntivi, turni,
// check-in, moduli, comandi). Valori reali dal core (migrations/0003, order_transition, ecc.).
const STATE_LABELS={
  // interventi
  bozza:'Bozza',assegnato:'Assegnato',in_corso:'In corso',completato:'Completato',annullato:'Annullato',sospeso:'Sospeso',
  // incidenti / allarmi
  aperto:'Aperto',preso_in_carico:'Preso in carico',chiuso:'Chiuso',escalato:'In escalation',
  // consuntivi
  in_revisione:'In revisione',da_correggere:'Da correggere',approvato:'Approvato',
  // turni, check-in, piani
  pianificato:'Pianificato',confermato:'Confermato',attivo:'Attivo',scaduto:'Scaduto',terminato:'Terminato',
  // dispositivi / moduli
  in_servizio:'In servizio',in_attesa:'In attesa',fuori_servizio:'Fuori servizio',non_abilitato:'Non abilitato',
  in_disattivazione:'In disattivazione',da_configurare:'Da configurare',degradato:'Funziona con limitazioni',
  // comandi, code, esiti
  pending:'In coda',sent:'Inviato',in_flight:'In invio',done:'Eseguito',acked:'Confermato',failed:'Non riuscito',error:'Non riuscito',
  ok:'OK',down:'Non raggiungibile',incompleto:'Incompleto',completata:'Completata',annullata:'Annullata',chiusa:'Chiusa',aperta:'Aperta'};
function stateLabel(s){ return STATE_LABELS[s]||humanizeCode(s)||'—'; }
const chip = (s)=>`<span class="chip s-${String(s||'').replace(/[^a-z0-9_-]/gi,'')}">${esc(stateLabel(s))}</span>`;
const initials = e => (e||'?').split('@')[0].split(/[.\-_]/).map(x=>x[0]).join('').slice(0,2).toUpperCase();

function theme(){ try{return localStorage.getItem('yw_theme')||''}catch(e){return ''} }
function setTheme(t){ try{localStorage.setItem('yw_theme',t)}catch(e){} applyTheme(); }
function applyTheme(){ const t=theme(); if(t) document.documentElement.setAttribute('data-theme',t); else document.documentElement.removeAttribute('data-theme'); syncThemeBtn(); }
function toggleTheme(){ const cur=document.documentElement.getAttribute('data-theme'); setTheme(cur==='dark'?'light':'dark'); }
// Icona del toggle tema: luna col tema chiaro, sole col tema scuro.
function isDarkTheme(){ const a=document.documentElement.getAttribute('data-theme'); if(a==='dark')return true; if(a==='light')return false; try{return matchMedia('(prefers-color-scheme:dark)').matches;}catch(e){return false;} }
function themeIconHtml(){ return isDarkTheme()?ICON.sun:ICON.moon; }
function syncThemeBtn(){ try{ const b=document.getElementById('themeBtn'); if(b) b.innerHTML=themeIconHtml(); }catch(e){} }
try{ matchMedia('(prefers-color-scheme:dark)').addEventListener('change',syncThemeBtn); }catch(e){}
applyTheme();

const ICON = {
  shield:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 3l7 3v6c0 4-3 7-7 9-4-2-7-5-7-9V6z"/></svg>',
  grid:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="3" width="7" height="7"/><rect x="14" y="3" width="7" height="7"/><rect x="3" y="14" width="7" height="7"/><rect x="14" y="14" width="7" height="7"/></svg>',
  alert:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 9v4m0 4h.01M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z"/></svg>',
  clipboard:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="8" y="2" width="8" height="4" rx="1"/><path d="M8 4H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V6a2 2 0 0 0-2-2h-2"/></svg>',
  building:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M3 21h18M6 21V5a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2v16"/><path d="M9 7h2M13 7h2M9 11h2M13 11h2M9 15h2M13 15h2"/></svg>',
  hardhat:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M2 18h20"/><path d="M4 18a8 8 0 0 1 16 0"/><path d="M10 6.5V4a1 1 0 0 1 1-1h2a1 1 0 0 1 1 1v2.5"/><path d="M7.5 8.3A8 8 0 0 1 10 6.6M16.5 8.3A8 8 0 0 0 14 6.6"/></svg>',
  map:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M9 3 3 5.5v15L9 18l6 3 6-2.5v-15L15 6 9 3z"/><path d="M9 3v15M15 6v15"/></svg>',
  floorplan:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="3" width="18" height="18" rx="1"/><path d="M3 10h8M11 3v7M11 14v7M11 14h10"/></svg>',
  route:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="6" cy="19" r="3"/><circle cx="18" cy="5" r="3"/><path d="M9 19h6a3 3 0 0 0 3-3V8"/><path d="M6 16V8a3 3 0 0 1 3-3h0"/></svg>',
  receipt:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M4 2v20l3-2 3 2 3-2 3 2 3-2V2l-3 2-3-2-3 2-3-2z"/><path d="M8 8h8M8 12h8"/></svg>',
  sliders:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><line x1="4" y1="21" x2="4" y2="14"/><line x1="4" y1="10" x2="4" y2="3"/><line x1="12" y1="21" x2="12" y2="12"/><line x1="12" y1="8" x2="12" y2="3"/><line x1="20" y1="21" x2="20" y2="16"/><line x1="20" y1="12" x2="20" y2="3"/><circle cx="4" cy="12" r="2"/><circle cx="12" cy="10" r="2"/><circle cx="20" cy="14" r="2"/></svg>',
  users:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M23 21v-2a4 4 0 0 0-3-3.87M16 3.13a4 4 0 0 1 0 7.75"/></svg>',
  check:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M20 6 9 17l-5-5"/></svg>',
  info:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="10"/><path d="M12 16v-4m0-4h.01"/></svg>',
  x:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M18 6 6 18M6 6l12 12"/></svg>',
  chevL:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m15 18-6-6 6-6"/></svg>',
  chevR:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m9 18 6-6-6-6"/></svg>',
  // collaudo 27/11: era un orologio; sul pulsante SOS serve un segnale di allarme
  sos:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M10.3 3.9 1.8 18.5A2 2 0 0 0 3.5 21.5h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z"/><path d="M12 9v4M12 17h.01"/></svg>',
  logout:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4M16 17l5-5-5-5M21 12H9"/></svg>',
  moon:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M21 12.8A9 9 0 1 1 11.2 3 7 7 0 0 0 21 12.8z"/></svg>',
  home:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M3 10 12 3l9 7v10a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/></svg>',
  doc:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><path d="M14 2v6h6M9 13h6M9 17h6"/></svg>',
  mic:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="9" y="2" width="6" height="12" rx="3"/><path d="M5 10a7 7 0 0 0 14 0M12 19v3"/></svg>',
  play:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polygon points="6 4 20 12 6 20"/></svg>',
  stop:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="5" y="5" width="14" height="14" rx="2"/></svg>',
  chart:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M4 20V10M10 20V4M16 20v-7M21 20H3"/></svg>',
  clock:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>',
  sun:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>',
  calendar:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="4" width="18" height="18" rx="2"/><path d="M16 2v4M8 2v4M3 10h18"/></svg>',
  logomark:'<img src="/youworkforce.webp" alt="YouWorkforce" style="width:100%;height:100%;object-fit:contain;display:block">',
  // UX fase 1 (01/12/2026): un'icona DIVERSA per ogni voce di menu (prima «sliders» ×9, «shield» ×6,
  // «receipt» ×5; Centrale e Alert IoT uguali). Stesso tratto 2px, stile Feather/Lucide.
  bell:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9"/><path d="M10.3 21a1.9 1.9 0 0 0 3.4 0"/></svg>',
  fileChart:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><path d="M14 2v6h6M8 18v-3M12 18v-6M16 18v-2"/></svg>',
  device:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="6" y="2" width="12" height="20" rx="2"/><path d="M11 18h2"/></svg>',
  phone:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M22 16.9v3a2 2 0 0 1-2.2 2 19.8 19.8 0 0 1-8.6-3.1 19.5 19.5 0 0 1-6-6A19.8 19.8 0 0 1 2.1 4.2 2 2 0 0 1 4.1 2h3a2 2 0 0 1 2 1.7c.1.9.4 1.8.7 2.7a2 2 0 0 1-.5 2.1L8 9.8a16 16 0 0 0 6 6l1.3-1.3a2 2 0 0 1 2.1-.4c.9.3 1.8.6 2.7.7a2 2 0 0 1 1.7 2z"/></svg>',
  activity:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M22 12h-4l-3 9L9 3l-3 9H2"/></svg>',
  gauge:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 14l4-4"/><path d="M3.3 19a10 10 0 1 1 17.4 0"/></svg>',
  wrench:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.8-3.8a6 6 0 0 1-7.9 7.9l-6.9 6.9a2.1 2.1 0 0 1-3-3l6.9-6.9a6 6 0 0 1 7.9-7.9z"/></svg>',
  tag:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M20.6 13.4 13.4 20.6a2 2 0 0 1-2.8 0L2 12V2h10l8.6 8.6a2 2 0 0 1 0 2.8z"/><path d="M7 7h.01"/></svg>',
  euro:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M18 7a7 7 0 1 0 0 10"/><path d="M4 10h10M4 14h10"/></svg>',
  inbox:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M22 12h-6l-2 3h-4l-2-3H2"/><path d="M5.5 5.1 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.5-6.9A2 2 0 0 0 16.8 4H7.2a2 2 0 0 0-1.7 1.1z"/></svg>',
  eye:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/></svg>',
  sparkles:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9z"/><path d="M19 15l.8 2.2L22 18l-2.2.8L19 21l-.8-2.2L16 18l2.2-.8z"/></svg>',
  download:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 4v11"/><path d="m7 10 5 5 5-5"/><path d="M5 20h14"/></svg>',
  search:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/></svg>',
  user:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0 1 16 0"/></svg>',
  edit:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 20h9"/><path d="M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z"/></svg>',
  upload:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 20V9"/><path d="m7 14 5-5 5 5"/><path d="M5 4h14"/></svg>',
  truck:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 6h11v10H3z"/><path d="M14 10h4l3 3v3h-7"/><circle cx="7" cy="18" r="2"/><circle cx="17" cy="18" r="2"/></svg>',
  clip:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m21 11-8.5 8.5a5 5 0 0 1-7-7L14 4a3.5 3.5 0 0 1 5 5l-8.5 8.5a2 2 0 0 1-3-3L15 7"/></svg>',
  bolt:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M13 2 4 14h7l-1 8 9-12h-7z"/></svg>',
  trash:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 6h18"/><path d="M8 6V4h8v2"/><path d="M6 6l1 14h10l1-14"/></svg>',
  battery:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="7" width="17" height="10" rx="2"/><path d="M22 11v2"/><path d="M6 10v4M10 10v4"/></svg>',
  key:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="8" cy="15" r="4"/><path d="m11 12 9-9M17 6l3 3"/></svg>',
  camera:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 7h3l2-3h6l2 3h3v12H4z"/><circle cx="12" cy="13" r="3.5"/></svg>',
  repeat:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M17 2l4 4-4 4"/><path d="M3 11V9a3 3 0 0 1 3-3h15"/><path d="M7 22l-4-4 4-4"/><path d="M21 13v2a3 3 0 0 1-3 3H3"/></svg>',
  heart:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M20.8 4.6a5.5 5.5 0 0 0-7.8 0L12 5.7l-1-1.1a5.5 5.5 0 0 0-7.8 7.8L12 21l8.8-8.6a5.5 5.5 0 0 0 0-7.8z"/></svg>',
  signal:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12.5a10 10 0 0 1 14 0"/><path d="M8.5 16a5 5 0 0 1 7 0"/><circle cx="12" cy="19.5" r="1"/></svg>',
  sat:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M13 7 9 3 5 7l4 4"/><path d="m17 11 4 4-4 4-4-4"/><path d="m8 12 4 4 6-6-4-4z"/><path d="M5 21a5 5 0 0 1-2-4"/></svg>',
  move:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 2v20M2 12h20"/><path d="m9 5 3-3 3 3M9 19l3 3 3-3M5 9l-3 3 3 3M19 9l3 3-3 3"/></svg>',
  link:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M10 13a5 5 0 0 0 7.5.5l3-3a5 5 0 0 0-7-7l-1.7 1.7"/><path d="M14 11a5 5 0 0 0-7.5-.5l-3 3a5 5 0 0 0 7 7l1.7-1.7"/></svg>',
  pin:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 10c0 7-9 13-9 13S3 17 3 10a9 9 0 0 1 18 0z"/><circle cx="12" cy="10" r="3"/></svg>',
  plug:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 22v-5M9 8V2M15 8V2"/><path d="M18 8v5a4 4 0 0 1-4 4h-4a4 4 0 0 1-4-4V8z"/></svg>',
  lock:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="11" width="18" height="11" rx="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/></svg>',
  layout:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="3" width="18" height="18" rx="2"/><path d="M3 9h18M9 21V9"/></svg>',
  userCog:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="9" cy="7" r="4"/><path d="M3 21v-2a4 4 0 0 1 4-4h4"/><circle cx="18" cy="18" r="3"/><path d="M18 13v2M18 21v2M13 18h2M21 18h2"/></svg>',
};
// Icona decorativa: nascosta ai lettori di schermo (l'etichetta accanto dice già cosa è).
function icon(k){ return (ICON[k]||'').replace('<svg','<svg aria-hidden="true" focusable="false"'); }
// icona piccola dentro una riga di testo (al posto delle emoji usate come icone)
function ii(k){ return `<span class="ii">${icon(k)}</span>`; }
// PO 01/12/2026: comandi adatti al telefono, niente link di testo usati come pulsanti (vedi app.css «.btn-back»).
// backBtn: tornare all'elenco (pulsante vero, freccia a sinistra). onclick = codice JS come negli altri pulsanti.
function backBtn(label,onclick,cls){ return `<button type="button" class="btn ghost btn-back${cls?' '+cls:''}" onclick="${onclick}">${icon('chevL')}<span>${label}</span></button>`; }
// goLink: andare a un'altra pagina della console (link vero con indirizzo, freccia a destra)
function goLink(href,label){ return `<a class="go-link" href="${href}">${label}${icon('chevR')}</a>`; }
// xBtn: togliere un elemento da un'etichetta (✕) con bersaglio 44×44 al tocco e nome per il lettore di schermo
function xBtn(onclick,label){ return `<button type="button" class="btn-x" onclick="${onclick}" aria-label="${label}" title="${label}">${icon('x')}</button>`; }

/* ============ UX fase 1 (01/12/2026): componenti canonici ============
   Un solo modo per gravità, KPI e avvisi in console, superadmin e app del lavoratore.
   Le classi stanno in app.css (.sev-b, .kpi, .banner). */
// Gravità: numero = priorità dell'allarme con la scala del prodotto (1 bassa · 2 media · 3 alta ·
// 4-5 critica, come in Regole di sicurezza e nella ricerca della Centrale) oppure parola
// (critical/warning/info, critica/alta/media/bassa).
const SEV_LAB={crit:'Critica',high:'Alta',med:'Media',low:'Bassa'};
function sevLevel(v){ if(v==null||v==='') return 'low';
  if(typeof v==='number'||/^\d+$/.test(String(v))){ const n=Number(v); return n>=4?'crit':n===3?'high':n===2?'med':'low'; }
  return {crit:'crit',critical:'crit',critico:'crit',critica:'crit',high:'high',alta:'high',alto:'high',warning:'high',attenzione:'high',
    med:'med',medium:'med',media:'med',medio:'med',low:'low',bassa:'low',basso:'low',info:'low'}[String(v).toLowerCase()]||'low'; }
// sevBadge(3) → «Critica» pieno con icona; label facoltativa sostituisce la parola (stesso colore).
function sevBadge(v,label){ const k=sevLevel(v); const ic=k==='crit'||k==='high'?icon('alert'):k==='med'?icon('info'):'';
  return `<span class="sev-b sev-${k}" title="Gravità: ${SEV_LAB[k]}">${ic}${esc(label||SEV_LAB[k])}</span>`; }
// KPI unico. {n, label, ico?, sub?, alert?, href?} — alert: il numero chiede un'azione (bordo e cifra rossi).
function kpiTile(o){ o=o||{}; const go=o.href?` onclick="location.hash='${esc(o.href)}'" onkeydown="if(event.key==='Enter')this.click()" role="link" tabindex="0"`:'';
  return `<div class="kpi${o.alert?' alert':''}${o.href?' clk':''}"${go}>${o.ico?`<div class="ico">${icon(o.ico)}</div>`:''}
    <div class="n">${esc(o.n==null?'—':o.n)}</div><div class="l">${o.label||''}</div>${o.sub?`<div class="s">${o.sub}</div>`:''}</div>`; }
// Avviso unico. kind: info | warn | bad. title/body sono HTML già sicuro (il chiamante usa esc()).
// opts: {id, cls, action (HTML), inPage}
function banner(kind,title,body,opts){ opts=opts||{}; const k=['info','warn','bad'].includes(kind)?kind:'info';
  return `<div class="banner ${k}${opts.inPage?' in-page':''}${opts.cls?' '+opts.cls:''}" role="${k==='bad'?'alert':'status'}"${opts.id?` id="${esc(opts.id)}"`:''}>
    ${icon(k==='info'?'info':'alert')}<div class="b-body">${title?`<span class="b-t">${title}</span> `:''}${body||''}</div>${opts.action||''}</div>`; }
// Conferma: l'azione distruttiva (elimina, revoca, rimuovi, chiudi tutti…) ha il pulsante con bordo rosso
// e il fuoco parte da «Annulla». Usato da askConfirm() di console e superadmin.
const DANGER_RE=/\b(elimin|cancell|rimuov|revoc|anonimizz|disattiv|svuot|scollega|resett|azzer|chiudi tutti|chiudere tutti|sospend|delete|remove|revoke)/i;
function isDangerMsg(msg){ return DANGER_RE.test(String(msg||'')); }

/* ============ Combo ricercabile su TUTTA la piattaforma (app + superadmin) ============
   Ogni <select> nativo viene potenziato con una casella di ricerca, mantenendo il <select> come
   sorgente di verità: value/onchange/change restano invariati. Self-contained (nessuna dipendenza),
   CSS iniettato via JS (robusto vs cache), auto-applicato via MutationObserver a ogni render. */
function enhanceSelect(sel){
  if(!sel || sel.dataset.combo || sel.multiple || sel.hasAttribute('data-nocombo')) return;
  sel.dataset.combo='1';
  const wrap=document.createElement('span'); wrap.className='combo '+(sel.className||'');
  if(sel.style.width) wrap.style.width=sel.style.width;
  const inp=document.createElement('input'); inp.type='text'; inp.className='combo-input';
  inp.autocomplete='off'; inp.spellcheck=false; inp.setAttribute('role','combobox');
  if(sel.disabled)inp.disabled=true; if(sel.title)inp.title=sel.title;
  // FE-16: la casella di ricerca prende il nome del menu a tendina che sostituisce
  { const lab = sel.getAttribute('aria-label') || (sel.labels&&sel.labels[0] ? sel.labels[0].textContent.trim() : '') || sel.title || sel.getAttribute('name') || 'Scegli';
    inp.setAttribute('aria-label', lab.slice(0,80)); }
  const panel=document.createElement('div'); panel.className='combo-panel'; panel.hidden=true;
  sel.parentNode.insertBefore(wrap, sel);
  wrap.appendChild(inp); wrap.appendChild(panel); wrap.appendChild(sel);
  sel.style.display='none';
  const curLabel=()=>{ const o=sel.options[sel.selectedIndex]; return o?o.text:''; };
  inp.value=curLabel();
  let hi=-1, items=[];
  function render(filter){
    const toks=(filter||'').trim().toLowerCase().split(/\s+/).filter(Boolean);
    items=Array.from(sel.options).filter(o=>{ const t=o.text.toLowerCase(); return toks.every(k=>t.includes(k)); });
    panel.textContent='';
    if(!items.length){ const e=document.createElement('div'); e.className='combo-empty'; e.textContent='nessun risultato'; panel.appendChild(e); return; }
    items.forEach((o,i)=>{ const d=document.createElement('div'); d.className='combo-opt'+(o.value===sel.value?' sel':''); d.dataset.i=i;
      if(o.disabled)d.classList.add('dis'); d.textContent=o.text; panel.appendChild(d); });
    hi=items.findIndex(o=>o.value===sel.value); if(hi<0)hi=0; paintHi();
  }
  function paintHi(){ Array.from(panel.children).forEach((c,i)=>c.classList.toggle('hi', i===hi)); }
  function scrollHi(){ const el=panel.children[hi]; if(el&&el.scrollIntoView)el.scrollIntoView({block:'nearest'}); }
  function open(){ if(!panel.hidden||sel.disabled)return; render(''); panel.hidden=false; wrap.classList.add('open'); setTimeout(()=>inp.select(),0); }
  function close(restore){ panel.hidden=true; wrap.classList.remove('open'); if(restore!==false) inp.value=curLabel(); }
  function pick(o){ if(!o||o.disabled)return; if(sel.value!==o.value){ sel.value=o.value; sel.dispatchEvent(new Event('change',{bubbles:true})); sel.dispatchEvent(new Event('input',{bubbles:true})); } inp.value=o.text; close(false); }
  inp.addEventListener('focus',open);
  inp.addEventListener('mousedown',()=>{ if(panel.hidden) setTimeout(open,0); });
  inp.addEventListener('input',()=>{ if(panel.hidden){ panel.hidden=false; wrap.classList.add('open'); } render(inp.value); });
  inp.addEventListener('keydown',e=>{
    if(e.key==='ArrowDown'){ e.preventDefault(); if(panel.hidden){open();} else { hi=Math.min(hi+1,items.length-1); paintHi(); scrollHi(); } }
    else if(e.key==='ArrowUp'){ e.preventDefault(); if(!panel.hidden){ hi=Math.max(hi-1,0); paintHi(); scrollHi(); } }
    else if(e.key==='Enter'){ if(!panel.hidden){ e.preventDefault(); pick(items[hi]); } }
    else if(e.key==='Escape'){ if(!panel.hidden){ e.preventDefault(); close(true); inp.blur(); } }
    else if(e.key==='Tab'){ close(true); }
  });
  panel.addEventListener('mousedown',e=>{ const d=e.target.closest('.combo-opt'); if(d){ e.preventDefault(); pick(items[+d.dataset.i]); } });
  document.addEventListener('mousedown',e=>{ if(!wrap.contains(e.target)) close(true); });
  sel.addEventListener('change',()=>{ if(document.activeElement!==inp) inp.value=curLabel(); });
  // UI-09 (audit 30/11/2026): anche i cambi fatti dal codice (sel.value=..., selectedIndex=...,
  // opzioni ricaricate) riallineano la casella visibile. Prima restava il testo vecchio: es. il
  // superadmin vedeva ancora un pacchetto scelto mentre il nuovo tenant nasceva senza moduli.
  const sync=()=>{ if(panel.hidden) inp.value=curLabel(); };
  ['value','selectedIndex'].forEach(p=>{ try{
    const d=Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype,p); if(!d||!d.set) return;
    Object.defineProperty(sel,p,{configurable:true,enumerable:d.enumerable,get(){ return d.get.call(this); },set(v){ d.set.call(this,v); sync(); }});
  }catch(e){} });
  try{ new MutationObserver(sync).observe(sel,{childList:true,subtree:true,attributes:true,attributeFilter:['selected']}); }catch(e){}
}
function enhanceAllSelects(root){ try{ (root||document).querySelectorAll('select:not([data-combo])').forEach(s=>{ try{ enhanceSelect(s); }catch(e){} }); }catch(e){} }
let _comboT=null;
function initComboUI(){
  if(!document.getElementById('comboCss')){
    const st=document.createElement('style'); st.id='comboCss'; st.textContent=`
    .combo{position:relative;display:flex;width:100%;min-width:0;max-width:100%;vertical-align:top}
    .combo.open{z-index:3000}
    .combo.grow{flex:1 1 auto}
    .combo-input{width:100%;min-width:0;font:inherit;cursor:text;
      background-image:linear-gradient(45deg,transparent 50%,var(--faint) 50%),linear-gradient(135deg,var(--faint) 50%,transparent 50%);
      background-position:calc(100% - 16px) 55%,calc(100% - 11px) 55%;background-size:5px 5px,5px 5px;background-repeat:no-repeat;padding-right:34px}
    .combo-panel{position:absolute;z-index:1200;top:calc(100% + 2px);left:0;min-width:100%;width:max-content;max-width:min(360px,90vw);
      max-height:260px;overflow:auto;background:var(--surface);border:0;border-radius:var(--r-sm);
      box-shadow:var(--sh-lg),0 0 0 1px var(--line-soft);padding:4px}
    .combo-opt{padding:6px 9px;border-radius:6px;cursor:pointer;font-size:13px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    .combo-opt.hi{background:var(--surface2,#eef2ff)}
    .combo-opt.sel{font-weight:600}
    .combo-opt.dis{opacity:.5;cursor:not-allowed}
    .combo-empty{padding:8px 9px;color:var(--mut,#888);font-size:12px}`;
    document.head.appendChild(st);
  }
  enhanceAllSelects(document);
  const mo=new MutationObserver(muts=>{ for(const m of muts){ if(m.addedNodes&&m.addedNodes.length){ if(!_comboT)_comboT=setTimeout(()=>{_comboT=null;enhanceAllSelects(document);},40); break; } } });
  if(document.body) mo.observe(document.body,{childList:true,subtree:true});
}
if(document.readyState!=='loading') initComboUI();
else document.addEventListener('DOMContentLoaded', initComboUI);

// ===== Drag & drop universale su OGNI <input type=file> =====
// Trascinando file/immagini sul contenitore dell'input (label/field/row) vengono assegnati
// all'input e parte l'evento change, esattamente come con "Sfoglia". Vale per tutti gli input
// file presenti e futuri (drawer, form dinamici), su app.html e superadmin.html.
function armDropzones(root){
  (root||document).querySelectorAll('input[type=file]:not([data-dnd])').forEach(inp=>{
    inp.dataset.dnd='1';
    const zone=inp.closest('label')||inp.closest('.field')||inp.closest('.row')||inp.parentElement||inp;
    if(zone.dataset.dz) return; zone.dataset.dz='1';
    zone.title=(zone.title?zone.title+' · ':'')+'Trascina qui il file, oppure usa Sfoglia';
    const on=()=>{ zone.style.outline='2px dashed var(--brand,#e2001a)'; zone.style.outlineOffset='3px'; zone.style.borderRadius=zone.style.borderRadius||'8px'; };
    const off=()=>{ zone.style.outline=''; zone.style.outlineOffset=''; };
    zone.addEventListener('dragenter',e=>{ e.preventDefault(); on(); });
    zone.addEventListener('dragover',e=>{ e.preventDefault(); e.dataTransfer.dropEffect='copy'; on(); });
    zone.addEventListener('dragleave',e=>{ if(!zone.contains(e.relatedTarget)) off(); });
    zone.addEventListener('drop',e=>{
      e.preventDefault(); off();
      const files=e.dataTransfer&&e.dataTransfer.files; if(!files||!files.length) return;
      // rispetta single/multiple e il filtro accept (se presente)
      const acc=(inp.getAttribute('accept')||'').split(',').map(s=>s.trim().toLowerCase()).filter(Boolean);
      const okType=f=>!acc.length||acc.some(a=>{
        if(a==='image/*') return f.type.startsWith('image/');
        if(a.endsWith('/*')) return f.type.startsWith(a.slice(0,-1));
        if(a.startsWith('.')) return f.name.toLowerCase().endsWith(a);
        return f.type.toLowerCase()===a; });
      let list=Array.from(files).filter(okType);
      if(!list.length){ try{toast&&toast('Tipo di file non supportato qui','bad');}catch(_){} return; }
      if(!inp.multiple) list=[list[0]];
      try{ const dt=new DataTransfer(); list.forEach(f=>dt.items.add(f)); inp.files=dt.files; }
      catch(_){ try{ inp.files=files; }catch(__){ return; } }
      inp.dispatchEvent(new Event('change',{bubbles:true}));
    });
  });
}
(function(){
  const run=()=>armDropzones(document);
  if(document.readyState!=='loading') run(); else document.addEventListener('DOMContentLoaded',run);
  let t=null;
  const mo=new MutationObserver(ms=>{ for(const m of ms){ if(m.addedNodes&&m.addedNodes.length){ if(!t)t=setTimeout(()=>{t=null;armDropzones(document);},40); break; } } });
  if(document.body) mo.observe(document.body,{childList:true,subtree:true});
  else document.addEventListener('DOMContentLoaded',()=>mo.observe(document.body,{childList:true,subtree:true}));
})();

// FE-14: lingua delle date e dei numeri (it-IT / en-GB) secondo la lingua scelta
function UI_LOCALE(){ try{ return (typeof LANG!=='undefined' && LANG==='en') ? 'en-GB' : 'it-IT'; }catch(e){ return 'it-IT'; } }

// FE-16 (25/11/2026): accessibilità di tutto ciò che le viste generano, senza toccare ogni template.
//  - elementi cliccabili che non sono pulsanti o link (righe .clk, div/span con onclick): raggiungibili
//    col tabulatore (tabindex) e annunciati come pulsanti; Invio/Spazio li attivano
//  - pulsanti con sola icona: nome accessibile dal title o dall'icona
//  - campi senza etichetta: nome dal segnaposto
function a11yEnhance(root){
  const r = root && root.querySelectorAll ? root : document;
  r.querySelectorAll('[onclick]:not(button):not(a[href]):not(input):not(select):not(textarea):not(label):not(option),tr.clk').forEach(el=>{
    if(!el.hasAttribute('tabindex')) el.setAttribute('tabindex','0');
    // le righe di tabella restano righe (la tabella resta leggibile): solo focus + Invio
    if(!el.hasAttribute('role') && el.tagName!=='TR') el.setAttribute('role', el.tagName==='A' ? 'link' : 'button');
  });
  r.querySelectorAll('button:not([aria-label])').forEach(b=>{
    if((b.textContent||'').replace(/[✕×\s]/g,'').trim()) return;
    const t = b.getAttribute('title');
    b.setAttribute('aria-label', t || (/✕|×/.test(b.textContent||'') ? 'Chiudi' : 'Rimuovi'));
  });
  r.querySelectorAll('input:not([type=hidden]):not([aria-label]),select:not([aria-label]),textarea:not([aria-label])').forEach(f=>{
    if(f.closest('label') || (f.id && document.querySelector('label[for="'+f.id+'"]'))) return;
    const ph = f.getAttribute('placeholder') || f.getAttribute('title');
    if(ph) f.setAttribute('aria-label', ph);
  });
}
document.addEventListener('keydown', e=>{
  if(e.key!=='Enter' && e.key!==' ') return;
  const el = e.target;
  if(!el || !el.getAttribute) return;
  const role=el.getAttribute('role');
  const kbd = (role==='button' || role==='link' || (el.tagName==='TR' && el.classList.contains('clk')));
  if(!kbd || /^(BUTTON|INPUT|SELECT|TEXTAREA)$/.test(el.tagName) || (el.tagName==='A' && el.hasAttribute('href'))) return;
  if(e.key===' ' && role==='link') return;
  e.preventDefault(); el.click();
});
(function(){ let pend=false;
  const run=()=>{ pend=false; try{ a11yEnhance(document); }catch(e){} };
  const start=()=>{ run(); try{ new MutationObserver(()=>{ if(!pend){ pend=true; requestAnimationFrame(run); } }).observe(document.body,{childList:true,subtree:true}); }catch(e){} };
  if(document.readyState==='loading') document.addEventListener('DOMContentLoaded', start); else start();
})();

// ---------- UI-06 (decisione PO 30/11/2026): mappe e indirizzi, predefinito «nessun servizio esterno» ----------
// I servizi (sfondo delle mappe, ricerca indirizzi, link «Apri in mappa») li imposta il superadmin in
// Parametri della piattaforma → Mappe e indirizzi; il core dà gli indirizzi completi solo a chi ha
// fatto l'accesso (/api/map-services/config) e al server della console solo le origini per la CSP
// (/api/map-services, pubblico). Senza servizi: mappe su sfondo neutro, niente ricerca, niente «Naviga».
// Prima dell'accesso la risposta è 401 e non resta in memoria: si richiede dopo /me (vedi api()).
const MAPSVC_NONE={tiles:null,geocoding:null,link:null,nav:null};
let _MAPSVC=null, _MAPSVC_P=null;
function mapServices(){
  if(_MAPSVC) return Promise.resolve(_MAPSVC);
  if(!_MAPSVC_P) _MAPSVC_P=fetch('/api/map-services/config',{credentials:'same-origin'}).then(r=>r.ok?r.json():null).catch(()=>null)
    .then(j=>{ if(j) _MAPSVC=j; _MAPSVC_P=null; return j||MAPSVC_NONE; });
  return _MAPSVC_P;
}
function mapSvc(){ return _MAPSVC||MAPSVC_NONE; }
try{ mapServices(); }catch(e){}
const MAP_NOTE='Sfondo della mappa non attivo: nessun servizio esterno impostato. Posizioni e aree sono comunque esatte.';
const MAP_NOTE_HELP='Il superadmin può impostare un servizio delle mappe in Parametri della piattaforma, sezione Mappe e indirizzi.';
const GEO_OFF='Ricerca degli indirizzi non attiva: nessun servizio esterno impostato. Usa il segnaposto o le coordinate.';
// Sfondo di una mappa Leaflet: il servizio impostato, oppure sfondo neutro + nota + scala.
function ywTiles(map){
  if(!map||typeof L==='undefined') return;
  // senza strato di tessere la mappa non ha uno zoom massimo: lo fissiamo subito (raggruppamento dei
  // segnaposti e fitBounds lo richiedono, anche prima che arrivi la risposta sui servizi)
  try{ if(map.options.maxZoom==null) map.setMaxZoom(19); }catch(e){}
  mapServices().then(s=>{ try{
    if(!map.getContainer || !document.body.contains(map.getContainer())) return;
    if(s.tiles&&s.tiles.url){ L.tileLayer(s.tiles.url,{maxZoom:19,attribution:esc(s.tiles.attribution||'')}).addTo(map); return; }
    map.getContainer().classList.add('map-neutral');
    const note=L.control({position:'bottomleft'});
    note.onAdd=()=>{ const d=L.DomUtil.create('div','map-note'); d.textContent=MAP_NOTE; d.title=MAP_NOTE_HELP; return d; };
    note.addTo(map); L.control.scale({imperial:false,position:'bottomright'}).addTo(map);
  }catch(e){} });
}
function geoOn(){ return !!(mapSvc().geocoding&&mapSvc().geocoding.url); }
function geoSearchUrl(q){ return geoOn()?mapSvc().geocoding.url+'/search?format=json&limit=1&q='+encodeURIComponent(q):null; }
function geoReverseUrl(lat,lon){ return geoOn()?mapSvc().geocoding.url+'/reverse?format=jsonv2&zoom=18&addressdetails=0&lat='+encodeURIComponent(lat)+'&lon='+encodeURIComponent(lon):null; }
// pulsante di ricerca indirizzo: attivo solo con un servizio impostato, altrimenti spento con spiegazione
function geoBtn(onclick,label,style){
  if(geoOn()) return `<button class="btn ghost small" type="button" style="${style||''}" onclick="${onclick}">${label}</button>`;
  return `<button class="btn ghost small geo-off" type="button" style="${style||''}" disabled aria-describedby="geoOffNote">${label}</button><div id="geoOffNote" class="small mut">${esc(GEO_OFF)}</div>`;
}
// «Apri in mappa»: solo se il superadmin ha impostato una mappa esterna; altrimenti null
function extMapUrl(lat,lon){ const t=mapSvc().link; if(!t||lat==null||lon==null||isNaN(Number(lat))||isNaN(Number(lon))) return null;
  return t.split('{lat}').join(String(Number(lat))).split('{lon}').join(String(Number(lon))); }
// «Naviga» (app del lavoratore): solo se il superadmin ha impostato un navigatore; altrimenti null
function navTplUrl(lat,lon){ const t=mapSvc().nav; if(!t||lat==null||lon==null||isNaN(Number(lat))||isNaN(Number(lon))) return null;
  return t.split('{lat}').join(String(Number(lat))).split('{lon}').join(String(Number(lon))); }
async function copyCoords(lat,lon){ const s=Number(lat).toFixed(6)+', '+Number(lon).toFixed(6);
  try{ await navigator.clipboard.writeText(s); toast('Coordinate copiate','ok'); }catch(e){ toast(s,''); } }

// ---------- Posizione su mappa o piantina (decisione PO 01/12/2026) ----------
// Le sole coordinate a una persona non dicono nulla: dove si mostra una posizione la console disegna
// una piccola mappa col segnaposto. Esterno: Leaflet con lo sfondo impostato dal superadmin (ywTiles,
// UI-06: senza servizio sfondo neutro). Interno: la piantina dell'azienda col segnaposto sul beacon.
// Con entrambe si apre la piantina (dentro un edificio è più precisa) e si passa alla mappa esterna.
// Le coordinate restano disponibili ma in secondo piano (testo piccolo e «Copia coordinate»).
// La mappa nasce solo quando è visibile (IntersectionObserver) e si libera quando esce dalla pagina:
// il testo arriva sempre prima, la mappa non blocca mai (popup degli allarmi, Centrale).
// p = {lat,lon,acc,who,site,at,tone:'bad'|'info', fp:{id,x,y,w,h,name,floor,zone,beacon},
//      area:{lat,lon,r,label} (raggio di riferimento: sede, checkpoint), trail:[[lat,lon],…]}
const _PMLIVE=new Set(), _PMOPT=new Map(); let _PMSEQ=0, _FPDIMS=null;
function posOk(lat,lon){ return lat!=null&&lon!=null&&lat!==''&&lon!==''&&isFinite(+lat)&&isFinite(+lon); }
function posFpOn(p){ const f=p&&p.fp; return !!(f&&f.id&&f.x!=null&&f.y!=null); }
function posHas(p){ return !!p&&(posOk(p.lat,p.lon)||posFpOn(p)||!!(p.fp&&(p.fp.zone||p.fp.beacon))); }
// posizione di un allarme (elenco /incidents o /alarms/map) nel formato del componente
function posFromInc(i){ if(!i) return null;
  const ind=!!(i.indoor||i.floorplan_id||i.beacon_uid);
  return {lat:i.lat, lon:i.lon, acc:i.accuracy_m, who:i.worker||i.person||i.device||'', site:i.site||'', tone:'bad',
    fp: ind?{id:i.floorplan_id||null, x:i.fp_x, y:i.fp_y, w:i.fp_w, h:i.fp_h, name:i.floorplan_name||'', floor:i.floor||'', zone:i.zone||'', beacon:i.beacon_uid||''}:null}; }
function _pmPrune(){ _PMLIVE.forEach(c=>{ if(!c.el.isConnected) c.destroy(); }); }
function _pmAcc(p){ const a=Number(p.acc); return isFinite(a)&&a>0?Math.round(a):null; }
// descrizione per chi usa il lettore di schermo (e titolo della mappa)
// testo per gli attributi impostati dopo il disegno (il traduttore EN li legge solo al primo inserimento)
function _pmTr(t){ try{ return (window.ywI18n&&ywI18n.lang()==='en')?ywI18n.tr(t):t; }catch(e){ return t; } }
function posAria(p,indoor){ const f=p.fp||{}; const who=p.who?String(p.who):'';
  // frasi intere tradotte una a una (in inglese l'attributo non passa più dal traduttore della pagina)
  if(indoor) return _pmTr(who?`Piantina «${f.name||'interno'}»: ${who} nella zona ${f.zone||'non indicata'}`:`Piantina «${f.name||'interno'}»: zona ${f.zone||'non indicata'}`);
  const a=_pmAcc(p);
  return [_pmTr(who?`Posizione di ${who} sulla mappa`:'Posizione sulla mappa'), p.site?_pmTr(`sede ${p.site}`):'', a?_pmTr(`precisione circa ${a} metri`):''].filter(Boolean).join(', '); }
async function _fpDim(id,again){
  if(!_FPDIMS){ try{ _FPDIMS=await api('/floorplans'); }catch(e){ _FPDIMS=[]; } }
  const f=(_FPDIMS||[]).find(x=>x.id===id); if(!f&&!again){ _FPDIMS=null; return _fpDim(id,true); } // piantina caricata dopo
  return f?{w:f.width,h:f.height,name:f.name}:null; }
async function _pmImg(id){ const r=await fetch('/api/floorplans/'+encodeURIComponent(id)+'/image',{headers:{'x-tenant-slug':store.slug},credentials:'include'});
  if(!r.ok) throw new Error('immagine piantina non disponibile'); return URL.createObjectURL(await r.blob()); }
function _pmPin(tone){ return L.divIcon({className:'pm-pin', iconSize:[30,30], iconAnchor:[15,15], html:`<span class="pm-dot ${tone==='info'?'info':''}"></span>`}); }
// Mappa con segnaposto dentro el. Restituisce {el, destroy(), show(mode)}.
function posMap(el,p){
  if(!el||!p) return null; _pmPrune();
  const hasOut=posOk(p.lat,p.lon), hasIn=posFpOn(p), f=p.fp||{};
  const inUnknown=!!(p.fp&&!hasIn&&(f.zone||f.beacon||p.fp));
  let mode=hasIn?'in':(hasOut?'out':null);
  const a=_pmAcc(p), id='pm'+(++_PMSEQ);
  const coords=hasOut?`${Number(p.lat).toFixed(5)}, ${Number(p.lon).toFixed(5)}`:'';
  const ext=hasOut?extMapUrl(p.lat,p.lon):null;
  const zoneTxt=f.zone||(f.beacon?`beacon ${f.beacon}`:'');
  el.innerHTML=`<div class="pm" id="${id}">
    ${hasIn&&hasOut?`<div class="seg pm-seg" role="group" aria-label="Tipo di mappa"><button type="button" class="seg-btn on" data-m="in" aria-pressed="true">Piantina</button><button type="button" class="seg-btn" data-m="out" aria-pressed="false">Mappa esterna</button></div>`:''}
    ${(hasIn||inUnknown)&&zoneTxt?`<div class="pm-zone"><b>${esc(zoneTxt)}</b>${f.name?`<span class="small mut"> · piantina «${esc(f.name)}»</span>`:''}${f.floor?`<span class="small mut"> · piano ${esc(f.floor)}</span>`:''}</div>`:''}
    ${inUnknown?`<div class="small pm-warn">Posizione sulla piantina non disponibile: ${f.beacon?`il beacon «${esc(f.beacon)}»`:'il beacon'} non è ancora posizionato su una piantina. Chi gestisce i dispositivi lo posiziona in Piantine, con «sulla mappa».</div>`:''}
    ${mode?`<div class="pm-map" role="region" tabindex="0" aria-label="${esc(posAria(p,mode==='in'))}"><div class="pm-load small mut">Carico la mappa…</div></div>`:''}
    ${hasOut?`<div class="pm-foot"><span class="small mut">Posizione GPS${a?` · precisione circa ${a} m`:''}</span> <span class="pm-coord mono" title="Coordinate (latitudine, longitudine)">${esc(coords)}</span>
      <span class="pm-acts"><button type="button" class="btn ghost small" data-pm-copy>Copia coordinate</button>
      ${geoOn()?`<button type="button" class="btn ghost small" data-pm-addr>Mostra indirizzo</button>`:''}
      ${ext?`<a class="btn ghost small" href="${esc(ext)}" target="_blank" rel="noopener noreferrer">Apri in mappa</a>`:''}</span>
      <div class="small pm-addr" aria-live="polite"></div></div>`:''}</div>`;
  const root=el.querySelector('.pm'), box=root.querySelector('.pm-map');
  let map=null, url=null, io=null, ro=null, dead=false;
  const ctl={el, destroy(){ dead=true; try{ io&&io.disconnect(); ro&&ro.disconnect(); }catch(e){} try{ map&&map.remove(); }catch(e){} map=null;
      if(url){ try{ URL.revokeObjectURL(url); }catch(e){} url=null; } _PMLIVE.delete(ctl); }, show(m){ if(m===mode) return; mode=m; build(); }};
  _PMLIVE.add(ctl);
  // i clic dentro la mappa non devono aprire la riga/scheda che la contiene
  root.addEventListener('click',e=>e.stopPropagation());
  const cp=root.querySelector('[data-pm-copy]'); if(cp) cp.onclick=()=>copyCoords(p.lat,p.lon);
  const ad=root.querySelector('[data-pm-addr]'); if(ad) ad.onclick=async()=>{ const o=root.querySelector('.pm-addr'); const u=geoReverseUrl(p.lat,p.lon); if(!u||!o) return;
    o.textContent='Cerco l’indirizzo…'; ad.disabled=true;
    try{ const r=await fetch(u,{headers:{'Accept':'application/json'},referrerPolicy:'no-referrer',credentials:'omit'}); const d=r.ok?await r.json():null;
      if(d&&d.display_name){ o.textContent=d.display_name; if(box&&mode==='out') box.setAttribute('aria-label',posAria(p,false)+'. '+d.display_name); }
      else o.textContent='Indirizzo non disponibile'; }
    catch(e){ o.textContent='Indirizzo non disponibile: servizio di ricerca indirizzi non raggiungibile da questo browser'; } };
  root.querySelectorAll('.pm-seg [data-m]').forEach(b=>b.onclick=()=>{ root.querySelectorAll('.pm-seg [data-m]').forEach(x=>{ const on=x===b; x.classList.toggle('on',on); x.setAttribute('aria-pressed',on?'true':'false'); }); ctl.show(b.dataset.m); });
  async function build(){
    if(dead||!box) return;
    if(typeof L==='undefined'){ box.innerHTML='<div class="pm-load small mut">Mappa non disponibile senza rete.</div>'; return; }
    try{ map&&map.remove(); }catch(e){} map=null; box.innerHTML='';
    box.setAttribute('aria-label',posAria(p,mode==='in'));
    try{
      if(mode==='in'){
        let w=Number(f.w), h=Number(f.h);
        if(!(w>0&&h>0)){ const d=await _fpDim(f.id); if(d){ w=d.w; h=d.h; } }
        if(!url) url=await _pmImg(f.id);
        if(dead) return;
        if(!(w>0&&h>0)){ const im=new Image(); im.src=url; await im.decode().catch(()=>{}); w=im.naturalWidth||1000; h=im.naturalHeight||700; }
        map=L.map(box,{crs:L.CRS.Simple, minZoom:-5, maxZoom:3, zoomControl:true, attributionControl:false});
        const bounds=[[0,0],[h,w]]; L.imageOverlay(url,bounds).addTo(map);
        map.fitBounds(bounds);
        const m=L.marker([Number(f.y),Number(f.x)],{icon:_pmPin(p.tone),keyboard:false}).addTo(map);
        if(p.who) m.bindTooltip(esc(p.who),{permanent:true,direction:'top',offset:[0,-14],className:'pm-tip'});
        // tutta la piantina in vista: si capisce in che punto dell'edificio è il segnaposto
      } else {
        const ll=[Number(p.lat),Number(p.lon)];
        map=L.map(box,{zoomControl:true}); ywTiles(map);
        const fit=[ll];
        if(a){ L.circle(ll,{radius:a,className:'pm-acc',interactive:false}).addTo(map); }
        if(p.area&&posOk(p.area.lat,p.area.lon)){ const c=L.circle([Number(p.area.lat),Number(p.area.lon)],{radius:Number(p.area.r)||50,className:'pm-area',interactive:false}).addTo(map);
          if(p.area.label) c.bindTooltip(esc(p.area.label),{direction:'center',className:'pm-tip'});
          try{ const b=L.latLng(Number(p.area.lat),Number(p.area.lon)).toBounds((Number(p.area.r)||50)*2); fit.push(b.getNorthWest(),b.getSouthEast()); }catch(e){} }
        if(Array.isArray(p.trail)&&p.trail.length>1){ L.polyline(p.trail,{className:'pm-trail',interactive:false}).addTo(map); p.trail.forEach(x=>fit.push(x)); }
        const m=L.marker(ll,{icon:_pmPin(p.tone),keyboard:false}).addTo(map);
        if(p.who) m.bindTooltip(esc(p.who),{permanent:true,direction:'top',offset:[0,-14],className:'pm-tip'});
        if(fit.length>1){ map.fitBounds(L.latLngBounds(fit),{padding:[24,24],maxZoom:17}); }
        else { map.setView(ll,17); if(a){ try{ map.fitBounds(L.latLng(ll).toBounds(a*2.4),{maxZoom:17}); }catch(e){} } }
        ctl.move=(lat,lon,who)=>{ if(!map||!posOk(lat,lon)) return; m.setLatLng([+lat,+lon]); if(who!=null){ m.unbindTooltip(); if(who) m.bindTooltip(esc(who),{permanent:true,direction:'top',offset:[0,-14],className:'pm-tip'}); } map.panTo([+lat,+lon]); };
      }
      setTimeout(()=>{ try{ map&&map.invalidateSize(); }catch(e){} },60);
    }catch(e){ box.innerHTML=`<div class="pm-load small mut">${esc(mode==='in'?'Piantina non disponibile: '+friendlyError(e):'Mappa non disponibile')}</div>`; }
  }
  if(box){
    const go=()=>{ if(!map&&!dead) build(); };
    if('IntersectionObserver' in window){ io=new IntersectionObserver(es=>{ if(es.some(x=>x.isIntersecting)){ io.disconnect(); io=null; go(); } }); io.observe(box); }
    else setTimeout(go,0);
    if('ResizeObserver' in window){ ro=new ResizeObserver(()=>{ try{ map&&map.invalidateSize(); }catch(e){} }); ro.observe(box); }
  }
  return ctl;
}
// Pulsante «Mostra sulla mappa»: la mappa nasce solo al clic (righe, elenchi: mai una mappa per riga).
// target: selettore di un contenitore condiviso (es. una mappa sola sotto una tabella), altrimenti
// il contenitore subito dopo il pulsante.
function posBtn(p,opts){ if(!posHas(p)) return ''; opts=opts||{};
  const k='k'+(++_PMSEQ); _PMOPT.set(k,p); if(_PMOPT.size>600){ _PMOPT.delete(_PMOPT.keys().next().value); }
  const lab=opts.label||(posFpOn(p)||(p.fp&&!posOk(p.lat,p.lon))?'Mostra sulla piantina':'Mostra sulla mappa');
  return `<button type="button" class="btn ghost small pm-btn" data-pm="${k}" data-lab="${esc(lab)}" aria-expanded="false"${opts.target?` data-pm-target="${esc(opts.target)}"`:''} onclick="posToggle(this,event)">${icon('pin')} <span>${esc(lab)}</span></button>${opts.target?'':'<div class="pm-slot" hidden></div>'}`; }
function posToggle(btn,ev){ if(ev) ev.stopPropagation();
  const p=_PMOPT.get(btn.dataset.pm); if(!p) return;
  const tgt=btn.dataset.pmTarget?document.querySelector(btn.dataset.pmTarget):btn.nextElementSibling;
  if(!tgt) return;
  const open=btn.getAttribute('aria-expanded')==='true';
  document.querySelectorAll('.pm-btn[aria-expanded="true"]').forEach(b=>{ if(b!==btn&&(b.dataset.pmTarget||'')===(btn.dataset.pmTarget||'')&&b.dataset.pmTarget){ b.setAttribute('aria-expanded','false'); const s=b.querySelector('span'); if(s) s.textContent=b.dataset.lab; } });
  if(tgt._pm){ tgt._pm.destroy(); tgt._pm=null; }
  if(open){ tgt.innerHTML=''; tgt.hidden=true; btn.setAttribute('aria-expanded','false'); const s=btn.querySelector('span'); if(s) s.textContent=btn.dataset.lab; return; }
  tgt.hidden=false; tgt._pm=posMap(tgt,p); btn.setAttribute('aria-expanded','true'); const s=btn.querySelector('span'); if(s) s.textContent='Nascondi la mappa';
}
// Scelta di una posizione: mappa con segnaposto trascinabile collegata ai campi numerici (che restano
// come opzione avanzata). opts.r = campo del raggio (cerchio disegnato). Sostituisce i soli lat/lon.
function posPicker(el,latIn,lonIn,opts){ opts=opts||{}; if(!el||!latIn||!lonIn) return null;
  if(typeof L==='undefined'){ el.innerHTML='<div class="pm-load small mut">Mappa non disponibile senza rete: inserisci le coordinate.</div>'; return null; }
  _pmPrune();
  const val=()=>{ const a=parseFloat(latIn.value), o=parseFloat(lonIn.value); return posOk(a,o)&&!isNaN(a)&&!isNaN(o)?[a,o]:null; };
  el.classList.add('pm-pick'); el.setAttribute('role','region'); el.setAttribute('aria-label','Mappa per scegliere la posizione: trascina il segnaposto o fai clic sul punto');
  const start=val()||(opts.center&&posOk(opts.center[0],opts.center[1])?opts.center:null);
  const map=L.map(el,{zoomControl:true}).setView(start||[41.9,12.5], start?16:5); ywTiles(map);
  const mk=L.marker(start||[41.9,12.5],{draggable:true,icon:_pmPin('info'),title:'Segnaposto: trascinalo sul punto esatto'}).addTo(map);
  let circ=null; const rIn=opts.r||null;
  const drawR=()=>{ const r=rIn?parseFloat(rIn.value):NaN; if(circ){ map.removeLayer(circ); circ=null; } if(r>0) circ=L.circle(mk.getLatLng(),{radius:r,className:'pm-area',interactive:false}).addTo(map); };
  const set=ll=>{ mk.setLatLng(ll); latIn.value=ll.lat.toFixed(6); lonIn.value=ll.lng.toFixed(6); drawR();
    try{ latIn.dispatchEvent(new Event('change')); }catch(e){} };
  mk.on('dragend',()=>set(mk.getLatLng())); map.on('click',e=>set(e.latlng));
  const sync=()=>{ const v=val(); if(v){ mk.setLatLng(v); map.setView(v,Math.max(map.getZoom(),16)); drawR(); } };
  latIn.addEventListener('input',sync); lonIn.addEventListener('input',sync); if(rIn) rIn.addEventListener('input',drawR);
  drawR(); setTimeout(()=>{ try{ map.invalidateSize(); }catch(e){} },120);
  const ctl={el, destroy(){ try{ map.remove(); }catch(e){} _PMLIVE.delete(ctl); }, map, set:(a,o)=>{ if(posOk(a,o)) { set(L.latLng(+a,+o)); map.setView([+a,+o],17); } }};
  _PMLIVE.add(ctl); return ctl;
}

// ---------- Fase P (29/11/2026): parametri di funzionamento ----------
// Registro unico nel core (core/src/settings.rs): nome, spiegazione, limiti, predefinito. Lo stesso
// disegno serve la pagina «Parametri» dell'azienda (/settings/params) e quella del superadmin
// (/superadmin/params). Mai chiavi tecniche a schermo: solo nome, spiegazione e unità.
const PARAM_SRC={piattaforma:'impostato qui',installazione:'preso dall\'installazione del server',predefinito:'in uso il predefinito'};
// M4: parametri a scelta mostrati come schede (mockup scelto dal PO): spiegazione breve sopra, una per scelta,
// nota sotto. Le stesse frasi sono nell'aiuto del registro (core/src/settings.rs), qui divise per scelta.
const PARAM_CARDS={'campo.modo_squadre':{
  intro:'Vale per gli interventi assegnati a una squadra. Quelli assegnati a una persona non cambiano: fa tutto lei.',
  opts:{come_oggi:'Chiunque della squadra registra arrivo, avvio e chiusura. Nessun caposquadra e nessuna presenza personale.',
    telefono_squadra:"Il caposquadra registra arrivo, avvio, chiusura e chi c'era, con l'entrata e l'uscita di ognuno. Gli altri vedono la giornata; SOS e «Stai bene?» restano a tutti.",
    ognuno:"Ognuno segna la propria entrata e uscita. Il caposquadra avvia e chiude l'intervento e corregge le presenze di chi se ne dimentica."},
  note:['Caposquadra e vice si indicano in Persone e permessi → Gruppi, nella scheda della squadra. Se il caposquadra è assente guida il vice; se mancano tutti e due, chiunque della squadra può avviare e chiudere.',
    'Le presenze danno a ognuno le sue ore anche sugli interventi di squadra (registro ore e consuntivi).']}};
function paramInput(p){
  const id='prm_'+p.key.replace(/\W/g,'_'); const k=p.kind||{};
  const v=p.value==null?'':p.value;
  if(k.type==='int') return `<input id="${id}" type="number" inputmode="numeric" step="1" min="${k.zero_off?0:k.min}" max="${k.max}" value="${esc(v)}" style="width:9em" aria-describedby="${id}_h"> <span class="small mut">${esc(p.unit||'')}</span>`;
  // M4 (mockup «Parametri · Come lavorano le squadre»): scelte a scheda, ognuna con la sua spiegazione
  const pc=PARAM_CARDS[p.key];
  if(k.type==='choice'&&pc) return `<div class="prm-cards" role="radiogroup" aria-labelledby="${id}_l" aria-describedby="${id}_h">${(k.options||[]).map(o=>`<label class="prm-card">
      <input type="radio" name="${id}" value="${esc(o.value)}"${String(o.value)===String(v)?' checked':''}>
      <span class="prm-card-b"><b>${esc(o.label)}${String(o.value)===String(p.default)?' <span class="prm-def">Predefinito</span>':''}</b>
      <span class="small mut">${esc(pc.opts[o.value]||'')}</span></span></label>`).join('')}</div>`;
  // SG-4: scelta da un elenco chiuso; a schermo solo i nomi leggibili
  if(k.type==='choice') return `<select id="${id}" aria-describedby="${id}_h" class="w-auto">${(k.options||[]).map(o=>`<option value="${esc(o.value)}"${String(o.value)===String(v)?' selected':''}>${esc(o.label)}</option>`).join('')}</select>`;
  const ph=k.type==='template'?(k.example||''):k.type==='url'?'https://…':(k.type==='domain'?'esempio.it':'');
  return `<input id="${id}" type="${k.type==='url'?'url':'text'}" value="${esc(v)}" placeholder="${ph}" style="width:min(28em,100%)" aria-describedby="${id}_h">`;
}
function paramLimits(p){ const k=p.kind||{};
  if(k.type==='int') return `<span>da ${k.min} a ${k.max}</span>${p.unit?` <span>${esc(p.unit)}</span>`:''}${k.zero_off?' · <span>0 = disattivato</span>':''}`;
  return ''; }
// Fase P: regole della piattaforma da mostrare nelle pagine (minimi delle password, validità inviti)
let _POLICY=null;
async function policy(){ if(_POLICY) return _POLICY;
  try{ _POLICY=await api('/policy'); }catch(e){ return {password_min:10,password_initial_min:8,password_superadmin_min:12,invite_days:7}; }
  return _POLICY; }
function paramsHtml(list, endpoint, reload){
  if(!list||!list.length) return '<div class="card pad"><div class="small mut">Nessun parametro da impostare per i moduli attivi.</div></div>';
  const secs=[...new Set(list.map(p=>p.section))];
  return secs.map(sec=>`<div class="card pad" style="margin-top:var(--s-12)"><h2>${esc(sec)}</h2>
    ${list.filter(p=>p.section===sec).map(p=>{ const id='prm_'+p.key.replace(/\W/g,'_');
      const opt=(p.kind&&p.kind.type==='choice')?(p.kind.options||[]).find(o=>String(o.value)===String(p.default)):null;
      const def=opt?esc(opt.label):(p.default===''||p.default==null)?`<span>${esc((p.kind&&p.kind.empty)||'nessuno')}</span>`:(esc(p.default)+(p.unit?` <span>${esc(p.unit)}</span>`:''));
      const src=p.source?` · <b>${esc(PARAM_SRC[p.source]||p.source)}</b>`:(p.custom?' · <b>personalizzato</b>':' · <b>in uso il predefinito</b>');
      const who=p.updated_by?` · <span>${p.updated_at?'modificato da '+esc(p.updated_by)+' il '+esc(new Date(p.updated_at).toLocaleString(UI_LOCALE())):'modificato da '+esc(p.updated_by)}</span>`:'';
      const pc=(p.kind&&p.kind.type==='choice')?PARAM_CARDS[p.key]:null;
      return `<div data-prm="${esc(p.key)}" style="border-top:1px solid var(--line-soft);padding:var(--s-10) 0">
        ${pc?`<div id="${id}_l"><b>${esc(p.label)}</b></div>`:`<label for="${id}"><b>${esc(p.label)}</b></label>`}
        <div id="${id}_h" class="small mut" style="margin:var(--s-4) 0 var(--s-6)">${esc(pc?pc.intro:p.help)}</div>
        <div class="row" style="gap:var(--s-8);flex-wrap:wrap;align-items:center">${paramInput(p)}${pc?`<div class="card note info prm-note">${pc.note.map(n=>`<span>${esc(n)}</span>`).join('')}</div>`:''}
          <button class="btn small" onclick='paramSave(${jattr(endpoint)},${jattr(p.key)},false,${jattr(reload)})'>Salva</button>
          ${(p.custom)?`<button class="btn ghost small" onclick='paramSave(${jattr(endpoint)},${jattr(p.key)},true,${jattr(reload)})'>Ripristina predefinito</button>`:''}</div>
        <div class="small mut" style="margin-top:var(--s-4)">${paramLimits(p)?paramLimits(p)+' · ':''}predefinito: ${def}${src}${who}</div></div>`; }).join('')}</div>`).join('');
}
async function paramSave(endpoint, key, reset, reload){
  const inp=document.getElementById('prm_'+key.replace(/\W/g,'_'));
  let value=null;
  const rad=document.querySelector('input[type=radio][name="prm_'+key.replace(/\W/g,'_')+'"]:checked');
  if(!reset){ const raw=((rad||inp)&&(rad||inp).value||'').trim();
    value = (inp&&inp.type==='number') ? (raw===''?null:Number(raw)) : raw; }
  try{ await api(endpoint,{method:'POST',body:JSON.stringify({key,value})}); _POLICY=null;
    toast(reset?'Ripristinato il valore predefinito':'Parametro salvato','ok');
    if(typeof window[reload]==='function') window[reload]();
  }catch(e){ toast(friendlyError(e),'bad'); }
}
