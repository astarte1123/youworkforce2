//! Lotto 3 AI «Documenti» (piano AI approvato il 01/12/2026, docs/ai-copertura-2026-12-01.md).
//! - P1-2: rapporto post-incidente (D.Lgs 81/08) su un allarme preso in carico o chiuso. I fatti (orari in ora
//!   locale, durate, chi ha preso in carico e chiuso, passi della catena di avviso, persone coinvolte per nome,
//!   cronologia) li calcola il CODICE dal database; l'AI (feature `incident_report`, facoltativa) scrive solo
//!   la bozza delle sezioni in parole, ogni frase con le fonti verificate (riferimenti T/P/D veri), «DA
//!   COMPILARE» dove i dati non bastano. Salva solo una persona, che firma: ogni salvataggio è una nuova
//!   versione (app.incident_reports, mig 0196), mai sovrascritta; il marchio dell'AI viene dalle impronte di
//!   app.ai_drafts (lotto 2). Art. 9: uomo a terra, cadute, immobilità e allarmi da misure sanitarie solo con
//!   un server AI interno (con un fornitore esterno nulla parte, con il motivo).
//! - Report per ambito: l'ambito scelto seleziona davvero i dati (allarmi, check-in, escalation, ronde,
//!   interventi, ore e spese, IoT, dispositivi), solo per i moduli attivi e con gli stessi permessi e sedi
//!   delle pagine. Cifre calcolate dal codice; l'AI scrive solo il commento e i numeri che non sono nelle
//!   cifre vengono segnalati.
//! - Minimizzazione: al fornitore mai email, telefoni o coordinate; nomi solo nel rapporto post-incidente.
//! Regole salva-vita: qui si LEGGE soltanto. L'AI non prende in carico, non chiude, non silenzia, non fa
//! salire di livello un allarme, non cambia la reperibilità e non sta mai sul percorso di SOS, check-in o
//! escalation. Le uniche scritture sono della persona: il rapporto firmato e il report salvato.

use axum::{extract::{State, Path}, http::{HeaderMap, StatusCode}, Json};
use chrono::Duration;
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use std::collections::{HashMap, HashSet};
use uuid::Uuid;
use crate::state::{AppState, Session};
use crate::db;
use crate::api::*;
use crate::ai_centrale::{acl_vec, acl_sql, art9_etypes, health_metrics, art9_sql, ai_draft_save_sec, ai_draft_mark_sec, dur_words, esc_words,
    tl_text, trunc, cite_split, pos_words, strip_num, text_sha};

// ------------------------------------------------------------------ minimizzazione dei dati
/// Data all'inizio di `ch[i..]`: «30/11/2026», «30.11.26», «30-11» (giorno 1-31, mese 1-12, anno di 2 o 4
/// cifre facoltativo) oppure «2026-11-30». Ritorna dove finisce. Serve a non scambiare una data seguita da un
/// orario («30/11/2026 20:33») per un numero di telefono.
fn date_at(ch: &[char], i: usize) -> Option<usize> {
    let grp = |k: usize, min: usize, max: usize| -> Option<(usize, u32)> {
        let mut j = k; while j < ch.len() && ch[j].is_ascii_digit() && j - k < max { j += 1; }
        if j - k < min || (j < ch.len() && ch[j].is_ascii_digit()) { return None; }
        Some((j, ch[k..j].iter().collect::<String>().parse().ok()?))
    };
    let sep = |k: usize| k < ch.len() && matches!(ch[k], '/' | '.' | '-');
    // aaaa-mm-gg
    if let Some((j, _)) = grp(i, 4, 4) {
        if j < ch.len() && ch[j] == '-' { if let Some((j2, m)) = grp(j + 1, 1, 2) { if (1..=12).contains(&m) && j2 < ch.len() && ch[j2] == '-' {
            if let Some((j3, d)) = grp(j2 + 1, 1, 2) { if (1..=31).contains(&d) { return Some(j3); } } } } }
        return None;
    }
    let (j, d) = grp(i, 1, 2)?;
    if !(1..=31).contains(&d) || !sep(j) { return None; }
    let (j2, m) = grp(j + 1, 1, 2)?;
    if !(1..=12).contains(&m) { return None; }
    if sep(j2) && ch[j2] == ch[j] { if let Some((j3, _)) = grp(j2 + 1, 2, 4) { if j3 - j2 - 1 != 3 { return Some(j3); } } }
    Some(j2)
}
/// Numeri di telefono nel testo libero -> «[telefono nascosto]». Un numero è una sequenza di cifre con in
/// mezzo al massimo 3 separatori alla volta tra spazio, «-», «.», «/», «(», «)», che inizia con una cifra,
/// «+» o «(»: con 9-15 cifre, oppure con «+» e almeno 8 cifre. Esempi: «333 1234567», «333-1234567», «+39
/// 333-1234567», «(02) 1234567», «333/1234567», «+39 (0)2 1234 5678». Date («30/11/2026», «2026-11-30»),
/// orari («20:33»), importi e conteggi restano.
pub(crate) fn scrub_phones(s: &str) -> String {
    let ch: Vec<char> = s.chars().collect();
    let (mut out, mut last) = (String::new(), 0usize);
    for (a, b) in phone_spans_ch(&ch) { out.extend(&ch[last..a]); out.push_str("[telefono nascosto]"); last = b; }
    out.extend(&ch[last..]);
    out
}
/// Lotto 5: i numeri di telefono del testo come sono scritti (stessa regola di `scrub_phones`), per il recapito
/// dell'intervento da testo o email: si leggono nel core e NON vanno al fornitore AI.
pub(crate) fn phones_in(s: &str) -> Vec<String> {
    let ch: Vec<char> = s.chars().collect();
    phone_spans_ch(&ch).into_iter().map(|(a, b)| ch[a..b].iter().collect::<String>().trim().to_string()).collect()
}
/// Posizioni (in caratteri, [inizio, fine)) dei numeri di telefono: regola unica di `scrub_phones` e `phones_in`.
fn phone_spans_ch(ch: &[char]) -> Vec<(usize, usize)> {
    let n = ch.len();
    let is_sep = |c: char| matches!(c, ' ' | '-' | '.' | '/' | '(' | ')');
    let (mut spans, mut i) = (Vec::new(), 0usize);
    while i < n {
        let c = ch[i];
        let prev_ok = i == 0 || !(ch[i - 1].is_alphanumeric() || ch[i - 1] == '+');
        let lead = (c == '+' || c == '(') && ch.get(i + 1).is_some_and(|x| x.is_ascii_digit());
        if prev_ok && (c.is_ascii_digit() || lead) {
            if c.is_ascii_digit() { if let Some(e) = date_at(ch, i) { i = e; continue; } }
            // lotto 4: una data tra parentesi («(02/12/2026 17:27)») non è un numero di telefono
            if c == '(' { if let Some(e) = date_at(ch, i + 1) { i = e; continue; } }
            let plus = c == '+';
            let mut j = if lead { i + 1 } else { i };
            let (mut digits, mut end) = (0usize, j);
            while j < n {
                if ch[j].is_ascii_digit() { digits += 1; j += 1; end = j; continue; }
                let mut k = j; while k < n && k - j < 3 && is_sep(ch[k]) { k += 1; }
                if k > j && k < n && ch[k].is_ascii_digit() && date_at(ch, k).is_none() { j = k; } else { break; }
            }
            let next_ok = end >= n || !ch[end].is_alphanumeric();
            if next_ok && digits <= 15 && ((plus && digits >= 8) || digits >= 9) {
                spans.push((i, end)); i = end; continue;
            }
            // non è un telefono: si salta tutta la sequenza di cifre (una parte non diventa un telefono)
            let mut k = i + 1;
            while k < n && ch[k].is_ascii_digit() { k += 1; }
            i = k; continue;
        }
        i += 1;
    }
    spans
}
/// Coordinate nel testo libero (numero con almeno 4 decimali, es. 45.46427 o 9,18951) -> «[posizione nascosta]».
pub(crate) fn scrub_coords(s: &str) -> String {
    let ch: Vec<char> = s.chars().collect();
    let (mut out, mut i) = (String::new(), 0usize);
    while i < ch.len() {
        let prev_ok = i == 0 || !(ch[i - 1].is_alphanumeric() || ch[i - 1] == '.' || ch[i - 1] == ',');
        let st = if ch[i] == '-' && ch.get(i + 1).is_some_and(|c| c.is_ascii_digit()) { i + 1 } else { i };
        if prev_ok && ch[st].is_ascii_digit() {
            let mut j = st; while j < ch.len() && ch[j].is_ascii_digit() { j += 1; }
            let int_len = j - st;
            if int_len <= 3 && j < ch.len() && (ch[j] == '.' || ch[j] == ',') {
                let mut k = j + 1; while k < ch.len() && ch[k].is_ascii_digit() { k += 1; }
                if k - j - 1 >= 4 && (k >= ch.len() || !ch[k].is_alphanumeric()) {
                    out.push_str("[posizione nascosta]"); i = k; continue;
                }
            }
        }
        out.push(ch[i]); i += 1;
    }
    out
}
/// Testo libero verso il fornitore AI: niente email (nome della persona), telefoni né coordinate.
pub(crate) fn minimise(s: &str, names: &HashMap<String, String>) -> String { scrub_coords(&scrub_phones(&scrub_emails(s, names))) }

// ------------------------------------------------------------------ numeri nel testo dell'AI
/// Numeri di un testo: per ognuno la forma normalizzata (cifre senza zeri iniziali, «,» -> «.») e le parti.
/// Un numero attaccato a una lettera prima (T12, P1, «Persona3») non conta.
fn num_tokens(s: &str) -> Vec<(String, String, Vec<String>)> {
    let ch: Vec<char> = s.chars().collect();
    let mut out = vec![]; let mut i = 0usize;
    let norm = |p: &str| { let t = p.trim_start_matches('0'); if t.is_empty() { "0".to_string() } else { t.to_string() } };
    while i < ch.len() {
        if ch[i].is_ascii_digit() && (i == 0 || !ch[i - 1].is_alphanumeric()) {
            let st = i; let mut parts = vec![]; let mut seps = vec![]; let mut cur = String::new();
            while i < ch.len() {
                if ch[i].is_ascii_digit() { cur.push(ch[i]); i += 1; }
                else if matches!(ch[i], '.' | ',' | ':' | '/') && ch.get(i + 1).is_some_and(|c| c.is_ascii_digit()) && !cur.is_empty() {
                    parts.push(std::mem::take(&mut cur)); seps.push(if ch[i] == ',' { '.' } else { ch[i] }); i += 1;
                } else { break; }
            }
            if !cur.is_empty() { parts.push(cur); }
            let np: Vec<String> = parts.iter().map(|p| norm(p)).collect();
            let mut comp = String::new();
            for (k, p) in np.iter().enumerate() { if k > 0 { comp.push(seps[k - 1]); } comp.push_str(p); }
            out.push((ch[st..i].iter().collect(), comp, np));
        } else { i += 1; }
    }
    out
}
/// Revisione delle cifre: numeri del testo dell'AI che NON compaiono nei dati calcolati dal sistema (`facts`,
/// già in parole e in ora locale). Un numero va bene solo se c'è uguale nei dati: «20:33» come orario, «8» come
/// numero a sé (non basta che sia un pezzo di una data o di un orario). «19.04» vale come «19:04»; «30/11» vale
/// se nei dati c'è la data intera «30/11/2026». Riferimenti tra parentesi, numerazione delle righe, «art. 9»,
/// «D.Lgs 81/08» e i numeri di emergenza non contano. Ritorna i numeri da verificare (al massimo 20).
pub(crate) fn numbers_not_in(text: &str, facts: &str) -> Vec<String> {
    let mut comp: HashSet<String> = HashSet::new();
    for (_, c, p) in num_tokens(facts) {
        // giorno/mese di una data intera dei dati
        if p.len() == 3 && c.matches('/').count() == 2 { comp.insert(format!("{}/{}", p[0], p[1])); }
        comp.insert(c);
    }
    for w in ["112", "118", "115", "113", "1515", "81/8", "81/2008"] { comp.insert(w.to_string()); }
    let mut flagged: Vec<String> = vec![];
    for line in text.lines() {
        let l = line.trim();
        let l = strip_num(l).unwrap_or(l);
        let (clean, _, _) = cite_split(l, &HashSet::new());
        let low = clean.to_lowercase();
        let mut c2 = clean.clone();
        for pat in ["art. 9", "art.9", "articolo 9", "art 9", "d.lgs. 81/08", "d.lgs 81/08", "dlgs 81/08", "81/08", "81/2008"] {
            let mut from = 0usize;
            while let Some(k) = low[from..].find(pat) {
                let a = from + k; let b = a + pat.len();
                if c2.is_char_boundary(a) && c2.is_char_boundary(b) { c2.replace_range(a..b, &" ".repeat(pat.len())); }
                from = b;
            }
        }
        for (orig, c, p) in num_tokens(&c2) {
            // «19.04» scritto con il punto: orario se ore 0-23 e minuti di due cifre 0-59
            let as_time = (p.len() == 2 && c.contains('.') && !c.contains(':') && orig.split(['.', ',']).nth(1).is_some_and(|m| m.len() == 2)
                && p[0].parse::<u32>().is_ok_and(|h| h <= 23) && p[1].parse::<u32>().is_ok_and(|m| m <= 59)).then(|| format!("{}:{}", p[0], p[1]));
            let ok = comp.contains(&c) || as_time.is_some_and(|t| comp.contains(&t));
            if !ok && !flagged.contains(&orig) { flagged.push(orig); }
        }
    }
    flagged.truncate(20);
    flagged
}

