//! Lotto 2 AI «Centrale» (piano AI approvato il 01/12/2026, docs/ai-copertura-2026-12-01.md).
//! - P1-1: contesto arricchito di UN allarme (lo stesso per la «Sintesi AI» e per il «Suggerimento di
//!   smistamento», feature `dispatch_hint`): solo ciò che l'operatore vede in Centrale, in parole, nel fuso
//!   dell'azienda, senza email né coordinate. Ogni dato citabile ha un riferimento («rif»: T1 cronologia,
//!   D1 dispositivo, P1 lavoratore, P2… colleghi, R1… reperibili, G1 indicazioni del gruppo, A1… allarmi
//!   precedenti) che la console rende cliccabile.
//! - P1-3: passaggio di consegne della Centrale e della reperibilità. Conteggi ed elenchi li calcola il
//!   codice dal database; l'AI (feature `handover_summary`, facoltativa) scrive solo la bozza in parole.
//!   La persona copia o salva il record (app.centrale_handovers, mig 0194), che il turno dopo legge.
//! Regole salva-vita: qui si LEGGE soltanto. L'AI non prende in carico, non chiude, non silenzia, non fa
//! salire di livello un allarme, non cambia la reperibilità e non sta mai sul percorso di SOS, check-in o
//! escalation. Le uniche scritture sono della persona: la nota (endpoint delle note, api.rs) e le consegne.

use axum::{extract::{State, Path, Query}, http::{HeaderMap, StatusCode}, Json};
use chrono::Duration;
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use std::collections::{HashMap, HashSet};
use uuid::Uuid;
use crate::state::{AppState, Session};
use crate::db;
use crate::api::*;

// ------------------------------------------------------------------ utilità
/// Persone dell'azienda: email (minuscolo) -> nome da mostrare in console (nome completo, altrimenti email).
async fn people(st: &AppState, tid: Uuid) -> HashMap<String, String> {
    sqlx::query("SELECT lower(email) AS e, COALESCE(NULLIF(btrim(full_name),''), email) AS n FROM app.users WHERE tenant_id=$1")
        .bind(tid).fetch_all(&st.owner_pool).await.unwrap_or_default()
        .iter().map(|r| (r.get::<String,_>("e"), r.get::<String,_>("n"))).collect()
}
fn who(p: &HashMap<String, String>, v: &str) -> String {
    if v.contains('@') { p.get(&v.trim().to_lowercase()).cloned().unwrap_or_else(|| v.to_string()) } else { v.to_string() }
}

// ---- revisione lotto 2 (01/12/2026) ----
/// Sedi consentite come parametro SQL (None = tutte).
pub(crate) fn acl_vec(a: Option<HashSet<Uuid>>) -> Option<Vec<Uuid>> { a.map(|x| { let mut v: Vec<Uuid> = x.into_iter().collect(); v.sort(); v }) }
/// Filtro delle sedi DENTRO la query (prima di contare e di LIMIT), con la regola della Centrale
/// (`site_allowed`, SL-6): senza restrizioni tutto; un allarme senza sede lo vedono tutti.
pub(crate) fn acl_sql(col: &str, n: u8) -> String { format!("(${n}::uuid[] IS NULL OR {col} IS NULL OR {col} = ANY(${n}))") }
/// Tipi art. 9 per la regola SQL (gli stessi di `is_art9_etype`).
pub(crate) fn art9_etypes() -> Vec<String> {
    ART9_ETYPES.iter().map(|s| s.to_string()).chain(["fall", "falldown", "fall_down", "fall_detected"].iter().map(|s| s.to_string())).collect()
}
pub(crate) fn health_metrics() -> Vec<String> { HEALTH_METRICS.iter().map(|s| s.to_string()).collect() }
/// La regola `ai::art9_of` scritta in SQL su `i` (incidents) ed `e` (events): tipo art. 9, correlazione
/// «iot-<dispositivo>-<grandezza>-<tipo>» con una grandezza sanitaria, misura sanitaria nell'evento (anche
/// dentro «values»/«telemetry»). $a = tipi (art9_etypes), $m = grandezze (health_metrics).
pub(crate) fn art9_sql(a: u8, m: u8) -> String {
    format!("(lower(i.etype) = ANY(${a}) OR strpos(lower(i.etype),'caduta') > 0
      OR (i.correlation LIKE 'iot-%' AND length(i.correlation) > 42 + length(i.etype)
          AND right(i.correlation, length(i.etype) + 1) = '-' || i.etype
          AND lower(btrim(substr(i.correlation, 42, length(i.correlation) - 42 - length(i.etype)))) = ANY(${m}))
      OR EXISTS (SELECT 1 FROM jsonb_each(CASE WHEN jsonb_typeof(e.payload_ref)='object' THEN e.payload_ref ELSE '{{}}'::jsonb END) kv
                  WHERE lower(btrim(kv.key)) = ANY(${m})
                     OR (kv.key IN ('values','telemetry') AND jsonb_typeof(kv.value)='object'
                         AND EXISTS (SELECT 1 FROM jsonb_object_keys(kv.value) k2 WHERE lower(btrim(k2)) = ANY(${m})))))")
}

