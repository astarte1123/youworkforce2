// Sigillo «Privacy e sicurezza verificate · GDPR · NIS2» (03/12/2026, docs/sigillo-privacy-sicurezza.md).
// Il sigillo compare SOLO se tutti i controlli automatici RICHIESTI sono verdi (lo decide il core: /api/seal
// per la pagina di accesso, /api/compliance dentro la console). Basta un rosso richiesto perché sparisca.
// Le regole («richiesto sì/no») le sceglie il superadmin: un controllo non richiesto e non superato resta
// scritto come tale qui e nei documenti (c.required===false), mai mostrato come superato.
// - accesso: pillola di vetro sotto il riquadro (solo controlli dell'installazione)
// - intestazione: pillola «GDPR · NIS2»; chi amministra, se manca qualcosa, vede l'avviso ambra
// - documenti: codice di verifica nel piè di pagina di PDF, stampe, Excel (foglio «Verifica») e
//   Markdown (riga finale); timbro solo se il sigillo c'era quando il documento è stato generato
// - «Verifica documento»: codice (+ file facoltativo: impronta SHA-256 calcolata nel browser)
'use strict';

const SEAL_SVG = {
  shield: s => `<svg width="${s}" height="${s}" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 2.8l7.5 2.7v6c0 4.7-3.2 8-7.5 9.9C7.7 19.5 4.5 16.2 4.5 11.5v-6z" fill="var(--ok-soft)" stroke="var(--ok)" stroke-width="1.7" stroke-linejoin="round"/><path d="M8.6 12.2l2.4 2.4 4.6-5" fill="none" stroke="var(--ok)" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"/></svg>`,
  warn: s => `<svg width="${s}" height="${s}" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 2.8l7.5 2.7v6c0 4.7-3.2 8-7.5 9.9C7.7 19.5 4.5 16.2 4.5 11.5v-6z" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round"/><path d="M12 8v4.5M12 15.6v.2" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>`,
  ok: `<svg width="16" height="16" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="10" fill="var(--ok-soft)"/><path d="M7.5 12.3l3 3 6-6.3" fill="none" stroke="var(--ok)" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/></svg>`,
  na: `<svg width="16" height="16" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="10" fill="none" stroke="var(--mut)" stroke-width="1.6"/><path d="M8 12h8" stroke="var(--mut)" stroke-width="2.2" stroke-linecap="round"/></svg>`,
  ko: `<svg width="16" height="16" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="10" fill="var(--warn-soft)"/><path d="M12 7.5v5.5M12 16.4v.2" stroke="var(--warn)" stroke-width="2.2" stroke-linecap="round"/></svg>`,
};
const SEAL_NOTE = 'Sono controlli tecnici automatici di YouWorkforce, non una certificazione. DPIA, informative, registro dei trattamenti e contratti restano a carico dell’azienda.';

function sealEsc(s){ return String(s==null?'':s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])); }
function sealLocale(){ try{ return (typeof LANG!=='undefined'&&LANG==='en')?'en-GB':'it-IT'; }catch(e){ return 'it-IT'; } }
function sealWhen(iso){ if(!iso) return ''; const d=new Date(iso), now=new Date();
  const hm=d.toLocaleTimeString(sealLocale(),{hour:'2-digit',minute:'2-digit'});
  const en=sealLocale()==='en-GB', day=d.toDateString()===now.toDateString();
  return en ? (day?'today at '+hm:d.toLocaleDateString('en-GB')+' at '+hm) : (day?'oggi alle '+hm:d.toLocaleDateString('it-IT')+' alle '+hm); }
function sealDate(iso){ return new Date(iso||Date.now()).toLocaleDateString('it-IT',{day:'2-digit',month:'2-digit',year:'numeric'}); }

// ---------------------------------------------------------------- accesso
async function sealLogin(){
  let j={}; try{ const r=await fetch('/api/seal',{credentials:'omit'}); j=r.ok?await r.json():{}; }catch(e){ return; }
  if(!j.sealed) return;   // niente sigillo e nessun avviso: chi entra non vede scritte né false né allarmanti
  const host=document.querySelector('#root > div'); if(!host || document.getElementById('sealLogin')) return;
  const w=document.createElement('div'); w.className='seal-login'; w.id='sealLogin';
  w.innerHTML=`<button type="button" class="seal-pill" aria-label="Privacy e sicurezza verificate: GDPR e NIS2. Apri i controlli">
    <span class="seal-sheen"></span>${SEAL_SVG.shield(22)}<b>Privacy e sicurezza verificate</b>
    <span class="seal-sub">GDPR · NIS2 · controllato ${sealEsc(sealWhen(j.checked_at))}</span></button>`;
  w.querySelector('button').onclick=()=>sealDrawer(j,'login');
  const card=host.querySelector('.card'); (card&&card.parentNode===host)?card.after(w):host.appendChild(w);
  host.style.alignContent='center';   // riquadro e sigillo restano vicini, al centro della pagina
  if(typeof startI18n==='function') try{ startI18n(); }catch(e){}
}