// ------------------------------------------------------------------ persone dell'azienda
/// Persone dell'azienda: nome da mostrare (nome completo, altrimenti «Persona N» come `ai_people`), e
/// ricerca per email, telefono e recapiti (per chi ha preso in carico, chiuso, scritto note, è stato avvisato).
struct RepPeople { name: HashMap<Uuid, String>, by_email: HashMap<String, Uuid>, by_value: HashMap<String, Uuid>, email_name: HashMap<String, String> }
/// Revisione: un errore del database ferma il rapporto (mai un rapporto firmato con persone mancanti in silenzio).
async fn rep_people(st: &AppState, tid: Uuid) -> Result<RepPeople, (StatusCode, String)> {
    let rows = sqlx::query("SELECT id, lower(email) AS e, NULLIF(btrim(full_name),'') AS n, phone FROM app.users WHERE tenant_id=$1 ORDER BY created_at, id")
        .bind(tid).fetch_all(&st.owner_pool).await.map_err(ise)?;
    let mut p = RepPeople { name: HashMap::new(), by_email: HashMap::new(), by_value: HashMap::new(), email_name: HashMap::new() };
    for (i, r) in rows.iter().enumerate() {
        let id: Uuid = r.get("id"); let e: String = r.get("e");
        let n = r.try_get::<Option<String>,_>("n").ok().flatten().unwrap_or_else(|| format!("Persona {}", i + 1));
        p.name.insert(id, n.clone()); p.email_name.insert(e.clone(), n); p.by_email.insert(e.clone(), id); p.by_value.insert(e, id);
        if let Some(ph) = r.try_get::<Option<String>,_>("phone").ok().flatten().filter(|x| !x.trim().is_empty()) { p.by_value.insert(ph.trim().to_lowercase(), id); }
    }
    for r in sqlx::query("SELECT user_id, lower(btrim(value)) AS v FROM app.user_contact_methods WHERE tenant_id=$1")
        .bind(tid).fetch_all(&st.owner_pool).await.map_err(ise)? {
        if let Ok(Some(u)) = r.try_get::<Option<Uuid>,_>("user_id") { p.by_value.entry(r.get::<String,_>("v")).or_insert(u); }
    }
    Ok(p)
}

// ------------------------------------------------------------------ P1-2: fatti del rapporto post-incidente
pub(crate) const REP_SECTIONS: &[(&str, &str, &str)] = &[
    ("accaduto", "Cosa è successo", "COSA_E_SUCCESSO"), ("esito", "Esito", "ESITO"),
    ("fattori", "Fattori contributivi", "FATTORI_CONTRIBUTIVI"), ("azioni", "Azioni correttive", "AZIONI_CORRETTIVE")];
pub(crate) const TODO: &str = "DA COMPILARE";
const TL_MAX: usize = 120;
/// Fatti del rapporto, calcolati dal codice. `facts` va alla console, nel rapporto salvato e (in parole e
/// ora locale con `AiCtx::facts`) al fornitore; `sources` e `refs` sono le fonti citabili (T cronologia, P
/// persone, D1 dispositivo).
/// Revisione: `ext_facts` = gli stessi fatti senza testi liberi (note, esito, dettagli scritti a mano della
/// cronologia), per un fornitore AI esterno; `sha` = impronta dei fatti e delle fonti (il salvataggio la confronta
/// per non firmare frasi che citano una persona o una voce spostata nel frattempo).
pub(crate) struct RepFacts { pub facts: Value, pub ext_facts: Value, pub sources: Vec<Value>, pub refs: HashSet<String>, pub state: String, pub etype: String, pub sha: String }
/// Dettaglio di una voce della cronologia senza testo libero: note, esiti e note di attribuzione non ci sono;
/// restano chi ha agito e i dati della catena di avviso.
fn tl_structured(kind: &str, d: &Value, names: &HashMap<String, String>) -> String {
    match kind {
        "transition" => { let mut d2 = d.clone(); if let Some(o) = d2.as_object_mut() { o.remove("outcome"); } tl_text(kind, &d2, names) }
        "human_ack" | "assegnazione" | "esc_delivery" | "esc_delivery_failed" | "esc_nessun_destinatario" | "esc_rete_ultima_istanza" | "esc_ack_inbound" => tl_text(kind, d, names),
        _ => String::new(),
    }
}
const FREE_TEXT_OFF: &str = "testo libero non inviato al fornitore AI esterno";

pub(crate) async fn report_facts(st: &AppState, tid: Uuid, iid: Uuid) -> Result<RepFacts, (StatusCode, String)> {
    let h = sqlx::query("SELECT i.etype,i.state,i.priority,i.opened_at,i.closed_at,i.outcome,i.assigned_user,
            COALESCE(i.worker_user_id, d.assigned_user) AS wid, s.name AS site,
            d.id AS dev_id, NULLIF(btrim(d.label),'') AS dev_label,
            COALESCE(e.indoor,false) AS indoor, e.zone AS ev_zone, e.accuracy_m, (COALESCE(e.lat,b.lat) IS NOT NULL) AS has_gps,
            b.zone_name, b.floor, fp.name AS floorplan_name, es.step AS esc_step, es.status AS esc_status
          FROM app.incidents i
          LEFT JOIN app.sites s ON s.id=i.site_id AND s.tenant_id=i.tenant_id
          LEFT JOIN app.events e ON e.id=i.event_id AND e.tenant_id=i.tenant_id
          LEFT JOIN app.devices d ON d.id=e.device_id AND d.tenant_id=i.tenant_id
          LEFT JOIN app.beacons b ON b.beacon_uid=e.beacon_uid AND b.tenant_id=i.tenant_id
          LEFT JOIN app.floorplans fp ON fp.id=b.floorplan_id AND fp.tenant_id=i.tenant_id
          LEFT JOIN app.esc_alert_state es ON es.tenant_id=i.tenant_id AND es.incident_id=i.id
         WHERE i.id=$1 AND i.tenant_id=$2")
        .bind(iid).bind(tid).fetch_optional(&st.owner_pool).await.map_err(ise)?
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "allarme non trovato"))?;
    let p = rep_people(st, tid).await?;
    let etype: String = h.get("etype"); let state: String = h.get("state");
    let opened: Dt = h.get("opened_at"); let closed: Option<Dt> = h.try_get("closed_at").ok().flatten();
    let mut sources: Vec<Value> = vec![]; let mut refs: HashSet<String> = HashSet::new();

    // persone coinvolte, in ordine: lavoratore, chi ha preso in carico, chi ha chiuso, assegnatario, avvisati, note
    let mut persons: Vec<(Uuid, Vec<&'static str>)> = vec![];
    let add = |u: Option<Uuid>, role: &'static str, persons: &mut Vec<(Uuid, Vec<&'static str>)>| {
        let Some(u) = u else { return };
        if !p.name.contains_key(&u) { return; }
        match persons.iter_mut().find(|x| x.0 == u) { Some(x) => { if !x.1.contains(&role) { x.1.push(role); } } None => persons.push((u, vec![role])) }
    };
    let actor = |d: &Value| -> Option<Uuid> {
        d.get("user_id").and_then(|v| v.as_str()).and_then(|x| x.parse::<Uuid>().ok())
            .or_else(|| d.get("by").and_then(|v| v.as_str()).and_then(|e| p.by_email.get(&e.trim().to_lowercase()).copied()))
    };
    let wid: Option<Uuid> = h.try_get("wid").ok().flatten();
    add(wid, "lavoratore", &mut persons);

    let ack = sqlx::query("SELECT kind, detail, at FROM app.incident_timeline WHERE tenant_id=$1 AND incident_id=$2
            AND (kind='human_ack' OR (kind='esc_ack_inbound' AND coalesce(detail->>'applied','') IN ('ack','close'))) ORDER BY at, id LIMIT 1")
        .bind(tid).bind(iid).fetch_optional(&st.owner_pool).await.map_err(ise)?;
    let (ack_at, ack_by) = match &ack { Some(r) => (Some(r.get::<Dt,_>("at")), actor(&r.try_get::<Value,_>("detail").unwrap_or(Value::Null))), None => (None, None) };
    add(ack_by, "ha preso in carico", &mut persons);
    let clo = sqlx::query("SELECT kind, detail, at FROM app.incident_timeline WHERE tenant_id=$1 AND incident_id=$2
            AND ((kind='transition' AND detail->>'to'='chiuso') OR (kind='esc_ack_inbound' AND detail->>'applied'='close')) ORDER BY at DESC, id DESC LIMIT 1")
        .bind(tid).bind(iid).fetch_optional(&st.owner_pool).await.map_err(ise)?;
    let clo_detail = clo.as_ref().map(|r| r.try_get::<Value,_>("detail").unwrap_or(Value::Null)).unwrap_or(Value::Null);
    let clo_by = actor(&clo_detail);
    let clo_auto = clo_detail.get("by").and_then(|v| v.as_str()) == Some("sistema") || clo_detail.get("auto").and_then(|v| v.as_bool()) == Some(true)
        || (clo.is_some() && clo_by.is_none() && clo_detail.get("by").is_none());
    if state == "chiuso" { add(clo_by, "ha chiuso", &mut persons); }
    add(h.try_get::<Option<Uuid>,_>("assigned_user").ok().flatten(), "assegnatario", &mut persons);
    // avvisati dalla catena di avviso: recapiti del registro delle consegne ricondotti alle persone
    let mut notified: Vec<Uuid> = sqlx::query("SELECT DISTINCT lower(btrim(to_value)) AS v FROM app.esc_delivery_log WHERE tenant_id=$1 AND incident_id=$2")
        .bind(tid).bind(iid).fetch_all(&st.owner_pool).await.map_err(ise)?.iter()
        .filter_map(|r| p.by_value.get(&r.get::<String,_>("v")).copied()).collect();
    notified.sort_by(|a, b| p.name.get(a).cmp(&p.name.get(b))); notified.dedup();
    for u in notified { add(Some(u), "avvisato dalla catena di avviso", &mut persons); }

    // cronologia completa (fino a 120 voci) e conteggi esatti dal database
    let tl = sqlx::query("SELECT id,kind,detail,at FROM app.incident_timeline WHERE tenant_id=$1 AND incident_id=$2 ORDER BY at, id LIMIT $3")
        .bind(tid).bind(iid).bind((TL_MAX + 1) as i64).fetch_all(&st.owner_pool).await.map_err(ise)?;
    for r in tl.iter().take(TL_MAX) {
        let k: String = r.get("kind");
        if k == "nota" || k == "note" { add(actor(&r.try_get::<Value,_>("detail").unwrap_or(Value::Null)), "ha scritto una nota", &mut persons); }
    }
    let c = sqlx::query("SELECT count(*) FILTER (WHERE kind='esc_delivery') AS sent,
            count(DISTINCT detail->>'step') FILTER (WHERE kind='esc_delivery' AND coalesce(detail->>'rete_ultima_istanza','false')<>'true') AS steps,
            count(*) FILTER (WHERE kind='esc_delivery_failed') AS failed, count(*) FILTER (WHERE kind='esc_nessun_destinatario') AS norecip,
            count(*) FILTER (WHERE kind='esc_rete_ultima_istanza') AS fallback, count(*) FILTER (WHERE kind='esc_ack_inbound') AS inbound,
            count(*) FILTER (WHERE kind IN ('nota','note')) AS notes, count(*) AS total,
            min(at) FILTER (WHERE kind IN ('esc_delivery','notify_dispatched')) AS first_notice
          FROM app.incident_timeline WHERE tenant_id=$1 AND incident_id=$2")
        .bind(tid).bind(iid).fetch_one(&st.owner_pool).await.map_err(ise)?;
    let first_notice: Option<Dt> = c.try_get("first_notice").ok().flatten();

    // riferimenti: P (persone), D1 (dispositivo), T (cronologia)
    let mut pv = vec![]; let mut pref: HashMap<Uuid, String> = HashMap::new();
    for (k, (u, roles)) in persons.iter().enumerate() {
        let rf = format!("P{}", k + 1); let name = p.name.get(u).cloned().unwrap_or_default();
        pref.insert(*u, rf.clone());
        pv.push(json!({"rif":rf,"nome":name,"ruolo_nell_allarme":roles.join(", ")}));
        sources.push(json!({"ref":rf,"kind":"person","id":u,"name":name,"roles":roles}));
        refs.insert(rf);
    }
    let pname = |u: Option<Uuid>| -> Option<String> { u.and_then(|x| p.name.get(&x).cloned()) };
    let dev_id: Option<Uuid> = h.try_get("dev_id").ok().flatten();
    // revisione: solo l'etichetta del dispositivo (mai l'identificativo, che può essere l'IMEI o la SIM)
    let dev_name = dev_id.map(|_| h.try_get::<Option<String>,_>("dev_label").ok().flatten()
        .map(|x| minimise(&trunc(&x, 80), &p.email_name)).unwrap_or_else(|| "dispositivo senza etichetta".into()));
    if let Some(d) = dev_id {
        sources.push(json!({"ref":"D1","kind":"device","id":d,"name":dev_name.clone().unwrap_or_default()}));
        refs.insert("D1".into());
    }
    let mut cron = vec![]; let mut cron_ext = vec![];
    for (k, r) in tl.iter().take(TL_MAX).enumerate() {
        let rf = format!("T{}", k + 1); let kind: String = r.get("kind"); let at: Dt = r.get("at"); let id: Uuid = r.get("id");
        let dj = r.try_get::<Value,_>("detail").unwrap_or(Value::Null);
        let det = minimise(&tl_text(&kind, &dj, &p.email_name), &p.email_name);
        let det_s = minimise(&tl_structured(&kind, &dj, &p.email_name), &p.email_name);
        let mut v = json!({"rif":rf,"quando":at.to_rfc3339(),"evento_cronologia":kind});
        let mut ve = v.clone();
        if !det.is_empty() { v["dettaglio"] = json!(det); }
        if !det_s.is_empty() { ve["dettaglio"] = json!(det_s); } else if !det.is_empty() { ve["dettaglio"] = json!(FREE_TEXT_OFF); }
        cron.push(v); cron_ext.push(ve);
        sources.push(json!({"ref":rf,"kind":"timeline","id":id,"tl_kind":kind,"at":at.to_rfc3339()}));
        refs.insert(rf);
    }
    let mins = |a: Option<Dt>, b: Option<Dt>| -> Option<String> { match (a, b) { (Some(a), Some(b)) if b >= a => Some(dur_words((b - a).num_minutes())), _ => None } };
    let n = |k: &str| c.try_get::<i64,_>(k).unwrap_or(0);
    let outcome = h.try_get::<Option<String>,_>("outcome").ok().flatten().filter(|x| !x.trim().is_empty()).map(|x| minimise(&trunc(&x, 1000), &p.email_name));
    let chiuso_da = if state != "chiuso" { None } else if let Some(n) = pname(clo_by) { Some(n) } else if clo_auto { Some("chiusura automatica del sistema".to_string()) } else { None };
    let facts = json!({
        "allarme": {"tipo_allarme": etype, "descrizione_del_tipo": crate::catalogs::event_description(&etype),
            "salva_vita": if LIFE_SAFETY.contains(&etype.as_str()) { "sì" } else { "no" }, "priorita": h.get::<i32,_>("priority"), "stato": state,
            "sede": h.try_get::<Option<String>,_>("site").ok().flatten(), "posizione": pos_words(&h),
            "lavoratore": wid.and_then(|u| pref.get(&u).map(|r| json!({"rif": r, "nome": p.name.get(&u)})).or_else(|| p.name.get(&u).map(|n| json!(n)))).unwrap_or(json!("non indicato")),
            "dispositivo": dev_name.map(|n| json!({"rif":"D1","nome":n})).unwrap_or(json!("nessuno"))},
        "orari": {"aperto_il": opened.to_rfc3339(), "primo_avviso_il": first_notice.map(|t| t.to_rfc3339()),
            "preso_in_carico_il": ack_at.map(|t| t.to_rfc3339()), "preso_in_carico_da": pname(ack_by),
            "chiuso_il": closed.map(|t| t.to_rfc3339()), "chiuso_da": chiuso_da},
        "durate": {"dall_apertura_alla_presa_in_carico": mins(Some(opened), ack_at), "dal_primo_avviso_alla_presa_in_carico": mins(first_notice, ack_at),
            "dall_apertura_alla_chiusura": mins(Some(opened), closed)},
        "catena_di_avviso": {"situazione": esc_words(h.try_get::<Option<String>,_>("esc_status").ok().flatten().as_deref(), h.try_get::<Option<i32>,_>("esc_step").ok().flatten())
                .unwrap_or_else(|| "nessun avviso partito dalla catena di avviso".into()),
            "passi_avvisati": n("steps"), "avvisi_inviati": n("sent"), "avvisi_non_riusciti": n("failed"), "senza_reperibili_raggiungibili": n("norecip"),
            "rete_di_ultima_istanza": if n("fallback") > 0 { "sì" } else { "no" }, "risposte_dei_reperibili_via_sms_o_chiamata": n("inbound")},
        "esito": outcome.unwrap_or_else(|| "non indicato".into()),
        "persone_coinvolte": pv,
        "cronologia": cron,
        "voci_di_cronologia": n("total"), "note_nella_cronologia": n("notes"),
    });
    let mut facts = facts;
    if (n("total") as usize) > TL_MAX { facts["cronologia_nota"] = json!(format!("nel rapporto le prime {TL_MAX} voci della cronologia su {}", n("total"))); }
    let mut ext_facts = facts.clone();
    ext_facts["cronologia"] = json!(cron_ext);
    if ext_facts["esito"] != json!("non indicato") { ext_facts["esito"] = json!(FREE_TEXT_OFF); }
    let sha = text_sha(&serde_json::to_string(&json!([&facts, &sources])).unwrap_or_default());
    Ok(RepFacts { facts, ext_facts, sources, refs, state, etype, sha })
}

/// Il rapporto si scrive su un allarme preso in carico o chiuso.
fn report_state_ok(state: &str) -> bool { matches!(state, "preso_in_carico" | "chiuso") }
const STATE_MSG: &str = "il rapporto sull'allarme si scrive quando l'allarme è preso in carico o chiuso: prima prendi in carico l'allarme";

/// Disponibilità della bozza dell'AI per un allarme: (accesa, motivo se spenta, nome del fornitore).
async fn report_ai_state(st: &AppState, tid: Uuid, iid: Uuid) -> (bool, Option<String>, Option<String>) {
    let Some(c) = ai_conn(st, tid).await else { return (false, None, None) };
    let prov = Some(ai_provider_name(&c));
    if !c.onprem && incident_is_art9(st, tid, iid).await {
        return (false, Some(art9_health_reason(&c, "Bozza dell'AI non disponibile per questo allarme")), prov);
    }
    (ai_feature_on(st, tid, "incident_report").await, None, prov)
}

/// Intestazione di sezione nel testo dell'AI («## COSA_E_SUCCESSO», «Esito:», «**Azioni correttive**»).
fn header_key(line: &str) -> Option<&'static str> {
    let t = line.trim().trim_matches(|c: char| c == '#' || c == '*' || c == ':' || c == ' ' || c == '-');
    if t.is_empty() || t.chars().count() > 40 { return None; }
    let n: String = t.to_uppercase().chars().map(|c| match c { 'È' | 'É' => 'E', ' ' | '-' | '\'' | '’' => '_', c => c }).collect();
    let n = n.replace("__", "_");
    REP_SECTIONS.iter().find(|(k, title, code)| n == *code || n == title.to_uppercase().replace(['è', 'È'], "E").replace(' ', "_") || n == k.to_uppercase()).map(|x| x.0)
}
fn is_todo(t: &str) -> bool {
    let n: String = t.to_uppercase().chars().filter(|c| c.is_alphabetic() || *c == ' ').collect();
    n.split_whitespace().collect::<Vec<_>>().join(" ") == TODO
}
/// Una sezione in parole: frasi con le fonti verificate. Vuota o «DA COMPILARE» = da compilare.
pub(crate) struct Sec { pub lines: Vec<(String, Vec<String>)>, pub dropped: usize, pub todo: bool }
impl Sec {
    /// Testo canonico (una frase per riga, fonti tra parentesi quadre): è quello di cui si registra l'impronta.
    pub(crate) fn text(&self) -> String {
        if self.todo { return TODO.into(); }
        self.lines.iter().map(|(t, r)| format!("{t}{}", r.iter().map(|x| format!(" [{x}]")).collect::<String>())).collect::<Vec<_>>().join("\n")
    }
    pub(crate) fn json_lines(&self) -> Value { json!(self.lines.iter().map(|(t, r)| json!({"text":t,"refs":r})).collect::<Vec<_>>()) }
    /// Revisione: ogni riferimento legato alla sua fonte stabile (tipo e id veri), non alla posizione.
    pub(crate) fn json_lines_ids(&self, sources: &[Value]) -> Value {
        json!(self.lines.iter().map(|(t, r)| json!({"text":t,"refs":r,"sources":r.iter().filter_map(|x| sources.iter().find(|s| s["ref"].as_str() == Some(x.as_str()))
            .map(|s| json!({"ref":x,"kind":s["kind"],"id":s["id"]}))).collect::<Vec<_>>()})).collect::<Vec<_>>())
    }
}
/// Frasi di una sezione (testo dell'AI o della persona) con le fonti verificate sui riferimenti veri.
pub(crate) fn parse_sec(body: &str, valid: &HashSet<String>) -> Sec {
    let mut lines = vec![]; let mut dropped = 0usize;
    for l in body.lines() {
        let l = l.trim().trim_start_matches(|c: char| c == '*' || c == '#' || c == '\t');
        let l = strip_num(l).or_else(|| l.strip_prefix("- ")).or_else(|| l.strip_prefix("• ")).unwrap_or(l).trim();
        if l.is_empty() || is_todo(l) { continue; }
        let (t, r, d) = cite_split(l, valid); dropped += d;
        if !t.is_empty() { lines.push((trunc(&t, 1000), r)); }
        if lines.len() >= 30 { break; }
    }
    let todo = lines.is_empty();
    Sec { lines, dropped, todo }
}
/// Sezioni dal testo dell'AI. None se non c'è nemmeno un'intestazione riconosciuta.
pub(crate) fn parse_sections(text: &str, valid: &HashSet<String>) -> Option<HashMap<&'static str, Sec>> {
    let mut cur: Option<&'static str> = None; let mut buf: HashMap<&'static str, String> = HashMap::new(); let mut any = false;
    for line in text.lines() {
        if let Some(k) = header_key(line) { cur = Some(k); any = true; buf.entry(k).or_default(); continue; }
        // intestazione con il testo sulla stessa riga («Esito: chiuso dal reperibile [T4]»)
        if let Some((h, rest)) = line.split_once(':') { if let Some(k) = header_key(h) { cur = Some(k); any = true; buf.entry(k).or_default().push_str(&format!("{rest}\n")); continue; } }
        if let Some(k) = cur { buf.entry(k).or_default().push_str(&format!("{line}\n")); }
    }
    if !any { return None; }
    Some(REP_SECTIONS.iter().map(|(k, _, _)| (*k, parse_sec(buf.get(k).map(|s| s.as_str()).unwrap_or(""), valid))).collect())
}