/// Impronta di un testo dell'AI (sha256 del testo senza spazi in testa e in coda).
pub(crate) fn text_sha(s: &str) -> String { use sha2::{Digest, Sha256}; hex::encode(Sha256::digest(s.trim().as_bytes())) }
/// Validità di una bozza dell'AI per il marchio «testo generato dall'AI».
const DRAFT_VALID_H: i64 = 24;
/// Registra l'impronta di un testo prodotto dall'AI (mai il testo) e ne restituisce l'id.
pub(crate) async fn ai_draft_save(st: &AppState, s: &Session, kind: &str, incident: Option<Uuid>, text: &str, provider: &str) -> Option<Uuid> {
    ai_draft_save_sec(st, s, kind, incident, None, text, provider).await
}
/// Lotto 3, revisione: come `ai_draft_save`, con la sezione del documento (es. «esito» del rapporto
/// sull'allarme): l'impronta vale solo per quella sezione.
pub(crate) async fn ai_draft_save_sec(st: &AppState, s: &Session, kind: &str, incident: Option<Uuid>, section: Option<&str>, text: &str, provider: &str) -> Option<Uuid> {
    let tid = s.tenant_id?;
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.ok()?;
    let id: Option<Uuid> = sqlx::query_scalar("INSERT INTO app.ai_drafts(tenant_id,user_id,kind,incident_id,section,text_sha256,provider,created_at) VALUES($1,$2,$3,$4,$5,$6,$7,$8) RETURNING id")
        .bind(tid).bind(s.user_id).bind(kind).bind(incident).bind(section).bind(text_sha(text)).bind(provider).bind(st.clock.now())
        .fetch_one(&mut *tx).await.ok();
    tx.commit().await.ok()?;
    id
}
/// Marchio dell'AI di un testo che la persona salva. Con l'id della bozza (stessa persona, stesso tipo e
/// allarme, entro 24 ore): testo uguale = dell'AI, diverso = dell'AI modificato dalla persona; id non valido
/// = errore. Senza id: se il testo coincide con una bozza recente dell'azienda dello stesso tipo e allarme,
/// resta comunque marcato (un testo dell'AI non si salva come scritto da una persona).
pub(crate) struct AiMark { pub provider: String, pub edited: bool, pub draft: Uuid, pub kind: String }
pub(crate) async fn ai_draft_mark(st: &AppState, s: &Session, kinds: &[&str], incident: Option<Uuid>, draft: Option<Uuid>, text: &str)
    -> Result<Option<AiMark>, (StatusCode, String)> {
    ai_draft_mark_sec(st, s, kinds, incident, None, draft, text).await
}
/// Lotto 3, revisione: con l'id della bozza vale solo nella sua sezione (un'impronta della sezione «esito» non
/// marca la sezione «azioni»); senza id un testo uguale a una bozza recente resta marcato in qualunque sezione.
pub(crate) async fn ai_draft_mark_sec(st: &AppState, s: &Session, kinds: &[&str], incident: Option<Uuid>, section: Option<&str>, draft: Option<Uuid>, text: &str)
    -> Result<Option<AiMark>, (StatusCode, String)> {
    let tid = s.tenant_id.unwrap();
    let since = st.clock.now() - Duration::hours(DRAFT_VALID_H);
    let kinds: Vec<String> = kinds.iter().map(|k| k.to_string()).collect();
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let row = match draft {
        Some(d) => sqlx::query("SELECT id,kind,provider,text_sha256 FROM app.ai_drafts WHERE id=$1 AND tenant_id=$2 AND user_id=$3 AND kind = ANY($4)
                AND incident_id IS NOT DISTINCT FROM $5 AND created_at >= $6 AND section IS NOT DISTINCT FROM $7")
            .bind(d).bind(tid).bind(s.user_id).bind(&kinds).bind(incident).bind(since).bind(section).fetch_optional(&mut *tx).await.map_err(ise)?,
        None => sqlx::query("SELECT id,kind,provider,text_sha256 FROM app.ai_drafts WHERE tenant_id=$1 AND text_sha256=$2 AND kind = ANY($3)
                AND incident_id IS NOT DISTINCT FROM $4 AND created_at >= $5 ORDER BY created_at DESC LIMIT 1")
            .bind(tid).bind(text_sha(text)).bind(&kinds).bind(incident).bind(since).fetch_optional(&mut *tx).await.map_err(ise)?,
    };
    tx.commit().await.map_err(ise)?;
    match (draft, row) {
        (Some(_), None) => Err(err(StatusCode::BAD_REQUEST, "testo dell'AI non riconosciuto (scaduto dopo 24 ore o chiesto da un'altra persona): chiedi di nuovo il testo all'AI")),
        (_, None) => Ok(None),
        (_, Some(r)) => Ok(Some(AiMark { provider: r.get("provider"), kind: r.get("kind"), draft: r.get("id"),
            edited: r.get::<String,_>("text_sha256") != text_sha(text) })),
    }
}

/// Persone dell'azienda per id: nome da mostrare (nome completo, altrimenti l'email: solo alla lettura,
/// mai salvata nelle consegne).
async fn people_by_id(st: &AppState, tid: Uuid) -> HashMap<Uuid, String> {
    sqlx::query("SELECT id, CASE WHEN anonymized_at IS NOT NULL THEN 'persona anonimizzata' ELSE COALESCE(NULLIF(btrim(full_name),''), email) END AS n FROM app.users WHERE tenant_id=$1")
        .bind(tid).fetch_all(&st.owner_pool).await.unwrap_or_default()
        .iter().map(|r| (r.get::<Uuid,_>("id"), r.get::<String,_>("n"))).collect()
}
/// Persone per email (minuscolo) -> id, per salvare chi ha preso in carico, gli autori e i reperibili come id.
async fn ids_by_email(st: &AppState, tid: Uuid) -> HashMap<String, Uuid> {
    sqlx::query("SELECT lower(email) AS e, id FROM app.users WHERE tenant_id=$1")
        .bind(tid).fetch_all(&st.owner_pool).await.unwrap_or_default()
        .iter().map(|r| (r.get::<String,_>("e"), r.get::<Uuid,_>("id"))).collect()
}
/// Nomi delle persone nei dati delle consegne, ricavati dagli id al momento della lettura: le consegne
/// salvate contengono solo id (un'anonimizzazione GDPR vale anche per le consegne già salvate).
pub(crate) async fn ho_names(st: &AppState, tid: Uuid, d: &mut Value) {
    let p = people_by_id(st, tid).await;
    let nm = |v: &Value| v.as_str().and_then(|x| x.parse::<Uuid>().ok()).and_then(|u| p.get(&u).cloned());
    for k in ["open", "in_charge", "closed", "checkins"] {
        if let Some(a) = d[k].as_array_mut() { for x in a { x["worker"] = json!(nm(&x["worker_id"])); if x.get("by_id").is_some() { x["by"] = json!(nm(&x["by_id"])); } } }
    }
    if let Some(a) = d["stop"].as_array_mut() { for x in a { x["name"] = json!(nm(&x["user_id"]).unwrap_or_else(|| "—".into())); } }
    if let Some(a) = d["handoff_notes"].as_array_mut() { for x in a { x["author"] = json!(nm(&x["author_id"]).unwrap_or_else(|| "—".into())); } }
    if let Some(a) = d["oncall"].as_array_mut() {
        for g in a {
            let names = |ids: &Value| -> Vec<String> { let mut n: Vec<String> = ids.as_array().map(|v| v.iter().filter_map(|x| nm(x)).collect()).unwrap_or_default(); n.sort(); n };
            g["now"] = json!(names(&g["now_ids"]));
            if g["next"].is_object() { let n = names(&g["next"]["ids"]); g["next"]["names"] = json!(n); }
        }
    }
}
/// Durata in parole («25 minuti», «2 ore e 5 minuti», «3 giorni»).
pub(crate) fn dur_words(mins: i64) -> String {
    let m = mins.max(0);
    let unit = |n: i64, one: &str, many: &str| format!("{n} {}", if n == 1 { one } else { many });
    if m < 1 { "meno di un minuto".into() }
    else if m < 60 { unit(m, "minuto", "minuti") }
    else if m < 48 * 60 { if m % 60 == 0 { unit(m / 60, "ora", "ore") } else { format!("{} e {}", unit(m / 60, "ora", "ore"), unit(m % 60, "minuto", "minuti")) } }
    else { unit(m / 1440, "giorno", "giorni") }
}
/// Dove è arrivata la catena di avviso, in parole (come «Catena di avviso» nella scheda dell'allarme).
pub(crate) fn esc_words(status: Option<&str>, step: Option<i32>) -> Option<String> {
    Some(match status? {
        "ack" => "fermata: l'allarme è stato preso in carico".into(),
        "closed" => "chiusa".into(),
        "exhausted" => "esaurita: tutti i passi sono stati avvisati ed è partita la rete di ultima istanza".into(),
        _ => match step { Some(s) if s >= 0 => format!("in corso, passo {}", s + 1), _ => "in partenza".into() },
    })
}
fn channel_words(c: &str) -> String {
    match c { "sms" => "SMS".into(), "voice" => "chiamata".into(), "email" => "email".into(), "slack" => "Slack".into(), "push" => "notifica".into(), o => o.replace('_', " ") }
}
pub(crate) fn trunc(s: &str, n: usize) -> String { if s.chars().count() <= n { s.to_string() } else { format!("{}…", s.chars().take(n).collect::<String>()) } }
/// Dettaglio di una voce di cronologia in parole (mai JSON grezzo, mai numeri di telefono).
pub(crate) fn tl_text(kind: &str, d: &Value, p: &HashMap<String, String>) -> String {
    let g = |k: &str| d.get(k).and_then(|v| v.as_str()).map(|s| s.trim().to_string()).filter(|s| !s.is_empty());
    let by = g("by").map(|b| who(p, &b));
    let t = match kind {
        "nota" | "note" => g("body").unwrap_or_default(),
        "human_ack" => by.map(|b| format!("da {b}")).unwrap_or_default(),
        "transition" => [g("to").map(|x| format!("diventa «{}»", ai_state_label(&x).map(String::from).unwrap_or(x))),
                         g("outcome").map(|x| format!("esito: {x}")), by.map(|b| format!("da {b}"))]
            .into_iter().flatten().collect::<Vec<_>>().join(" · "),
        "assegnazione" => g("to").or_else(|| g("user")).or_else(|| g("body")).map(|x| format!("a {}", who(p, &x))).unwrap_or_default(),
        "esc_delivery" => {
            let ch = g("channel").map(|c| channel_words(&c)).unwrap_or_default();
            if d.get("rete_ultima_istanza").and_then(|v| v.as_bool()).unwrap_or(false) { format!("rete di ultima istanza · {ch}") }
            else { format!("passo {} · {ch}", d.get("step").and_then(|v| v.as_i64()).unwrap_or(0) + 1) }
        }
        "esc_delivery_failed" => g("channel").map(|c| channel_words(&c)).unwrap_or_default(),
        "esc_nessun_destinatario" => g("motivo").unwrap_or_default(),
        "esc_rete_ultima_istanza" => match g("motivo").as_deref() {
            Some("fuori_copertura") => "fuori dalla fascia di copertura del gruppo".into(),
            Some("nessun_gruppo") => "nessun gruppo di escalation per questo allarme".into(),
            Some("escalation_esaurita") => "nessuno ha preso in carico entro la sequenza".into(),
            Some("irraggiungibili") => "nessun reperibile raggiungibile".into(),
            Some(o) => o.replace('_', " "), None => String::new() },
        "esc_ack_inbound" => if g("action").as_deref() == Some("close") { "chiuso dal reperibile".into() } else { "preso in carico dal reperibile".into() },
        "attribution_uncertain" => g("note").unwrap_or_default(),
        _ => g("body").or_else(|| g("outcome").map(|o| format!("esito: {o}"))).unwrap_or_default(),
    };
    trunc(&t, 400)
}

/// Posizione di un allarme in parole, mai coordinate (zona/piantina al chiuso, esterno con la precisione,
/// sede). Legge le colonne `indoor`, `zone_name`, `ev_zone`, `floorplan_name`, `floor`, `has_gps`,
/// `accuracy_m`, `site` della riga: le stesse in sintesi, smistamento (lotto 2) e rapporto (lotto 3).
pub(crate) fn pos_words(h: &sqlx::postgres::PgRow) -> String {
    let zone = h.try_get::<Option<String>,_>("zone_name").ok().flatten().or_else(|| h.try_get::<Option<String>,_>("ev_zone").ok().flatten());
    let fpn = h.try_get::<Option<String>,_>("floorplan_name").ok().flatten();
    let floor = h.try_get::<Option<String>,_>("floor").ok().flatten();
    if h.try_get::<bool,_>("indoor").unwrap_or(false) || zone.is_some() || fpn.is_some() {
        let parts: Vec<String> = [fpn.map(|x| format!("piantina «{x}»")), floor.map(|x| format!("piano {x}")), zone.map(|x| format!("zona «{x}»"))]
            .into_iter().flatten().collect();
        if parts.is_empty() { "al chiuso (zona non indicata)".to_string() } else { format!("al chiuso: {}", parts.join(", ")) }
    } else if h.try_get::<bool,_>("has_gps").unwrap_or(false) {
        match h.try_get::<Option<f64>,_>("accuracy_m").ok().flatten() {
            Some(a) => format!("all'aperto, posizione GPS con precisione di circa {} metri (visibile sulla mappa della scheda)", a.round() as i64),
            None => "all'aperto, posizione GPS (visibile sulla mappa della scheda)".to_string(),
        }
    } else if let Some(sn) = h.try_get::<Option<String>,_>("site").ok().flatten() { format!("non rilevata: sede «{sn}»") }
    else { "non disponibile".to_string() }
}

// ------------------------------------------------------------------ P1-1: contesto di un allarme
/// Contesto di un allarme per il fornitore AI (con i riferimenti citabili) e per la console (fonti).
pub(crate) struct IncCtx { pub facts: Value, pub sources: Vec<Value>, pub refs: HashSet<String>, pub period: Value }

/// Contesto arricchito di un allarme: solo ciò che l'operatore vede in Centrale. Le email diventano nomi
/// (o «Persona N») e gli orari l'ora locale dell'azienda al passaggio da `AiCtx::facts`; la posizione è in
/// parole (zona/piantina, esterno con la precisione, sede), mai coordinate. Con un fornitore esterno
/// (`onprem` falso) gli allarmi precedenti che possono rivelare dati sulla salute (art. 9) non ci sono.
/// Tutte le letture sul pool privilegiato filtrano per azienda; quelle sugli allarmi precedenti
/// rispettano anche le sedi di chi chiede.
pub(crate) async fn incident_context(st: &AppState, s: &Session, tid: Uuid, iid: Uuid, cx: &AiCtx, onprem: bool) -> Result<IncCtx, (StatusCode, String)> {
    let now = cx.now;
    let h = sqlx::query("SELECT i.etype,i.state,i.priority,i.opened_at,i.outcome,i.site_id,i.attribution_uncertain,
            COALESCE(i.worker_user_id, d.assigned_user) AS wid, s.name AS site,
            d.id AS dev_id, COALESCE(NULLIF(btrim(d.label),''), d.external_id) AS dev_label, d.last_battery,
            GREATEST(d.last_seen_at, d.last_pos_at, d.last_telemetry_at) AS dev_seen, d.service_state,
            COALESCE(e.indoor,false) AS indoor, e.zone AS ev_zone, e.accuracy_m, (COALESCE(e.lat,b.lat) IS NOT NULL) AS has_gps,
            b.zone_name, b.floor, fp.name AS floorplan_name,
            es.step AS esc_step, es.step_fired_at AS esc_fired_at, es.status AS esc_status, es.repeat_count AS esc_repeats,
            COALESCE(i.forced_group_id, pp.escalation_group_id, r.group_id, oc.default_group_id) AS group_id
          FROM app.incidents i
          LEFT JOIN app.sites s ON s.id=i.site_id AND s.tenant_id=i.tenant_id
          LEFT JOIN app.events e ON e.id=i.event_id AND e.tenant_id=i.tenant_id
          LEFT JOIN app.devices d ON d.id=e.device_id AND d.tenant_id=i.tenant_id
          LEFT JOIN app.beacons b ON b.beacon_uid=e.beacon_uid AND b.tenant_id=i.tenant_id
          LEFT JOIN app.floorplans fp ON fp.id=b.floorplan_id AND fp.tenant_id=i.tenant_id
          LEFT JOIN app.esc_alert_state es ON es.tenant_id=i.tenant_id AND es.incident_id=i.id
          LEFT JOIN app.alarm_routing r ON r.tenant_id=i.tenant_id AND r.etype=i.etype
          LEFT JOIN LATERAL (SELECT p.escalation_group_id FROM app.protection_profile_members m
                 JOIN app.protection_profiles p ON p.id=m.profile_id AND p.tenant_id=m.tenant_id AND p.enabled
                WHERE m.tenant_id=i.tenant_id AND m.user_id=COALESCE(i.worker_user_id, d.assigned_user) LIMIT 1) pp ON true
          LEFT JOIN app.tenant_oncall_cfg oc ON oc.tenant_id=i.tenant_id
         WHERE i.id=$1 AND i.tenant_id=$2 LIMIT 1")
        .bind(iid).bind(tid).fetch_optional(&st.owner_pool).await.map_err(ise)?
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "allarme non trovato"))?;
    let p = people(st, tid).await;
    let etype: String = h.get("etype");
    let opened: Dt = h.get("opened_at");
    let site_id: Option<Uuid> = h.try_get("site_id").ok().flatten();
    let mut facts = serde_json::Map::new();
    let mut sources: Vec<Value> = vec![];
    let mut refs: HashSet<String> = HashSet::new();

    let mut alarm = json!({"tipo_allarme": etype, "stato": h.get::<String,_>("state"), "priorita": h.get::<i32,_>("priority"),
        "aperto_il": opened.to_rfc3339(), "aperto_da": dur_words((now - opened).num_minutes()),
        "salva_vita": if LIFE_SAFETY.contains(&etype.as_str()) { "sì" } else { "no" }});
    if let Some(x) = h.try_get::<Option<String>,_>("site").ok().flatten() { alarm["sede"] = json!(x); }
    if let Some(x) = crate::catalogs::event_description(&etype) { alarm["descrizione_del_tipo"] = json!(x); }
    if let Some(x) = h.try_get::<Option<String>,_>("outcome").ok().flatten().filter(|x| !x.trim().is_empty()) { alarm["esito"] = json!(x); }
    if h.try_get::<bool,_>("attribution_uncertain").unwrap_or(false) {
        alarm["lavoratore_da_verificare"] = json!("il lavoratore attribuito potrebbe non essere chi indossava il dispositivo");
    }
    facts.insert("allarme".into(), alarm);

    // lavoratore: nome (mai l'email) e ruolo
    let wid: Option<Uuid> = h.try_get("wid").ok().flatten();
    if let Some(w) = wid {
        if let Some(u) = sqlx::query("SELECT email, NULLIF(btrim(full_name),'') AS n, role FROM app.users WHERE id=$1 AND tenant_id=$2")
            .bind(w).bind(tid).fetch_optional(&st.owner_pool).await.map_err(ise)? {
            let shown = u.try_get::<Option<String>,_>("n").ok().flatten().unwrap_or_else(|| u.get::<String,_>("email"));
            let role = ai_role_label(&u.get::<String,_>("role"));
            let mut wv = json!({"rif":"P1","nome":shown});
            if let Some(r) = role { wv["ruolo"] = json!(r); }
            facts.insert("lavoratore".into(), wv);
            refs.insert("P1".into());
            sources.push(json!({"ref":"P1","kind":"person","id":w,"name":shown,"role":role,"worker":true}));
        }
    } else { facts.insert("lavoratore".into(), json!("non indicato")); }

    // dispositivo: batteria e ultimo contatto
    let dev_id: Option<Uuid> = h.try_get("dev_id").ok().flatten();
    if let Some(d) = dev_id {
        let name = h.try_get::<Option<String>,_>("dev_label").ok().flatten().unwrap_or_else(|| "dispositivo".into());
        let bat: Option<i64> = h.try_get::<Option<f64>,_>("last_battery").ok().flatten().map(|b| b.round() as i64);
        let seen: Option<Dt> = h.try_get("dev_seen").ok().flatten();
        let mut dv = json!({"rif":"D1","nome":name});
        if let Some(b) = bat { dv["batteria"] = json!(format!("{b}%")); }
        if let Some(t) = seen { dv["ultimo_contatto"] = json!(t.to_rfc3339()); dv["ultimo_contatto_da"] = json!(dur_words((now - t).num_minutes())); }
        if let Some(ss) = h.try_get::<Option<String>,_>("service_state").ok().flatten() {
            dv["stato_del_servizio"] = json!(match ss.as_str() { "in_servizio" => "in servizio", "in_attesa" => "in attesa", "fuori_servizio" => "fuori servizio", o => o });
        }
        facts.insert("dispositivo".into(), dv);
        refs.insert("D1".into());
        sources.push(json!({"ref":"D1","kind":"device","id":d,"name":name,"battery":bat,"last_seen":seen.map(|t| t.to_rfc3339())}));
    }

    // posizione in parole, mai coordinate
    facts.insert("posizione".into(), json!(pos_words(&h)));

    // catena di avviso (passo e stato) e indicazioni del gruppo
    let gid: Option<Uuid> = h.try_get("group_id").ok().flatten();
    let grp = match gid {
        Some(g) => sqlx::query("SELECT name, playbook FROM app.alarm_groups WHERE id=$1 AND tenant_id=$2").bind(g).bind(tid)
            .fetch_optional(&st.owner_pool).await.map_err(ise)?
            .map(|r| (r.get::<String,_>("name"), r.try_get::<String,_>("playbook").unwrap_or_default())),
        None => None,
    };
    let esc_status: Option<String> = h.try_get("esc_status").ok().flatten();
    let mut ev = json!({"situazione": esc_words(esc_status.as_deref(), h.try_get::<Option<i32>,_>("esc_step").ok().flatten())
        .unwrap_or_else(|| "nessun avviso ancora partito".into())});
    if let Some(t) = h.try_get::<Option<Dt>,_>("esc_fired_at").ok().flatten().filter(|_| esc_status.is_some()) { ev["ultimo_avviso"] = json!(t.to_rfc3339()); }
    let reps = h.try_get::<Option<i32>,_>("esc_repeats").ok().flatten().unwrap_or(0);
    if reps > 0 { ev["ripetizioni"] = json!(format!("{reps} ripetizioni")); }
    if let Some((gn, _)) = &grp { ev["gruppo"] = json!(gn); }
    facts.insert("catena_di_avviso".into(), ev);
    if let (Some(g), Some((gn, pb))) = (gid, &grp) {
        if !pb.trim().is_empty() {
            facts.insert("indicazioni_del_gruppo".into(), json!({"rif":"G1","gruppo":gn,"testo":trunc(pb.trim(), 1500)}));
            refs.insert("G1".into());
            sources.push(json!({"ref":"G1","kind":"group","id":g,"name":gn}));
        }
    }

    // reperibili adesso (del gruppo dell'allarme; senza gruppo, di tutti i gruppi): solo i nomi
    let groups: Vec<(Uuid, String)> = match (gid, &grp) {
        (Some(g), Some((gn, _))) => vec![(g, gn.clone())],
        _ => sqlx::query("SELECT id,name FROM app.alarm_groups WHERE tenant_id=$1 ORDER BY name LIMIT 10").bind(tid)
            .fetch_all(&st.owner_pool).await.unwrap_or_default().iter().map(|r| (r.get("id"), r.get("name"))).collect(),
    };
    let mut onc: Vec<Value> = vec![]; let mut seen_u: HashSet<Uuid> = HashSet::new();
    'g: for (g, gn) in &groups {
        for (uid, _phone, email) in esc_native_oncall_contacts(st, tid, *g, None, now, false).await {
            if !seen_u.insert(uid) { continue; }
            let r = format!("R{}", onc.len() + 1); let name = who(&p, &email);
            onc.push(json!({"rif":r,"nome":name,"gruppo":gn}));
            sources.push(json!({"ref":r,"kind":"oncall","id":uid,"name":name,"group":gn,"group_id":g}));
            refs.insert(r);
            if onc.len() >= 8 { break 'g; }
        }
    }
    facts.insert("reperibili_adesso".into(), if onc.is_empty() { json!("nessun reperibile di turno in questo momento") } else { json!(onc) });

    // colleghi in servizio (turno avviato) nella stessa sede: i più vicini che la Centrale conosce
    if let Some(sid) = site_id {
        let rows = sqlx::query("SELECT DISTINCT u.id, COALESCE(NULLIF(btrim(u.full_name),''), u.email) AS n
              FROM app.shifts sh
              JOIN app.users u ON u.id=sh.user_id AND u.tenant_id=sh.tenant_id
              JOIN app.operator_sites os ON os.user_id=sh.user_id AND os.tenant_id=sh.tenant_id
             WHERE sh.tenant_id=$1 AND sh.state='in_corso' AND sh.ended_at IS NULL AND os.site_id=$2
               AND ($3::uuid IS NULL OR u.id<>$3) LIMIT 5")
            .bind(tid).bind(sid).bind(wid).fetch_all(&st.owner_pool).await.unwrap_or_default();
        let mut col: Vec<Value> = vec![];
        for r in rows {
            let rf = format!("P{}", col.len() + 2); let name = who(&p, &r.get::<String,_>("n")); let uid: Uuid = r.get("id");
            col.push(json!({"rif":rf,"nome":name}));
            sources.push(json!({"ref":rf,"kind":"person","id":uid,"name":name,"colleague":true}));
            refs.insert(rf);
        }
        if !col.is_empty() { facts.insert("colleghi_in_servizio_nella_sede".into(), json!(col)); }
    }

    // cronologia recente (ultime 15 voci, in ordine)
    let tl = sqlx::query("SELECT id,kind,detail,at FROM app.incident_timeline WHERE tenant_id=$1 AND incident_id=$2 ORDER BY at DESC, id DESC LIMIT 16")
        .bind(tid).bind(iid).fetch_all(&st.owner_pool).await.map_err(ise)?;
    let more = tl.len() > 15;
    let mut cron: Vec<Value> = vec![];
    for (k, r) in tl.iter().take(15).rev().enumerate() {
        let rf = format!("T{}", k + 1);
        let kind: String = r.get("kind"); let at: Dt = r.get("at"); let tid_row: Uuid = r.get("id");
        let det = tl_text(&kind, &r.try_get::<Value,_>("detail").unwrap_or(Value::Null), &p);
        let mut v = json!({"rif":rf,"evento_cronologia":kind,"quando":at.to_rfc3339()});
        if !det.is_empty() { v["dettaglio"] = json!(det); }
        cron.push(v);
        sources.push(json!({"ref":rf,"kind":"timeline","id":tid_row,"tl_kind":kind,"at":at.to_rfc3339()}));
        refs.insert(rf);
    }
    facts.insert("cronologia_recente".into(), if cron.is_empty() { json!("nessuna voce") } else { json!(cron) });
    if more { facts.insert("cronologia_nota".into(), json!("ci sono voci più vecchie non incluse")); }

    // allarmi precedenti dello stesso lavoratore o dispositivo negli ultimi N giorni (sedi di chi chiede)
    let days = crate::settings::tenant_int(st, tid, "ai.smistamento_storico_giorni").await.clamp(1, 365);
    let since = now - Duration::days(days);
    if wid.is_some() || dev_id.is_some() {
        // revisione lotto 2: sedi di chi chiede e regola art. 9 applicate nel database PRIMA di contare e di
        // limitare l'elenco (prima un LIMIT 200 veniva prima del filtro: conteggi sbagliati)
        let acl = acl_vec(allowed_sites(st, s).await);
        let filt = format!("FROM app.incidents i LEFT JOIN app.events e ON e.id=i.event_id AND e.tenant_id=i.tenant_id
             WHERE i.tenant_id=$1 AND i.id<>$2 AND i.opened_at >= $3 AND i.opened_at <= $6
               AND (($4::uuid IS NOT NULL AND i.worker_user_id=$4) OR ($5::uuid IS NOT NULL AND e.device_id=$5))
               AND {} AND ($8 OR NOT {})", acl_sql("i.site_id", 7), art9_sql(9, 10));
        let by: Vec<(String, i64)> = sqlx::query(&format!("SELECT i.etype, count(*) AS n {filt} GROUP BY i.etype ORDER BY count(*) DESC, i.etype"))
            .bind(tid).bind(iid).bind(since).bind(wid).bind(dev_id).bind(now).bind(&acl).bind(onprem).bind(art9_etypes()).bind(health_metrics())
            .fetch_all(&st.owner_pool).await.map_err(ise)?.iter().map(|r| (r.get("etype"), r.get("n"))).collect();
        let total: i64 = by.iter().map(|x| x.1).sum();
        let rows = sqlx::query(&format!("SELECT i.id,i.etype,i.opened_at,i.outcome {filt} ORDER BY i.opened_at DESC LIMIT 5"))
            .bind(tid).bind(iid).bind(since).bind(wid).bind(dev_id).bind(now).bind(&acl).bind(onprem).bind(art9_etypes()).bind(health_metrics())
            .fetch_all(&st.owner_pool).await.map_err(ise)?;
        let mut last: Vec<Value> = vec![];
        for (k, r) in rows.iter().enumerate() {
            let rf = format!("A{}", k + 1); let id: Uuid = r.get("id"); let et: String = r.get("etype"); let at: Dt = r.get("opened_at");
            let mut v = json!({"rif":rf,"tipo_allarme":et,"aperto_il":at.to_rfc3339()});
            if let Some(o) = r.try_get::<Option<String>,_>("outcome").ok().flatten().filter(|o| !o.trim().is_empty()) { v["esito"] = json!(trunc(&o, 200)); }
            last.push(v);
            sources.push(json!({"ref":rf,"kind":"incident","id":id,"etype":et,"at":at.to_rfc3339()}));
            refs.insert(rf);
        }
        let mut pv = json!({"periodo": format!("ultimi {days} giorni"), "quanti": total,
            "per_tipo": by.iter().map(|(e, n)| json!({"tipo_allarme":e,"quanti":n})).collect::<Vec<_>>(), "ultimi": last});
        if !onprem { pv["avvertenza"] = json!("con un fornitore AI esterno gli allarmi che possono rivelare dati sulla salute (art. 9 GDPR) non sono mai inclusi"); }
        facts.insert("allarmi_precedenti".into(), pv);
    }
    let period = json!({"from": opened.to_rfc3339(), "to": now.to_rfc3339(), "history_days": days, "history_from": since.to_rfc3339()});
    Ok(IncCtx { facts: Value::Object(facts), sources, refs, period })
}

const TRIAGE_SYS: &str = "Sei l'assistente dell'operatore della Centrale allarmi di YouWorkforce. Scrivi un SUGGERIMENTO DI SMISTAMENTO per l'allarme descritto nei dati: un elenco numerato di 3-6 passi brevi, nell'ordine in cui farli adesso. Per esempio: chiamare il lavoratore; se non risponde, chiamare il collega in servizio nella stessa sede o il reperibile (indicali per nome, come nei dati); cosa controllare (batteria scarica, contatto perso, posizione); quando chiamare i soccorsi (112) secondo le indicazioni del gruppo e la descrizione del tipo di allarme: se nei dati non ci sono indicazioni, scrivi di seguire la procedura di emergenza dell'azienda. Ogni passo finisce con i riferimenti dei dati da cui viene, tra parentesi quadre (es. [T2] [D1]): usa solo i valori «rif» presenti nei dati, mai riferimenti inventati. Formato: una riga per passo, «1. testo [rif]». Nessun'altra riga. È solo un suggerimento per una persona: non scrivere che hai fatto qualcosa.";

/// Riferimento valido nel testo dell'AI: lettera della fonte + 1-3 cifre (T2, D1, P1, R3, A5, G1).
pub(crate) fn is_ref_token(t: &str) -> bool {
    let mut c = t.chars();
    matches!(c.next(), Some('T' | 'D' | 'P' | 'R' | 'A' | 'G')) && { let r: String = c.collect(); !r.is_empty() && r.len() <= 3 && r.chars().all(|x| x.is_ascii_digit()) }
}
pub(crate) fn strip_num(l: &str) -> Option<&str> {
    let d = l.chars().take_while(|c| c.is_ascii_digit()).count();
    if d == 0 || d > 2 { return None; }
    let r = &l[d..];
    r.strip_prefix(". ").or_else(|| r.strip_prefix(") ")).or_else(|| r.strip_prefix('.')).or_else(|| r.strip_prefix(')')).map(|x| x.trim_start())
}
/// Una frase con le fonti tra parentesi quadre («testo [T2] [D1]», «testo [T2, D1]»): testo pulito, fonti
/// valide (nell'ordine, senza doppioni) e quante fonti inventate sono state tolte. Un testo tra parentesi che
/// non è fatto di riferimenti resta nel testo. Usata dai passi del suggerimento (lotto 2) e dalle frasi del
/// rapporto post-incidente (lotto 3).
pub(crate) fn cite_split(body: &str, valid: &HashSet<String>) -> (String, Vec<String>, usize) {
    let (mut txt, mut rest, mut refs, mut dropped) = (String::new(), body, Vec::<String>::new(), 0usize);
    while let Some(i) = rest.find('[') {
        txt.push_str(&rest[..i]);
        match rest[i + 1..].find(']') {
            Some(j) => {
                let inner = &rest[i + 1..i + 1 + j];
                let toks: Vec<String> = inner.split(|c: char| c == ',' || c == ';' || c.is_whitespace())
                    .map(|t| t.trim_matches(|c: char| !c.is_alphanumeric()).to_uppercase())
                    .filter(|t| !t.is_empty() && t != "RIF").collect();
                if !toks.is_empty() && toks.iter().all(|t| is_ref_token(t)) {
                    for t in toks { if valid.contains(&t) { if !refs.contains(&t) { refs.push(t); } } else { dropped += 1; } }
                } else { txt.push_str(&rest[i..i + 2 + j]); }
                rest = &rest[i + 2 + j..];
            }
            None => { txt.push_str(&rest[i..]); rest = ""; }
        }
    }
    txt.push_str(rest);
    let t = txt.replace("**", "").split_whitespace().collect::<Vec<_>>().join(" ");
    let t = t.trim().trim_end_matches(|c: char| c == ',' || c == ';' || c == ':').trim().to_string();
    (t, refs, dropped)
}
/// Passi del suggerimento dal testo dell'AI («1. testo [T2] [D1]», anche «- testo [T2, D1]»). I riferimenti
/// che non esistono nei dati vengono tolti (contati in `dropped`): la console cita solo fonti vere.
pub(crate) fn parse_steps(text: &str, valid: &HashSet<String>) -> (Vec<Value>, usize) {
    let mut out: Vec<Value> = vec![]; let mut dropped = 0usize;
    for line in text.lines() {
        let l = line.trim().trim_start_matches(|c: char| c == '*' || c == '#' || c == ' ' || c == '\t');
        let body = match strip_num(l) { Some(b) => b, None => match l.strip_prefix("- ").or_else(|| l.strip_prefix("• ")) { Some(b) => b, None => continue } };
        let (t, refs, d) = cite_split(body, valid);
        dropped += d;
        if t.is_empty() { continue; }
        out.push(json!({"n": out.len() + 1, "text": t, "refs": refs}));
        if out.len() >= 8 { break; }
    }
    (out, dropped)
}

/// P1-1 «Suggerimento di smistamento» (feature `dispatch_hint`): elenco numerato di passi per l'operatore,
/// ogni passo con le fonti. Sola lettura: non tocca l'allarme, la catena di avviso né la reperibilità.
/// Lo chiede la persona con un pulsante (classe «pulsante»: attesa e lunghezza dai Parametri); la scheda
/// dell'allarme, il popup, il suono e la presa in carico non lo aspettano mai.
pub async fn incident_ai_triage(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, &["assistant"]).await?;
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_cap(&s, "incidents.handle")?;
    guard_incident_site(&st, &s, id).await?;
    // art. 9 (decisione PO 01/12/2026, regola del lotto 1): con un fornitore esterno lo smistamento è spento
    // e non parte nulla, con il motivo
    if let Some(c) = ai_conn(&st, tid).await {
        if let Some(why) = ai_unsupported(&c).get("dispatch_hint").and_then(|v| v.as_str()) {
            return Err(err(StatusCode::FORBIDDEN, &format!("Suggerimento di smistamento non disponibile. {why}")));
        }
    }
    let c = ai_gate(&st, tid, "dispatch_hint").await?;
    if !c.onprem && incident_is_art9(&st, tid, id).await {
        return Err(err(StatusCode::FORBIDDEN, &art9_health_reason(&c, "Suggerimento di smistamento non disponibile per questo allarme")));
    }
    let cx = ai_ctx(&st, tid, ai_lang(&h)).await;
    let ctx = incident_context(&st, &s, tid, id, &cx, c.onprem).await?;
    ai_admit(&st, &s, "dispatch_hint", "").await?; // AI-10
    let user = format!("Dati dell'allarme (ogni dato citabile ha il suo «rif»):\n{}", cx.facts(&ctx.facts));
    let out = ai_chat(&st, &c, AiClass::Button, &cx.sys(&format!("{TRIAGE_SYS} {AI_SAFE}")), &user).await
        .map_err(|e| err(StatusCode::BAD_GATEWAY, &e))?;
    let (steps, dropped) = parse_steps(&out, &ctx.refs);
    if steps.is_empty() {
        return Err(err(StatusCode::BAD_GATEWAY, "l'AI non ha scritto un elenco di passi da seguire: riprova tra poco"));
    }
    let prov = ai_provider_name(&c);
    // revisione lotto 2: il testo per «Aggiungi come nota» lo compone il core (passi + fonti in parole) e ne
    // registra l'impronta: solo questo testo, salvato con il suo `draft_id`, porta il marchio dell'AI
    let note_text = triage_note_text(&steps, &ctx.sources, &cx);
    let draft = ai_draft_save(&st, &s, "smistamento", Some(id), &note_text, &prov).await;
    audit(&st, tid, &s.email, "ai_incident_triage", json!({"id":id,"passi":steps.len(),"riferimenti_scartati":dropped,"fornitore":prov})).await;
    Ok(Json(json!({"provider":c.provider,"provider_label":prov,"steps":steps,"sources":ctx.sources,
        "period":ctx.period,"dropped_refs":dropped,"note_text":note_text,"draft_id":draft})))
}
/// Testo del suggerimento per la nota: «1. testo (fonti: Mario Rossi, cronologia 01/12/2026 10:05)».
pub(crate) fn triage_note_text(steps: &[Value], sources: &[Value], cx: &AiCtx) -> String {
    let at = |v: &Value| v.as_str().and_then(|x| chrono::DateTime::parse_from_rfc3339(x).ok()).map(|d| cx.at(d.with_timezone(&chrono::Utc))).unwrap_or_default();
    let lab = |r: &str| -> Option<String> {
        let s = sources.iter().find(|x| x["ref"].as_str() == Some(r))?;
        let name = s["name"].as_str().unwrap_or("").to_string();
        Some(match s["kind"].as_str()? {
            "timeline" => format!("cronologia {}", at(&s["at"])),
            "group" => format!("indicazioni del gruppo {name}"),
            "incident" => format!("{} del {}", ai_etype_label(s["etype"].as_str().unwrap_or("")), at(&s["at"])),
            _ => name,
        })
    };
    steps.iter().map(|st| {
        let refs: Vec<String> = st["refs"].as_array().map(|a| a.iter().filter_map(|r| r.as_str().and_then(lab)).collect()).unwrap_or_default();
        format!("{}. {}{}", st["n"], st["text"].as_str().unwrap_or(""), if refs.is_empty() { String::new() } else { format!(" (fonti: {})", refs.join(", ")) })
    }).collect::<Vec<_>>().join("\n")
}

// ------------------------------------------------------------------ P1-3: passaggio di consegne
const HO_LIST_MAX: usize = 50;
/// Periodo delle consegne: ultime `hours` ore (1-72, predefinito dai Parametri «centrale.consegne_ore»).
async fn ho_period(st: &AppState, tid: Uuid, hours: Option<i64>) -> (Dt, Dt, i64) {
    let h = hours.unwrap_or(crate::settings::tenant_int(st, tid, "centrale.consegne_ore").await).clamp(1, 72);
    let to = st.clock.now();
    (to - Duration::hours(h), to, h)
}
fn capped(v: Vec<Value>) -> Vec<Value> { v.into_iter().take(HO_LIST_MAX).collect() }
/// Revisione lotto 2: elenco degli allarmi aperti (o presi in carico) da mostrare e salvare. Ci sono SEMPRE
/// tutti i salva-vita (prima i più gravi, poi chi aspetta da più tempo); degli altri i 50 più gravi e più
/// recenti (come la coda della Centrale). Prima l'elenco era dal più vecchio e tagliato a 50: con molti
/// allarmi vecchi un SOS appena arrivato restava fuori da elenco, bozza dell'AI e consegne salvate.
pub(crate) fn ho_cap(v: Vec<Value>) -> Vec<Value> {
    let (mut ls, mut rest): (Vec<Value>, Vec<Value>) = v.into_iter().partition(|x| x["life_safety"].as_bool() == Some(true));
    let key = |x: &Value| (x["priority"].as_i64().unwrap_or(0), x["opened_at"].as_str().unwrap_or("").to_string());
    ls.sort_by(|a, b| { let (pa, oa) = key(a); let (pb, ob) = key(b); pb.cmp(&pa).then(oa.cmp(&ob)) });
    rest.sort_by(|a, b| { let (pa, oa) = key(a); let (pb, ob) = key(b); pb.cmp(&pa).then(ob.cmp(&oa)) });
    rest.truncate(HO_LIST_MAX);
    ls.extend(rest);
    ls
}

/// Dati del passaggio di consegne, CALCOLATI DAL CODICE (mai dall'AI), con le sedi di chi chiede applicate
/// nel database prima di contare e di limitare: allarmi aperti (tutti i salva-vita, poi i più gravi e
/// recenti), presi in carico e da chi, chiusi nel periodo con l'esito, check-in scaduti, anomalie della
/// catena di avviso, numeri in STOP, reperibili adesso e al prossimo cambio, note di passaggio turno dei
/// gruppi. I conteggi sono sempre quelli veri. Le persone sono id (`worker_id`, `by_id`, `user_id`,
/// `author_id`, `now_ids`): i nomi li aggiunge `ho_names` alla lettura, così nelle consegne salvate non
/// restano né nomi né email; i testi liberi (esiti, note) sono salvati senza email.
pub(crate) async fn handover_compute(st: &AppState, s: &Session, tid: Uuid, from: Dt, to: Dt) -> Result<Value, (StatusCode, String)> {
    let acl = acl_vec(allowed_sites(st, s).await);
    let ids = ids_by_email(st, tid).await;
    let names = ai_people(st, tid).await; // per togliere le email dai testi liberi
    let pid = |e: Option<String>| e.and_then(|x| ids.get(&x.trim().to_lowercase()).copied());
    let rows = sqlx::query(&format!("SELECT i.id,i.etype,i.state,i.priority,i.opened_at,i.closed_at,i.outcome,i.correlation,
            s.name AS site, COALESCE(i.worker_user_id, d.assigned_user) AS worker_id, i.assigned_user,
            (SELECT t.detail->>'by' FROM app.incident_timeline t WHERE t.tenant_id=i.tenant_id AND t.incident_id=i.id
               AND t.kind IN ('human_ack','esc_ack_inbound') ORDER BY t.at DESC LIMIT 1) AS acked_by,
            es.status AS esc_status, es.step AS esc_step, es.step_fired_at AS esc_at
          FROM app.incidents i
          LEFT JOIN app.sites s ON s.id=i.site_id AND s.tenant_id=i.tenant_id
          LEFT JOIN app.events e ON e.id=i.event_id AND e.tenant_id=i.tenant_id
          LEFT JOIN app.devices d ON d.id=e.device_id AND d.tenant_id=i.tenant_id
          LEFT JOIN app.esc_alert_state es ON es.tenant_id=i.tenant_id AND es.incident_id=i.id
         WHERE i.tenant_id=$1 AND {}
           AND (i.state<>'chiuso' OR (i.closed_at >= $2 AND i.closed_at <= $3)
               OR (es.status='exhausted' AND i.opened_at >= $2 AND i.opened_at <= $3))", acl_sql("i.site_id", 4)))
        .bind(tid).bind(from).bind(to).bind(&acl).fetch_all(&st.owner_pool).await.map_err(ise)?;
    let (mut open, mut charge, mut closed, mut anomalies) = (vec![], vec![], vec![], vec![]);
    let mut n_exhausted = 0usize;
    for r in rows.iter() {
        let id: Uuid = r.get("id"); let etype: String = r.get("etype"); let state: String = r.get("state");
        let opened: Dt = r.get("opened_at");
        let site = r.try_get::<Option<String>,_>("site").ok().flatten();
        let base = json!({"id":id,"etype":etype,"site":site,"worker_id":r.try_get::<Option<Uuid>,_>("worker_id").ok().flatten(),
            "opened_at":opened.to_rfc3339(),"priority":r.get::<i32,_>("priority"),"correlation":r.get::<String,_>("correlation"),
            "life_safety":LIFE_SAFETY.contains(&etype.as_str())});
        let esc_status: Option<String> = r.try_get("esc_status").ok().flatten();
        match state.as_str() {
            "aperto" => { let mut v = base.clone(); v["chain"] = json!(esc_words(esc_status.as_deref(), r.try_get::<Option<i32>,_>("esc_step").ok().flatten())); open.push(v); }
            "chiuso" => {
                let ca: Option<Dt> = r.try_get("closed_at").ok().flatten();
                if ca.is_some_and(|c| c >= from && c <= to) {
                    let mut v = base.clone(); v["closed_at"] = json!(ca.map(|c| c.to_rfc3339()));
                    v["outcome"] = json!(r.try_get::<Option<String>,_>("outcome").ok().flatten().map(|o| scrub_emails(&o, &names))); closed.push(v);
                }
            }
            _ => {
                // chi l'ha in carico: assegnatario, altrimenti chi l'ha preso in carico (se è una persona dell'azienda)
                let by = r.try_get::<Option<Uuid>,_>("assigned_user").ok().flatten().or_else(|| pid(r.try_get::<Option<String>,_>("acked_by").ok().flatten()));
                let mut v = base.clone(); v["by_id"] = json!(by); charge.push(v);
            }
        }
        if esc_status.as_deref() == Some("exhausted") && (state != "chiuso" || opened >= from) {
            n_exhausted += 1;
            anomalies.push(json!({"kind":"chain_exhausted","incident_id":id,"etype":etype,"site":site,
                "at":r.try_get::<Option<Dt>,_>("esc_at").ok().flatten().map(|t| t.to_rfc3339()),"count":1}));
        }
    }
    let (n_open, n_charge, n_closed) = (open.len(), charge.len(), closed.len());
    closed.sort_by(|a, b| b["closed_at"].as_str().cmp(&a["closed_at"].as_str()));

    // avvisi non riusciti e allarmi senza destinatari nel periodo: conteggi (allarmi distinti) ed elenco, con
    // le sedi applicate nel database prima del LIMIT
    let dl_where = format!("FROM app.incident_timeline t
              JOIN app.incidents i ON i.id=t.incident_id AND i.tenant_id=t.tenant_id
              LEFT JOIN app.sites s ON s.id=i.site_id AND s.tenant_id=i.tenant_id
             WHERE t.tenant_id=$1 AND t.kind IN ('esc_delivery_failed','esc_nessun_destinatario') AND t.at >= $2 AND t.at <= $3 AND {}", acl_sql("i.site_id", 4));
    let (mut n_failed, mut n_norecip) = (0usize, 0usize);
    for r in sqlx::query(&format!("SELECT t.kind, count(DISTINCT t.incident_id) AS n {dl_where} GROUP BY t.kind"))
        .bind(tid).bind(from).bind(to).bind(&acl).fetch_all(&st.owner_pool).await.map_err(ise)? {
        let n = r.get::<i64,_>("n") as usize;
        if r.get::<String,_>("kind") == "esc_delivery_failed" { n_failed = n } else { n_norecip = n }
    }
    for r in sqlx::query(&format!("SELECT t.incident_id, t.kind, max(t.at) AS at, count(*) AS n, i.etype, s.name AS site {dl_where}
             GROUP BY t.incident_id, t.kind, i.etype, s.name ORDER BY max(t.at) DESC LIMIT {HO_LIST_MAX}"))
        .bind(tid).bind(from).bind(to).bind(&acl).fetch_all(&st.owner_pool).await.map_err(ise)? {
        let k = if r.get::<String,_>("kind") == "esc_delivery_failed" { "delivery_failed" } else { "no_recipient" };
        anomalies.push(json!({"kind":k,"incident_id":r.get::<Uuid,_>("incident_id"),"etype":r.get::<String,_>("etype"),
            "site":r.try_get::<Option<String>,_>("site").ok().flatten(),"at":r.get::<Dt,_>("at").to_rfc3339(),"count":r.get::<i64,_>("n")}));
    }
    anomalies.sort_by(|a, b| b["at"].as_str().cmp(&a["at"].as_str()));

    // check-in scaduti nel periodo (solo con Lavoratore isolato), con l'allarme che hanno aperto; sede del
    // check-in o dell'allarme, filtrata nel database prima del LIMIT; conteggio vero con count(*) OVER ()
    let (mut checkins, mut n_checkins) = (vec![], 0usize);
    if module_active(st, tid, "loneworker").await {
        for r in sqlx::query(&format!("SELECT c.id, c.due_at, c.user_id, COALESCE(s.name, si.name) AS site, i.id AS incident_id, count(*) OVER () AS total
                  FROM app.checkins c
                  LEFT JOIN app.events e ON e.tenant_id=c.tenant_id AND e.source='core' AND e.idem_key='checkin-'||c.id::text
                  LEFT JOIN app.incidents i ON i.tenant_id=c.tenant_id AND i.event_id=e.id
                  LEFT JOIN app.sites s ON s.id=c.site_id AND s.tenant_id=c.tenant_id
                  LEFT JOIN app.sites si ON si.id=i.site_id AND si.tenant_id=c.tenant_id
                 WHERE c.tenant_id=$1 AND c.state='scaduto' AND c.due_at >= $2 AND c.due_at <= $3 AND {}
                 ORDER BY c.due_at DESC LIMIT {HO_LIST_MAX}", acl_sql("COALESCE(c.site_id, i.site_id)", 4)))
            .bind(tid).bind(from).bind(to).bind(&acl).fetch_all(&st.owner_pool).await.map_err(ise)? {
            n_checkins = r.get::<i64,_>("total") as usize;
            checkins.push(json!({"id":r.get::<Uuid,_>("id"),"due_at":r.get::<Dt,_>("due_at").to_rfc3339(),"worker_id":r.get::<Uuid,_>("user_id"),
                "site":r.try_get::<Option<String>,_>("site").ok().flatten(),"incident_id":r.try_get::<Option<Uuid>,_>("incident_id").ok().flatten()}));
        }
    }

    // recapiti in STOP (risposta STOP all'SMS: app.contact_optout, o telefono segnato in STOP) delle persone
    // nei gruppi di allarme: non ricevono SMS. Riguarda tutta l'azienda (le persone non hanno una sede).
    let (mut stop, mut n_stop) = (vec![], 0usize);
    for r in sqlx::query(&format!("SELECT x.id, x.phone_stop, x.other_stop, count(*) OVER () AS total FROM (
            SELECT u.id, COALESCE(NULLIF(btrim(u.full_name),''), u.email) AS who,
                   (u.phone_opt_out_at IS NOT NULL OR EXISTS (SELECT 1 FROM app.contact_optout o WHERE o.value=u.phone)) AS phone_stop,
                   (SELECT count(*) FROM app.user_contact_methods cm WHERE cm.user_id=u.id AND cm.tenant_id=u.tenant_id
                       AND EXISTS (SELECT 1 FROM app.contact_optout o WHERE o.value=cm.value)) AS other_stop
              FROM app.users u
             WHERE u.tenant_id=$1 AND u.disabled_at IS NULL
               AND EXISTS (SELECT 1 FROM app.alarm_group_members m JOIN app.alarm_groups g ON g.id=m.group_id AND g.tenant_id=$1 WHERE m.user_id=u.id)
          ) x WHERE x.phone_stop OR x.other_stop > 0 ORDER BY x.who LIMIT {HO_LIST_MAX}"))
        .bind(tid).fetch_all(&st.owner_pool).await.map_err(ise)? {
        n_stop = r.get::<i64,_>("total") as usize;
        stop.push(json!({"user_id":r.get::<Uuid,_>("id"),"phone":r.try_get::<Option<bool>,_>("phone_stop").ok().flatten().unwrap_or(false),"other":r.get::<i64,_>("other_stop")}));
    }

    // reperibili adesso e al prossimo cambio (prossime 48 ore), per gruppo: id delle persone
    let mut oncall = vec![];
    for g in sqlx::query("SELECT id,name FROM app.alarm_groups WHERE tenant_id=$1 ORDER BY name LIMIT 20").bind(tid)
        .fetch_all(&st.owner_pool).await.map_err(ise)? {
        let gid: Uuid = g.get("id");
        let mut now_ids: Vec<Uuid> = esc_native_oncall_contacts(st, tid, gid, None, to, false).await.into_iter().map(|(u, _, _)| u).collect();
        now_ids.sort(); now_ids.dedup();
        let segs = esc_group_shifts(st, tid, gid, to, 2).await;
        let first: HashSet<String> = segs.first().map(|x| x.2.iter().map(|e| e.to_lowercase()).collect()).unwrap_or_default();
        let next = segs.iter().skip(1).find(|(s0, _, em)| *s0 > to && em.iter().map(|e| e.to_lowercase()).collect::<HashSet<_>>() != first)
            .map(|(s0, _, em)| { let mut n: Vec<Uuid> = em.iter().filter_map(|e| ids.get(&e.to_lowercase()).copied()).collect(); n.sort(); n.dedup();
                json!({"from":s0.to_rfc3339(),"ids":n}) });
        oncall.push(json!({"group_id":gid,"group":g.get::<String,_>("name"),"now_ids":now_ids,"next":next}));
    }

    // note di passaggio turno dei gruppi scritte nel periodo (autore come id, testo senza email)
    let notes: Vec<Value> = sqlx::query("SELECT n.author, n.body, n.created_at, g.name FROM app.esc_handoff_notes n
            JOIN app.alarm_groups g ON g.id=n.group_id AND g.tenant_id=n.tenant_id
           WHERE n.tenant_id=$1 AND n.created_at >= $2 AND n.created_at <= $3 ORDER BY n.created_at DESC LIMIT 20")
        .bind(tid).bind(from).bind(to).fetch_all(&st.owner_pool).await.map_err(ise)?
        .iter().map(|r| json!({"group":r.get::<String,_>("name"),"author_id":pid(Some(r.get::<String,_>("author"))),
            "body":scrub_emails(&trunc(&r.get::<String,_>("body"), 1000), &names),"at":r.get::<Dt,_>("created_at").to_rfc3339()})).collect();

    let counts = json!({"open":n_open,"in_charge":n_charge,"closed":n_closed,"checkins_missed":n_checkins,
        "chains_exhausted":n_exhausted,"deliveries_failed":n_failed,"no_recipient":n_norecip,"stop_numbers":n_stop});
    Ok(json!({"period":{"from":from.to_rfc3339(),"to":to.to_rfc3339(),"hours":((to - from).num_minutes() as f64 / 60.0).round() as i64},
        "counts":counts,"open":ho_cap(open),"in_charge":ho_cap(charge),"closed":capped(closed),"checkins":checkins,
        "anomalies":capped(anomalies),"stop":stop,"oncall":oncall,"handoff_notes":notes,"computed_at":st.clock.now().to_rfc3339()}))
}

/// Fatti del passaggio di consegne per il fornitore AI (chiavi in italiano, riferimenti A1… agli allarmi),
/// con la tabella riferimento -> allarme per la console. `d` ha già i nomi (`ho_names`). Gli elenchi
/// accorciati lo dicono, con il totale vero.
pub(crate) fn handover_facts(d: &Value) -> (Value, serde_json::Map<String, Value>) {
    let mut refmap = serde_json::Map::new(); let mut by_id: HashMap<String, String> = HashMap::new();
    let mut rf = |id: &Value| -> Value {
        let Some(k) = id.as_str() else { return Value::Null };
        if let Some(r) = by_id.get(k) { return json!(r); }
        let r = format!("A{}", by_id.len() + 1); by_id.insert(k.to_string(), r.clone()); refmap.insert(r.clone(), json!(k)); json!(r)
    };
    let arr = |k: &str| d[k].as_array().cloned().unwrap_or_default();
    let sv = |x: &Value| if x["life_safety"].as_bool() == Some(true) { "sì" } else { "no" };
    let open: Vec<Value> = arr("open").iter().map(|x| json!({"rif":rf(&x["id"]),"tipo_allarme":x["etype"],"salva_vita":sv(x),"sede":x["site"],"lavoratore":x["worker"],
        "aperto_il":x["opened_at"],"priorita":x["priority"],"catena_di_avviso":x["chain"]})).collect();
    let charge: Vec<Value> = arr("in_charge").iter().map(|x| json!({"rif":rf(&x["id"]),"tipo_allarme":x["etype"],"salva_vita":sv(x),"sede":x["site"],"lavoratore":x["worker"],
        "aperto_il":x["opened_at"],"in_carico_a":x["by"]})).collect();
    let closed: Vec<Value> = arr("closed").iter().map(|x| json!({"rif":rf(&x["id"]),"tipo_allarme":x["etype"],"sede":x["site"],"lavoratore":x["worker"],
        "chiuso_il":x["closed_at"],"esito":x["outcome"]})).collect();
    let ck: Vec<Value> = arr("checkins").iter().map(|x| json!({"lavoratore":x["worker"],"sede":x["site"],"scadenza":x["due_at"],
        "allarme":if x["incident_id"].is_string() { rf(&x["incident_id"]) } else { Value::Null }})).collect();
    let an: Vec<Value> = arr("anomalies").iter().map(|x| json!({"rif":rf(&x["incident_id"]),"tipo_allarme":x["etype"],"sede":x["site"],"quando":x["at"],
        "anomalia": match x["kind"].as_str() { Some("chain_exhausted") => "catena di avviso esaurita: nessuno ha preso in carico", Some("delivery_failed") => "avviso a un reperibile non riuscito",
            _ => "nessun reperibile raggiungibile" }})).collect();
    let stop: Vec<Value> = arr("stop").iter().map(|x| x["name"].clone()).collect();
    let onc: Vec<Value> = arr("oncall").iter().map(|x| json!({"gruppo":x["group"],"adesso":x["now"],
        "prossimo_cambio": if x["next"].is_object() { json!({"dalle":x["next"]["from"],"persone":x["next"]["names"]}) } else { json!("nessun cambio nelle prossime 48 ore") }})).collect();
    let notes: Vec<Value> = arr("handoff_notes").iter().map(|x| json!({"gruppo":x["group"],"autore":x["author"],"testo":x["body"],"quando":x["at"]})).collect();
    let c = &d["counts"];
    // elenco accorciato: il totale vero e la regola (tutti i salva-vita, poi i più gravi e recenti)
    let part = |shown: usize, total: &Value, what: &str| -> Option<String> {
        let t = total.as_u64().unwrap_or(0) as usize;
        (t > shown).then(|| format!("{what}: nell'elenco {shown} su {t}; ci sono tutti i salva-vita e, degli altri, i più gravi e i più recenti"))
    };
    let mut facts = json!({"periodo":{"dalle":d["period"]["from"],"alle":d["period"]["to"]},
        "conteggi":{"allarmi_aperti":c["open"],"presi_in_carico_non_chiusi":c["in_charge"],"chiusi_nel_periodo":c["closed"],"check_in_scaduti":c["checkins_missed"],
            "catene_di_avviso_esaurite":c["chains_exhausted"],"avvisi_non_riusciti":c["deliveries_failed"],"senza_reperibili_raggiungibili":c["no_recipient"],"persone_con_numero_in_stop":c["stop_numbers"]},
        "allarmi_aperti":open,"presi_in_carico_non_chiusi":charge,"chiusi_nel_periodo":closed,"check_in_scaduti":ck,"anomalie_catena_di_avviso":an,
        "persone_con_numero_in_stop":stop,"reperibili":onc,"note_di_passaggio_turno":notes});
    let parts: Vec<String> = [part(arr("open").len(), &c["open"], "allarmi aperti"), part(arr("in_charge").len(), &c["in_charge"], "presi in carico"),
        part(arr("closed").len(), &c["closed"], "chiusi nel periodo"), part(arr("checkins").len(), &c["checkins_missed"], "check-in scaduti")]
        .into_iter().flatten().collect();
    if !parts.is_empty() { facts["elenchi_accorciati"] = json!(parts); }
    (facts, refmap)
}

const HANDOVER_SYS: &str = "Sei l'assistente della Centrale allarmi di YouWorkforce. Scrivi una BOZZA di passaggio di consegne per chi entra in turno: 6-12 righe, frasi brevi, in quest'ordine: allarmi ancora aperti (prima i salva-vita), presi in carico e da chi, chiusi nel periodo con l'esito, check-in scaduti, anomalie della catena di avviso (catene esaurite, avvisi non riusciti, numeri in STOP), chi è reperibile adesso e al prossimo cambio, note per il turno. Cita ogni allarme con il suo riferimento tra parentesi quadre (es. [A3]). Se un elenco è accorciato dillo con il totale dei conteggi. Non scrivere conteggi né numeri che non siano nei dati: i conteggi esatti la pagina li mostra accanto alla bozza. Se una parte è vuota scrivi «nessuno». È una bozza che una persona rilegge.";

#[derive(Deserialize)] pub struct HoQ { pub hours: Option<i64> }
/// P1-3: dati del passaggio di consegne (senza AI, sempre disponibili a chi gestisce gli allarmi).
pub async fn handover_get(State(st): State<AppState>, h: HeaderMap, Query(q): Query<HoQ>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_cap(&s, "incidents.handle")?;
    let (from, to, _) = ho_period(&st, tid, q.hours).await;
    let mut d = handover_compute(&st, &s, tid, from, to).await?;
    ho_names(&st, tid, &mut d).await;
    Ok(Json(d))
}

#[derive(Deserialize)] pub struct HoAiReq { #[serde(default)] pub hours: Option<i64> }
/// P1-3: bozza in parole del passaggio di consegne scritta dall'AI (feature `handover_summary`, art. 9:
/// solo con un server AI interno). I conteggi tornano insieme alla bozza, calcolati dal codice; l'impronta
/// della bozza resta in app.ai_drafts (`draft_id`) per il marchio al salvataggio.
pub async fn handover_ai(State(st): State<AppState>, h: HeaderMap, Json(b): Json<HoAiReq>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_any_module(&st, tid, &["assistant"]).await?;
    require_cap(&s, "incidents.handle")?;
    if let Some(c) = ai_conn(&st, tid).await {
        if let Some(why) = ai_unsupported(&c).get("handover_summary").and_then(|v| v.as_str()) {
            return Err(err(StatusCode::FORBIDDEN, &format!("Bozza dell'AI non disponibile: i conteggi e gli elenchi qui sotto restano. {why}")));
        }
    }
    let c = ai_gate(&st, tid, "handover_summary").await?;
    let (from, to, _) = ho_period(&st, tid, b.hours).await;
    let mut data = handover_compute(&st, &s, tid, from, to).await?;
    ho_names(&st, tid, &mut data).await;
    let (facts, refmap) = handover_facts(&data);
    let cx = ai_ctx(&st, tid, ai_lang(&h)).await;
    ai_admit(&st, &s, "handover_summary", "").await?; // AI-10
    let out = ai_chat(&st, &c, AiClass::Button, &cx.sys(&format!("{HANDOVER_SYS} {AI_SAFE}")), &cx.facts(&facts)).await
        .map_err(|e| err(StatusCode::BAD_GATEWAY, &e))?;
    let prov = ai_provider_name(&c);
    let draft = ai_draft_save(&st, &s, "consegne", None, &out, &prov).await;
    audit(&st, tid, &s.email, "ai_handover_draft", json!({"dalle":from.to_rfc3339(),"alle":to.to_rfc3339(),"fornitore":prov})).await;
    Ok(Json(json!({"provider":c.provider,"provider_label":prov,"prose":out,"refs":refmap,"data":data,"draft_id":draft})))
}

#[derive(Deserialize)]
pub struct HoSave { pub from: String, pub to: String, #[serde(default)] pub prose: Option<String>,
    /// id della bozza dell'AI (`draft_id` di POST /api/centrale/handover/ai): solo con quello la bozza è
    /// marcata come testo dell'AI (diversa = modificata dalla persona). `prose_ai` resta per compatibilità e
    /// non basta da solo: senza bozza valida è un errore
    #[serde(default)] pub prose_draft: Option<Uuid>, #[serde(default)] pub prose_ai: bool, #[serde(default)] pub notes: Option<String>,
    /// riferimenti della bozza dell'AI («A1» -> id dell'allarme): si tengono solo quelli degli allarmi ricalcolati
    #[serde(default)] pub refs: Option<serde_json::Map<String, Value>> }
/// Margine sull'ora di fine delle consegne: gli elenchi sono calcolati per «adesso».
const HO_SAVE_SKEW_MIN: i64 = 10;
/// P1-3: la persona salva il passaggio di consegne. I conteggi e gli elenchi li ricalcola il core per lo
/// stesso periodo (mai quelli mandati dalla console), con le persone come id; la bozza è marcata come
/// testo dell'AI solo con la sua impronta (`ai_draft_mark`).
pub async fn handover_save(State(st): State<AppState>, h: HeaderMap, Json(b): Json<HoSave>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_cap(&s, "incidents.handle")?;
    let parse = |x: &str| chrono::DateTime::parse_from_rfc3339(x.trim()).ok().map(|d| d.with_timezone(&chrono::Utc));
    let (Some(from), Some(to)) = (parse(&b.from), parse(&b.to)) else { return Err(err(StatusCode::BAD_REQUEST, "periodo delle consegne non valido")); };
    let now = st.clock.now();
    // revisione lotto 2: gli elenchi (aperti, presi in carico, reperibili) sono quelli di adesso, quindi il
    // periodo deve finire adesso (con qualche minuto di margine) e durare al massimo 72 ore
    if from >= to || to - from > Duration::hours(72) + Duration::minutes(1) || (to - now).num_minutes().abs() > HO_SAVE_SKEW_MIN {
        return Err(err(StatusCode::BAD_REQUEST, "periodo delle consegne non valido: al massimo 72 ore, che finiscono adesso (rigenera le consegne e salva subito)"));
    }
    let prose = b.prose.as_deref().map(str::trim).filter(|x| !x.is_empty()).map(String::from);
    let notes = b.notes.as_deref().map(str::trim).filter(|x| !x.is_empty()).map(String::from);
    if prose.as_ref().is_some_and(|x| x.chars().count() > 8000) { return Err(err(StatusCode::BAD_REQUEST, "bozza troppo lunga: al massimo 8000 caratteri")); }
    if notes.as_ref().is_some_and(|x| x.chars().count() > 4000) { return Err(err(StatusCode::BAD_REQUEST, "note troppo lunghe: al massimo 4000 caratteri")); }
    if b.prose_ai && b.prose_draft.is_none() {
        return Err(err(StatusCode::BAD_REQUEST, "bozza dell'AI senza il suo riferimento: chiedi di nuovo la bozza all'AI"));
    }
    let mark = match &prose { Some(p) => ai_draft_mark(&st, &s, &["consegne"], None, b.prose_draft, p).await?, None => None };
    let mut data = handover_compute(&st, &s, tid, from, to).await?;
    if mark.is_some() {
        let known: HashSet<String> = ["open", "in_charge", "closed"].iter()
            .flat_map(|k| data[*k].as_array().cloned().unwrap_or_default().into_iter().filter_map(|x| x["id"].as_str().map(String::from)))
            .chain(data["anomalies"].as_array().cloned().unwrap_or_default().into_iter().filter_map(|x| x["incident_id"].as_str().map(String::from)))
            .collect();
        let refs: serde_json::Map<String, Value> = b.refs.clone().unwrap_or_default().into_iter()
            .filter(|(k, v)| is_ref_token(k) && k.starts_with('A') && v.as_str().is_some_and(|x| known.contains(x))).collect();
        data["prose_refs"] = Value::Object(refs);
    }
    let sites = acl_vec(allowed_sites(&st, &s).await);
    // autore: solo il nome completo (l'id resta in author_id; il nome da mostrare si ricava alla lettura)
    let author: String = sqlx::query_scalar("SELECT COALESCE(NULLIF(btrim(full_name),''),'') FROM app.users WHERE id=$1 AND tenant_id=$2")
        .bind(s.user_id).bind(tid).fetch_optional(&st.owner_pool).await.map_err(ise)?.unwrap_or_default();
    // testi liberi senza email (le persone diventano nomi)
    let names = ai_people(&st, tid).await;
    let (prose, notes) = (prose.map(|x| scrub_emails(&x, &names)), notes.map(|x| scrub_emails(&x, &names)));
    let (provider, edited) = match &mark { Some(m) => (Some(m.provider.clone()), m.edited), None => (None, false) };
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let id: Uuid = sqlx::query_scalar("INSERT INTO app.centrale_handovers(tenant_id,period_from,period_to,author_id,author,sites,data,prose,prose_ai_provider,prose_ai_edited,notes,created_at)
            VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12) RETURNING id")
        .bind(tid).bind(from).bind(to).bind(s.user_id).bind(&author).bind(&sites).bind(&data).bind(&prose).bind(&provider).bind(edited).bind(&notes).bind(now)
        .fetch_one(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    audit(&st, tid, &s.email, "centrale_handover_saved", json!({"id":id,"dalle":from.to_rfc3339(),"alle":to.to_rfc3339(),
        "conteggi":data["counts"],"bozza_ai":provider,"bozza_modificata":edited})).await;
    ho_names(&st, tid, &mut data).await;
    Ok(Json(json!({"ok":true,"id":id,"data":data,"prose_ai_provider":provider,"prose_ai_edited":edited})))
}

/// Consegne salvate visibili a chi legge: tutte per chi non ha sedi assegnate; per chi è ristretto a certe
/// sedi solo quelle di autori con sedi comprese nelle sue (mai elenchi di sedi che non vede).
#[derive(Deserialize)] pub struct HoListQ { pub limit: Option<i64> }
pub async fn handovers_list(State(st): State<AppState>, h: HeaderMap, Query(q): Query<HoListQ>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_any_cap(&s, &["incidents.view", "incidents.handle"])?;
    let acl = acl_vec(allowed_sites(&st, &s).await);
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let rows = sqlx::query("SELECT h.id,h.period_from,h.period_to,h.created_at,h.data->'counts' AS counts,h.prose_ai_provider,h.prose_ai_edited,
            (h.prose IS NOT NULL) AS has_prose, (h.notes IS NOT NULL) AS has_notes,
            CASE WHEN u.anonymized_at IS NOT NULL THEN 'persona anonimizzata' ELSE COALESCE(NULLIF(btrim(u.full_name),''), u.email, NULLIF(h.author,''), '—') END AS author
          FROM app.centrale_handovers h LEFT JOIN app.users u ON u.id=h.author_id AND u.tenant_id=h.tenant_id
         WHERE h.tenant_id=$1 AND ($2::uuid[] IS NULL OR (h.sites IS NOT NULL AND h.sites <@ $2))
         ORDER BY h.created_at DESC LIMIT $3")
        .bind(tid).bind(&acl).bind(q.limit.unwrap_or(10).clamp(1, 50)).fetch_all(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    Ok(Json(json!(rows.iter().map(|r| json!({"id":r.get::<Uuid,_>("id"),"from":r.get::<Dt,_>("period_from").to_rfc3339(),
        "to":r.get::<Dt,_>("period_to").to_rfc3339(),"author":r.get::<String,_>("author"),"created_at":r.get::<Dt,_>("created_at").to_rfc3339(),
        "counts":r.try_get::<Value,_>("counts").unwrap_or(Value::Null),"prose_ai_provider":r.try_get::<Option<String>,_>("prose_ai_provider").ok().flatten(),
        "prose_ai_edited":r.get::<bool,_>("prose_ai_edited"),"has_prose":r.get::<bool,_>("has_prose"),"has_notes":r.get::<bool,_>("has_notes")})).collect::<Vec<_>>())))
}
pub async fn handover_read(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_any_cap(&s, &["incidents.view", "incidents.handle"])?;
    let acl = acl_vec(allowed_sites(&st, &s).await);
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let r = sqlx::query("SELECT h.id,h.period_from,h.period_to,h.created_at,h.data,h.prose,h.prose_ai_provider,h.prose_ai_edited,h.notes,
            CASE WHEN u.anonymized_at IS NOT NULL THEN 'persona anonimizzata' ELSE COALESCE(NULLIF(btrim(u.full_name),''), u.email, NULLIF(h.author,''), '—') END AS author
          FROM app.centrale_handovers h LEFT JOIN app.users u ON u.id=h.author_id AND u.tenant_id=h.tenant_id
         WHERE h.id=$1 AND h.tenant_id=$2 AND ($3::uuid[] IS NULL OR (h.sites IS NOT NULL AND h.sites <@ $3))")
        .bind(id).bind(tid).bind(&acl).fetch_optional(&mut *tx).await.map_err(ise)?
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "consegne non trovate (o di sedi che non vedi)"))?;
    tx.commit().await.map_err(ise)?;
    // le persone sono salvate come id: i nomi si ricavano adesso (dopo un'anonimizzazione, lo pseudonimo)
    let mut data: Value = r.get("data");
    ho_names(&st, tid, &mut data).await;
    Ok(Json(json!({"id":r.get::<Uuid,_>("id"),"from":r.get::<Dt,_>("period_from").to_rfc3339(),"to":r.get::<Dt,_>("period_to").to_rfc3339(),
        "author":r.get::<String,_>("author"),"created_at":r.get::<Dt,_>("created_at").to_rfc3339(),"data":data,
        "prose":r.try_get::<Option<String>,_>("prose").ok().flatten(),"prose_ai_provider":r.try_get::<Option<String>,_>("prose_ai_provider").ok().flatten(),
        "prose_ai_edited":r.get::<bool,_>("prose_ai_edited"),"notes":r.try_get::<Option<String>,_>("notes").ok().flatten()})))
}

#[cfg(test)]
mod lotto2_tests {
    use super::*;
    fn v(x: &[&str]) -> HashSet<String> { x.iter().map(|s| s.to_string()).collect() }
    #[test]
    fn steps_keep_only_real_refs() {
        let txt = "Ecco i passi:\n1. Chiama Mario Rossi [P1]\n2) Se non risponde chiama Anna (reperibile) [R1, T2]\n3. Controlla la batteria [D1] [X9] [T99]\n- Valuta il 112 [G1]\nfine";
        let (s, dropped) = parse_steps(txt, &v(&["P1", "R1", "T2", "D1", "G1"]));
        assert_eq!(s.len(), 4);
        assert_eq!(s[0]["text"], "Chiama Mario Rossi"); assert_eq!(s[0]["refs"], json!(["P1"]));
        assert_eq!(s[1]["refs"], json!(["R1", "T2"]));
        assert_eq!(s[2]["refs"], json!(["D1"])); assert_eq!(dropped, 1, "T99 non esiste ([X9] non è un riferimento)");
        assert!(s[2]["text"].as_str().unwrap().contains("[X9]"), "testo tra parentesi che non è un riferimento resta");
        assert_eq!(s[3]["n"], 4);
    }
    #[test]
    fn steps_empty_when_no_list() {
        assert!(parse_steps("Non so cosa suggerire.", &v(&["P1"])).0.is_empty());
        assert!(parse_steps("", &v(&[])).0.is_empty());
    }
    #[test]
    fn words_for_durations_and_chain() {
        assert_eq!(dur_words(0), "meno di un minuto"); assert_eq!(dur_words(1), "1 minuto"); assert_eq!(dur_words(61), "1 ora e 1 minuto");
        assert_eq!(dur_words(120), "2 ore"); assert_eq!(dur_words(3 * 1440), "3 giorni");
        assert_eq!(esc_words(Some("unack"), Some(1)).unwrap(), "in corso, passo 2");
        assert_eq!(esc_words(Some("unack"), Some(-1)).unwrap(), "in partenza");
        assert!(esc_words(None, Some(1)).is_none());
    }
    #[test]
    fn handover_cap_keeps_every_life_safety_alarm() {
        // 60 allarmi vecchi di bassa priorità, un SOS nuovo e un uomo a terra vecchio
        let mut v: Vec<Value> = (0..60).map(|i| json!({"id":format!("x{i}"),"life_safety":false,"priority":1,"opened_at":format!("2026-11-01T00:{:02}:00+00:00", i)})).collect();
        v.push(json!({"id":"sos","life_safety":true,"priority":3,"opened_at":"2026-12-01T10:00:00+00:00"}));
        v.push(json!({"id":"md","life_safety":true,"priority":3,"opened_at":"2026-11-30T10:00:00+00:00"}));
        v.push(json!({"id":"alto","life_safety":false,"priority":2,"opened_at":"2026-10-01T00:00:00+00:00"}));
        let c = ho_cap(v);
        assert_eq!(c.len(), 2 + HO_LIST_MAX);
        assert_eq!(c[0]["id"], "md", "salva-vita: a parità di gravità prima chi aspetta da più tempo");
        assert_eq!(c[1]["id"], "sos");
        assert_eq!(c[2]["id"], "alto", "poi gli altri per gravità");
        assert_eq!(c[3]["id"], "x59", "a parità di gravità il più recente");
        assert!(!c.iter().any(|x| x["id"] == "x0" || x["id"] == "x9"), "i più vecchi di bassa priorità restano fuori");
    }
    #[test]
    fn handover_facts_refs_point_to_alarms() {
        let d = json!({"period":{"from":"2026-12-01T06:00:00+00:00","to":"2026-12-01T14:00:00+00:00"},
            "counts":{"open":1,"in_charge":0,"closed":0,"checkins_missed":0,"chains_exhausted":1,"deliveries_failed":0,"no_recipient":0,"stop_numbers":0},
            "open":[{"id":"11111111-1111-1111-1111-111111111111","etype":"sos","opened_at":"2026-12-01T07:00:00+00:00","priority":3}],
            "anomalies":[{"kind":"chain_exhausted","incident_id":"11111111-1111-1111-1111-111111111111","etype":"sos"}]});
        let (f, m) = handover_facts(&d);
        assert_eq!(f["allarmi_aperti"][0]["rif"], "A1");
        assert_eq!(f["anomalie_catena_di_avviso"][0]["rif"], "A1", "lo stesso allarme ha lo stesso riferimento");
        assert_eq!(m.get("A1").unwrap(), "11111111-1111-1111-1111-111111111111");
        assert_eq!(f["conteggi"]["allarmi_aperti"], 1);
    }
}