// ---------------------------------------------------------------- intestazione
let SEAL_STATE=null;
async function sealHeader(){
  const w=document.getElementById('sealWrap'); if(!w) return;
  let j; try{ j=await api('/compliance'); }catch(e){ w.innerHTML=''; return; }
  SEAL_STATE=j;
  if(j.sealed){
    w.innerHTML=`<button type="button" class="seal-chip" aria-label="Privacy e sicurezza verificate: GDPR e NIS2. Apri i controlli">${SEAL_SVG.shield(16)}<span>GDPR · NIS2</span></button>`;
  } else if(j.admin && j.missing>0){
    const n=j.missing, txt=n===1?'Privacy e sicurezza: 1 punto da completare':`Privacy e sicurezza: ${n} punti da completare`;
    w.innerHTML=`<button type="button" class="seal-chip warn" aria-label="${txt}">${SEAL_SVG.warn(16)}<span class="seal-chip-t">${txt}</span></button>`;
  } else { w.innerHTML=''; return; }
  w.querySelector('button').onclick=()=>sealDrawer(SEAL_STATE,'console');
}

function sealDrawer(j, where){
  const cs=j.checks||[], okN=cs.filter(c=>c.ok).length;
  const nr=c=>c.required===false, waived=cs.filter(c=>!c.ok&&nr(c)).length, todo=cs.filter(c=>!c.ok&&!nr(c)).length;
  const wtxt=waived?` · ${waived===1?'1 non richiesto':waived+' non richiesti'} da chi gestisce la piattaforma`:'';
  const head=j.sealed
    ? `<div class="row" style="gap:var(--s-10);align-items:baseline"><b style="font-size:var(--fs-2xl)">${okN} controlli su ${cs.length} superati</b><span class="mut">${sealEsc(sealWhen(j.checked_at))}${wtxt}</span></div>`
    : `<div class="row" style="gap:var(--s-10);align-items:baseline"><b style="font-size:var(--fs-xl)">${todo===1?'1 punto da completare':todo+' punti da completare'}</b><span class="mut">${okN} controlli su ${cs.length} superati${wtxt}${j.checked_at?' · '+sealEsc(sealWhen(j.checked_at)):''}</span></div>
       <p class="small mut">Il sigillo «Privacy e sicurezza verificate» compare per tutti quando ogni controllo richiesto è verde. Lo vedi solo tu perché amministri l’azienda.</p>`;
  const items=cs.map(c=>`<li>${c.ok?SEAL_SVG.ok:(nr(c)?SEAL_SVG.na:SEAL_SVG.ko)}<span>${sealEsc(c.label)}${(!c.ok&&nr(c))?`<span class="seal-det"><b>Non superato, non richiesto</b> da chi gestisce la piattaforma: non toglie il sigillo.</span>`:''}${(!c.ok&&c.detail)?`<span class="seal-det">${sealEsc(c.detail)}</span>`:''}${(!c.ok&&!nr(c)&&c.where)?`<span class="seal-det">${c.tenant_fixable?'Dove si corregge: ':'Avvisa chi gestisce il server · '}${sealEsc(c.where)}</span>`:''}</span></li>`).join('');
  const scope=where==='login'?`<p class="small mut">Controlli dell’installazione di YouWorkforce. Dentro la console si aggiungono quelli della tua azienda (registro attività, conservazione dei dati, accesso degli amministratori, AI).</p>`:'';
  const again=(where==='console'&&j.admin)?`<button type="button" class="btn ghost" id="sealAgain">Ricontrolla adesso</button>`:'';
  const verify=where==='console'?`<button type="button" class="btn ghost" onclick="closeDrawer();location.hash='#/verifica-documento'">Verifica un documento</button>`:'';
  drawer('Cosa verifichiamo',`${head}${scope}<ul class="seal-list">${items}</ul><p class="seal-note">${SEAL_NOTE}</p><div class="row" style="gap:var(--s-8)">${again}${verify}</div>`);
  const b=document.getElementById('sealAgain');
  if(b) b.onclick=async()=>{ b.disabled=true; b.textContent='Controllo in corso…';
    try{ const r=await api('/compliance/recompute',{method:'POST'}); SEAL_STATE=r; await sealHeader(); sealDrawer(r,'console'); }
    catch(e){ b.disabled=false; b.textContent='Ricontrolla adesso'; toast(e,'bad'); } };
  if(typeof startI18n==='function') try{ startI18n(); }catch(e){}
}

