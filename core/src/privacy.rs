//! Privacy e audit — servizio CORE (trasversale): GDPR (export/anonimizzazione), elenco utenti,
//! ritenzione e registro attività del tenant. Estratto da api.rs (Fase B, modularizzazione core).
//! Vedi docs/gdpr-privacy-audit.md e docs/architettura-moduli.md (strato core).

use axum::{extract::{State, Path}, http::{HeaderMap, StatusCode}, Json, response::{Response, IntoResponse}};
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;
use crate::state::AppState;
use crate::api::{R, require_tenant, require_cap, ise, err, audit};
use crate::auth;

/// Export dei dati personali di un utente del tenant (JSON). Diritto d'accesso.
pub async fn gdpr_export(State(st): State<AppState>, h: HeaderMap, Path(uid): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "gdpr.manage")?;
    let tid = s.tenant_id.unwrap();
    let u = sqlx::query("SELECT id,email,full_name,role,phone,created_at,anonymized_at FROM app.users WHERE id=$1 AND tenant_id=$2")
        .bind(uid).bind(tid).fetch_optional(&st.owner_pool).await.map_err(ise)?
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "utente inesistente"))?;
    let profile = json!({
        "id": u.get::<Uuid,_>("id"), "email": u.get::<String,_>("email"), "role": u.get::<String,_>("role"), "full_name": u.try_get::<Option<String>,_>("full_name").ok().flatten(),
        "phone": u.try_get::<Option<String>,_>("phone").ok().flatten(),
        "created_at": u.get::<chrono::DateTime<chrono::Utc>,_>("created_at"),
        "anonymized_at": u.try_get::<Option<chrono::DateTime<chrono::Utc>>,_>("anonymized_at").ok().flatten() });
    let jrows = |rows: Vec<sqlx::postgres::PgRow>, f: &dyn Fn(&sqlx::postgres::PgRow)->Value| rows.iter().map(f).collect::<Vec<_>>();
    let checkins = sqlx::query("SELECT id,state,created_at,due_at FROM app.checkins WHERE user_id=$1 AND tenant_id=$2 ORDER BY created_at DESC LIMIT 1000")
        .bind(uid).bind(tid).fetch_all(&st.owner_pool).await.ok().unwrap_or_default();
    // lotto 5 AI: anche il tipo della voce (nota o mancato infortunio) e se il testo viene da una proposta dell'AI
    let diary = sqlx::query("SELECT id,created_at,body,kind,ai_provider,ai_edited FROM app.diary_entries WHERE user_id=$1 AND tenant_id=$2 ORDER BY created_at DESC LIMIT 1000")
        .bind(uid).bind(tid).fetch_all(&st.owner_pool).await.ok().unwrap_or_default();
    let oncall = sqlx::query("SELECT id,starts_at,ends_at,note FROM app.oncall WHERE user_id=$1 AND tenant_id=$2 ORDER BY starts_at DESC LIMIT 1000")
        .bind(uid).bind(tid).fetch_all(&st.owner_pool).await.ok().unwrap_or_default();
    let incidents = sqlx::query("SELECT id,etype,state,opened_at,closed_at FROM app.incidents WHERE assigned_user=$1 AND tenant_id=$2 ORDER BY opened_at DESC LIMIT 1000")
        .bind(uid).bind(tid).fetch_all(&st.owner_pool).await.ok().unwrap_or_default();
    // TA-9: tutte le altre categorie di dati personali dal catalogo unico (riga completa in JSON).
    let mut extra = serde_json::Map::new();
    for (key, table, col) in PII_EXPORT {
        let sql = format!("SELECT to_jsonb(t) AS j FROM app.{table} t WHERE t.{col}=$1 AND t.tenant_id=$2 LIMIT 5000");
        let rows: Vec<Value> = sqlx::query_scalar(&sql).bind(uid).bind(tid).fetch_all(&st.owner_pool).await.unwrap_or_default();
        extra.insert(key.to_string(), json!(rows));
    }
    // AC-19: posizioni GPS dei dispositivi assegnati alla persona: l'app personale (sempre sua) e i
    // badge/dispositivi solo negli intervalli in cui erano assegnati a lei (device_assignments).
    let email: String = u.get("email");
    let positions: Vec<Value> = sqlx::query_scalar(
        "SELECT to_jsonb(x) FROM (
           SELECT p.device_id, d.label AS dispositivo, p.fixed_at, p.received_at, p.lat, p.lon, p.speed
             FROM app.device_positions p JOIN app.devices d ON d.id=p.device_id AND d.tenant_id=$2
            WHERE p.tenant_id=$2 AND (
                  (d.source='pwa' AND d.assigned_user=$1)
               OR EXISTS (SELECT 1 FROM app.device_assignments a
                           WHERE a.tenant_id=$2 AND a.user_id=$1 AND a.device_id=p.device_id
                             AND coalesce(p.fixed_at,p.received_at) >= a.assigned_at AND (a.unassigned_at IS NULL OR coalesce(p.fixed_at,p.received_at) < a.unassigned_at)))
            ORDER BY coalesce(p.fixed_at,p.received_at) DESC LIMIT 20000) x")
        .bind(uid).bind(tid).fetch_all(&st.owner_pool).await.unwrap_or_default();
    extra.insert("posizioni_gps".into(), json!(positions));
    // AC-19: le azioni fatte dalla persona nel registro attività
    let acts: Vec<Value> = sqlx::query_scalar("SELECT to_jsonb(x) FROM (SELECT at,action,detail FROM app.audit_log WHERE tenant_id=$1 AND actor=$2 ORDER BY at DESC LIMIT 5000) x")
        .bind(tid).bind(&email).fetch_all(&st.owner_pool).await.unwrap_or_default();
    extra.insert("azioni_registrate".into(), json!(acts));
    extra.insert("consegne_centrale".into(), handover_export(&st, tid, uid).await);
    extra.insert("rapporti_post_incidente".into(), report_export(&st, tid, uid).await);
    audit(&st, tid, &s.email, "gdpr_export", json!({"user":uid})).await;
    Ok(Json(json!({
        "profile": profile,
        "altri_dati": extra,
        "checkins": jrows(checkins, &|r| json!({"id":r.get::<Uuid,_>("id"),"state":r.get::<String,_>("state"),
            "created_at":r.try_get::<Option<chrono::DateTime<chrono::Utc>>,_>("created_at").ok().flatten(),
            "due_at":r.try_get::<Option<chrono::DateTime<chrono::Utc>>,_>("due_at").ok().flatten()})),
        "diary": jrows(diary, &|r| json!({"id":r.get::<Uuid,_>("id"),
            "created_at":r.get::<chrono::DateTime<chrono::Utc>,_>("created_at"),
            "body":r.try_get::<Option<String>,_>("body").ok().flatten(),
            "tipo": if r.try_get::<String,_>("kind").ok().as_deref() == Some("mancato_infortunio") { "mancato infortunio (segnalazione di pericolo)" } else { "nota di lavoro" },
            "testo_da_proposta_ai": r.try_get::<Option<String>,_>("ai_provider").ok().flatten(),
            "testo_ai_cambiato": r.try_get::<Option<bool>,_>("ai_edited").ok().flatten()})),
        "oncall": jrows(oncall, &|r| json!({"id":r.get::<Uuid,_>("id"),
            "starts_at":r.get::<chrono::DateTime<chrono::Utc>,_>("starts_at"),
            "ends_at":r.get::<chrono::DateTime<chrono::Utc>,_>("ends_at"),
            "note":r.try_get::<Option<String>,_>("note").ok().flatten()})),
        "incidents_assigned": jrows(incidents, &|r| json!({"id":r.get::<Uuid,_>("id"),"etype":r.get::<String,_>("etype"),
            "state":r.get::<String,_>("state"),"opened_at":r.get::<chrono::DateTime<chrono::Utc>,_>("opened_at"),
            "closed_at":r.try_get::<Option<chrono::DateTime<chrono::Utc>>,_>("closed_at").ok().flatten()})),
        "exported_at": st.clock.now(), "note": "dati personali dell'utente nel tenant"
    })))
}