const REPORT_SYS: &str = "Sei l'assistente di chi redige il RAPPORTO POST-INCIDENTE (D.Lgs 81/08) di YouWorkforce. Scrivi la BOZZA delle sezioni in parole usando SOLO i dati. Orari, durate, chi ha preso in carico e chiuso, passi della catena di avviso e persone coinvolte li calcola il sistema e la pagina li mostra accanto alla bozza: non ricalcolarli e non scrivere numeri che non siano nei dati; cita invece la voce con il suo riferimento. Formato obbligatorio: quattro sezioni in quest'ordine, ognuna con la sua intestazione su una riga da sola:\n## COSA_E_SUCCESSO\n## ESITO\n## FATTORI_CONTRIBUTIVI\n## AZIONI_CORRETTIVE\nSotto ogni intestazione frasi brevi, una per riga; ogni frase finisce con i riferimenti dei dati da cui viene, tra parentesi quadre (es. [T3] [P1]): usa solo i valori «rif» presenti nei dati, mai riferimenti inventati. Se i dati non bastano per una sezione (di solito fattori contributivi e azioni correttive, che decide chi fa l'indagine) scrivi sotto l'intestazione soltanto: DA COMPILARE. Non inventare cause, testimoni, lesioni, diagnosi, decisioni o misure. È una bozza che una persona rilegge, corregge e firma.";

const REPORT_EXT_NOTE: &str = "Con questo fornitore AI esterno note, esito e testi liberi della cronologia NON sono nei dati (possono contenere dati sulla salute): non dedurli e non inventarli; le parti che ne avrebbero bisogno restano DA COMPILARE e le scrive la persona.";