// ---------------------------------------------------------------- documenti
// Registra il documento che si sta generando. Mai bloccare un export: se il core non risponde il
// documento esce senza codice (e senza timbro).
async function sealDocStart(title, format){
  try{ return await api('/documents',{method:'POST',body:JSON.stringify({title:String(title||'Documento').slice(0,200),format})}); }
  catch(e){ return null; }
}
async function sealSha256(buf){
  if(!(window.crypto&&crypto.subtle)) return null;   // pagina non sicura (http su un nome): niente impronta
  const h=await crypto.subtle.digest('SHA-256', buf instanceof ArrayBuffer?buf:await new Response(buf).arrayBuffer());
  return [...new Uint8Array(h)].map(b=>b.toString(16).padStart(2,'0')).join('');
}
async function sealDocFinish(info, data){
  if(!info||!info.code) return;
  try{ const h=await sealSha256(data); if(h) await api('/documents/'+encodeURIComponent(info.code)+'/hash',{method:'PUT',body:JSON.stringify({sha256:h})}); }catch(e){}
}
// SG-4 (decisione PO 04/12/2026): piè di pagina, timbro, foglio «Verifica» e riga Markdown nella lingua
// scelta dall’azienda (Parametri › Documenti, il core la manda in info.lang), non in quella della console
// di chi genera. L’inglese viene dal dizionario /i18n-en.js (frasi e modelli), qualunque sia la lingua
// dell’interfaccia. Il contenuto del documento resta com’è.
function sealDocLang(info){ return info&&info.lang==='en'?'en':'it'; }
function sealDocLoc(info){ return sealDocLang(info)==='en'?'en-GB':'it-IT'; }
function sealT(info, s){ return (sealDocLang(info)==='en'&&window.ywI18n)?ywI18n.tr(s):s; }
function sealDay(info, d){ return d.toLocaleDateString(sealDocLoc(info),{day:'2-digit',month:'2-digit',year:'numeric'}); }
function sealHm(info, d){ return d.toLocaleTimeString(sealDocLoc(info),{hour:'2-digit',minute:'2-digit'}); }
// Controlli non superati ma non richiesti dal superadmin quando il documento è nato (il timbro c'è per quella regola).
function sealNotReq(info){ const n=info&&info.sealed&&info.not_required||[]; if(!n.length) return '';
  const names=n.map(x=>sealT(info,x)).join(', ');
  return sealT(info,`Sigillo con controlli non superati ma non richiesti da chi gestisce la piattaforma: ${names}.`); }