/// CATALOGO UNICO dei dati personali per utente (TA-5/TA-9): (chiave export, tabella, colonna utente).
/// Ogni tabella ha `tenant_id`. Usato dall'export; l'anonimizzazione agisce sulle stesse categorie.
const PII_EXPORT: &[(&str, &str, &str)] = &[
    ("recapiti", "user_contact_methods", "user_id"),
    ("regole_notifica", "user_notif_rules", "user_id"),
    ("gruppi_allarme", "alarm_group_members", "user_id"),
    ("assegnazioni_escalation", "esc_assignment_members", "user_id"),
    ("profili_protezione", "protection_profile_members", "user_id"),
    ("gruppi_persone", "user_group_members", "user_id"),
    ("sedi_visibili", "operator_sites", "user_id"),
    ("dispositivi_assegnati", "device_assignments", "user_id"),
    ("turni", "shifts", "user_id"),
    ("piani_turno", "shift_plans", "user_id"),
    ("assenze", "worker_absences", "user_id"),
    ("consuntivi", "timesheets", "user_id"),
    ("ronde", "patrol_rounds", "user_id"),
    ("punzonature", "patrol_punches", "user_id"),
    ("presenze_cantiere", "commessa_presenze", "user_id"),
    ("qualifiche", "user_qualifications", "user_id"),
    ("interventi_assegnati", "work_orders", "assigned_user"),
    ("incidenti_come_lavoratore", "incidents", "worker_user_id"),
    // AC-19 (audit 30/11/2026): mancavano proprio ore lavorate, prenotazioni e piani
    ("ore_lavorate", "work_hours", "user_id"),
    ("prenotazioni_mezzi", "asset_bookings", "user_id"),
    ("righe_pianificazione", "planning_run_items", "user_id"),
    ("richieste_assistente_ai", "ai_agent_pending", "user_id"),
    // AI-11 (audit 30/11/2026): report generati con l'AI dalla persona e registro dei suoi consumi AI
    ("report_ai", "ai_reports", "created_by_user"),
    ("uso_assistente_ai", "ai_usage", "user_id"),
    // lotto 2 AI (01/12/2026): impronte dei testi dell'AI chiesti dalla persona (mai il testo). Le consegne
    // della Centrale hanno un export a parte (`handover_export`): solo ciò che riguarda la persona
    ("testi_ai_chiesti", "ai_drafts", "user_id"),
    // lotto 4 AI (02/12/2026): memoria breve dell'assistente e dell'agente della persona (sessioni aperte)
    ("conversazioni_ai", "ai_conversations", "user_id"),
    // M3 (05/12/2026): quando la persona ha visto i cambi di programma
    ("cambi_visti", "work_order_change_seen", "user_id"),
    // M4 (05/12/2026): presenze a tratti sugli interventi di squadra (entrata, uscita, se corrette)
    ("presenze", "work_order_presence", "user_id"),
];
/// Tabelle da cui l'utente anonimizzato viene RIMOSSO: recapiti, token, inviti e soprattutto ogni
/// instradamento degli allarmi (non deve più essere destinatario di avvisi né comparire in turni futuri).
const PII_REMOVE: &[(&str, &str)] = &[
    ("user_contact_methods", "user_id"), ("user_notif_rules", "user_id"),
    ("calendar_ical_tokens", "user_id"), ("oncall_ical_tokens", "user_id"), ("user_invites", "user_id"),
    ("alarm_group_members", "user_id"), ("esc_assignment_members", "user_id"),
    ("esc_overrides", "add_user"), ("esc_overrides", "remove_user"), ("esc_policy_steps", "target_user_id"),
    ("protection_profile_members", "user_id"), ("user_group_members", "user_id"),
    ("operator_sites", "user_id"), ("user_custom_roles", "user_id"),
    // AI-11: proposte dell'agente (argomenti con email e testi di note)
    ("ai_agent_pending", "user_id"),
    // revisione lotto 2: impronte dei testi dell'AI chiesti dalla persona
    ("ai_drafts", "user_id"),
    // lotto 4: memoria breve delle sue conversazioni con l'assistente e l'agente
    ("ai_conversations", "user_id"),
    // M4: esiti delle sue azioni dal telefono (coda senza rete). Le presenze invece restano, con lo
    // pseudonimo, come le ore (si cancellano con l'intervento)
    ("client_actions", "user_id"),
];

