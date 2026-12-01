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
use std::collections::{BTreeMap, HashMap, HashSet};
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
fn trunc(s: &str, n: usize) -> String { if s.chars().count() <= n { s.to_string() } else { format!("{}…", s.chars().take(n).collect::<String>()) } }
/// Dettaglio di una voce di cronologia in parole (mai JSON grezzo, mai numeri di telefono).
fn tl_text(kind: &str, d: &Value, p: &HashMap<String, String>) -> String {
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
    let zone = h.try_get::<Option<String>,_>("zone_name").ok().flatten().or_else(|| h.try_get::<Option<String>,_>("ev_zone").ok().flatten());
    let fpn = h.try_get::<Option<String>,_>("floorplan_name").ok().flatten();
    let floor = h.try_get::<Option<String>,_>("floor").ok().flatten();
    let pos = if h.try_get::<bool,_>("indoor").unwrap_or(false) || zone.is_some() || fpn.is_some() {
        let parts: Vec<String> = [fpn.map(|x| format!("piantina «{x}»")), floor.map(|x| format!("piano {x}")), zone.map(|x| format!("zona «{x}»"))]
            .into_iter().flatten().collect();
        if parts.is_empty() { "al chiuso (zona non indicata)".to_string() } else { format!("al chiuso: {}", parts.join(", ")) }
    } else if h.try_get::<bool,_>("has_gps").unwrap_or(false) {
        match h.try_get::<Option<f64>,_>("accuracy_m").ok().flatten() {
            Some(a) => format!("all'aperto, posizione GPS con precisione di circa {} metri (visibile sulla mappa della scheda)", a.round() as i64),
            None => "all'aperto, posizione GPS (visibile sulla mappa della scheda)".to_string(),
        }
    } else if let Some(sn) = h.try_get::<Option<String>,_>("site").ok().flatten() { format!("non rilevata: sede «{sn}»") }
    else { "non disponibile".to_string() };
    facts.insert("posizione".into(), json!(pos));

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
        let rows = sqlx::query("SELECT i.id,i.etype,i.opened_at,i.outcome,i.site_id,i.correlation,e.payload_ref
              FROM app.incidents i LEFT JOIN app.events e ON e.id=i.event_id AND e.tenant_id=i.tenant_id
             WHERE i.tenant_id=$1 AND i.id<>$2 AND i.opened_at >= $3 AND i.opened_at <= $6
               AND (($4::uuid IS NOT NULL AND i.worker_user_id=$4) OR ($5::uuid IS NOT NULL AND e.device_id=$5))
             ORDER BY i.opened_at DESC LIMIT 200")
            .bind(tid).bind(iid).bind(since).bind(wid).bind(dev_id).bind(now).fetch_all(&st.owner_pool).await.map_err(ise)?;
        let acl = allowed_sites(st, s).await;
        let ok: Vec<&sqlx::postgres::PgRow> = rows.iter()
            .filter(|r| site_allowed(&acl, r.try_get::<Option<Uuid>,_>("site_id").ok().flatten()))
            .filter(|r| onprem || !ai_art9_of(r))
            .collect();
        let mut by: BTreeMap<String, i64> = BTreeMap::new();
        for r in &ok { *by.entry(r.get::<String,_>("etype")).or_default() += 1; }
        let mut by: Vec<(String, i64)> = by.into_iter().collect(); by.sort_by(|a, b| b.1.cmp(&a.1));
        let mut last: Vec<Value> = vec![];
        for (k, r) in ok.iter().take(5).enumerate() {
            let rf = format!("A{}", k + 1); let id: Uuid = r.get("id"); let et: String = r.get("etype"); let at: Dt = r.get("opened_at");
            let mut v = json!({"rif":rf,"tipo_allarme":et,"aperto_il":at.to_rfc3339()});
            if let Some(o) = r.try_get::<Option<String>,_>("outcome").ok().flatten().filter(|o| !o.trim().is_empty()) { v["esito"] = json!(trunc(&o, 200)); }
            last.push(v);
            sources.push(json!({"ref":rf,"kind":"incident","id":id,"etype":et,"at":at.to_rfc3339()}));
            refs.insert(rf);
        }
        let mut pv = json!({"periodo": format!("ultimi {days} giorni"), "quanti": ok.len(),
            "per_tipo": by.iter().map(|(e, n)| json!({"tipo_allarme":e,"quanti":n})).collect::<Vec<_>>(), "ultimi": last});
        if !onprem { pv["avvertenza"] = json!("con un fornitore AI esterno gli allarmi che possono rivelare dati sulla salute (art. 9 GDPR) non sono mai inclusi"); }
        facts.insert("allarmi_precedenti".into(), pv);
    }
    let period = json!({"from": opened.to_rfc3339(), "to": now.to_rfc3339(), "history_days": days, "history_from": since.to_rfc3339()});
    Ok(IncCtx { facts: Value::Object(facts), sources, refs, period })
}
fn ai_art9_of(r: &sqlx::postgres::PgRow) -> bool {
    art9_of(&r.get::<String,_>("etype"), &r.try_get::<String,_>("correlation").unwrap_or_default(),
        r.try_get::<Option<Value>,_>("payload_ref").ok().flatten().as_ref())
}