function sealFootLines(info, page, pages){
  const d=new Date(info&&info.issued_at||Date.now());
  const l1=sealT(info,`Generato da YouWorkforce il ${sealDay(info,d)} alle ${sealHm(info,d)}`)+(pages?' · '+sealT(info,`Pagina ${page} di ${pages}`):'');
  const l2=info&&info.code?sealT(info,`Codice di verifica ${info.code} — per controllare che il documento sia autentico e non modificato: Console › Verifica documento.`):'';
  return [l1,l2,sealNotReq(info)].filter(Boolean);
}
// Timbro circolare (variante B del bozzetto): solo se il documento nasce con il sigillo.
function sealStampSvg(info, size, color){
  const c=color||'#0F7B4F', id='ring'+Math.random().toString(36).slice(2,8), dt=sealDay(info,new Date(info&&info.issued_at||Date.now()));
  const ring=sealT(info,`VERIFICATO ${dt}`), aria=sealT(info,`Sigillo «Privacy e sicurezza verificate» del ${dt}, GDPR e NIS2`);
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 118 118" role="img" aria-label="${sealEsc(aria)}" data-noi18n>
    <defs><path id="${id}" d="M59,59 m-44,0 a44,44 0 1,1 88,0 a44,44 0 1,1 -88,0"/></defs>
    <circle cx="59" cy="59" r="56" fill="none" stroke="${c}" stroke-opacity=".7" stroke-width="2"/>
    <circle cx="59" cy="59" r="34" fill="none" stroke="${c}" stroke-opacity=".45" stroke-width="1"/>
    <text font-family="Inter,Arial,sans-serif" font-size="9.6" font-weight="700" letter-spacing="1.6" fill="${c}" fill-opacity=".85"><textPath href="#${id}">${sealEsc(ring)} · GDPR · NIS2 ·</textPath></text>
    <path d="M59 40 l14 5 v11 c0 9 -6 15 -14 19 c-8 -4 -14 -10 -14 -19 v-11 z" fill="${c}" fill-opacity=".12" stroke="${c}" stroke-width="2" stroke-linejoin="round"/>
    <path d="M52 57 l5 5 l9 -10" fill="none" stroke="${c}" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
}
function sealStampPng(info){
  return new Promise(res=>{
    const img=new Image(), px=360;
    img.onload=()=>{ try{ const cv=document.createElement('canvas'); cv.width=cv.height=px; const g=cv.getContext('2d');
      g.translate(px/2,px/2); g.rotate(-8*Math.PI/180); g.drawImage(img,-px/2,-px/2,px,px); res(cv.toDataURL('image/png')); }catch(e){ res(null); } };
    img.onerror=()=>res(null);
    img.src='data:image/svg+xml;charset=utf-8,'+encodeURIComponent(sealStampSvg(info,px));
  });
}
// Piè di pagina su ogni pagina di un PDF di jsPDF (+ timbro se il documento nasce con il sigillo).
async function sealPdfFooter(doc, info){
  const n=doc.getNumberOfPages(), W=doc.internal.pageSize.getWidth(), H=doc.internal.pageSize.getHeight();
  const stamp=info&&info.sealed?await sealStampPng(info):null;
  for(let p=1;p<=n;p++){
    doc.setPage(p); doc.setDrawColor(217,219,225); doc.setLineWidth(0.2); doc.line(14,H-20,W-(stamp?38:14),H-20);
    doc.setFontSize(7.5); doc.setTextColor(59,63,74);
    const lines=sealFootLines(info,p,n).flatMap(l=>doc.splitTextToSize(l,W-(stamp?58:28)));
    doc.text(lines,14,H-16);
    if(stamp) doc.addImage(stamp,'PNG',W-34,H-34,24,24);
  }
  doc.setTextColor(0,0,0);
}
// Piè di pagina HTML per le stampe dal browser (rapporti, commesse): la stampa non è un file che
// YouWorkforce vede, quindi qui c'è il codice ma non l'impronta. data-noi18n: è già nella lingua dei
// documenti, il traduttore della console non deve cambiarla.
function sealPrintFoot(info){
  return `<div class="seal-foot" data-noi18n lang="${sealDocLang(info)}"><div style="flex:1">${sealFootLines(info).map(sealEsc).join('<br>').replace(/(YW-[0-9A-Z]{4}-[0-9A-Z]{4}-[0-9A-Z]{4})/,'<span class="seal-code">$1</span>')}</div>${info&&info.sealed?sealStampSvg(info,84):''}</div>`;
}
// Foglio «Verifica» per Excel.
function sealXlsxSheet(info, title){
  const d=new Date(info&&info.issued_at||Date.now()), t=x=>sealT(info,x);
  return [[t('Documento'),title],[t('Generato da'),'YouWorkforce'],[t('Azienda'),info&&info.tenant||''],[t('Generato il'),d.toLocaleString(sealDocLoc(info))],
    [t('Codice di verifica'),info&&info.code||t('non disponibile')],
    [t('Sigillo'),info&&info.sealed?t('Privacy e sicurezza verificate · GDPR · NIS2 (tutti i controlli automatici richiesti superati alla generazione)')+(sealNotReq(info)?' — '+sealNotReq(info):''):t('non presente (controlli automatici richiesti non tutti superati alla generazione)')],
    [t('Come verificare'),t('Console › Verifica documento: inserisci il codice e, se vuoi, carica questo file per controllare che non sia stato modificato.')],
    [t('Nota'),t(SEAL_NOTE)]];
}
function sealMdLine(info){
  const d=new Date(info&&info.issued_at||Date.now());
  return '\n---\n_'+sealT(info,`Generato da YouWorkforce il ${sealDay(info,d)} alle ${sealHm(info,d)}`)
    +(info&&info.code?' · '+sealT(info,`codice di verifica ${info.code} (Console › Verifica documento)`):'')
    +(info&&info.sealed?' · '+sealT(info,'Privacy e sicurezza verificate')+' · GDPR · NIS2':'')+(sealNotReq(info)?' · '+sealNotReq(info):'')+'_\n';
}