/// Anonimizza un utente (diritto all'oblio). Non elimina la riga utente per non rompere l'integrità
/// storica di incidenti, consuntivi e punzonature (restano legati a un identificativo pseudonimo).
/// TA-5: rimuove TUTTI i dati che identificano la persona: email/telefono/verifiche, recapiti,
/// token di calendario, inviti, sessioni; la toglie da ogni instradamento degli allarmi e dai turni di
/// reperibilità futuri; libera i dispositivi assegnati; cancella le posizioni dell'app personale;
/// sostituisce email e telefono nell'audit, nei log di consegna e nei comandi ai dispositivi.
pub async fn gdpr_anonymize(State(st): State<AppState>, h: HeaderMap, Path(uid): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "gdpr.manage")?;
    let tid = s.tenant_id.unwrap();
    if uid == s.user_id { return Err(err(StatusCode::BAD_REQUEST, "non puoi anonimizzare te stesso")); }
    let u = sqlx::query("SELECT role,email,phone,anonymized_at FROM app.users WHERE id=$1 AND tenant_id=$2")
        .bind(uid).bind(tid).fetch_optional(&st.owner_pool).await.map_err(ise)?
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "utente inesistente"))?;
    if u.try_get::<Option<chrono::DateTime<chrono::Utc>>,_>("anonymized_at").ok().flatten().is_some() {
        return Err(err(StatusCode::CONFLICT, "utente già anonimizzato"));
    }
    let role: String = u.get("role");
    let old_name: Option<String> = sqlx::query_scalar("SELECT NULLIF(btrim(full_name),'') FROM app.users WHERE id=$1 AND tenant_id=$2")
        .bind(uid).bind(tid).fetch_optional(&st.owner_pool).await.map_err(ise)?.flatten();
    let old_email: String = u.get("email");
    let old_phone: Option<String> = u.try_get("phone").ok().flatten();
    if role == "tenant_admin" {
        let admins: i64 = sqlx::query_scalar("SELECT count(*) FROM app.users WHERE tenant_id=$1 AND role='tenant_admin' AND anonymized_at IS NULL")
            .bind(tid).fetch_one(&st.owner_pool).await.unwrap_or(0);
        if admins <= 1 { return Err(err(StatusCode::BAD_REQUEST, "non puoi anonimizzare l'ultimo admin")); }
    }
    // TA-18: filtro di tenant esplicito (owner_pool scavalca la RLS)
    let open: i64 = sqlx::query_scalar("SELECT count(*) FROM app.incidents WHERE assigned_user=$1 AND tenant_id=$2 AND state<>'chiuso'")
        .bind(uid).bind(tid).fetch_one(&st.owner_pool).await.unwrap_or(0);
    if open > 0 { return Err(err(StatusCode::CONFLICT, "l'utente ha incidenti aperti assegnati: riassegnali o chiudili prima")); }
    let anon_email = format!("anon-{}@anonymized.invalid", &uid.to_string()[..8]);
    let anon_label = format!("anonimizzato-{}", &uid.to_string()[..8]);
    let lock = auth::new_token();
    let now = st.clock.now();
    let mut tx = st.owner_pool.begin().await.map_err(ise)?;
    // AC-06: il registro attività è in sola aggiunta; l'anonimizzazione (obbligo di legge) è una delle
    // due sole operazioni che possono riscriverlo, e lo dichiara per questa transazione.
    sqlx::query("SELECT set_config('app.audit_maintenance','on',true)").execute(&mut *tx).await.map_err(ise)?;
    // App operaio M3: la riscrittura delle istruzioni qui sotto è tecnica, non un cambio di programma
    sqlx::query("SELECT set_config('yw.change_kind','sistema',true)").execute(&mut *tx).await.map_err(ise)?;
    sqlx::query("UPDATE app.users SET email=$2, phone=NULL, pass_hash=$3, phone_verified_at=NULL, phone_verify_code=NULL,
                 phone_verify_expires=NULL, phone_opt_out_at=NULL, cal_color=NULL, full_name=NULL, anonymized_at=now() WHERE id=$1 AND tenant_id=$4")
        .bind(uid).bind(&anon_email).bind(&lock).bind(tid).execute(&mut *tx).await.map_err(ise)?;
    for (table, col) in PII_REMOVE {
        sqlx::query(&format!("DELETE FROM app.{table} WHERE {col}=$1 AND tenant_id=$2"))
            .bind(uid).bind(tid).execute(&mut *tx).await.map_err(ise)?;
    }
    // reperibilità: via i turni futuri e in corso (lo storico passato resta, pseudonimo)
    sqlx::query("DELETE FROM app.oncall WHERE user_id=$1 AND tenant_id=$2 AND ends_at > $3")
        .bind(uid).bind(tid).bind(now).execute(&mut *tx).await.map_err(ise)?;
    // app personale: posizioni cancellate, etichetta senza email
    sqlx::query("DELETE FROM app.device_positions p USING app.devices d
                 WHERE p.device_id=d.id AND d.tenant_id=$2 AND p.tenant_id=$2 AND d.source='pwa' AND d.assigned_user=$1")
        .bind(uid).bind(tid).execute(&mut *tx).await.map_err(ise)?;
    sqlx::query("UPDATE app.devices SET label=$3 WHERE tenant_id=$2 AND source='pwa' AND assigned_user=$1")
        .bind(uid).bind(tid).bind(format!("App {anon_label}")).execute(&mut *tx).await.map_err(ise)?;
    // badge e dispositivi: liberati (il trigger di servizio li porta in_attesa: niente falsi allarmi)
    sqlx::query("UPDATE app.device_assignments SET unassigned_at=$3 WHERE user_id=$1 AND tenant_id=$2 AND unassigned_at IS NULL")
        .bind(uid).bind(tid).bind(now).execute(&mut *tx).await.map_err(ise)?;
    sqlx::query("UPDATE app.devices SET assigned_user=NULL WHERE assigned_user=$1 AND tenant_id=$2")
        .bind(uid).bind(tid).execute(&mut *tx).await.map_err(ise)?;
    sqlx::query("UPDATE app.diary_entries SET body='[rimosso: anonimizzato]' WHERE user_id=$1 AND tenant_id=$2")
        .bind(uid).bind(tid).execute(&mut *tx).await.map_err(ise)?;
    // AI-11 (audit 30/11/2026): report AI della persona: autore pseudonimo e richiesta scritta da lei
    // rimossa (il testo del report resta: è un'analisi dei dati dell'azienda)
    sqlx::query("UPDATE app.ai_reports SET created_by=$4,
                   params = CASE WHEN params ? 'prompt' THEN jsonb_set(params, '{prompt}', '\"[rimosso: anonimizzato]\"') ELSE params END
                 WHERE tenant_id=$2 AND (created_by_user=$1 OR lower(created_by)=lower($3))")
        .bind(uid).bind(tid).bind(&old_email).bind(&anon_label).execute(&mut *tx).await.map_err(ise)?;
    // lotto 2 AI: consegne della Centrale scritte dalla persona: autore pseudonimo (il contenuto resta: è il
    // registro del turno dell'azienda)
    sqlx::query("UPDATE app.centrale_handovers SET author=$3 WHERE author_id=$1 AND tenant_id=$2")
        .bind(uid).bind(tid).bind(&anon_label).execute(&mut *tx).await.map_err(ise)?;
    // revisione lotto 2: nelle consegne le persone sono id (il nome si ricava alla lettura, quindi diventa lo
    // pseudonimo da solo); il nome può restare solo nei testi liberi (bozza, note, esiti, note di turno):
    // sostituito, come l'email (testi salvati già senza email)
    if let Some(n) = old_name.as_deref().filter(|n| n.chars().count() >= 3) {
        sqlx::query("UPDATE app.centrale_handovers SET prose=replace(prose,$3,$4), notes=replace(notes,$3,$4),
                       data=replace(data::text, trim(both '\"' from to_json($3::text)::text), $4)::jsonb
                     WHERE tenant_id=$1 AND (strpos(coalesce(prose,''),$3)>0 OR strpos(coalesce(notes,''),$3)>0 OR strpos(data::text,$3)>0)
                       AND $2::uuid IS NOT NULL")
            .bind(tid).bind(uid).bind(n).bind(&anon_label).execute(&mut *tx).await.map_err(ise)?;
    }
    for ident in [old_email.as_str()] {
        sqlx::query("UPDATE app.centrale_handovers SET prose=replace(prose,$2,$3), notes=replace(notes,$2,$3) WHERE tenant_id=$1 AND (strpos(coalesce(prose,''),$2)>0 OR strpos(coalesce(notes,''),$2)>0)")
            .bind(tid).bind(ident).bind(&anon_label).execute(&mut *tx).await.map_err(ise)?;
    }
    // lotto 3 AI: rapporti post-incidente. Il rapporto resta (è il documento dell'azienda), ma il nome e l'email
    // della persona spariscono da fatti, sezioni e firma (chi ha firmato resta come id, il nome si ricava alla
    // lettura: dopo l'anonimizzazione «persona anonimizzata»)
    sqlx::query("UPDATE app.incident_reports SET signer_name='' WHERE tenant_id=$1 AND signed_by=$2")
        .bind(tid).bind(uid).execute(&mut *tx).await.map_err(ise)?;
    for ident in old_name.iter().filter(|n| n.chars().count() >= 3).map(|n| n.as_str()).chain([old_email.as_str()]) {
        sqlx::query("UPDATE app.incident_reports SET facts=replace(facts::text, trim(both '\"' from to_json($2::text)::text), $3)::jsonb,
                       sections=replace(sections::text, trim(both '\"' from to_json($2::text)::text), $3)::jsonb
                     WHERE tenant_id=$1 AND (strpos(facts::text,$2)>0 OR strpos(sections::text,$2)>0)")
            .bind(tid).bind(ident).bind(&anon_label).execute(&mut *tx).await.map_err(ise)?;
    }
    // App operaio M2 (revisione finale): segnalazioni dal campo della persona. Chi ha segnalato resta come
    // id (il nome si ricava alla lettura); il nome copiato in «requester» e nella riga «Segnalato da …»
    // delle istruzioni degli interventi creati dalla segnalazione diventa lo pseudonimo.
    sqlx::query("UPDATE app.service_requests SET requester=$3 WHERE tenant_id=$1 AND created_by=$2 AND kind IS NOT NULL")
        .bind(tid).bind(uid).bind(&anon_label).execute(&mut *tx).await.map_err(ise)?;
    for ident in old_name.iter().map(|n| n.as_str()).chain([old_email.as_str()]) {
        sqlx::query("UPDATE app.work_orders SET instructions=replace(instructions, 'Segnalato da '||$2||' durante ', 'Segnalato da '||$3||' durante ')
                     WHERE tenant_id=$1 AND origin='richiesta' AND strpos(coalesce(instructions,''), 'Segnalato da '||$2||' durante ')>0")
            .bind(tid).bind(ident).bind(&anon_label).execute(&mut *tx).await.map_err(ise)?;
    }
    // email/telefono in chiaro in audit, log di consegna e comandi: sostituiti
    let mut idents: Vec<String> = vec![old_email.clone()];
    if let Some(p) = old_phone.clone().filter(|p| !p.is_empty()) { idents.push(p); }
    for ident in &idents {
        // AC-06: si sostituiscono solo valori ESATTI (l'autore, o una stringa JSON del dettaglio uguale
        // all'email/telefono), mai sottostringhe: «mario@acme.it» non tocca più «anna.mario@acme.it».
        // L'autore «superadmin:X come <email>» (impersonazione) perde solo la parte della persona.
        sqlx::query("UPDATE app.audit_log SET
                       actor = CASE WHEN actor=$2 THEN $3
                                    WHEN actor LIKE 'superadmin:% come ' || $2 AND right(actor, length($2)+6) = ' come ' || $2
                                      THEN left(actor, length(actor)-length($2)) || $3
                                    ELSE actor END,
                       detail = app.yw_jsonb_replace_exact(detail, $2, $3)
                     WHERE tenant_id=$1 AND (actor=$2 OR right(actor, length($2)+6) = ' come ' || $2
                           OR jsonb_path_exists(detail, '$.** ? (@ == $v)', jsonb_build_object('v', $2::text)))")
            .bind(tid).bind(ident).bind(&anon_label).execute(&mut *tx).await.map_err(ise)?;
        sqlx::query("UPDATE app.esc_delivery_log SET to_value=$3 WHERE tenant_id=$1 AND to_value=$2")
            .bind(tid).bind(ident).bind(&anon_label).execute(&mut *tx).await.map_err(ise)?;
        sqlx::query("UPDATE app.device_commands SET actor=$3 WHERE tenant_id=$1 AND actor=$2")
            .bind(tid).bind(ident).bind(&anon_label).execute(&mut *tx).await.map_err(ise)?;
        // IO-39 (revisione D2): chi ha preso in carico o chiuso un alert IoT, e la sua cronologia
        sqlx::query("UPDATE app.iot_alert_events SET actor=$3 WHERE tenant_id=$1 AND actor=$2")
            .bind(tid).bind(ident).bind(&anon_label).execute(&mut *tx).await.map_err(ise)?;
        sqlx::query("UPDATE app.iot_alerts SET ack_by = CASE WHEN ack_by=$2 THEN $3 ELSE ack_by END,
                       closed_by = CASE WHEN closed_by=$2 THEN $3 ELSE closed_by END
                     WHERE tenant_id=$1 AND (ack_by=$2 OR closed_by=$2)")
            .bind(tid).bind(ident).bind(&anon_label).execute(&mut *tx).await.map_err(ise)?;
    }
    sqlx::query("DELETE FROM app.sessions WHERE user_id=$1 AND tenant_id=$2").bind(uid).bind(tid).execute(&mut *tx).await.map_err(ise)?;
    // AC-06 (revisione D4): impronte con chiave della vecchia email e del vecchio telefono (mai il
    // valore in chiaro). Scritte nella riga gdpr_anonymize, che entra nella catena e non si modifica:
    // la verifica ammette nelle righe anonimizzate SOLO la sostituzione impronta -> etichetta.
    let mut fps: Vec<String> = vec![];
    for ident in &idents {
        let f: String = sqlx::query_scalar("SELECT app.yw_audit_fp($1)").bind(ident).fetch_one(&mut *tx).await.map_err(ise)?;
        fps.push(f);
    }
    tx.commit().await.map_err(ise)?;
    audit(&st, tid, &s.email, "gdpr_anonymize", json!({"user":uid,"routing_rimosso":true,"fp":fps})).await;
    Ok(Json(json!({"ok":true,"anonymized_email":anon_email})))
}

/// Costruisce la clausola WHERE (dopo `tenant_id=$1`) dai filtri della query e i relativi bind
/// (stringhe, legate in ordine a partire da $2). Filtri: action (esatto), actor (sottostringa),
/// q (testo libero su attore/azione/dettaglio), since/until (ISO, su `at`).
fn audit_filters(q: &std::collections::HashMap<String,String>) -> (String, Vec<String>) {
    let mut conds: Vec<String> = Vec::new();
    let mut binds: Vec<String> = Vec::new();
    let mut p = 2;
    let get = |k: &str| q.get(k).map(|v| v.trim().to_string()).filter(|v| !v.is_empty());
    if let Some(a) = get("action") { conds.push(format!("action=${p}")); binds.push(a); p+=1; }
    if let Some(a) = get("actor")  { conds.push(format!("actor ILIKE ${p}")); binds.push(format!("%{a}%")); p+=1; }
    if let Some(t) = get("q")      { conds.push(format!("(actor ILIKE ${p} OR action ILIKE ${p} OR detail::text ILIKE ${p})")); binds.push(format!("%{t}%")); p+=1; }
    if let Some(d) = get("since")  { conds.push(format!("at >= ${p}::timestamptz")); binds.push(d); p+=1; }
    if let Some(d) = get("until")  { conds.push(format!("at <= ${p}::timestamptz")); binds.push(d); p+=1; }
    let where_extra = if conds.is_empty() { String::new() } else { format!(" AND {}", conds.join(" AND ")) };
    (where_extra, binds)
}

/// Viewer del registro attività (audit log) del tenant. Capability `audit.view`.
/// Filtri: action/actor/q/since/until; paginazione limit (1..500, def 100) + offset.
/// Ritorna righe pagina, total (righe totali col filtro), elenco azioni distinte, limit/offset.
pub async fn audit_log_list(State(st): State<AppState>, h: HeaderMap,
    axum::extract::Query(q): axum::extract::Query<std::collections::HashMap<String,String>>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "audit.view")?;
    let tid = s.tenant_id.unwrap();
    let limit: i64 = q.get("limit").and_then(|v| v.parse().ok()).unwrap_or(100).clamp(1, 500);
    let offset: i64 = q.get("offset").and_then(|v| v.parse().ok()).unwrap_or(0).max(0);
    let (where_extra, binds) = audit_filters(&q);
    // pagina
    let sql = format!("SELECT id,at,actor,action,detail FROM app.audit_log WHERE tenant_id=$1{where_extra} ORDER BY at DESC LIMIT {limit} OFFSET {offset}");
    let mut qy = sqlx::query(&sql).bind(tid);
    for b in &binds { qy = qy.bind(b.clone()); }
    let rows = qy.fetch_all(&st.owner_pool).await.map_err(ise)?;
    let items: Vec<Value> = rows.iter().map(|r| json!({
        "id": r.get::<Uuid,_>("id"),
        "at": r.get::<chrono::DateTime<chrono::Utc>,_>("at"),
        "actor": r.get::<String,_>("actor"),
        "action": r.get::<String,_>("action"),
        "detail": r.try_get::<Option<Value>,_>("detail").ok().flatten(),
    })).collect();
    // totale col filtro (per la paginazione)
    let csql = format!("SELECT count(*) FROM app.audit_log WHERE tenant_id=$1{where_extra}");
    let mut cq = sqlx::query_scalar::<_,i64>(&csql).bind(tid);
    for b in &binds { cq = cq.bind(b.clone()); }
    let total: i64 = cq.fetch_one(&st.owner_pool).await.unwrap_or(0);
    let acts = sqlx::query("SELECT DISTINCT action FROM app.audit_log WHERE tenant_id=$1 ORDER BY action")
        .bind(tid).fetch_all(&st.owner_pool).await.ok().unwrap_or_default();
    let actions: Vec<String> = acts.iter().map(|r| r.get::<String,_>("action")).collect();
    Ok(Json(json!({"rows": items, "actions": actions, "count": items.len(), "total": total, "limit": limit, "offset": offset})))
}

/// Export CSV del registro attività con gli stessi filtri del viewer (senza paginazione, max 50000).
pub async fn audit_log_export(State(st): State<AppState>, h: HeaderMap,
    axum::extract::Query(q): axum::extract::Query<std::collections::HashMap<String,String>>) -> Result<Response,(StatusCode,String)> {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "audit.view")?;
    let tid = s.tenant_id.unwrap();
    let (where_extra, binds) = audit_filters(&q);
    let sql = format!("SELECT at,actor,action,detail FROM app.audit_log WHERE tenant_id=$1{where_extra} ORDER BY at DESC LIMIT 50000");
    let mut qy = sqlx::query(&sql).bind(tid);
    for b in &binds { qy = qy.bind(b.clone()); }
    let rows = qy.fetch_all(&st.owner_pool).await.map_err(ise)?;
    // CSV RFC4180: racchiude ogni campo tra virgolette, raddoppia le virgolette interne.
    let csv_field = |v: &str| format!("\"{}\"", v.replace('"', "\"\""));
    let mut out = String::from("quando,attore,azione,dettaglio\n");
    for r in &rows {
        let at = r.get::<chrono::DateTime<chrono::Utc>,_>("at").to_rfc3339();
        let actor = r.get::<String,_>("actor");
        let action = r.get::<String,_>("action");
        let detail = r.try_get::<Option<Value>,_>("detail").ok().flatten().map(|v| v.to_string()).unwrap_or_default();
        out.push_str(&format!("{},{},{},{}\n", csv_field(&at), csv_field(&actor), csv_field(&action), csv_field(&detail)));
    }
    audit(&st, tid, &s.email, "audit_export", json!({"rows": rows.len()})).await;
    Ok(([(axum::http::header::CONTENT_TYPE, "text/csv; charset=utf-8"),
         (axum::http::header::CONTENT_DISPOSITION, "attachment; filename=\"audit-log.csv\"")], out).into_response())
}

/// Filtri condivisi tra elenco GDPR utenti e relativo export CSV.
/// q→email ILIKE; role→esatto; status→active (anonymized_at NULL) / anonymized (NOT NULL).
/// Parametri posizionali da $2 (il $1 è sempre tenant_id).
fn gdpr_user_filters(q: &std::collections::HashMap<String,String>) -> (String, Vec<String>) {
    let mut conds: Vec<String> = Vec::new();
    let mut binds: Vec<String> = Vec::new();
    let mut p = 2;
    let get = |k: &str| q.get(k).map(|v| v.trim().to_string()).filter(|v| !v.is_empty());
    if let Some(t) = get("q")    { conds.push(format!("email ILIKE ${p}")); binds.push(format!("%{t}%")); p+=1; }
    if let Some(r) = get("role") { conds.push(format!("role=${p}")); binds.push(r); p+=1; }
    match get("status").as_deref() {
        Some("active")     => conds.push("anonymized_at IS NULL".into()),
        Some("anonymized") => conds.push("anonymized_at IS NOT NULL".into()),
        _ => {}
    }
    let where_extra = if conds.is_empty() { String::new() } else { format!(" AND {}", conds.join(" AND ")) };
    (where_extra, binds)
}

/// Elenco GDPR utenti del tenant con ricerca/filtri + paginazione. Capability `gdpr.manage`.
/// Filtri: q (email), role, status (active/anonymized); limit (1..500, def 100) + offset.
/// Ritorna righe pagina, total (col filtro), elenco ruoli distinti, limit/offset.
pub async fn gdpr_users_list(State(st): State<AppState>, h: HeaderMap,
    axum::extract::Query(q): axum::extract::Query<std::collections::HashMap<String,String>>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "gdpr.manage")?;
    let tid = s.tenant_id.unwrap();
    let limit: i64 = q.get("limit").and_then(|v| v.parse().ok()).unwrap_or(100).clamp(1, 500);
    let offset: i64 = q.get("offset").and_then(|v| v.parse().ok()).unwrap_or(0).max(0);
    let (where_extra, binds) = gdpr_user_filters(&q);
    let sql = format!("SELECT id,email,role,phone,created_at,anonymized_at FROM app.users WHERE tenant_id=$1{where_extra} ORDER BY role,email LIMIT {limit} OFFSET {offset}");
    let mut qy = sqlx::query(&sql).bind(tid);
    for b in &binds { qy = qy.bind(b.clone()); }
    let rows = qy.fetch_all(&st.owner_pool).await.map_err(ise)?;
    let items: Vec<Value> = rows.iter().map(|r| json!({
        "id": r.get::<Uuid,_>("id"), "email": r.get::<String,_>("email"), "role": r.get::<String,_>("role"),
        "phone": r.try_get::<Option<String>,_>("phone").ok().flatten(),
        "created_at": r.try_get::<Option<chrono::DateTime<chrono::Utc>>,_>("created_at").ok().flatten(),
        "anonymized_at": r.try_get::<Option<chrono::DateTime<chrono::Utc>>,_>("anonymized_at").ok().flatten(),
    })).collect();
    let csql = format!("SELECT count(*) FROM app.users WHERE tenant_id=$1{where_extra}");
    let mut cq = sqlx::query_scalar::<_,i64>(&csql).bind(tid);
    for b in &binds { cq = cq.bind(b.clone()); }
    let total: i64 = cq.fetch_one(&st.owner_pool).await.unwrap_or(0);
    let rls = sqlx::query("SELECT DISTINCT role FROM app.users WHERE tenant_id=$1 ORDER BY role")
        .bind(tid).fetch_all(&st.owner_pool).await.ok().unwrap_or_default();
    let roles: Vec<String> = rls.iter().map(|r| r.get::<String,_>("role")).collect();
    Ok(Json(json!({"rows": items, "roles": roles, "count": items.len(), "total": total, "limit": limit, "offset": offset})))
}

/// Export CSV dell'elenco GDPR utenti con gli stessi filtri (senza paginazione, max 50000).
pub async fn gdpr_users_export(State(st): State<AppState>, h: HeaderMap,
    axum::extract::Query(q): axum::extract::Query<std::collections::HashMap<String,String>>) -> Result<Response,(StatusCode,String)> {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "gdpr.manage")?;
    let tid = s.tenant_id.unwrap();
    let (where_extra, binds) = gdpr_user_filters(&q);
    let sql = format!("SELECT email,role,phone,created_at,anonymized_at FROM app.users WHERE tenant_id=$1{where_extra} ORDER BY role,email LIMIT 50000");
    let mut qy = sqlx::query(&sql).bind(tid);
    for b in &binds { qy = qy.bind(b.clone()); }
    let rows = qy.fetch_all(&st.owner_pool).await.map_err(ise)?;
    let csv_field = |v: &str| format!("\"{}\"", v.replace('"', "\"\""));
    let mut out = String::from("email,ruolo,telefono,creato,stato,anonimizzato_il\n");
    for r in &rows {
        let email = r.get::<String,_>("email");
        let role = r.get::<String,_>("role");
        let phone = r.try_get::<Option<String>,_>("phone").ok().flatten().unwrap_or_default();
        let created = r.try_get::<Option<chrono::DateTime<chrono::Utc>>,_>("created_at").ok().flatten().map(|v| v.to_rfc3339()).unwrap_or_default();
        let anon = r.try_get::<Option<chrono::DateTime<chrono::Utc>>,_>("anonymized_at").ok().flatten();
        let status = if anon.is_some() { "anonimizzato" } else { "attivo" };
        let anon_s = anon.map(|v| v.to_rfc3339()).unwrap_or_default();
        out.push_str(&format!("{},{},{},{},{},{}\n",
            csv_field(&email), csv_field(&role), csv_field(&phone), csv_field(&created), csv_field(status), csv_field(&anon_s)));
    }
    audit(&st, tid, &s.email, "gdpr_users_export", json!({"rows": rows.len()})).await;
    Ok(([(axum::http::header::CONTENT_TYPE, "text/csv; charset=utf-8"),
         (axum::http::header::CONTENT_DISPOSITION, "attachment; filename=\"gdpr-utenti.csv\"")], out).into_response())
}

/// Conservazione dei dati dell'azienda (Parametri «privacy.retention_days», Fase P 29/11/2026).
pub async fn gdpr_retention_info(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "gdpr.manage")?;
    let days = crate::settings::tenant_int(&st, s.tenant_id.unwrap(), "privacy.retention_days").await;
    Ok(Json(json!({
        "days": days,
        "enabled": days > 0,
        "audit_min_days": AUDIT_MIN_DAYS,
        "note": "Si cancellano, oltre il limite: gli allarmi chiusi, le segnalazioni dei dispositivi non collegate ad allarmi, le misure dei sensori IoT, gli alert IoT chiusi, i comandi ai dispositivi già conclusi e i report generati con l'AI. Il registro attività si conserva almeno 365 giorni. Si imposta in Parametri."
    })))
}

/// IO-28: applica subito la conservazione all'azienda (oltre al giro automatico ogni ora circa).
pub async fn gdpr_retention_run(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "gdpr.manage")?;
    let tid = s.tenant_id.unwrap();
    let days = crate::settings::tenant_int(&st, tid, "privacy.retention_days").await;
    if days <= 0 { return Err(err(StatusCode::BAD_REQUEST, "la conservazione è disattivata: impostala in Parametri")); }
    let n = purge_tenant(&st, tid, days).await;
    audit(&st, tid, &s.email, "gdpr_retention_run", json!({"days":days,"deleted":n})).await;
    Ok(Json(json!({"ok":true,"days":days,"deleted":n})))
}

/// Il registro attività non scende mai sotto un anno, qualunque sia la scelta dell'azienda:
/// è la traccia di chi ha fatto cosa (anche di chi ha cambiato la conservazione).
pub const AUDIT_MIN_DAYS: i64 = 365;

/// #7 Ritenzione: purga dei dati vecchi, PER AZIENDA, secondo il suo parametro (0 = mai).
/// Conservativa: incidenti CHIUSI + eventi non referenziati oltre N giorni; audit oltre max(N, 365).
/// IO-28 (audit 30/11/2026): anche misure dei sensori IoT, alert IoT CHIUSI e comandi ai dispositivi
/// conclusi (mai quelli ancora in coda). Prima restavano per sempre.
pub async fn purge_retention(st: &AppState) {
    for (tid, days) in crate::settings::tenants_with_int(st, "privacy.retention_days").await {
        purge_tenant(st, tid, days).await;
    }
    purge_deleted_tenants_audit(st).await;
}

/// AC-23 (decisione PO 30/11/2026): il registro attività di un'azienda eliminata (che non ha FK verso
/// app.tenants e quindi non sparisce con l'eliminazione) resta per i giorni del parametro della
/// piattaforma «privacy.registro_azienda_eliminata_giorni», poi si cancella del tutto. Resta la sola
/// riga di stato della sua catena di integrità (impronte, nessun dato personale). Ritorna le aziende
/// trattate con le righe cancellate. Orologio di dominio (conservazione).
pub async fn purge_deleted_tenants_audit(st: &AppState) -> Vec<Value> {
    let days = crate::settings::platform_int("privacy.registro_azienda_eliminata_giorni");
    let now = st.clock.now();
    let cutoff = now - chrono::Duration::days(days);
    // azienda sparita senza passare da «Elimina» (per esempio rimossa a mano dal database): il periodo
    // di conservazione parte da quando la conservazione se ne accorge, mai «subito»
    let _ = sqlx::query("UPDATE app.audit_chain c SET tenant_deleted_at=$1, updated_at=now()
                          WHERE c.chain <> 'platform' AND c.tenant_deleted_at IS NULL AND c.purged_at IS NULL
                            AND NOT EXISTS (SELECT 1 FROM app.tenants t WHERE t.id::text = c.chain)")
        .bind(now).execute(&st.owner_pool).await;
    let chains: Vec<String> = sqlx::query_scalar(
        "SELECT c.chain FROM app.audit_chain c WHERE c.chain <> 'platform' AND c.purged_at IS NULL
            AND c.tenant_deleted_at IS NOT NULL AND c.tenant_deleted_at < $1
            AND NOT EXISTS (SELECT 1 FROM app.tenants t WHERE t.id::text = c.chain)")
        .bind(cutoff).fetch_all(&st.owner_pool).await.unwrap_or_default();
    let mut out = vec![];
    for c in chains {
        let n = async {
            let mut tx = st.owner_pool.begin().await?;
            sqlx::query("SELECT set_config('app.audit_maintenance','on',true)").execute(&mut *tx).await?;
            let n: i64 = sqlx::query_scalar("SELECT app.yw_audit_purge_chain($1)").bind(&c).fetch_one(&mut *tx).await?;
            tx.commit().await?;
            Ok::<i64, sqlx::Error>(n)
        }.await;
        if let Ok(n) = n {
            let _ = sqlx::query("INSERT INTO app.audit_log(tenant_id,actor,action,detail) VALUES(NULL,'sistema','audit_deleted_tenant_purged',$1)")
                .bind(json!({"tenant_id": c, "righe": n, "giorni": days})).execute(&st.owner_pool).await;
            tracing::info!("conservazione: registro attività dell'azienda eliminata {c} cancellato ({n} righe, oltre {days} giorni)");
            out.push(json!({"tenant_id": c, "rows": n}));
        }
    }
    out
}

/// Conservazione di una sola azienda. Ritorna quante righe sono state cancellate, per tabella.
pub async fn purge_tenant(st: &AppState, tid: Uuid, days: i64) -> Value {
    let cutoff = st.clock.now() - chrono::Duration::days(days);
    let audit_cutoff = st.clock.now() - chrono::Duration::days(days.max(AUDIT_MIN_DAYS));
    let del = |q: &'static str| { let st = st.clone(); async move {
        sqlx::query(q).bind(cutoff).bind(tid).execute(&st.owner_pool).await.map(|r| r.rows_affected()).unwrap_or(0) } };
    let _ = del("DELETE FROM app.incident_timeline WHERE incident_id IN (SELECT id FROM app.incidents WHERE tenant_id=$2 AND state='chiuso' AND closed_at < $1)").await;
    let n_inc = del("DELETE FROM app.incidents WHERE tenant_id=$2 AND state='chiuso' AND closed_at < $1").await;
    let n_ev = del("DELETE FROM app.events WHERE tenant_id=$2 AND received_ts < $1 AND id NOT IN (SELECT event_id FROM app.incidents WHERE tenant_id=$2 AND event_id IS NOT NULL)").await;
    let n_tel = del("DELETE FROM app.device_telemetry WHERE tenant_id=$2 AND ts < $1").await;
    let n_al = del("DELETE FROM app.iot_alerts WHERE tenant_id=$2 AND state='chiuso' AND closed_at < $1").await;
    let n_cmd = del("DELETE FROM app.iot_commands WHERE tenant_id=$2 AND status<>'pending' AND created_at < $1").await;
    // AI-11 (audit 30/11/2026): report AI, proposte dell'agente e registro dei consumi AI
    let n_ai = del("DELETE FROM app.ai_reports WHERE tenant_id=$2 AND created_at < $1").await;
    let _ = del("DELETE FROM app.ai_agent_pending WHERE tenant_id=$2 AND created_at < $1").await;
    let _ = del("DELETE FROM app.ai_usage WHERE tenant_id=$2 AND at < $1").await;
    // lotto 2 AI: passaggi di consegne della Centrale (contengono nomi e allarmi del turno)
    let _ = del("DELETE FROM app.centrale_handovers WHERE tenant_id=$2 AND created_at < $1").await;
    // AC-06: registro in sola aggiunta; la conservazione è l'altra operazione ammessa (transazione dichiarata).
    // Catena di hash (lotto D4): si cancella solo l'inizio della catena e se ne registra l'ancora.
    let n_aud = async {
        let mut tx = st.owner_pool.begin().await?;
        sqlx::query("SELECT set_config('app.audit_maintenance','on',true)").execute(&mut *tx).await?;
        let n: i64 = sqlx::query_scalar("SELECT app.yw_audit_prune($1, $2)").bind(tid.to_string()).bind(audit_cutoff)
            .fetch_one(&mut *tx).await?;
        tx.commit().await?;
        Ok::<u64, sqlx::Error>(n.max(0) as u64)
    }.await.unwrap_or(0);
    if n_inc + n_ev + n_tel + n_al + n_cmd > 0 {
        tracing::info!("conservazione: azienda {tid}, oltre {days} giorni cancellati {n_inc} allarmi chiusi, {n_ev} segnalazioni, {n_tel} misure, {n_al} alert IoT chiusi, {n_cmd} comandi conclusi");
    }
    json!({"incidents":n_inc,"events":n_ev,"telemetry":n_tel,"iot_alerts":n_al,"iot_commands":n_cmd,"ai_reports":n_ai,"audit":n_aud})
}

/// Lotto 3 AI (01/12/2026): export GDPR dei rapporti post-incidente. Solo ciò che riguarda la persona: i
/// rapporti che ha firmato (allarme, versione, data, le sezioni in parole che ha convalidato) e, negli altri, il
/// solo ruolo che ha avuto nell'allarme (lavoratore, ha preso in carico, …); mai i dati degli altri colleghi.
pub(crate) async fn report_export(st: &AppState, tid: Uuid, uid: Uuid) -> Value {
    let rows = sqlx::query("SELECT id, incident_id, version, signed_at, signed_by, sections, facts->'persone_coinvolte' AS pp, facts->'fonti' AS fonti
          FROM app.incident_reports WHERE tenant_id=$1 AND (signed_by=$2 OR strpos(facts::text, $3) > 0) ORDER BY signed_at DESC LIMIT 1000")
        .bind(tid).bind(uid).bind(uid.to_string()).fetch_all(&st.owner_pool).await.unwrap_or_default();
    let me = json!(uid.to_string());
    let mut out = vec![];
    for r in rows {
        let signed = r.try_get::<Option<Uuid>,_>("signed_by").ok().flatten() == Some(uid);
        // il riferimento P… della persona (fonti salvate con l'id) e il suo ruolo nell'allarme
        let fonti: Value = r.try_get("fonti").unwrap_or(Value::Null);
        let rf = fonti.as_array().and_then(|a| a.iter().find(|s| s["id"] == me).map(|s| s["ref"].clone()));
        let ruolo = rf.and_then(|rf| r.try_get::<Value,_>("pp").ok().and_then(|pp| pp.as_array().and_then(|a| a.iter().find(|p| p["rif"] == rf).map(|p| p["ruolo_nell_allarme"].clone()))));
        if !signed && ruolo.is_none() { continue; }
        out.push(json!({"rapporto": r.get::<Uuid,_>("id"), "allarme": r.get::<Uuid,_>("incident_id"), "versione": r.get::<i32,_>("version"),
            "firmato_il": r.get::<chrono::DateTime<chrono::Utc>,_>("signed_at"), "firmato_dalla_persona": signed, "ruolo_nell_allarme": ruolo,
            "sezioni_convalidate": if signed { r.try_get::<Value,_>("sections").ok() } else { None }}));
    }
    json!(out)
}

/// Revisione lotto 2 AI (01/12/2026): export GDPR delle consegne della Centrale. Solo ciò che riguarda la
/// persona, mai i dati degli altri: le consegne che ha scritto (periodo, data e le sue note per il turno
/// dopo; la bozza e gli elenchi riguardano l'azienda e gli altri colleghi) e, in tutte le consegne, le sole
/// voci in cui compare (come lavoratore, chi ha in carico un allarme, numero in STOP, reperibile, autore di
/// una nota di passaggio turno). Nelle consegne le persone sono salvate come id.
pub(crate) async fn handover_export(st: &AppState, tid: Uuid, uid: Uuid) -> Value {
    let rows = sqlx::query("SELECT id, period_from, period_to, created_at, author_id, notes, data FROM app.centrale_handovers
          WHERE tenant_id=$1 AND (author_id=$2 OR strpos(data::text, $3) > 0) ORDER BY created_at DESC LIMIT 1000")
        .bind(tid).bind(uid).bind(uid.to_string()).fetch_all(&st.owner_pool).await.unwrap_or_default();
    let me = json!(uid.to_string());
    let mut out = vec![];
    for r in rows {
        let d: Value = r.try_get("data").unwrap_or(Value::Null);
        let mut voci = vec![];
        for (k, what) in [("open", "allarme aperto"), ("in_charge", "allarme preso in carico"), ("closed", "allarme chiuso"), ("checkins", "check-in scaduto")] {
            for x in d[k].as_array().cloned().unwrap_or_default() {
                if x["worker_id"] == me { voci.push(json!({"voce": what, "ruolo": "lavoratore", "tipo": x["etype"], "aperto_il": x["opened_at"], "scadenza": x["due_at"], "esito": x["outcome"]})); }
                if x["by_id"] == me { voci.push(json!({"voce": what, "ruolo": "in carico a questa persona", "tipo": x["etype"], "aperto_il": x["opened_at"]})); }
            }
        }
        for x in d["stop"].as_array().cloned().unwrap_or_default() { if x["user_id"] == me { voci.push(json!({"voce": "numero in STOP", "telefono": x["phone"]})); } }
        for g in d["oncall"].as_array().cloned().unwrap_or_default() {
            if g["now_ids"].as_array().is_some_and(|a| a.contains(&me)) { voci.push(json!({"voce": "reperibile adesso", "gruppo": g["group"]})); }
            if g["next"]["ids"].as_array().is_some_and(|a| a.contains(&me)) { voci.push(json!({"voce": "reperibile al prossimo cambio", "gruppo": g["group"], "dalle": g["next"]["from"]})); }
        }
        for n in d["handoff_notes"].as_array().cloned().unwrap_or_default() {
            if n["author_id"] == me { voci.push(json!({"voce": "nota di passaggio turno scritta dalla persona", "gruppo": n["group"], "testo": n["body"], "quando": n["at"]})); }
        }
        let author = r.try_get::<Option<Uuid>,_>("author_id").ok().flatten() == Some(uid);
        if !author && voci.is_empty() { continue; }
        out.push(json!({"consegne": r.get::<Uuid,_>("id"), "periodo_dal": r.get::<chrono::DateTime<chrono::Utc>,_>("period_from"),
            "periodo_al": r.get::<chrono::DateTime<chrono::Utc>,_>("period_to"), "salvate_il": r.get::<chrono::DateTime<chrono::Utc>,_>("created_at"),
            "scritte_dalla_persona": author, "note_per_il_turno_dopo": if author { r.try_get::<Option<String>,_>("notes").ok().flatten() } else { None },
            "voci_che_la_riguardano": voci}));
    }
    json!(out)
}