const TRIAGE_SYS: &str = "Sei l'assistente dell'operatore della Centrale allarmi di YouWorkforce. Scrivi un SUGGERIMENTO DI SMISTAMENTO per l'allarme descritto nei dati: un elenco numerato di 3-6 passi brevi, nell'ordine in cui farli adesso. Per esempio: chiamare il lavoratore; se non risponde, chiamare il collega in servizio nella stessa sede o il reperibile (indicali per nome, come nei dati); cosa controllare (batteria scarica, contatto perso, posizione); quando chiamare i soccorsi (112) secondo le indicazioni del gruppo e la descrizione del tipo di allarme: se nei dati non ci sono indicazioni, scrivi di seguire la procedura di emergenza dell'azienda. Ogni passo finisce con i riferimenti dei dati da cui viene, tra parentesi quadre (es. [T2] [D1]): usa solo i valori «rif» presenti nei dati, mai riferimenti inventati. Formato: una riga per passo, «1. testo [rif]». Nessun'altra riga. È solo un suggerimento per una persona: non scrivere che hai fatto qualcosa.";

/// Riferimento valido nel testo dell'AI: lettera della fonte + 1-3 cifre (T2, D1, P1, R3, A5, G1).
fn is_ref_token(t: &str) -> bool {
    let mut c = t.chars();
    matches!(c.next(), Some('T' | 'D' | 'P' | 'R' | 'A' | 'G')) && { let r: String = c.collect(); !r.is_empty() && r.len() <= 3 && r.chars().all(|x| x.is_ascii_digit()) }
}
fn strip_num(l: &str) -> Option<&str> {
    let d = l.chars().take_while(|c| c.is_ascii_digit()).count();
    if d == 0 || d > 2 { return None; }
    let r = &l[d..];
    r.strip_prefix(". ").or_else(|| r.strip_prefix(") ")).or_else(|| r.strip_prefix('.')).or_else(|| r.strip_prefix(')')).map(|x| x.trim_start())
}
/// Passi del suggerimento dal testo dell'AI («1. testo [T2] [D1]», anche «- testo [T2, D1]»). I riferimenti
/// che non esistono nei dati vengono tolti (contati in `dropped`): la console cita solo fonti vere.
pub(crate) fn parse_steps(text: &str, valid: &HashSet<String>) -> (Vec<Value>, usize) {
    let mut out: Vec<Value> = vec![]; let mut dropped = 0usize;
    for line in text.lines() {
        let l = line.trim().trim_start_matches(|c: char| c == '*' || c == '#' || c == ' ' || c == '\t');
        let body = match strip_num(l) { Some(b) => b, None => match l.strip_prefix("- ").or_else(|| l.strip_prefix("• ")) { Some(b) => b, None => continue } };
        let (mut txt, mut rest, mut refs) = (String::new(), body, Vec::<String>::new());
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
    audit(&st, tid, &s.email, "ai_incident_triage", json!({"id":id,"passi":steps.len(),"riferimenti_scartati":dropped,"fornitore":ai_provider_name(&c)})).await;
    Ok(Json(json!({"provider":c.provider,"provider_label":ai_provider_name(&c),"steps":steps,"sources":ctx.sources,
        "period":ctx.period,"dropped_refs":dropped})))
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

/// Dati del passaggio di consegne, CALCOLATI DAL CODICE (mai dall'AI), con le sedi di chi chiede: allarmi
/// aperti (tutti, dal più vecchio), presi in carico e da chi, chiusi nel periodo con l'esito, check-in
/// scaduti, anomalie della catena di avviso, numeri in STOP, reperibili adesso e al prossimo cambio, note di
/// passaggio turno dei gruppi. I conteggi sono quelli veri anche quando gli elenchi sono accorciati.
pub(crate) async fn handover_compute(st: &AppState, s: &Session, tid: Uuid, from: Dt, to: Dt) -> Result<Value, (StatusCode, String)> {
    let acl = allowed_sites(st, s).await;
    let p = people(st, tid).await;
    let rows = sqlx::query("SELECT i.id,i.etype,i.state,i.priority,i.opened_at,i.closed_at,i.outcome,i.site_id,i.correlation,
            s.name AS site, COALESCE(NULLIF(btrim(w.full_name),''), w.email, NULLIF(btrim(du.full_name),''), du.email) AS worker,
            COALESCE(NULLIF(btrim(a.full_name),''), a.email) AS assignee,
            (SELECT t.detail->>'by' FROM app.incident_timeline t WHERE t.tenant_id=i.tenant_id AND t.incident_id=i.id
               AND t.kind IN ('human_ack','esc_ack_inbound') ORDER BY t.at DESC LIMIT 1) AS acked_by,
            es.status AS esc_status, es.step AS esc_step, es.step_fired_at AS esc_at
          FROM app.incidents i
          LEFT JOIN app.sites s ON s.id=i.site_id AND s.tenant_id=i.tenant_id
          LEFT JOIN app.users w ON w.id=i.worker_user_id AND w.tenant_id=i.tenant_id
          LEFT JOIN app.events e ON e.id=i.event_id AND e.tenant_id=i.tenant_id
          LEFT JOIN app.devices d ON d.id=e.device_id AND d.tenant_id=i.tenant_id
          LEFT JOIN app.users du ON du.id=d.assigned_user AND du.tenant_id=i.tenant_id
          LEFT JOIN app.users a ON a.id=i.assigned_user AND a.tenant_id=i.tenant_id
          LEFT JOIN app.esc_alert_state es ON es.tenant_id=i.tenant_id AND es.incident_id=i.id
         WHERE i.tenant_id=$1 AND (i.state<>'chiuso' OR (i.closed_at >= $2 AND i.closed_at <= $3)
               OR (es.status='exhausted' AND i.opened_at >= $2 AND i.opened_at <= $3))
         ORDER BY i.opened_at ASC, i.id")
        .bind(tid).bind(from).bind(to).fetch_all(&st.owner_pool).await.map_err(ise)?;
    let (mut open, mut charge, mut closed, mut anomalies) = (vec![], vec![], vec![], vec![]);
    let mut n_exhausted = 0usize;
    for r in rows.iter().filter(|r| site_allowed(&acl, r.try_get::<Option<Uuid>,_>("site_id").ok().flatten())) {
        let id: Uuid = r.get("id"); let etype: String = r.get("etype"); let state: String = r.get("state");
        let opened: Dt = r.get("opened_at");
        let site = r.try_get::<Option<String>,_>("site").ok().flatten();
        let base = json!({"id":id,"etype":etype,"site":site,"worker":r.try_get::<Option<String>,_>("worker").ok().flatten().map(|x| who(&p, &x)),
            "opened_at":opened.to_rfc3339(),"priority":r.get::<i32,_>("priority"),"correlation":r.get::<String,_>("correlation")});
        let esc_status: Option<String> = r.try_get("esc_status").ok().flatten();
        match state.as_str() {
            "aperto" => { let mut v = base.clone(); v["chain"] = json!(esc_words(esc_status.as_deref(), r.try_get::<Option<i32>,_>("esc_step").ok().flatten())); open.push(v); }
            "chiuso" => {
                let ca: Option<Dt> = r.try_get("closed_at").ok().flatten();
                if ca.is_some_and(|c| c >= from && c <= to) {
                    let mut v = base.clone(); v["closed_at"] = json!(ca.map(|c| c.to_rfc3339()));
                    v["outcome"] = json!(r.try_get::<Option<String>,_>("outcome").ok().flatten()); closed.push(v);
                }
            }
            _ => {
                let by = r.try_get::<Option<String>,_>("assignee").ok().flatten()
                    .or_else(|| r.try_get::<Option<String>,_>("acked_by").ok().flatten()).map(|x| who(&p, &x));
                let mut v = base.clone(); v["by"] = json!(by); charge.push(v);
            }
        }
        if esc_status.as_deref() == Some("exhausted") && (state != "chiuso" || opened >= from) {
            n_exhausted += 1;
            anomalies.push(json!({"kind":"chain_exhausted","incident_id":id,"etype":etype,"site":site,
                "at":r.try_get::<Option<Dt>,_>("esc_at").ok().flatten().map(|t| t.to_rfc3339()),"count":1}));
        }
    }
    closed.sort_by(|a, b| a["closed_at"].as_str().cmp(&b["closed_at"].as_str()));

    // avvisi non riusciti e allarmi senza destinatari nel periodo (dalla cronologia del motore)
    let (mut n_failed, mut n_norecip) = (0usize, 0usize);
    for r in sqlx::query("SELECT t.incident_id, t.kind, max(t.at) AS at, count(*) AS n, i.etype, i.site_id, s.name AS site
              FROM app.incident_timeline t
              JOIN app.incidents i ON i.id=t.incident_id AND i.tenant_id=t.tenant_id
              LEFT JOIN app.sites s ON s.id=i.site_id AND s.tenant_id=i.tenant_id
             WHERE t.tenant_id=$1 AND t.kind IN ('esc_delivery_failed','esc_nessun_destinatario') AND t.at >= $2 AND t.at <= $3
             GROUP BY t.incident_id, t.kind, i.etype, i.site_id, s.name ORDER BY max(t.at) LIMIT 500")
        .bind(tid).bind(from).bind(to).fetch_all(&st.owner_pool).await.map_err(ise)?
        .iter().filter(|r| site_allowed(&acl, r.try_get::<Option<Uuid>,_>("site_id").ok().flatten())) {
        let kind: String = r.get("kind");
        let k = if kind == "esc_delivery_failed" { n_failed += 1; "delivery_failed" } else { n_norecip += 1; "no_recipient" };
        anomalies.push(json!({"kind":k,"incident_id":r.get::<Uuid,_>("incident_id"),"etype":r.get::<String,_>("etype"),
            "site":r.try_get::<Option<String>,_>("site").ok().flatten(),"at":r.get::<Dt,_>("at").to_rfc3339(),"count":r.get::<i64,_>("n")}));
    }

    // check-in scaduti nel periodo (solo con Lavoratore isolato), con l'allarme che hanno aperto
    let mut checkins = vec![];
    if module_active(st, tid, "loneworker").await {
        for r in sqlx::query("SELECT c.id, c.due_at, COALESCE(c.site_id, i.site_id) AS site_id, COALESCE(s.name, si.name) AS site,
                  COALESCE(NULLIF(btrim(u.full_name),''), u.email) AS who, i.id AS incident_id
                  FROM app.checkins c
                  JOIN app.users u ON u.id=c.user_id AND u.tenant_id=c.tenant_id
                  LEFT JOIN app.events e ON e.tenant_id=c.tenant_id AND e.source='core' AND e.idem_key='checkin-'||c.id::text
                  LEFT JOIN app.incidents i ON i.tenant_id=c.tenant_id AND i.event_id=e.id
                  LEFT JOIN app.sites s ON s.id=c.site_id AND s.tenant_id=c.tenant_id
                  LEFT JOIN app.sites si ON si.id=i.site_id AND si.tenant_id=c.tenant_id
                 WHERE c.tenant_id=$1 AND c.state='scaduto' AND c.due_at >= $2 AND c.due_at <= $3 ORDER BY c.due_at LIMIT 500")
            .bind(tid).bind(from).bind(to).fetch_all(&st.owner_pool).await.map_err(ise)?
            .iter().filter(|r| site_allowed(&acl, r.try_get::<Option<Uuid>,_>("site_id").ok().flatten())) {
            checkins.push(json!({"id":r.get::<Uuid,_>("id"),"due_at":r.get::<Dt,_>("due_at").to_rfc3339(),"worker":who(&p, &r.get::<String,_>("who")),
                "site":r.try_get::<Option<String>,_>("site").ok().flatten(),"incident_id":r.try_get::<Option<Uuid>,_>("incident_id").ok().flatten()}));
        }
    }

    // recapiti in STOP (risposta STOP all'SMS / opt-out) delle persone nei gruppi di allarme: non ricevono SMS
    let stop: Vec<Value> = sqlx::query("SELECT x.id, x.who, x.phone_stop, x.other_stop FROM (
            SELECT u.id, COALESCE(NULLIF(btrim(u.full_name),''), u.email) AS who,
                   (u.phone_opt_out_at IS NOT NULL OR EXISTS (SELECT 1 FROM app.contact_optout o WHERE o.value=u.phone)) AS phone_stop,
                   (SELECT count(*) FROM app.user_contact_methods cm WHERE cm.user_id=u.id AND cm.tenant_id=u.tenant_id
                       AND EXISTS (SELECT 1 FROM app.contact_optout o WHERE o.value=cm.value)) AS other_stop
              FROM app.users u
             WHERE u.tenant_id=$1 AND u.disabled_at IS NULL
               AND EXISTS (SELECT 1 FROM app.alarm_group_members m JOIN app.alarm_groups g ON g.id=m.group_id AND g.tenant_id=$1 WHERE m.user_id=u.id)
          ) x WHERE x.phone_stop OR x.other_stop > 0 ORDER BY x.who LIMIT 100")
        .bind(tid).fetch_all(&st.owner_pool).await.map_err(ise)?
        .iter().map(|r| json!({"user_id":r.get::<Uuid,_>("id"),"name":who(&p, &r.get::<String,_>("who")),
            "phone":r.try_get::<Option<bool>,_>("phone_stop").ok().flatten().unwrap_or(false),"other":r.get::<i64,_>("other_stop")})).collect();

    // reperibili adesso e al prossimo cambio (prossime 48 ore), per gruppo
    let mut oncall = vec![];
    for g in sqlx::query("SELECT id,name FROM app.alarm_groups WHERE tenant_id=$1 ORDER BY name LIMIT 20").bind(tid)
        .fetch_all(&st.owner_pool).await.map_err(ise)? {
        let gid: Uuid = g.get("id");
        let mut now_names: Vec<String> = esc_native_oncall_contacts(st, tid, gid, None, to, false).await
            .into_iter().map(|(_, _, e)| who(&p, &e)).collect();
        now_names.sort(); now_names.dedup();
        let segs = esc_group_shifts(st, tid, gid, to, 2).await;
        let first: HashSet<String> = segs.first().map(|x| x.2.iter().map(|e| e.to_lowercase()).collect()).unwrap_or_default();
        let next = segs.iter().skip(1).find(|(s0, _, em)| *s0 > to && em.iter().map(|e| e.to_lowercase()).collect::<HashSet<_>>() != first)
            .map(|(s0, _, em)| { let mut n: Vec<String> = em.iter().map(|e| who(&p, e)).collect(); n.sort(); n.dedup(); json!({"from":s0.to_rfc3339(),"names":n}) });
        oncall.push(json!({"group_id":gid,"group":g.get::<String,_>("name"),"now":now_names,"next":next}));
    }

    // note di passaggio turno dei gruppi scritte nel periodo
    let notes: Vec<Value> = sqlx::query("SELECT n.author, n.body, n.created_at, g.name FROM app.esc_handoff_notes n
            JOIN app.alarm_groups g ON g.id=n.group_id AND g.tenant_id=n.tenant_id
           WHERE n.tenant_id=$1 AND n.created_at >= $2 AND n.created_at <= $3 ORDER BY n.created_at DESC LIMIT 20")
        .bind(tid).bind(from).bind(to).fetch_all(&st.owner_pool).await.map_err(ise)?
        .iter().map(|r| json!({"group":r.get::<String,_>("name"),"author":who(&p, &r.get::<String,_>("author")),
            "body":trunc(&r.get::<String,_>("body"), 1000),"at":r.get::<Dt,_>("created_at").to_rfc3339()})).collect();

    let counts = json!({"open":open.len(),"in_charge":charge.len(),"closed":closed.len(),"checkins_missed":checkins.len(),
        "chains_exhausted":n_exhausted,"deliveries_failed":n_failed,"no_recipient":n_norecip,"stop_numbers":stop.len()});
    Ok(json!({"period":{"from":from.to_rfc3339(),"to":to.to_rfc3339(),"hours":((to - from).num_minutes() as f64 / 60.0).round() as i64},
        "counts":counts,"open":capped(open),"in_charge":capped(charge),"closed":capped(closed),"checkins":capped(checkins),
        "anomalies":capped(anomalies),"stop":stop,"oncall":oncall,"handoff_notes":notes,"computed_at":st.clock.now().to_rfc3339()}))
}

/// Fatti del passaggio di consegne per il fornitore AI (chiavi in italiano, riferimenti A1… agli allarmi),
/// con la tabella riferimento -> allarme per la console.
pub(crate) fn handover_facts(d: &Value) -> (Value, serde_json::Map<String, Value>) {
    let mut refmap = serde_json::Map::new(); let mut by_id: HashMap<String, String> = HashMap::new();
    let mut rf = |id: &Value| -> Value {
        let Some(k) = id.as_str() else { return Value::Null };
        if let Some(r) = by_id.get(k) { return json!(r); }
        let r = format!("A{}", by_id.len() + 1); by_id.insert(k.to_string(), r.clone()); refmap.insert(r.clone(), json!(k)); json!(r)
    };
    let arr = |k: &str| d[k].as_array().cloned().unwrap_or_default();
    let open: Vec<Value> = arr("open").iter().map(|x| json!({"rif":rf(&x["id"]),"tipo_allarme":x["etype"],"sede":x["site"],"lavoratore":x["worker"],
        "aperto_il":x["opened_at"],"priorita":x["priority"],"catena_di_avviso":x["chain"]})).collect();
    let charge: Vec<Value> = arr("in_charge").iter().map(|x| json!({"rif":rf(&x["id"]),"tipo_allarme":x["etype"],"sede":x["site"],"lavoratore":x["worker"],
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
    let facts = json!({"periodo":{"dalle":d["period"]["from"],"alle":d["period"]["to"]},
        "conteggi":{"allarmi_aperti":c["open"],"presi_in_carico_non_chiusi":c["in_charge"],"chiusi_nel_periodo":c["closed"],"check_in_scaduti":c["checkins_missed"],
            "catene_di_avviso_esaurite":c["chains_exhausted"],"avvisi_non_riusciti":c["deliveries_failed"],"senza_reperibili_raggiungibili":c["no_recipient"],"persone_con_numero_in_stop":c["stop_numbers"]},
        "allarmi_aperti":open,"presi_in_carico_non_chiusi":charge,"chiusi_nel_periodo":closed,"check_in_scaduti":ck,"anomalie_catena_di_avviso":an,
        "persone_con_numero_in_stop":stop,"reperibili":onc,"note_di_passaggio_turno":notes});
    (facts, refmap)
}

const HANDOVER_SYS: &str = "Sei l'assistente della Centrale allarmi di YouWorkforce. Scrivi una BOZZA di passaggio di consegne per chi entra in turno: 6-12 righe, frasi brevi, in quest'ordine: allarmi ancora aperti (dal più vecchio), presi in carico e da chi, chiusi nel periodo con l'esito, check-in scaduti, anomalie della catena di avviso (catene esaurite, avvisi non riusciti, numeri in STOP), chi è reperibile adesso e al prossimo cambio, note per il turno. Cita ogni allarme con il suo riferimento tra parentesi quadre (es. [A3]). Non scrivere conteggi né numeri che non siano nei dati: i conteggi esatti la pagina li mostra accanto alla bozza. Se una parte è vuota scrivi «nessuno». È una bozza che una persona rilegge.";

#[derive(Deserialize)] pub struct HoQ { pub hours: Option<i64> }
/// P1-3: dati del passaggio di consegne (senza AI, sempre disponibili a chi gestisce gli allarmi).
pub async fn handover_get(State(st): State<AppState>, h: HeaderMap, Query(q): Query<HoQ>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_cap(&s, "incidents.handle")?;
    let (from, to, _) = ho_period(&st, tid, q.hours).await;
    Ok(Json(handover_compute(&st, &s, tid, from, to).await?))
}

#[derive(Deserialize)] pub struct HoAiReq { #[serde(default)] pub hours: Option<i64> }
/// P1-3: bozza in parole del passaggio di consegne scritta dall'AI (feature `handover_summary`, art. 9:
/// solo con un server AI interno). I conteggi tornano insieme alla bozza, calcolati dal codice.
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
    let data = handover_compute(&st, &s, tid, from, to).await?;
    let (facts, refmap) = handover_facts(&data);
    let cx = ai_ctx(&st, tid, ai_lang(&h)).await;
    ai_admit(&st, &s, "handover_summary", "").await?; // AI-10
    let out = ai_chat(&st, &c, AiClass::Button, &cx.sys(&format!("{HANDOVER_SYS} {AI_SAFE}")), &cx.facts(&facts)).await
        .map_err(|e| err(StatusCode::BAD_GATEWAY, &e))?;
    audit(&st, tid, &s.email, "ai_handover_draft", json!({"dalle":from.to_rfc3339(),"alle":to.to_rfc3339(),"fornitore":ai_provider_name(&c)})).await;
    Ok(Json(json!({"provider":c.provider,"provider_label":ai_provider_name(&c),"prose":out,"refs":refmap,"data":data})))
}

#[derive(Deserialize)]
pub struct HoSave { pub from: String, pub to: String, #[serde(default)] pub prose: Option<String>,
    /// la bozza è quella scritta dall'AI (la console lo dice; il nome del fornitore lo mette il core)
    #[serde(default)] pub prose_ai: bool, #[serde(default)] pub notes: Option<String>,
    /// riferimenti della bozza dell'AI («A1» -> id dell'allarme): si tengono solo quelli degli allarmi ricalcolati
    #[serde(default)] pub refs: Option<serde_json::Map<String, Value>> }
/// P1-3: la persona salva il passaggio di consegne. I conteggi e gli elenchi li ricalcola il core per lo
/// stesso periodo (mai quelli mandati dalla console); bozza dell'AI marcata con il fornitore.
pub async fn handover_save(State(st): State<AppState>, h: HeaderMap, Json(b): Json<HoSave>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_cap(&s, "incidents.handle")?;
    let parse = |x: &str| chrono::DateTime::parse_from_rfc3339(x.trim()).ok().map(|d| d.with_timezone(&chrono::Utc));
    let (Some(from), Some(to)) = (parse(&b.from), parse(&b.to)) else { return Err(err(StatusCode::BAD_REQUEST, "periodo delle consegne non valido")); };
    let now = st.clock.now();
    if from >= to || to - from > Duration::hours(73) || to > now + Duration::minutes(5) || to < now - Duration::days(2) {
        return Err(err(StatusCode::BAD_REQUEST, "periodo delle consegne non valido: al massimo 72 ore, che finiscono adesso"));
    }
    let prose = b.prose.as_deref().map(str::trim).filter(|x| !x.is_empty()).map(String::from);
    let notes = b.notes.as_deref().map(str::trim).filter(|x| !x.is_empty()).map(String::from);
    if prose.as_ref().is_some_and(|x| x.chars().count() > 8000) { return Err(err(StatusCode::BAD_REQUEST, "bozza troppo lunga: al massimo 8000 caratteri")); }
    if notes.as_ref().is_some_and(|x| x.chars().count() > 4000) { return Err(err(StatusCode::BAD_REQUEST, "note troppo lunghe: al massimo 4000 caratteri")); }
    let provider = if b.prose_ai && prose.is_some() {
        Some(ai_conn(&st, tid).await.map(|c| ai_provider_name(&c)).unwrap_or_else(|| "fornitore AI".into()))
    } else { None };
    let mut data = handover_compute(&st, &s, tid, from, to).await?;
    if provider.is_some() {
        let known: HashSet<String> = ["open", "in_charge", "closed"].iter()
            .flat_map(|k| data[*k].as_array().cloned().unwrap_or_default().into_iter().filter_map(|x| x["id"].as_str().map(String::from)))
            .chain(data["anomalies"].as_array().cloned().unwrap_or_default().into_iter().filter_map(|x| x["incident_id"].as_str().map(String::from)))
            .collect();
        let refs: serde_json::Map<String, Value> = b.refs.clone().unwrap_or_default().into_iter()
            .filter(|(k, v)| is_ref_token(k) && k.starts_with('A') && v.as_str().is_some_and(|x| known.contains(x))).collect();
        data["prose_refs"] = Value::Object(refs);
    }
    let sites: Option<Vec<Uuid>> = allowed_sites(&st, &s).await.map(|x| { let mut v: Vec<Uuid> = x.into_iter().collect(); v.sort(); v });
    let author = people(&st, tid).await.get(&s.email.to_lowercase()).cloned().unwrap_or_else(|| s.email.clone());
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let id: Uuid = sqlx::query_scalar("INSERT INTO app.centrale_handovers(tenant_id,period_from,period_to,author_id,author,sites,data,prose,prose_ai_provider,notes,created_at)
            VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) RETURNING id")
        .bind(tid).bind(from).bind(to).bind(s.user_id).bind(&author).bind(&sites).bind(&data).bind(&prose).bind(&provider).bind(&notes).bind(now)
        .fetch_one(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    audit(&st, tid, &s.email, "centrale_handover_saved", json!({"id":id,"dalle":from.to_rfc3339(),"alle":to.to_rfc3339(),
        "conteggi":data["counts"],"bozza_ai":provider})).await;
    Ok(Json(json!({"ok":true,"id":id,"data":data})))
}

/// Consegne salvate visibili a chi legge: tutte per chi non ha sedi assegnate; per chi è ristretto a certe
/// sedi solo quelle di autori con sedi comprese nelle sue (mai elenchi di sedi che non vede).
fn ho_acl(acl: Option<std::collections::HashSet<Uuid>>) -> Option<Vec<Uuid>> { acl.map(|x| x.into_iter().collect()) }
#[derive(Deserialize)] pub struct HoListQ { pub limit: Option<i64> }
pub async fn handovers_list(State(st): State<AppState>, h: HeaderMap, Query(q): Query<HoListQ>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_any_cap(&s, &["incidents.view", "incidents.handle"])?;
    let acl = ho_acl(allowed_sites(&st, &s).await);
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let rows = sqlx::query("SELECT id,period_from,period_to,author,created_at,data->'counts' AS counts,prose_ai_provider,
            (prose IS NOT NULL) AS has_prose, (notes IS NOT NULL) AS has_notes
          FROM app.centrale_handovers WHERE tenant_id=$1 AND ($2::uuid[] IS NULL OR (sites IS NOT NULL AND sites <@ $2))
         ORDER BY created_at DESC LIMIT $3")
        .bind(tid).bind(&acl).bind(q.limit.unwrap_or(10).clamp(1, 50)).fetch_all(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    Ok(Json(json!(rows.iter().map(|r| json!({"id":r.get::<Uuid,_>("id"),"from":r.get::<Dt,_>("period_from").to_rfc3339(),
        "to":r.get::<Dt,_>("period_to").to_rfc3339(),"author":r.get::<String,_>("author"),"created_at":r.get::<Dt,_>("created_at").to_rfc3339(),
        "counts":r.try_get::<Value,_>("counts").unwrap_or(Value::Null),"prose_ai_provider":r.try_get::<Option<String>,_>("prose_ai_provider").ok().flatten(),
        "has_prose":r.get::<bool,_>("has_prose"),"has_notes":r.get::<bool,_>("has_notes")})).collect::<Vec<_>>())))
}
pub async fn handover_read(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_any_module(&st, tid, ESCALATION_MODS).await?;
    require_any_cap(&s, &["incidents.view", "incidents.handle"])?;
    let acl = ho_acl(allowed_sites(&st, &s).await);
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let r = sqlx::query("SELECT id,period_from,period_to,author,created_at,data,prose,prose_ai_provider,notes
          FROM app.centrale_handovers WHERE id=$1 AND tenant_id=$2 AND ($3::uuid[] IS NULL OR (sites IS NOT NULL AND sites <@ $3))")
        .bind(id).bind(tid).bind(&acl).fetch_optional(&mut *tx).await.map_err(ise)?
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "consegne non trovate (o di sedi che non vedi)"))?;
    tx.commit().await.map_err(ise)?;
    Ok(Json(json!({"id":r.get::<Uuid,_>("id"),"from":r.get::<Dt,_>("period_from").to_rfc3339(),"to":r.get::<Dt,_>("period_to").to_rfc3339(),
        "author":r.get::<String,_>("author"),"created_at":r.get::<Dt,_>("created_at").to_rfc3339(),"data":r.get::<Value,_>("data"),
        "prose":r.try_get::<Option<String>,_>("prose").ok().flatten(),"prose_ai_provider":r.try_get::<Option<String>,_>("prose_ai_provider").ok().flatten(),
        "notes":r.try_get::<Option<String>,_>("notes").ok().flatten()})))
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