/// Sezioni vuote (tutte da compilare): il rapporto si scrive anche senza AI.
fn empty_sections() -> Vec<Value> {
    REP_SECTIONS.iter().map(|(k, t, _)| json!({"key":k,"title":t,"text":TODO,"lines":[],"todo":true,"ai":false})).collect()
}
async fn latest_version(st: &AppState, tid: Uuid, iid: Uuid) -> Result<i32, (StatusCode, String)> {
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let v: Option<i32> = sqlx::query_scalar("SELECT max(version) FROM app.incident_reports WHERE tenant_id=$1 AND incident_id=$2")
        .bind(tid).bind(iid).fetch_one(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    Ok(v.unwrap_or(0))
}

/// Revisione: sezioni dell'ultima versione firmata, con i riferimenti delle frasi riportati alle fonti di adesso
/// (per tipo e id veri: una voce o una persona che ha cambiato posizione resta la stessa; una fonte sparita viene
/// tolta). Servono a precompilare «Nuova versione» e a portare avanti il marchio dell'AI.
async fn prev_sections(st: &AppState, tid: Uuid, iid: Uuid, cur: &[Value]) -> Result<Option<(i32, HashMap<String, (String, Value)>)>, (StatusCode, String)> {
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let r = sqlx::query("SELECT version, sections, facts->'fonti' AS fonti FROM app.incident_reports WHERE tenant_id=$1 AND incident_id=$2 ORDER BY version DESC LIMIT 1")
        .bind(tid).bind(iid).fetch_optional(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    let Some(r) = r else { return Ok(None) };
    let old: Vec<Value> = r.try_get::<Option<Value>,_>("fonti").ok().flatten().and_then(|v| v.as_array().cloned()).unwrap_or_default();
    let key = |s: &Value| format!("{}|{}", s["kind"].as_str().unwrap_or(""), s["id"].as_str().unwrap_or(""));
    let now_ref: HashMap<String, String> = cur.iter().map(|s| (key(s), s["ref"].as_str().unwrap_or("").to_string())).collect();
    let mut out = HashMap::new();
    for sec in r.get::<Value,_>("sections").as_array().cloned().unwrap_or_default() {
        let k = sec["key"].as_str().unwrap_or("").to_string();
        let text = if sec["todo"].as_bool() == Some(true) { TODO.to_string() } else {
            sec["lines"].as_array().cloned().unwrap_or_default().iter().map(|l| {
                let ids: Vec<String> = match l["sources"].as_array() {
                    Some(a) => a.iter().map(key).collect(),
                    None => l["refs"].as_array().cloned().unwrap_or_default().iter()
                        .filter_map(|x| old.iter().find(|s| s["ref"] == *x).map(key)).collect(),
                };
                let refs: String = ids.iter().filter_map(|i| now_ref.get(i)).map(|x| format!(" [{x}]")).collect();
                format!("{}{refs}", l["text"].as_str().unwrap_or(""))
            }).collect::<Vec<_>>().join("\n")
        };
        out.insert(k, (text, sec["ai"].clone()));
    }
    Ok(Some((r.get::<i32,_>("version"), out)))
}

/// P1-2: dati del rapporto post-incidente (sempre, anche senza AI) e disponibilità della bozza dell'AI.
pub async fn incident_report_facts(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_cap(&s, "incidents.handle")?;
    guard_incident_site(&st, &s, id).await?;
    let f = report_facts(&st, tid, id).await?;
    let latest = latest_version(&st, tid, id).await?;
    let (on, off, prov) = report_ai_state(&st, tid, id).await;
    let onprem = ai_conn(&st, tid).await.map(|c| c.onprem).unwrap_or(false);
    // revisione: «Nuova versione» parte dal testo dell'ultima versione firmata (con il suo marchio dell'AI)
    let prev = prev_sections(&st, tid, id, &f.sources).await?;
    let sections: Vec<Value> = match &prev {
        Some((_, m)) => REP_SECTIONS.iter().map(|(k, t, _)| { let (txt, ai) = m.get(*k).cloned().unwrap_or((TODO.to_string(), Value::Null));
            json!({"key":k,"title":t,"text":txt,"todo":is_todo(&txt),"prev_ai":ai}) }).collect(),
        None => empty_sections(),
    };
    Ok(Json(json!({"facts":f.facts,"sources":f.sources,"facts_sha":f.sha,"state":f.state,"etype":f.etype,"can_report":report_state_ok(&f.state),
        "state_note": if report_state_ok(&f.state) { Value::Null } else { json!(STATE_MSG) },
        "latest_version":latest,"sections":sections,"ai":{"on":on,"off_reason":off,"provider_label":prov,"free_text":onprem}})))
}

/// P1-2: bozza delle sezioni in parole scritta dall'AI (feature `incident_report`). Sola lettura: l'allarme,
/// la catena di avviso e la reperibilità restano come sono. Ogni sezione dell'AI lascia la sua impronta in
/// app.ai_drafts (`draft_id`) per il marchio al salvataggio.
pub async fn incident_report_ai(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_any_module(&st, tid, &["assistant"]).await?;
    require_cap(&s, "incidents.handle")?;
    guard_incident_site(&st, &s, id).await?;
    let c = ai_gate(&st, tid, "incident_report").await?;
    // prima i dati (allarme di un'altra azienda: 404, nulla al fornitore), poi stato e art. 9
    let f = report_facts(&st, tid, id).await?;
    if !report_state_ok(&f.state) { return Err(err(StatusCode::CONFLICT, STATE_MSG)); }
    if !c.onprem && incident_is_art9(&st, tid, id).await {
        return Err(err(StatusCode::FORBIDDEN, &art9_health_reason(&c, "Bozza dell'AI del rapporto non disponibile per questo allarme")));
    }
    let cx = ai_ctx(&st, tid, ai_lang(&h)).await;
    ai_admit(&st, &s, "incident_report", "").await?; // AI-10
    // revisione: con un fornitore esterno nessun testo libero (note, esito, dettagli scritti a mano), che può
    // contenere dati sulla salute («malore», «sospetta frattura»): solo i dati strutturati
    let facts_txt = cx.facts(if c.onprem { &f.facts } else { &f.ext_facts });
    let user = format!("Dati dell'allarme calcolati dal sistema (ogni dato citabile ha il suo «rif»):\n{facts_txt}{}",
        if c.onprem { String::new() } else { format!("\n\n{REPORT_EXT_NOTE}") });
    let out = ai_chat(&st, &c, AiClass::Button, &cx.sys(&format!("{REPORT_SYS} {AI_SAFE}")), &user).await
        .map_err(|e| err(StatusCode::BAD_GATEWAY, &e))?;
    let secs = parse_sections(&out, &f.refs)
        .ok_or_else(|| err(StatusCode::BAD_GATEWAY, "l'AI non ha scritto le sezioni del rapporto: riprova tra poco"))?;
    if secs.values().all(|x| x.todo) {
        return Err(err(StatusCode::BAD_GATEWAY, "l'AI non ha scritto nessuna sezione del rapporto (tutte «da compilare»): riprova tra poco o compila tu le sezioni"));
    }
    let prov = ai_provider_name(&c);
    let mut out_secs = vec![]; let mut dropped = 0usize;
    for (k, title, _) in REP_SECTIONS {
        let sec = &secs[k]; dropped += sec.dropped;
        let text = sec.text();
        let draft = if sec.todo { None } else { ai_draft_save_sec(&st, &s, "rapporto", Some(id), Some(k), &text, &prov).await };
        out_secs.push(json!({"key":k,"title":title,"text":text,"lines":sec.json_lines(),"todo":sec.todo,"ai":!sec.todo,"draft_id":draft,
            "dropped_refs":sec.dropped,"numbers_to_check": if sec.todo { json!([]) } else { json!(numbers_not_in(&text, &facts_txt)) }}));
    }
    audit(&st, tid, &s.email, "ai_incident_report_draft", json!({"id":id,"sezioni_ai":out_secs.iter().filter(|x| x["ai"] == true).count(),
        "riferimenti_scartati":dropped,"fornitore":prov})).await;
    Ok(Json(json!({"provider":c.provider,"provider_label":prov,"sections":out_secs,"dropped_refs":dropped,"facts":f.facts,"sources":f.sources,
        "facts_sha":f.sha,"free_text":c.onprem})))
}

#[derive(Deserialize)] pub struct RepSecIn { pub key: String, #[serde(default)] pub text: String, #[serde(default)] pub draft_id: Option<Uuid> }
/// Revisione: `expected_version` (ultima versione che la persona ha visto, 0 se nessuna) e `facts_sha` (impronta dei
/// fatti ricevuti con GET /report o con la bozza dell'AI) sono obbligatori.
#[derive(Deserialize)] pub struct RepSave { pub sections: Vec<RepSecIn>, #[serde(default)] pub expected_version: Option<i32>, #[serde(default)] pub facts_sha: Option<String> }
const REP_MAX_JSON: usize = 40_000;
/// P1-2: la persona firma e salva il rapporto. I fatti li ricalcola il core (mai quelli della console); le
/// fonti delle frasi si verificano di nuovo sui riferimenti veri; ogni sezione è marcata come testo dell'AI
/// solo con la sua impronta (`ai_draft_mark`: uguale = dell'AI, diversa = modificata da chi firma, id falso =
/// errore). Ogni salvataggio è una NUOVA versione: nessun rapporto firmato si sovrascrive.
pub async fn incident_report_save(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>, Json(b): Json<RepSave>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_cap(&s, "incidents.handle")?;
    guard_incident_site(&st, &s, id).await?;
    let f = report_facts(&st, tid, id).await?;
    if !report_state_ok(&f.state) { return Err(err(StatusCode::CONFLICT, STATE_MSG)); }
    let Some(expected) = b.expected_version else {
        return Err(err(StatusCode::BAD_REQUEST, "manca la versione da cui parte il rapporto: riapri il rapporto e salva di nuovo"));
    };
    match b.facts_sha.as_deref() {
        None => return Err(err(StatusCode::BAD_REQUEST, "mancano i dati del rapporto che hai letto: riapri il rapporto e salva di nuovo")),
        Some(x) if x != f.sha => return Err(err(StatusCode::CONFLICT, "i dati dell'allarme sono cambiati da quando hai aperto il rapporto (nuova voce di cronologia, persona o orario): ricarica il rapporto, controlla le fonti e salva di nuovo")),
        _ => {}
    }
    for x in &b.sections {
        if !REP_SECTIONS.iter().any(|(k, _, _)| *k == x.key) { return Err(err(StatusCode::BAD_REQUEST, "sezione del rapporto sconosciuta")); }
        if x.text.chars().count() > 4000 { return Err(err(StatusCode::BAD_REQUEST, "sezione troppo lunga: al massimo 4000 caratteri")); }
    }
    let names = ai_people(&st, tid).await;
    let cx = ai_ctx(&st, tid, ai_lang(&h)).await;
    let facts_txt = cx.facts(&f.facts);
    let prev = prev_sections(&st, tid, id, &f.sources).await?.map(|x| x.1).unwrap_or_default();
    let mut secs = vec![]; let (mut provider, mut n_ai, mut n_edit) = (None::<String>, 0i32, 0i32);
    for (k, title, _) in REP_SECTIONS {
        let inp = b.sections.iter().find(|x| x.key == *k);
        let raw = inp.map(|x| x.text.trim().to_string()).unwrap_or_default();
        let raw = if raw.is_empty() { TODO.to_string() } else { raw };
        let draft = inp.and_then(|x| x.draft_id);
        // revisione: un'impronta vale solo nella sua sezione (messaggio chiaro prima del controllo generale)
        if let Some(d) = draft { draft_section_check(&st, tid, d, k).await?; }
        let mark = if is_todo(&raw) { None } else { ai_draft_mark_sec(&st, &s, &["rapporto"], Some(id), Some(k), draft, &raw).await? };
        let sec = parse_sec(&scrub_emails(&raw, &names), &f.refs);
        let text = sec.text();
        // revisione: «Nuova versione» porta avanti il marchio dell'AI della versione precedente (uguale = com'era,
        // cambiato = testo dell'AI modificato da chi firma)
        let carried = if mark.is_none() && !sec.todo {
            prev.get(*k).and_then(|(pt, pa)| pa.get("provider").and_then(|x| x.as_str())
                .map(|pv| (pv.to_string(), pa.get("edited").and_then(|x| x.as_bool()).unwrap_or(false) || *pt != text)))
        } else { None };
        let ai = match (&mark, carried) {
            (Some(m), _) => Some((m.provider.clone(), m.edited)),
            (None, Some(c)) => Some(c),
            _ => None,
        }.map(|(pv, ed)| { n_ai += 1; if ed { n_edit += 1; } provider.get_or_insert(pv.clone()); json!({"provider":pv,"edited":ed}) });
        secs.push(json!({"key":k,"title":title,"text":text,"lines":sec.json_lines_ids(&f.sources),"todo":sec.todo,"ai":ai,"dropped_refs":sec.dropped,
            "numbers_to_check": if sec.todo { json!([]) } else { json!(numbers_not_in(&text, &facts_txt)) }}));
    }
    if serde_json::to_string(&secs).map(|x| x.len()).unwrap_or(0) > REP_MAX_JSON {
        return Err(err(StatusCode::BAD_REQUEST, "rapporto troppo lungo: accorcia le sezioni (in tutto circa 30 000 caratteri)"));
    }
    // revisione: nome e ruolo di chi firma fotografati alla firma (il rapporto mostra quelli di allora)
    let who = sqlx::query("SELECT COALESCE(NULLIF(btrim(full_name),''), email) AS n, role FROM app.users WHERE id=$1 AND tenant_id=$2")
        .bind(s.user_id).bind(tid).fetch_optional(&st.owner_pool).await.map_err(ise)?;
    let (signer, signer_role): (String, Option<String>) = match &who {
        Some(r) => (r.get("n"), r.try_get::<String,_>("role").ok().map(|x| ai_role_label(&x).map(String::from).unwrap_or_else(|| x.replace('_', " ")))),
        None => (String::new(), None),
    };
    let mut stored = f.facts.clone(); stored["fonti"] = json!(f.sources);
    let now = st.clock.now();
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let cur: Option<i32> = sqlx::query_scalar("SELECT max(version) FROM app.incident_reports WHERE tenant_id=$1 AND incident_id=$2")
        .bind(tid).bind(id).fetch_one(&mut *tx).await.map_err(ise)?;
    let cur = cur.unwrap_or(0);
    if expected != cur {
        return Err(err(StatusCode::CONFLICT, &format!("nel frattempo è stata salvata la versione {cur} del rapporto: riapri il rapporto, rileggi l'ultima versione e salva di nuovo")));
    }
    let row = sqlx::query("INSERT INTO app.incident_reports(tenant_id,incident_id,version,facts,sections,ai_provider,ai_sections,ai_edited,signed_by,signer_name,signer_role,signed_at,created_at)
            VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$12) RETURNING id, version")
        .bind(tid).bind(id).bind(cur + 1).bind(&stored).bind(json!(secs)).bind(&provider).bind(n_ai).bind(n_edit).bind(s.user_id).bind(&signer).bind(&signer_role).bind(now)
        .fetch_one(&mut *tx).await;
    let row = match row {
        Ok(r) => r,
        Err(e) if e.to_string().contains("incident_reports_version_uq") =>
            return Err(err(StatusCode::CONFLICT, "un'altra persona ha appena salvato una versione del rapporto: riapri il rapporto e salva di nuovo")),
        Err(e) if e.to_string().contains("incident_reports_len_chk") => return Err(err(StatusCode::BAD_REQUEST, "rapporto troppo lungo: accorcia le sezioni (in tutto circa 30 000 caratteri)")),
        Err(e) => return Err(ise(e)),
    };
    tx.commit().await.map_err(ise)?;
    let rid: Uuid = row.get("id"); let ver: i32 = row.get("version");
    audit(&st, tid, &s.email, "incident_report_saved", json!({"id":rid,"allarme":id,"versione":ver,"sezioni_ai":n_ai,"sezioni_ai_modificate":n_edit,"fornitore":provider})).await;
    let list = reports_of(&st, tid, id).await?;
    Ok(Json(json!({"ok":true,"id":rid,"version":ver,"report":list.into_iter().find(|x| x["id"] == json!(rid))})))
}

async fn reports_of(st: &AppState, tid: Uuid, iid: Uuid) -> Result<Vec<Value>, (StatusCode, String)> {
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    // revisione: nome e ruolo fotografati alla firma; dopo un'anonimizzazione «persona anonimizzata»
    let rows = sqlx::query("SELECT r.id,r.version,r.facts,r.sections,r.ai_provider,r.ai_sections,r.ai_edited,r.signed_at,
            CASE WHEN u.anonymized_at IS NOT NULL THEN NULL ELSE r.signer_role END AS signer_role,
            CASE WHEN u.anonymized_at IS NOT NULL THEN 'persona anonimizzata' ELSE COALESCE(NULLIF(r.signer_name,''), '—') END AS signer
          FROM app.incident_reports r LEFT JOIN app.users u ON u.id=r.signed_by AND u.tenant_id=r.tenant_id
         WHERE r.tenant_id=$1 AND r.incident_id=$2 ORDER BY r.version DESC LIMIT 50")
        .bind(tid).bind(iid).fetch_all(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    Ok(rows.iter().map(|r| json!({"id":r.get::<Uuid,_>("id"),"version":r.get::<i32,_>("version"),"facts":r.get::<Value,_>("facts"),
        "sections":r.get::<Value,_>("sections"),"ai_provider":r.try_get::<Option<String>,_>("ai_provider").ok().flatten(),
        "ai_sections":r.get::<i32,_>("ai_sections"),"ai_edited":r.get::<i32,_>("ai_edited"),"signed_at":r.get::<Dt,_>("signed_at").to_rfc3339(),
        "signer":r.get::<String,_>("signer"),"signer_role":r.try_get::<Option<String>,_>("signer_role").ok().flatten()})).collect())
}
/// Impronta usata in un'altra sezione del rapporto: errore chiaro.
async fn draft_section_check(st: &AppState, tid: Uuid, d: Uuid, k: &str) -> Result<(), (StatusCode, String)> {
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let sec: Option<Option<String>> = sqlx::query_scalar("SELECT section FROM app.ai_drafts WHERE id=$1 AND tenant_id=$2").bind(d).bind(tid)
        .fetch_optional(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    if let Some(Some(x)) = sec { if x != k {
        return Err(err(StatusCode::BAD_REQUEST, "testo dell'AI di un'altra sezione del rapporto: il marchio vale solo nella sezione per cui l'AI l'ha scritto"));
    } }
    Ok(())
}
/// P1-2: rapporti firmati di un allarme (tutte le versioni, dalla più recente), nella scheda dell'allarme.
pub async fn incident_reports_list(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_any_cap(&s, &["incidents.view", "incidents.handle"])?;
    guard_incident_site(&st, &s, id).await?;
    let ok: Option<Uuid> = sqlx::query_scalar("SELECT id FROM app.incidents WHERE id=$1 AND tenant_id=$2").bind(id).bind(tid)
        .fetch_optional(&st.owner_pool).await.map_err(ise)?;
    if ok.is_none() { return Err(err(StatusCode::NOT_FOUND, "allarme non trovato")); }
    Ok(Json(json!(reports_of(&st, tid, id).await?)))
}

// ------------------------------------------------------------------ report per ambito
pub(crate) struct ScopeDef { pub key: &'static str, pub label: &'static str, pub what: &'static str, pub mods: &'static [&'static str] }
pub(crate) const SCOPES: &[ScopeDef] = &[
    ScopeDef { key: "allarmi", label: "Allarmi e sicurezza", what: "allarmi aperti nel periodo: quanti, di che tipo, per sede, stato, tempi di presa in carico e di chiusura", mods: ESCALATION_MODS },
    ScopeDef { key: "checkin", label: "Check-in", what: "check-in con scadenza nel periodo: confermati, scaduti, per sede", mods: &["loneworker"] },
    ScopeDef { key: "escalation", label: "Escalation e consegna degli avvisi", what: "avvisi della catena di avviso nel periodo: inviati per canale, non riusciti, senza reperibili, rete di ultima istanza, catene esaurite, tempi di risposta", mods: ESCALATION_MODS },
    ScopeDef { key: "ronde", label: "Ronde", what: "ronde iniziate nel periodo: esito, durata, punzonature, anomalie, ronde pianificate mancate, per percorso", mods: &["giri"] },
    ScopeDef { key: "interventi", label: "Interventi", what: "interventi creati, pianificati e completati nel periodo: stato, priorità, extra, tipi di attività, sedi, minuti lavorati", mods: &["interventi"] },
    ScopeDef { key: "consuntivi", label: "Ore e spese", what: "ore registrate nel periodo per attività, consuntivi per stato, spese", mods: &["consuntivi"] },
    ScopeDef { key: "iot", label: "IoT", what: "allarmi IoT aperti nel periodo: tipo, gravità, stato, grandezze e dispositivi più frequenti, tempi di gestione", mods: IOT_MODS },
    ScopeDef { key: "dispositivi", label: "Dispositivi", what: "dispositivi adesso (stato del servizio, batteria bassa, silenziosi da 24 ore, per sede) e segnalazioni ricevute nel periodo", mods: DEVICE_MODS },
];
/// Permesso della pagina dell'ambito (lo stesso della UI): None = consentito, Some(motivo) = negato.
fn scope_denied(key: &str, s: &Session) -> Option<&'static str> {
    let ok = match key {
        "allarmi" => has_cap(s, "incidents.view") || has_cap(s, "incidents.handle"),
        "checkin" => has_cap(s, "incidents.view"),
        "escalation" => has_cap(s, "escalation.manage"),
        "ronde" | "dispositivi" => is_supervisor(s),
        "interventi" => is_planner(s) || has_cap(s, "orders.view_all"),
        "consuntivi" => has_cap(s, "timesheets.view_all"),
        "iot" => IOT_READ_CAPS.iter().any(|c| has_cap(s, c)),
        _ => false,
    };
    if ok { return None; }
    Some(match key {
        "allarmi" => "serve il permesso di vedere o gestire gli allarmi",
        "checkin" => "serve il permesso di vedere la Centrale",
        "escalation" => "serve il permesso di gestire la reperibilità",
        "ronde" | "dispositivi" => "serve un permesso di supervisione (Centrale, pianificazione o dispositivi)",
        "interventi" => "serve il permesso di pianificare o di vedere tutti gli interventi",
        "consuntivi" => "serve il permesso di vedere tutti i consuntivi",
        "iot" => "serve il permesso di vedere i dispositivi IoT o la Centrale",
        _ => "ambito sconosciuto",
    })
}
async fn scope_module_on(st: &AppState, tid: Uuid, d: &ScopeDef) -> bool { any_module_active(st, tid, d.mods).await }
/// Ambiti che la persona può chiedere: modulo attivo e permesso della pagina.
pub(crate) async fn scopes_for(st: &AppState, s: &Session, tid: Uuid) -> Vec<&'static ScopeDef> {
    let mut v = vec![];
    for d in SCOPES { if scope_module_on(st, tid, d).await && scope_denied(d.key, s).is_none() { v.push(d); } }
    v
}
/// Sedi che la persona può scegliere nel filtro (tutte senza restrizioni, altrimenti le sue).
async fn sites_for(st: &AppState, s: &Session, tid: Uuid) -> Vec<Value> {
    let acl = acl_vec(allowed_sites(st, s).await);
    sqlx::query("SELECT id,name FROM app.sites WHERE tenant_id=$1 AND ($2::uuid[] IS NULL OR id = ANY($2)) ORDER BY name LIMIT 500")
        .bind(tid).bind(&acl).fetch_all(&st.owner_pool).await.unwrap_or_default()
        .iter().map(|r| json!({"id":r.get::<Uuid,_>("id"),"name":r.get::<String,_>("name")})).collect()
}
/// Report per ambito: ambiti disponibili (modulo attivo e permesso), sedi del filtro, giorni predefiniti.
pub async fn report_scopes(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, &["assistant"]).await?;
    let v: Vec<Value> = scopes_for(&st, &s, tid).await.iter().map(|d| json!({"key":d.key,"label":d.label,"what":d.what})).collect();
    let days = crate::settings::tenant_int(&st, tid, "ai.report_giorni").await.clamp(1, 365);
    Ok(Json(json!({"scopes":v,"sites":sites_for(&st, &s, tid).await,"days":days})))
}

/// Cifre di un ambito, nella forma mandata al fornitore e mostrata in console.
#[derive(Default)] pub(crate) struct Fx { pub(crate) cifre: Vec<Value>, pub(crate) classi: Vec<Value>, pub(crate) avv: Vec<String> }
impl Fx {
    fn n(&mut self, voce: &str, v: impl Into<Value>) { self.cifre.push(json!({"voce":voce,"valore":v.into()})); }
    fn top(&mut self, titolo: &str, rows: Vec<(String, Value)>) {
        if !rows.is_empty() { self.classi.push(json!({"titolo":titolo,"voci":rows.into_iter().map(|(a, b)| json!({"voce":a,"valore":b})).collect::<Vec<_>>()})); }
    }
}
fn med(v: Option<f64>, none: &str) -> Value { match v { Some(m) => json!(dur_words(m.round() as i64)), None => json!(none) } }
fn hours_words(mins: i64) -> String {
    let (h, m) = (mins / 60, mins % 60);
    match (h, m) { (0, m) => format!("{m} minuti"), (h, 0) => format!("{h} {}", if h == 1 { "ora" } else { "ore" }), (h, m) => format!("{h} {} e {m} minuti", if h == 1 { "ora" } else { "ore" }) }
}
fn money(cents: i64, cur: &str) -> String {
    let neg = cents < 0; let c = cents.abs();
    let int = (c / 100).to_string(); let mut g = String::new();
    for (k, ch) in int.chars().enumerate() { if k > 0 && (int.len() - k) % 3 == 0 { g.push('.'); } g.push(ch); }
    let v = format!("{}{g},{:02}", if neg { "-" } else { "" }, c % 100);
    if cur == "EUR" { format!("€ {v}") } else { format!("{v} {cur}") }
}
fn pct(a: i64, b: i64) -> String { if b <= 0 { "—".into() } else { format!("{}%", ((a as f64) * 100.0 / (b as f64)).round() as i64) } }
fn site_name(x: Option<String>) -> String { x.filter(|s| !s.trim().is_empty()).unwrap_or_else(|| "senza sede".into()) }
fn rows_kv(rows: &[sqlx::postgres::PgRow], lab: impl Fn(String) -> String) -> Vec<(String, Value)> {
    rows.iter().map(|r| (lab(r.try_get::<Option<String>,_>("k").ok().flatten().unwrap_or_default()), json!(r.try_get::<i64,_>("n").unwrap_or(0)))).collect()
}
/// Regola di lettura dei consuntivi di chi ha «vedere tutti i consuntivi» (come la pagina Consuntivi,
/// `list_timesheets`): senza sedi assegnate tutti; con sedi, i propri e quelli di interventi delle proprie
/// sedi (un consuntivo senza intervento o senza sede resta solo del proprietario). `t` = timesheets, `o` =
/// work_orders; $a = sedi consentite (NULL = tutte), $u = chi chiede. Usata anche dallo strumento
/// `query_timesheets` dell'agente (lotto 4).
pub(crate) fn ts_rule_sql(a: u8, u: u8) -> String { format!("(${a}::uuid[] IS NULL OR t.user_id=${u} OR o.site_id = ANY(${a}))") }
/// Filtro delle sedi: regola della Centrale (`acl_sql`) più la sede scelta.
fn sites_sql(col: &str, a: u8, b: u8) -> String { format!("{} AND (${b}::uuid IS NULL OR {col} = ${b})", acl_sql(col, a)) }
const ACK_SQL: &str = "(t.kind='human_ack' OR (t.kind='esc_ack_inbound' AND coalesce(t.detail->>'applied','') IN ('ack','close')))";

/// Cifre dell'ambito, calcolate dal codice con le sedi di chi chiede (nel database, prima di contare). Con un
/// fornitore esterno (`onprem` falso) gli allarmi che possono rivelare dati sulla salute (art. 9) e gli
/// allarmi IoT su grandezze sanitarie NON ci sono (scelta più prudente, come lotti 1-2): il loro numero torna
/// solo alla console (`art9_excluded`), mai al fornitore.
pub(crate) async fn scope_facts(st: &AppState, s: &Session, tid: Uuid, key: &str, from: Dt, to: Dt, site: Option<Uuid>, onprem: bool, tz: chrono_tz::Tz)
    -> Result<(Fx, i64), (StatusCode, String)> {
    let acl = acl_vec(allowed_sites(st, s).await);
    let pool = &st.owner_pool;
    let mut fx = Fx::default(); let mut excluded = 0i64;
    let a9 = art9_etypes(); let hm = health_metrics();
    let ls: Vec<String> = LIFE_SAFETY.iter().map(|x| x.to_string()).collect();
    match key {
        "allarmi" => {
            let base = format!("FROM app.incidents i LEFT JOIN app.events e ON e.id=i.event_id AND e.tenant_id=i.tenant_id
                LEFT JOIN app.sites s ON s.id=i.site_id AND s.tenant_id=i.tenant_id
               WHERE i.tenant_id=$1 AND i.opened_at >= $2 AND i.opened_at <= $3 AND {}", sites_sql("i.site_id", 4, 5));
            let keep = format!("{base} AND ($6 OR NOT {})", art9_sql(7, 8));
            let r = sqlx::query(&format!("SELECT count(*) AS n, count(*) FILTER (WHERE i.etype = ANY($9)) AS ls,
                    count(*) FILTER (WHERE i.state='aperto') AS aperti, count(*) FILTER (WHERE i.state='preso_in_carico') AS incarico,
                    count(*) FILTER (WHERE i.state='chiuso') AS chiusi, count(*) FILTER (WHERE i.priority>=3) AS alta,
                    count(ak.at) AS n_ack,
                    percentile_cont(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (ak.at - i.opened_at))/60.0) FILTER (WHERE ak.at IS NOT NULL) AS m_ack,
                    percentile_cont(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (i.closed_at - i.opened_at))/60.0) FILTER (WHERE i.closed_at IS NOT NULL AND i.state='chiuso') AS m_close
                  FROM (SELECT i.* {keep}) i
                  LEFT JOIN LATERAL (SELECT min(t.at) AS at FROM app.incident_timeline t WHERE t.tenant_id=$1 AND t.incident_id=i.id AND {ACK_SQL}) ak ON true"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(onprem).bind(&a9).bind(&hm).bind(&ls)
                .fetch_one(pool).await.map_err(ise)?;
            let g = |k: &str| r.try_get::<i64,_>(k).unwrap_or(0);
            fx.n("Allarmi aperti nel periodo", g("n")); fx.n("Di cui salva-vita", g("ls")); fx.n("Di cui con priorità alta", g("alta"));
            fx.n("Ancora da prendere in carico", g("aperti")); fx.n("Presi in carico, non chiusi", g("incarico")); fx.n("Chiusi", g("chiusi"));
            fx.n("Presi in carico (con l'orario registrato)", g("n_ack"));
            fx.n("Tempo mediano dall'apertura alla presa in carico", med(r.try_get::<Option<f64>,_>("m_ack").ok().flatten(), "nessuna presa in carico"));
            fx.n("Tempo mediano dall'apertura alla chiusura", med(r.try_get::<Option<f64>,_>("m_close").ok().flatten(), "nessuna chiusura"));
            let q = |sel: &str, tail: &str| format!("SELECT {sel} {keep} {tail}");
            let by = sqlx::query(&q("i.etype AS k, count(*) AS n", "GROUP BY i.etype ORDER BY n DESC, k LIMIT 10"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(onprem).bind(&a9).bind(&hm).fetch_all(pool).await.map_err(ise)?;
            fx.top("Per tipo di allarme", rows_kv(&by, |k| ai_etype_label(&k)));
            let bs = sqlx::query(&q("s.name AS k, count(*) AS n", "GROUP BY s.name ORDER BY n DESC, k LIMIT 5"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(onprem).bind(&a9).bind(&hm).fetch_all(pool).await.map_err(ise)?;
            fx.top("Per sede", rows_kv(&bs, |k| site_name(Some(k))));
            if !onprem {
                excluded = sqlx::query_scalar(&format!("SELECT count(*) {base} AND {}", art9_sql(6, 7)))
                    .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(&a9).bind(&hm).fetch_one(pool).await.map_err(ise)?;
                fx.avv.push("Con un fornitore AI esterno gli allarmi che possono rivelare dati sulla salute (uomo a terra, cadute, immobilità, allarmi da misure sanitarie) non sono nel report (art. 9 GDPR).".into());
            }
        }
        "checkin" => {
            let base = format!("FROM app.checkins c LEFT JOIN app.sites s ON s.id=c.site_id AND s.tenant_id=c.tenant_id
               WHERE c.tenant_id=$1 AND c.due_at >= $2 AND c.due_at <= $3 AND {}", sites_sql("c.site_id", 4, 5));
            let r = sqlx::query(&format!("SELECT count(*) AS n, count(*) FILTER (WHERE c.state='confermato') AS ok,
                    count(*) FILTER (WHERE c.state='scaduto') AS ko, count(*) FILTER (WHERE c.state='attivo') AS att,
                    count(DISTINCT c.user_id) AS persone, count(DISTINCT c.user_id) FILTER (WHERE c.state='scaduto') AS persone_ko {base}"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).fetch_one(pool).await.map_err(ise)?;
            let g = |k: &str| r.try_get::<i64,_>(k).unwrap_or(0);
            fx.n("Check-in con scadenza nel periodo", g("n")); fx.n("Confermati", g("ok")); fx.n("Scaduti (mancati)", g("ko"));
            fx.n("Ancora in corso", g("att")); fx.n("Quota di check-in mancati", pct(g("ko"), g("n")));
            fx.n("Persone con check-in", g("persone")); fx.n("Persone con almeno un check-in mancato", g("persone_ko"));
            let bs = sqlx::query(&format!("SELECT s.name AS k, count(*) AS n {base} AND c.state='scaduto' GROUP BY s.name ORDER BY n DESC, k LIMIT 5"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).fetch_all(pool).await.map_err(ise)?;
            fx.top("Check-in mancati per sede", rows_kv(&bs, |k| site_name(Some(k))));
        }
        "escalation" => {
            let base = format!("FROM app.incident_timeline t JOIN app.incidents i ON i.id=t.incident_id AND i.tenant_id=t.tenant_id
                LEFT JOIN app.events e ON e.id=i.event_id AND e.tenant_id=i.tenant_id
               WHERE t.tenant_id=$1 AND t.at >= $2 AND t.at <= $3 AND {} AND ($6 OR NOT {})", sites_sql("i.site_id", 4, 5), art9_sql(7, 8));
            let r = sqlx::query(&format!("SELECT count(*) FILTER (WHERE t.kind='esc_delivery') AS sent,
                    count(DISTINCT t.incident_id) FILTER (WHERE t.kind='esc_delivery') AS inc,
                    count(DISTINCT t.incident_id) FILTER (WHERE t.kind='esc_delivery' AND coalesce(t.detail->>'rete_ultima_istanza','false')<>'true'
                        AND coalesce(t.detail->>'step','0') NOT IN ('0','-1')) AS oltre,
                    count(*) FILTER (WHERE t.kind='esc_delivery_failed') AS failed,
                    count(DISTINCT t.incident_id) FILTER (WHERE t.kind='esc_nessun_destinatario') AS norecip,
                    count(DISTINCT t.incident_id) FILTER (WHERE t.kind='esc_rete_ultima_istanza') AS fallback,
                    count(*) FILTER (WHERE t.kind='esc_ack_inbound') AS inbound {base}"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(onprem).bind(&a9).bind(&hm).fetch_one(pool).await.map_err(ise)?;
            let g = |k: &str| r.try_get::<i64,_>(k).unwrap_or(0);
            let ex: i64 = sqlx::query_scalar(&format!("SELECT count(*) FROM app.esc_alert_state es JOIN app.incidents i ON i.id=es.incident_id AND i.tenant_id=es.tenant_id
                    LEFT JOIN app.events e ON e.id=i.event_id AND e.tenant_id=i.tenant_id
                   WHERE es.tenant_id=$1 AND es.status='exhausted' AND i.opened_at >= $2 AND i.opened_at <= $3 AND {} AND ($6 OR NOT {})", sites_sql("i.site_id", 4, 5), art9_sql(7, 8)))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(onprem).bind(&a9).bind(&hm).fetch_one(pool).await.map_err(ise)?;
            let m = sqlx::query(&format!("SELECT percentile_cont(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (x.ack - x.first))/60.0) AS m, count(*) AS n FROM (
                    SELECT t.incident_id, min(t.at) FILTER (WHERE t.kind='esc_delivery') AS first,
                      (SELECT min(t2.at) FROM app.incident_timeline t2 WHERE t2.tenant_id=$1 AND t2.incident_id=t.incident_id
                          AND (t2.kind='human_ack' OR (t2.kind='esc_ack_inbound' AND coalesce(t2.detail->>'applied','') IN ('ack','close')))) AS ack
                    {base} GROUP BY t.incident_id) x WHERE x.first IS NOT NULL AND x.ack IS NOT NULL AND x.ack >= x.first"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(onprem).bind(&a9).bind(&hm).fetch_one(pool).await.map_err(ise)?;
            fx.n("Allarmi con avvisi della catena di avviso", g("inc")); fx.n("Avvisi inviati", g("sent"));
            fx.n("Allarmi arrivati oltre il primo passo", g("oltre")); fx.n("Avvisi non riusciti", g("failed"));
            fx.n("Allarmi senza reperibili raggiungibili", g("norecip")); fx.n("Allarmi con la rete di ultima istanza", g("fallback"));
            fx.n("Catene di avviso esaurite (allarmi aperti nel periodo)", ex); fx.n("Risposte dei reperibili via SMS o chiamata", g("inbound"));
            fx.n("Tempo mediano dal primo avviso alla presa in carico", med(m.try_get::<Option<f64>,_>("m").ok().flatten(), "nessuna presa in carico dopo un avviso"));
            let ch = |k: String| match k.as_str() { "sms" => "SMS".to_string(), "voice" => "chiamata".into(), "email" => "email".into(), "slack" => "Slack".into(), "push" => "notifica".into(), "" => "non indicato".into(), o => o.replace('_', " ") };
            let bc = sqlx::query(&format!("SELECT coalesce(t.detail->>'channel','') AS k, count(*) AS n {base} AND t.kind='esc_delivery' GROUP BY 1 ORDER BY n DESC, k LIMIT 6"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(onprem).bind(&a9).bind(&hm).fetch_all(pool).await.map_err(ise)?;
            fx.top("Avvisi inviati per canale", rows_kv(&bc, ch));
            let bf = sqlx::query(&format!("SELECT coalesce(t.detail->>'channel','') AS k, count(*) AS n {base} AND t.kind='esc_delivery_failed' GROUP BY 1 ORDER BY n DESC, k LIMIT 6"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(onprem).bind(&a9).bind(&hm).fetch_all(pool).await.map_err(ise)?;
            fx.top("Avvisi non riusciti per canale", rows_kv(&bf, ch));
            let dl = sqlx::query(&format!("SELECT l.state AS k, count(*) AS n FROM app.esc_delivery_log l JOIN app.incidents i ON i.id=l.incident_id AND i.tenant_id=l.tenant_id
                    LEFT JOIN app.events e ON e.id=i.event_id AND e.tenant_id=i.tenant_id
                   WHERE l.tenant_id=$1 AND l.at >= $2 AND l.at <= $3 AND {} AND ($6 OR NOT {}) GROUP BY l.state ORDER BY n DESC, k", sites_sql("i.site_id", 4, 5), art9_sql(7, 8)))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(onprem).bind(&a9).bind(&hm).fetch_all(pool).await.map_err(ise)?;
            fx.top("Registro delle consegne", rows_kv(&dl, |k| match k.as_str() { "sent" => "consegnati al canale".into(), "live" => "consegnati al gestore reale (SMS o chiamata)".into(),
                "dry" => "simulati: nessun canale configurato".into(), "queued" => "in coda".into(), o => o.replace('_', " ") }));
            if !onprem { fx.avv.push("Con un fornitore AI esterno gli avvisi degli allarmi che possono rivelare dati sulla salute (uomo a terra, cadute, immobilità, misure sanitarie) non sono contati (art. 9 GDPR).".into()); }
        }
        "ronde" => {
            let base = format!("FROM app.patrol_rounds ro JOIN app.patrol_routes r ON r.id=ro.route_id AND r.tenant_id=ro.tenant_id
               WHERE ro.tenant_id=$1 AND ro.started_at >= $2 AND ro.started_at <= $3 AND {}", sites_sql("r.site_id", 4, 5));
            let r = sqlx::query(&format!("SELECT count(*) AS n, count(*) FILTER (WHERE ro.status='completato') AS ok,
                    count(*) FILTER (WHERE ro.status='incompleto') AS inc, count(*) FILTER (WHERE ro.status='abbandonata') AS ab,
                    count(*) FILTER (WHERE ro.status='in_corso') AS cor, count(DISTINCT ro.user_id) AS persone,
                    percentile_cont(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (ro.ended_at - ro.started_at))/60.0) FILTER (WHERE ro.status='completato' AND ro.ended_at IS NOT NULL) AS m {base}"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).fetch_one(pool).await.map_err(ise)?;
            let g = |k: &str| r.try_get::<i64,_>(k).unwrap_or(0);
            let p = sqlx::query(&format!("SELECT count(*) FILTER (WHERE p.ok) AS ok, count(*) FILTER (WHERE NOT p.ok) AS ko
                   FROM app.patrol_punches p JOIN app.patrol_rounds ro ON ro.id=p.round_id AND ro.tenant_id=p.tenant_id
                   JOIN app.patrol_routes r ON r.id=ro.route_id AND r.tenant_id=ro.tenant_id
                  WHERE p.tenant_id=$1 AND ro.started_at >= $2 AND ro.started_at <= $3 AND {}", sites_sql("r.site_id", 4, 5)))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).fetch_one(pool).await.map_err(ise)?;
            let missed: i64 = sqlx::query_scalar(&format!("SELECT count(*) FROM app.patrol_missed pm JOIN app.patrol_routes r ON r.id=pm.route_id AND r.tenant_id=pm.tenant_id
                  WHERE pm.tenant_id=$1 AND pm.slot_at >= $2 AND pm.slot_at <= $3 AND {}", sites_sql("r.site_id", 4, 5)))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).fetch_one(pool).await.map_err(ise)?;
            fx.n("Ronde iniziate nel periodo", g("n")); fx.n("Completate", g("ok")); fx.n("Incomplete", g("inc")); fx.n("Abbandonate", g("ab"));
            fx.n("Ancora in corso", g("cor")); fx.n("Persone che hanno fatto ronde", g("persone"));
            fx.n("Durata mediana di una ronda completata", med(r.try_get::<Option<f64>,_>("m").ok().flatten(), "nessuna ronda completata"));
            fx.n("Punzonature valide", p.try_get::<i64,_>("ok").unwrap_or(0)); fx.n("Punzonature non valide", p.try_get::<i64,_>("ko").unwrap_or(0));
            fx.n("Ronde pianificate mancate", missed);
            let an = sqlx::query(&format!("SELECT a.kind AS k, count(*) AS n FROM app.patrol_anomalies a JOIN app.patrol_rounds ro ON ro.id=a.round_id AND ro.tenant_id=a.tenant_id
                   JOIN app.patrol_routes r ON r.id=ro.route_id AND r.tenant_id=ro.tenant_id
                  WHERE a.tenant_id=$1 AND a.created_at >= $2 AND a.created_at <= $3 AND {} GROUP BY a.kind ORDER BY n DESC, k", sites_sql("r.site_id", 4, 5)))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).fetch_all(pool).await.map_err(ise)?;
            fx.top("Anomalie delle ronde", rows_kv(&an, |k| match k.as_str() { "saltato" => "punto di controllo saltato".into(), "in_ritardo" => "punto di controllo in ritardo".into(),
                "non_completato" => "ronda non completata".into(), "fuori_sequenza" => "punto di controllo fuori sequenza".into(), "permanenza" => "sosta troppo lunga".into(), o => o.replace('_', " ") }));
            let br = sqlx::query(&format!("SELECT r.name AS k, count(*) AS n {base} GROUP BY r.name ORDER BY n DESC, k LIMIT 5"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).fetch_all(pool).await.map_err(ise)?;
            fx.top("Ronde per percorso", rows_kv(&br, |k| k));
        }
        "interventi" => {
            let base = format!("FROM app.work_orders o LEFT JOIN app.activity_types a ON a.id=o.activity_type_id AND a.tenant_id=o.tenant_id
                LEFT JOIN app.sites s ON s.id=o.site_id AND s.tenant_id=o.tenant_id
               WHERE o.tenant_id=$1 AND {}", sites_sql("o.site_id", 4, 5));
            let r = sqlx::query(&format!("SELECT count(*) FILTER (WHERE o.created_at >= $2 AND o.created_at <= $3) AS creati,
                    count(*) FILTER (WHERE o.scheduled_start >= $2 AND o.scheduled_start <= $3) AS pianificati,
                    count(*) FILTER (WHERE o.state='completato' AND o.completed_at >= $2 AND o.completed_at <= $3) AS completati,
                    count(*) FILTER (WHERE o.state='annullato' AND o.created_at >= $2 AND o.created_at <= $3) AS annullati,
                    count(*) FILTER (WHERE o.created_at >= $2 AND o.created_at <= $3 AND o.is_extra) AS extra,
                    count(*) FILTER (WHERE o.created_at >= $2 AND o.created_at <= $3 AND o.priority >= 3) AS alta,
                    count(*) FILTER (WHERE o.scheduled_end < $3 AND o.state NOT IN ('completato','annullato')) AS ritardo,
                    count(*) FILTER (WHERE o.state NOT IN ('completato','annullato')) AS aperti,
                    COALESCE(sum(o.work_minutes) FILTER (WHERE o.state='completato' AND o.completed_at >= $2 AND o.completed_at <= $3),0)::bigint AS minuti,
                    percentile_cont(0.5) WITHIN GROUP (ORDER BY o.work_minutes) FILTER (WHERE o.state='completato' AND o.completed_at >= $2 AND o.completed_at <= $3 AND o.work_minutes IS NOT NULL) AS m_work,
                    percentile_cont(0.5) WITHIN GROUP (ORDER BY (o.work_minutes - o.estimated_minutes)) FILTER (WHERE o.state='completato' AND o.completed_at >= $2 AND o.completed_at <= $3 AND o.work_minutes IS NOT NULL AND o.estimated_minutes IS NOT NULL) AS m_dev
                  {base}"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).fetch_one(pool).await.map_err(ise)?;
            let g = |k: &str| r.try_get::<i64,_>(k).unwrap_or(0);
            fx.n("Interventi creati nel periodo", g("creati")); fx.n("Interventi pianificati nel periodo", g("pianificati"));
            fx.n("Completati nel periodo", g("completati")); fx.n("Annullati tra quelli creati nel periodo", g("annullati"));
            fx.n("Extra tra quelli creati", g("extra")); fx.n("Con priorità alta tra quelli creati", g("alta"));
            fx.n("Ancora da completare adesso", g("aperti")); fx.n("Oltre la fine prevista e non completati", g("ritardo"));
            fx.n("Tempo lavorato sugli interventi completati", hours_words(g("minuti")));
            fx.n("Durata mediana di un intervento completato", med(r.try_get::<Option<f64>,_>("m_work").ok().flatten(), "nessun intervento completato con il tempo registrato"));
            fx.n("Scostamento mediano dalla durata stimata", match r.try_get::<Option<f64>,_>("m_dev").ok().flatten() {
                Some(d) if d.round() as i64 > 0 => json!(format!("{} in più", dur_words(d.round() as i64))),
                Some(d) if (d.round() as i64) < 0 => json!(format!("{} in meno", dur_words(-(d.round() as i64)))),
                Some(_) => json!("nessuno"), None => json!("nessun intervento completato con la stima") });
            let st_ = sqlx::query(&format!("SELECT o.state AS k, count(*) AS n {base} AND o.created_at >= $2 AND o.created_at <= $3 GROUP BY o.state ORDER BY n DESC, k"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).fetch_all(pool).await.map_err(ise)?;
            fx.top("Interventi creati nel periodo, per stato di adesso", rows_kv(&st_, |k| ai_state_label(&k).map(String::from).unwrap_or_else(|| k.replace('_', " "))));
            let ok_ = sqlx::query(&format!("SELECT o.outcome_kind AS k, count(*) AS n {base} AND o.state='completato' AND o.completed_at >= $2 AND o.completed_at <= $3 AND o.outcome_kind IS NOT NULL GROUP BY 1 ORDER BY n DESC, k"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).fetch_all(pool).await.map_err(ise)?;
            fx.top("Esito degli interventi completati", rows_kv(&ok_, |k| match k.as_str() { "completato" => "lavoro completato".into(), "parziale" => "lavoro parziale".into(),
                "cliente_assente" => "cliente assente".into(), "accesso_impedito" => "accesso impedito".into(), "ritorno" => "da ripetere (ritorno)".into(), o => o.replace('_', " ") }));
            let at = sqlx::query(&format!("SELECT a.name AS k, count(*) AS n {base} AND o.created_at >= $2 AND o.created_at <= $3 GROUP BY a.name ORDER BY n DESC, k LIMIT 5"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).fetch_all(pool).await.map_err(ise)?;
            fx.top("Tipi di attività più frequenti", rows_kv(&at, |k| if k.trim().is_empty() { "senza tipo di attività".into() } else { k }));
            let bs = sqlx::query(&format!("SELECT s.name AS k, count(*) AS n {base} AND o.created_at >= $2 AND o.created_at <= $3 GROUP BY s.name ORDER BY n DESC, k LIMIT 5"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).fetch_all(pool).await.map_err(ise)?;
            fx.top("Per sede", rows_kv(&bs, |k| site_name(Some(k))));
        }
        "consuntivi" => {
            // stessa regola di «Consuntivi»: con sedi assegnate, i propri o quelli di interventi delle proprie sedi
            let (d1, d2) = (from.with_timezone(&tz).date_naive(), to.with_timezone(&tz).date_naive());
            let rule = format!("{} AND ($5::uuid IS NULL OR o.site_id=$5)", ts_rule_sql(4, 6));
            let base = format!("FROM app.timesheet_lines l JOIN app.timesheets t ON t.id=l.timesheet_id AND t.tenant_id=l.tenant_id
                LEFT JOIN app.work_orders o ON o.id=t.work_order_id AND o.tenant_id=t.tenant_id
               WHERE l.tenant_id=$1 AND l.work_date >= $2 AND l.work_date <= $3 AND {rule}");
            let r = sqlx::query(&format!("SELECT COALESCE(sum(l.minutes),0)::bigint AS minuti, count(*) AS righe, count(DISTINCT t.id) AS fogli,
                    count(DISTINCT t.user_id) AS persone, count(*) FILTER (WHERE l.rate_cents IS NULL) AS senza_tariffa {base}"))
                .bind(tid).bind(d1).bind(d2).bind(&acl).bind(site).bind(s.user_id).fetch_one(pool).await.map_err(ise)?;
            let g = |k: &str| r.try_get::<i64,_>(k).unwrap_or(0);
            fx.n("Ore registrate nel periodo", hours_words(g("minuti"))); fx.n("Righe di ore", g("righe")); fx.n("Consuntivi con ore nel periodo", g("fogli"));
            fx.n("Persone con ore registrate", g("persone")); fx.n("Righe senza tariffa", g("senza_tariffa"));
            let st_ = sqlx::query(&format!("SELECT t.state AS k, count(DISTINCT t.id) AS n {base} GROUP BY t.state ORDER BY n DESC, k"))
                .bind(tid).bind(d1).bind(d2).bind(&acl).bind(site).bind(s.user_id).fetch_all(pool).await.map_err(ise)?;
            fx.top("Consuntivi per stato", rows_kv(&st_, |k| ai_state_label(&k).map(String::from).unwrap_or_else(|| k.replace('_', " "))));
            let ac = sqlx::query(&format!("SELECT l.activity AS k, COALESCE(sum(l.minutes),0)::bigint AS n {base} GROUP BY l.activity ORDER BY n DESC, k LIMIT 5"))
                .bind(tid).bind(d1).bind(d2).bind(&acl).bind(site).bind(s.user_id).fetch_all(pool).await.map_err(ise)?;
            let nm = ai_people(st, tid).await;
            fx.top("Ore per attività", ac.iter().map(|r| (minimise(&trunc(&r.try_get::<String,_>("k").unwrap_or_default(), 80), &nm), json!(hours_words(r.try_get::<i64,_>("n").unwrap_or(0))))).collect());
            let ex = sqlx::query(&format!("SELECT x.currency AS cur, COALESCE(sum(x.amount_cents),0)::bigint AS tot, count(*) AS n, count(*) FILTER (WHERE NOT x.has_receipt) AS senza
                   FROM app.expenses x JOIN app.timesheets t ON t.id=x.timesheet_id AND t.tenant_id=x.tenant_id
                   LEFT JOIN app.work_orders o ON o.id=t.work_order_id AND o.tenant_id=t.tenant_id
                  WHERE x.tenant_id=$1 AND t.created_at >= $2 AND t.created_at <= $3 AND {rule} GROUP BY x.currency ORDER BY x.currency"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(s.user_id).fetch_all(pool).await.map_err(ise)?;
            let (n_ex, n_no): (i64, i64) = ex.iter().fold((0, 0), |a, r| (a.0 + r.get::<i64,_>("n"), a.1 + r.get::<i64,_>("senza")));
            fx.n("Spese dei consuntivi creati nel periodo", n_ex); fx.n("Spese senza ricevuta", n_no);
            fx.top("Totale delle spese per valuta", ex.iter().map(|r| (r.get::<String,_>("cur"), json!(money(r.get::<i64,_>("tot"), &r.get::<String,_>("cur"))))).collect());
        }
        "iot" => {
            let nm = ai_people(st, tid).await;
            // revisione: stessa regola di `is_health_metric` (minuscolo, senza spazi) e di `is_art9_etype` (anche «caduta»)
            let health = "(lower(btrim(coalesce(a.metric,''))) = ANY($7) OR lower(btrim(coalesce(a.rule_etype,''))) = ANY($8) OR strpos(lower(coalesce(a.rule_etype,'')),'caduta') > 0)";
            let base = format!("FROM app.iot_alerts a LEFT JOIN app.devices d ON d.id=a.device_id AND d.tenant_id=a.tenant_id
               WHERE a.tenant_id=$1 AND a.opened_at >= $2 AND a.opened_at <= $3 AND {} AND ($6 OR NOT {health})", sites_sql("d.site_id", 4, 5));
            let r = sqlx::query(&format!("SELECT count(*) AS n, count(*) FILTER (WHERE a.severity='critical') AS crit,
                    count(*) FILTER (WHERE a.state='aperto') AS aperti, count(*) FILTER (WHERE a.state='preso_in_carico') AS incarico,
                    count(*) FILTER (WHERE a.state='chiuso') AS chiusi, COALESCE(sum(a.occurrences),0)::bigint AS occ,
                    percentile_cont(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (a.ack_at - a.opened_at))/60.0) FILTER (WHERE a.ack_at IS NOT NULL) AS m_ack,
                    percentile_cont(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (a.closed_at - a.opened_at))/60.0) FILTER (WHERE a.closed_at IS NOT NULL) AS m_close {base}"))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(onprem).bind(&hm).bind(&a9).fetch_one(pool).await.map_err(ise)?;
            let g = |k: &str| r.try_get::<i64,_>(k).unwrap_or(0);
            fx.n("Allarmi IoT aperti nel periodo", g("n")); fx.n("Di gravità critica", g("crit")); fx.n("Ancora aperti", g("aperti"));
            fx.n("Presi in carico, non chiusi", g("incarico")); fx.n("Chiusi", g("chiusi")); fx.n("Segnalazioni ripetute in tutto", g("occ"));
            fx.n("Tempo mediano alla presa in carico", med(r.try_get::<Option<f64>,_>("m_ack").ok().flatten(), "nessuna presa in carico"));
            fx.n("Tempo mediano alla chiusura", med(r.try_get::<Option<f64>,_>("m_close").ok().flatten(), "nessuna chiusura"));
            let q = |sel: &str, tail: &str| format!("SELECT {sel} {base} {tail}");
            for (sel, title, lab) in [("a.kind AS k, count(*) AS n", "Per tipo", 0u8), ("a.severity AS k, count(*) AS n", "Per gravità", 1),
                                      ("a.metric AS k, count(*) AS n", "Grandezze più frequenti", 2), ("COALESCE(NULLIF(btrim(d.label),''), 'dispositivo senza etichetta') AS k, count(*) AS n", "Dispositivi con più allarmi", 3)] {
                let rows = sqlx::query(&q(sel, "GROUP BY 1 ORDER BY n DESC, k LIMIT 5"))
                    .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(onprem).bind(&hm).bind(&a9).fetch_all(pool).await.map_err(ise)?;
                fx.top(title, rows_kv(&rows, |k| match lab { 0 => ai_iot_kind_label(&k), 1 => ai_severity_label(&k).map(String::from).unwrap_or(k),
                    3 => minimise(&trunc(&k, 80), &nm), _ => if k.trim().is_empty() { "non indicato".into() } else { minimise(&trunc(&k, 80), &nm) } }));
            }
            if !onprem {
                excluded = sqlx::query_scalar(&format!("SELECT count(*) FROM app.iot_alerts a LEFT JOIN app.devices d ON d.id=a.device_id AND d.tenant_id=a.tenant_id
                       WHERE a.tenant_id=$1 AND a.opened_at >= $2 AND a.opened_at <= $3 AND {} AND (lower(btrim(coalesce(a.metric,''))) = ANY($6)
                         OR lower(btrim(coalesce(a.rule_etype,''))) = ANY($7) OR strpos(lower(coalesce(a.rule_etype,'')),'caduta') > 0)", sites_sql("d.site_id", 4, 5)))
                    .bind(tid).bind(from).bind(to).bind(&acl).bind(site).bind(&hm).bind(&a9).fetch_one(pool).await.map_err(ise)?;
                fx.avv.push("Con un fornitore AI esterno gli allarmi IoT su grandezze sanitarie (battito, ossigenazione, cadute, temperatura corporea…) non sono nel report (art. 9 GDPR).".into());
            }
        }
        "dispositivi" => {
            let base = format!("FROM app.devices d LEFT JOIN app.sites s ON s.id=d.site_id AND s.tenant_id=d.tenant_id WHERE d.tenant_id=$1 AND {}", sites_sql("d.site_id", 2, 3));
            let r = sqlx::query(&format!("SELECT count(*) AS n, count(*) FILTER (WHERE d.enabled) AS attivi,
                    count(*) FILTER (WHERE d.service_state='in_servizio') AS servizio, count(*) FILTER (WHERE d.service_state='in_attesa') AS attesa,
                    count(*) FILTER (WHERE d.service_state='fuori_servizio') AS fuori, count(*) FILTER (WHERE d.assigned_user IS NOT NULL) AS assegnati,
                    count(*) FILTER (WHERE d.last_battery IS NOT NULL AND d.last_battery < 20) AS batteria,
                    count(*) FILTER (WHERE d.enabled AND (GREATEST(d.last_seen_at, d.last_pos_at, d.last_telemetry_at) IS NULL OR GREATEST(d.last_seen_at, d.last_pos_at, d.last_telemetry_at) < $4)) AS silenziosi {base}"))
                .bind(tid).bind(&acl).bind(site).bind(to - Duration::hours(24)).fetch_one(pool).await.map_err(ise)?;
            let g = |k: &str| r.try_get::<i64,_>(k).unwrap_or(0);
            fx.n("Dispositivi", g("n")); fx.n("Abilitati", g("attivi")); fx.n("In servizio", g("servizio")); fx.n("In attesa", g("attesa")); fx.n("Fuori servizio", g("fuori"));
            fx.n("Assegnati a una persona", g("assegnati")); fx.n("Con la batteria sotto il 20%", g("batteria")); fx.n("Abilitati e silenziosi da più di 24 ore", g("silenziosi"));
            let ev: i64 = sqlx::query_scalar(&format!("SELECT count(*) FROM app.events e JOIN app.devices d ON d.id=e.device_id AND d.tenant_id=e.tenant_id
                   WHERE e.tenant_id=$1 AND e.received_ts >= $2 AND e.received_ts <= $3 AND {}", sites_sql("d.site_id", 4, 5)))
                .bind(tid).bind(from).bind(to).bind(&acl).bind(site).fetch_one(pool).await.map_err(ise)?;
            fx.n("Segnalazioni ricevute dai dispositivi nel periodo", ev);
            let bt = sqlx::query(&format!("SELECT d.source AS k, count(*) AS n {base} GROUP BY d.source ORDER BY n DESC, k"))
                .bind(tid).bind(&acl).bind(site).fetch_all(pool).await.map_err(ise)?;
            fx.top("Per tipo di collegamento", rows_kv(&bt, |k| match k.as_str() { "gps" => "GPS e badge".into(), "pwa" => "app del lavoratore".into(), "iot" => "IoT".into(),
                "scenario" => "cruscotti IoT (dimostrativi)".into(), "manual" => "inseriti a mano".into(), o => o.replace('_', " ") }));
            let bs = sqlx::query(&format!("SELECT s.name AS k, count(*) AS n {base} GROUP BY s.name ORDER BY n DESC, k LIMIT 5"))
                .bind(tid).bind(&acl).bind(site).fetch_all(pool).await.map_err(ise)?;
            fx.top("Per sede", rows_kv(&bs, |k| site_name(Some(k))));
        }
        _ => return Err(err(StatusCode::BAD_REQUEST, "ambito del report sconosciuto")),
    }
    Ok((fx, excluded))
}

const SCOPE_SYS: &str = "Sei un analista di YouWorkforce. Scrivi il COMMENTO di un report sull'ambito indicato nei dati («ambito»), per il periodo indicato: 5-10 righe, frasi brevi e semplici: cosa dicono le cifre, cosa spicca, cosa conviene verificare. Le cifre esatte le calcola il sistema e la pagina le mostra accanto al commento: usa SOLO numeri che compaiono nei dati, scritti come sono; non calcolare totali, percentuali, medie o differenze nuove; se un dato non c'è, non dirlo. Non nominare persone.";

#[derive(Deserialize)]
pub struct ScopeReportReq { #[serde(default)] pub scope: Option<String>, #[serde(default)] pub kind: Option<String>, #[serde(default)] pub prompt: Option<String>,
    #[serde(default)] pub days: Option<i64>, #[serde(default)] pub site_id: Option<Uuid> }
/// Report AI per ambito: l'ambito sceglie i dati (modulo attivo, permesso e sedi della pagina), il codice
/// calcola le cifre, l'AI scrive solo il commento; i numeri del commento che non sono nelle cifre vengono
/// segnalati. Il report si salva in app.ai_reports con le cifre, il periodo, la sede e il fornitore.
/// Compatibilità: `kind` dei vecchi report («incidenti», «consuntivi», «sensori») vale come ambito; un tipo
/// senza ambito («generico», «turni») usa il primo ambito disponibile.
pub async fn scope_report_generate(State(st): State<AppState>, h: HeaderMap, Json(b): Json<ScopeReportReq>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, &["assistant"]).await?;
    let c = ai_gate(&st, tid, "agent").await?;
    let avail = scopes_for(&st, &s, tid).await;
    let def: &ScopeDef = match b.scope.as_deref().map(str::trim).filter(|x| !x.is_empty()) {
        Some(k) => {
            let d = SCOPES.iter().find(|d| d.key == k).ok_or_else(|| err(StatusCode::BAD_REQUEST, "ambito del report sconosciuto"))?;
            if !scope_module_on(&st, tid, d).await {
                return Err(err(StatusCode::FORBIDDEN, &format!("report «{}» non disponibile: il modulo che lo produce non è attivo per l'azienda", d.label)));
            }
            if let Some(why) = scope_denied(d.key, &s) { return Err(err(StatusCode::FORBIDDEN, &format!("report «{}» non disponibile per te: {why}", d.label))); }
            d
        }
        None => {
            let want = match b.kind.as_deref().unwrap_or("") { "incidenti" => "allarmi", "consuntivi" => "consuntivi", "sensori" => "iot", o => o };
            match avail.iter().find(|d| d.key == want).or(avail.first()) { Some(d) => *d, None => return Err(err(StatusCode::FORBIDDEN, "nessun report disponibile: servono un modulo attivo e il permesso di vedere i suoi dati")) }
        }
    };
    let acl = allowed_sites(&st, &s).await;
    let site: Option<(Uuid, String)> = match b.site_id {
        Some(sid) => {
            if !site_allowed(&acl, Some(sid)) { return Err(err(StatusCode::FORBIDDEN, "sede fuori da quelle che puoi vedere")); }
            let n: Option<String> = sqlx::query_scalar("SELECT name FROM app.sites WHERE id=$1 AND tenant_id=$2").bind(sid).bind(tid)
                .fetch_optional(&st.owner_pool).await.map_err(ise)?;
            Some((sid, n.ok_or_else(|| err(StatusCode::NOT_FOUND, "sede non trovata"))?))
        }
        None => None,
    };
    let prompt = b.prompt.as_deref().unwrap_or("").trim().to_string();
    ai_admit(&st, &s, "report", &prompt).await?; // AI-10: lunghezza e limiti di richieste
    let days = b.days.unwrap_or(crate::settings::tenant_int(&st, tid, "ai.report_giorni").await).clamp(1, 365);
    let to = st.clock.now(); let from = to - Duration::days(days);
    let cx = ai_ctx(&st, tid, ai_lang(&h)).await;
    let (fx, excluded) = scope_facts(&st, &s, tid, def.key, from, to, site.as_ref().map(|x| x.0), c.onprem, cx.tz).await?;
    let site_label = site.as_ref().map(|x| x.1.clone()).unwrap_or_else(|| if acl.is_some() { "le tue sedi".into() } else { "tutte le sedi".into() });
    let facts = json!({"ambito": def.label, "contenuto": def.what, "periodo": {"dal": from.to_rfc3339(), "al": to.to_rfc3339()}, "periodo_giorni": days,
        "sede": site_label, "cifre": fx.cifre, "classifiche": fx.classi, "avvertenze": fx.avv});
    let facts_txt = cx.facts(&facts);
    let names = ai_people(&st, tid).await;
    let ask = if prompt.is_empty() { String::new() } else { format!("Richiesta della persona: {}\n\n", minimise(&prompt, &names)) };
    let user = format!("{ask}Dati calcolati dal sistema:\n{facts_txt}");
    let body = ai_chat(&st, &c, AiClass::Button, &cx.sys(&format!("{SCOPE_SYS} {AI_SAFE}")), &user).await.map_err(|e| err(StatusCode::BAD_GATEWAY, &e))?;
    let flagged = numbers_not_in(&body, &facts_txt);
    let prov = ai_provider_name(&c);
    let fmt_d = |d: Dt| d.with_timezone(&cx.tz).format("%d/%m/%Y").to_string();
    let title = format!("{} · dal {} al {}{}", def.label, fmt_d(from), fmt_d(to), site.as_ref().map(|x| format!(" · {}", x.1)).unwrap_or_default());
    let params = json!({"scope":def.key,"scope_label":def.label,"from":from.to_rfc3339(),"to":to.to_rfc3339(),"days":days,"site_id":site.as_ref().map(|x| x.0),
        "site":site_label,"facts":facts,"flagged_numbers":flagged,"art9_excluded":excluded,"provider_label":prov,"onprem":c.onprem,
        "prompt": if prompt.is_empty() { Value::Null } else { json!(minimise(&prompt, &names)) }});
    let id = ai_report_save(&st, &s, def.key, &title, &body, params).await?;
    Ok(Json(json!({"provider":c.provider,"provider_label":prov,"id":id,"title":title,"kind":def.key,"scope":def.key,"scope_label":def.label,"body":body,
        "facts":facts,"flagged_numbers":flagged,"art9_excluded":excluded,"period":{"from":from.to_rfc3339(),"to":to.to_rfc3339(),"days":days},"site":site_label})))
}

#[cfg(test)]
mod lotto3_tests {
    use super::*;
    fn v(x: &[&str]) -> HashSet<String> { x.iter().map(|s| s.to_string()).collect() }
    #[test]
    fn phones_coords_hidden_dates_kept() {
        let t = scrub_coords(&scrub_phones("chiamato al +39 333 1234567 e allo 0212345678, era a 45.46427, 9.18951 il 30/11/2026 alle 19:04 (3 volte, batteria 15%)"));
        assert!(!t.contains("333") && !t.contains("0212345678"), "{t}");
        assert!(!t.contains("45.46427") && !t.contains("9.18951"), "{t}");
        assert!(t.contains("30/11/2026") && t.contains("19:04") && t.contains("3 volte") && t.contains("15%"), "{t}");
        // revisione: tutti i formati con separatori
        for ph in ["333 1234567", "333-1234567", "+39 333-1234567", "(02) 1234567", "333/1234567", "333.1234567", "+39 (0)2 1234 5678",
                   "+393331234567", "0039 333 1234567", "02-1234-5678", "+39 02 12345678"] {
            assert_eq!(scrub_phones(&format!("chiamato al {ph}, ok")), "chiamato al [telefono nascosto], ok", "{ph}");
        }
        assert_eq!(scrub_phones("chiamato 3331234567 il 30/11/2026 20:33"), "chiamato [telefono nascosto] il 30/11/2026 20:33");
        // lotto 4: data tra parentesi seguita da un orario (periodo degli strumenti dell'agente)
        assert_eq!(scrub_phones("adesso (02/12/2026 17:27) e prossime 48 ore"), "adesso (02/12/2026 17:27) e prossime 48 ore");
        assert_eq!(scrub_phones("(02) 1234567"), "[telefono nascosto]");
        // da NON nascondere: date, orari, importi, conteggi, elenchi numerati
        for keep in ["30/11/2026 20:33", "il 30/11/2026 alle 20:33, poi 1/12/2026 08:05", "2026-11-30 10:00", "30.11.2026 ore 19.04",
                     "€ 1.234,50", "3 volte su 12", "batteria 15%", "Badge 12, 2026-11-30", "dal 30/11 al 2/12", "1) chiamare 2) attendere", "versione 2 del 01/12/26"] {
            assert_eq!(scrub_phones(keep), keep, "{keep}");
        }
    }
    #[test]
    fn numbers_not_in_facts_flagged() {
        let facts = r#"{"orari":{"aperto_il":"30/11/2026 19:04"},"durate":{"x":"8 minuti"},"cifre":[{"voce":"Avvisi","valore":12}]}"#;
        let f = numbers_not_in("1. Aperto alle 19:04 [T1], preso in carico dopo 8 minuti [T2].\n2. Inviati 12 avvisi, 17 non riusciti; art. 9 e D.Lgs 81/08, chiamare il 112.", facts);
        assert_eq!(f, vec!["17".to_string()]);
        // revisione: un pezzo di una data o di un orario non basta più
        assert_eq!(numbers_not_in("preso in carico dopo 4 minuti", facts), vec!["4".to_string()], "4 non è nei dati (solo 8)");
        assert_eq!(numbers_not_in("alle 19 del 30 novembre", facts), vec!["19".to_string(), "30".to_string()]);
        assert!(numbers_not_in("alle 19.04 del 30/11", facts).is_empty(), "19.04 = 19:04; 30/11 = data intera dei dati");
        assert_eq!(numbers_not_in("alle 19:45 del 29/11", facts), vec!["19:45".to_string(), "29/11".to_string()]);
    }
    #[test]
    fn sections_parsed_with_real_refs_and_todo() {
        let txt = "## COSA_E_SUCCESSO\nMario Bianchi ha premuto l'SOS [T1] [P1]\nIl reperibile è stato avvisato [T2] [T99]\n## ESITO\nChiuso come falso allarme [T4]\n## FATTORI_CONTRIBUTIVI\nDA COMPILARE\n";
        let s = parse_sections(txt, &v(&["T1", "T2", "T4", "P1"])).unwrap();
        assert_eq!(s["accaduto"].lines.len(), 2); assert_eq!(s["accaduto"].lines[0].1, vec!["T1", "P1"]);
        assert_eq!(s["accaduto"].dropped, 1, "T99 non esiste");
        assert!(!s["esito"].todo); assert!(s["fattori"].todo); assert!(s["azioni"].todo, "sezione mancante = da compilare");
        assert_eq!(s["fattori"].text(), TODO);
        assert_eq!(s["accaduto"].text(), "Mario Bianchi ha premuto l'SOS [T1] [P1]\nIl reperibile è stato avvisato [T2]");
        assert!(parse_sections("Non so.", &v(&[])).is_none());
        let s2 = parse_sections("**Cosa è successo:** caduta [T1]\nEsito: chiuso [T2]", &v(&["T1", "T2"])).unwrap();
        assert_eq!(s2["accaduto"].lines.len(), 1); assert_eq!(s2["esito"].lines[0].0, "chiuso");
    }
    #[test]
    fn report_routes_are_not_life_safety() {
        use axum::http::Method;
        // con l'azienda sospesa restano solo le funzioni salva-vita: il rapporto e la sua bozza no
        for p in ["/api/incidents/abc/report", "/api/incidents/abc/report/ai", "/api/incidents/abc/reports", "/api/incidents/abc/ai-triage"] {
            assert!(!crate::api::life_safety_path(&Method::POST, p), "{p}");
            assert!(!crate::api::life_safety_path(&Method::GET, p), "{p}");
        }
        assert!(crate::api::life_safety_path(&Method::POST, "/api/incidents/abc/ack"), "la presa in carico resta salva-vita");
        assert!(crate::api::life_safety_path(&Method::POST, "/api/incidents/abc/close"));
    }
    #[test]
    fn money_and_hours_words() {
        assert_eq!(money(123450, "EUR"), "€ 1.234,50"); assert_eq!(money(5, "USD"), "0,05 USD");
        assert_eq!(hours_words(90), "1 ora e 30 minuti"); assert_eq!(hours_words(600), "10 ore"); assert_eq!(hours_words(45), "45 minuti");
    }
}