// ---------------------------------------------------------------- Verifica documento
async function vVerificaDocumento(v){
  v.innerHTML=`<div class="page-h"><div><h1>Verifica documento</h1><div class="mut">Il codice nel piè di pagina dice se un documento è stato generato da YouWorkforce per la tua azienda. Se carichi anche il file controlliamo che non sia stato modificato.</div></div></div>
  <div class="card seal-verify"><div class="card-b col">
    <div class="field"><label for="svCode">Codice di verifica</label><input id="svCode" placeholder="YW-XXXX-XXXX-XXXX" autocapitalize="characters" spellcheck="false" autocomplete="off"></div>
    <div class="field"><label for="svFile">File del documento <span class="small mut">(facoltativo: PDF, Excel o Markdown)</span></label><input id="svFile" type="file" accept=".pdf,.xlsx,.md,application/pdf"></div>
    <div class="small mut">Il file non lascia il tuo computer: ne calcoliamo l’impronta qui e mandiamo solo quella. La verifica finisce nel registro attività.</div>
    <div><button type="button" class="btn" id="svGo">Verifica</button></div>
    <div id="svRes" aria-live="polite"></div></div></div>`;
  const go=async()=>{
    const code=$('#svCode').value.trim(), f=$('#svFile').files[0], out=$('#svRes');
    if(!code){ out.innerHTML='<div class="seal-res warn">Scrivi il codice che trovi nel piè di pagina del documento.</div>'; return; }
    let sha=null; if(f){ sha=await sealSha256(await f.arrayBuffer()); if(!sha){ out.innerHTML='<div class="seal-res warn">Questo browser non può calcolare l’impronta del file su questa pagina (serve https): verifico solo il codice.</div>'; } }
    let r; try{ r=await api('/documents/verify',{method:'POST',body:JSON.stringify({code,sha256:sha})}); }catch(e){ out.innerHTML=`<div class="seal-res bad">${sealEsc(friendlyError?friendlyError(e):e)}</div>`; return; }
    if(!r.found){ out.innerHTML=`<div class="seal-res bad"><b>Codice non trovato.</b> Nessun documento della tua azienda ha il codice ${sealEsc(r.code||code)}: il documento non viene da YouWorkforce, è di un’altra azienda o il codice è scritto male.</div>`; return; }
    const what=`«${sealEsc(r.title)}», generato da YouWorkforce per ${sealEsc(r.tenant)} il ${sealEsc(new Date(r.issued_at).toLocaleString('it-IT'))}${r.sealed?', con il sigillo «Privacy e sicurezza verificate»':''}.${(r.sealed&&(r.not_required||[]).length)?' '+sealEsc(sealNotReq(r)):''}`;
    if(r.file==='identico') out.innerHTML=`<div class="seal-res ok"><b>Autentico e non modificato.</b> ${what}</div>`;
    else if(r.file==='modificato') out.innerHTML=`<div class="seal-res bad"><b>Il file è stato modificato.</b> Il codice è valido (${what}) ma il file caricato non è identico a quello generato.</div>`;
    else if(r.file==='senza_impronta') out.innerHTML=`<div class="seal-res warn"><b>Codice autentico.</b> ${what} Per questo documento non c’è l’impronta del file (stampa dal browser): non si può controllare se è stato modificato.</div>`;
    else out.innerHTML=`<div class="seal-res ok"><b>Codice autentico.</b> ${what}${r.has_hash?' Carica il file per controllare anche che non sia stato modificato.':''}</div>`;
    if(typeof startI18n==='function') try{ startI18n(); }catch(e){}
  };
  $('#svGo').onclick=go; $('#svCode').onkeydown=e=>{ if(e.key==='Enter') go(); };
}

// Salva un PDF di jsPDF con codice di verifica, timbro (se c'è il sigillo) e impronta registrata.
async function sealPdfSave(doc, title, filename){
  const info=await sealDocStart(title,'pdf'); await sealPdfFooter(doc,info);
  const out=doc.output('arraybuffer'); await sealDocFinish(info,out);
  const a=document.createElement('a'); a.href=URL.createObjectURL(new Blob([out],{type:'application/pdf'})); a.download=filename;
  document.body.append(a); a.click(); a.remove(); setTimeout(()=>URL.revokeObjectURL(a.href),2000);
}
// Regole del piè di pagina per le stampe in una finestra a parte (che non carica app.css).
const SEAL_PRINT_CSS='.seal-foot{display:flex;align-items:flex-end;gap:16px;margin-top:20px;border-top:1px solid #D9DBE1;padding-top:10px;font-size:10px;color:#3b3f4a;line-height:1.5}'
  +'.seal-foot .seal-code{font-family:ui-monospace,Consolas,monospace;font-weight:600;color:#111318}.seal-foot svg{flex:none;transform:rotate(-8deg)}';
