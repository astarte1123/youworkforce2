mod state; mod clock; mod auth; mod db; mod worker; mod api;
mod superadmin;
mod devices;
mod iot;
mod field;
mod ai;
mod ai_centrale; // lotto 2 AI «Centrale»: suggerimento di smistamento, sintesi arricchita, passaggio di consegne
mod ai_documenti; // lotto 3 AI «Documenti»: rapporto post-incidente, report per ambito
mod ai_strumenti; // lotto 4 AI «Strumenti dell'agente»: strumenti di sola lettura, assistente sopra l'agente, memoria breve
mod ai_campo; // lotto 5 AI «Campo»: intervento da testo o email, nota di lavoro strutturata, mancati infortuni
mod oncall; mod crypto;
#[allow(dead_code)] mod escalation; // calcolo dei gradini di escalation (libreria pura, testata)
mod delivery; // canali di consegna nativi dell'escalation (SMS/voce/email, sink di prova)
mod modules; // #3 FASE 1: registry manifest moduli (dipendenze + metadata)
mod teltonika; // edge nativo Teltonika Codec8/8E su TCP
mod track; // report di tracciamento nativi (percorsi, soste, riepilogo) dallo storico posizioni
mod mqtt; // broker MQTT nativo (IoT): ingest telemetria + downlink comandi su TCP 1883
mod dashboard; // servizio core: dashboard unica configurabile (widget + layout per-tenant)
mod privacy; // servizio core: GDPR, elenco utenti, ritenzione, registro attività (audit)
mod groups; // servizio core: gruppi di persone condivisi (CRUD + membri)
mod metno; // Fase 4b: previsioni da MET Norway (fonte scelta per tenant, unica connessione esterna oltre all'AI)
mod field_changes; // app dell'operaio M3: cambi di programma (registro, «Ho visto», console, notifica)
mod field_issues; // app dell'operaio M2: segnalazioni dal campo (problema / lavoro extra) e foto delle richieste
mod myday; // app dell'operaio: «la mia giornata» (interventi in ordine, squadra, mezzi, meteo, giro)
mod autentika; // login con Autentika (IdP OIDC di YouCo), affiancato al login con password
mod pilot; // Fase 6: pilota della pianificazione automatica (squadre, settimane, misure, decisione)
mod planning; // Fase 5: pianificazione automatica (contratto dati, motore di base nativo, validazione, bozza da applicare)
mod weather; // Fase 4: meteo operativo (zone, previsioni scritte da Youco via chiave, avvisi sugli interventi)
mod analytics; // Fase 3: durate reali, stima dallo storico, precisione, ricorrenze, extra, piano contro realtà
mod integrations; // Fase 2: chiavi di integrazione (ERP, software turni, Youco/MCP), codici esterni, import CSV, elenco modifiche
mod constraints; // Fase 1 Lavoro sul campo: tipi di attività, mezzi e prenotazioni, scadenziario, vincoli dell'intervento
mod catalogs; // cataloghi di prodotto nel DB gestiti dal superadmin: tipi di evento (SL-15), pacchetti (SA-10)
mod sites; // servizio core: sedi e asset/mezzi condivisi
mod iam; // servizio core: permessi (capability) e ruoli personalizzati
mod users; // servizio core: identità/utenti (CRUD anagrafica + ACL sedi); login/sessione restano in api.rs
mod teams; // App operaio M4: modalità delle squadre, chi guida (caposquadra/vice), rifiuti a chi non guida
mod settings; // Fase P collaudo: parametri di funzionamento da UI (azienda + piattaforma), registro unico
mod webpush; // SL-13: notifica push del «Stai bene?» (eccezione approvata alla regola self-contained)
mod compliance; // sigillo «Privacy e sicurezza verificate»: controlli automatici, codici di verifica dei documenti, esito dei backup
mod scheduling; // motore regole/validazione pianificazione (puro, riusabile): turni oggi, poi reperibilità/ordini/giri

use std::sync::Arc;
use axum::{routing::{get, post, delete}, Router, Json};
use serde_json::json;
use sqlx::postgres::PgPoolOptions;
use tokio::sync::broadcast;
use uuid::Uuid;
use sqlx::Row;
use state::{AppState, TenantEvent};

/// Ricifra con la chiave ATTIVA ogni segreto in un altro formato (chiaro, v1/v2 della vecchia
/// YW_SECRET_KEY, v3 di una chiave precedente). Idempotente. Le colonne sono quelle
/// dell'inventario unico `crypto::SECRET_COLUMNS` (bug 01/12/2026: prima mancavano VAPID,
/// segreto del client Autentika e id_token delle sessioni, che restavano con la chiave vecchia).
/// Usata da API (sblocco, rotazione) e dalla sincronizzazione di ogni minuto.
pub async fn crypto_migrate_hook(st: &AppState) -> Result<(), String> { crypto_migrate(st).await.map_err(|e| e.to_string()) }
pub async fn crypto_migrate(st: &AppState) -> anyhow::Result<()> {
    let Some(kid) = st.secrets.active_id() else { return Ok(()) };
    if !st.secrets.enabled() { return Ok(()); }
    let prefix = format!("enc:v3:{kid}:%");
    // manutenzione di sistema su tutte le righe (tutte le aziende): l'SQL viene SOLO dalle costanti
    // dell'inventario, i valori sono parametri
    for c in crate::crypto::SECRET_COLUMNS {
        let rows = sqlx::query(&c.select_to_migrate_sql()).bind(&prefix).fetch_all(&st.owner_pool).await?;
        let mut unreadable = 0usize;
        for r in rows {
            let (k, old): (String, String) = (r.get("k"), r.get("v"));
            let plain = st.secrets.decrypt(&old);
            if plain.starts_with("enc:") { unreadable += 1; continue; }
            // segreto: inventario (ricifra le colonne di crypto::SECRET_COLUMNS)
            let Ok(enc) = st.secrets.encrypt(&plain) else { continue };
            // confronto-e-scambio: se nel frattempo è stato salvato un valore nuovo, non lo si sovrascrive
            sqlx::query(&c.update_cas_sql()).bind(&k).bind(enc).bind(&old).execute(&st.owner_pool).await?;
        }
        // avviso solo quando il numero cambia (la sincronizzazione gira ogni minuto)
        static LAST: std::sync::Mutex<Vec<(&'static str, &'static str, usize)>> = std::sync::Mutex::new(Vec::new());
        { let mut last = LAST.lock().unwrap();
        let prev = last.iter().position(|x| x.0 == c.table && x.1 == c.col);
        if prev.map(|i| last[i].2) != Some(unreadable) {
            if unreadable > 0 { tracing::warn!("{unreadable} segreti in app.{}.{} ({}) non decifrabili: lasciati come sono", c.table, c.col, c.label); }
            match prev { Some(i) => last[i].2 = unreadable, None => last.push((c.table, c.col, unreadable)) }
        } }
    }
    Ok(())
}

fn env(k: &str, d: &str) -> String { std::env::var(k).unwrap_or_else(|_| d.to_string()) }

// Sub-router IoT (telemetria/attributi/comandi/blueprint/monitor/alert): estratto dal router
// principale per contenere la profondità di codegen del tipo Router (evita lo stack-overflow di rustc).
fn iot_routes() -> Router<AppState> {
    Router::new()
        .route("/api/ingress/telemetry", post(api::ingest_telemetry))
        .route("/api/iot/devices/:id/telemetry", get(api::iot_telemetry_series))
        .route("/api/iot/devices/:id/telemetry/latest", get(api::iot_telemetry_latest))
        .route("/api/iot/devices/:id/attributes", get(api::iot_attributes_get).post(api::iot_attributes_set))
        .route("/api/iot/devices/:id/command", post(api::iot_command_post))
        .route("/api/iot/devices/:id/commands", get(api::iot_commands_list))
        .route("/api/iot/metrics", get(api::iot_metrics_list))
        .route("/api/iot/devices/:id/map", get(api::device_map_get).put(api::device_map_set))
        .route("/api/iot/blueprints", get(api::iot_blueprints_list))
        .route("/api/iot/activate", post(api::iot_activate))
        .route("/api/iot/monitor", get(api::iot_monitor))
        .route("/api/iot/alerts", get(api::iot_alerts_list))
        .route("/api/iot/alerts/summary", get(api::iot_alerts_summary))
        .route("/api/iot/alerts/:id/ack", post(api::iot_alert_ack))
        .route("/api/iot/alerts/:id/close", post(api::iot_alert_close))
        .route("/api/ingress/lorawan", post(api::ingest_lorawan))
        .route("/api/ingress/pull", get(api::iot_device_pull))
        .route("/api/ingress/ack", post(api::iot_device_ack)) // IO-33: conferma dei comandi ricevuti
}
// Sub-router superadmin: estratto per contenere la profondità di codegen del tipo Router
// (evita lo STATUS_STACK_BUFFER_OVERRUN di rustc quando la catena principale cresce).
fn superadmin_routes() -> Router<AppState> {
    Router::new()
        .route("/api/superadmin/login", post(api::superadmin_login))
        .route("/api/superadmin/mfa", get(api::super_mfa_status))
        .route("/api/superadmin/mfa/setup", post(api::super_mfa_setup))
        .route("/api/superadmin/mfa/enable", post(api::super_mfa_enable))
        .route("/api/superadmin/admins", get(api::super_admins_list).post(api::super_admins_create))
        .route("/api/superadmin/admins/:id", post(api::super_admins_update))
        .route("/api/superadmin/password", post(api::super_own_password))
        .route("/api/superadmin/tenants", post(api::create_tenant).get(api::list_tenants))
        .route("/api/superadmin/tenants/:id/status", post(api::set_tenant_status))
        .route("/api/superadmin/tenants/:id/suspension-impact", get(api::tenant_suspension_impact)) // SL-11
        .route("/api/superadmin/tenants/:id", axum::routing::delete(api::delete_tenant))
        .route("/api/superadmin/tenants/:id/modules", post(api::set_module).get(api::super_list_modules))
        .route("/api/superadmin/tenants/:id/ai", get(api::super_get_ai).post(api::super_set_ai))
        .route("/api/superadmin/tenants/:id/autentika", get(api::super_get_autentika).post(api::super_set_autentika))
        .route("/api/superadmin/tenants/:id/autentika/verify", post(api::super_verify_autentika))
        .route("/api/superadmin/tenants/:id/ai/verify", post(api::ai_verify))
        .route("/api/superadmin/plans", get(api::super_plans_list).post(api::super_plan_create))
        .route("/api/superadmin/plans/:code", axum::routing::put(api::super_plan_update).delete(api::super_plan_delete))
        .route("/api/superadmin/modules-catalog", get(api::super_modules_catalog))
        .route("/api/superadmin/event-types", get(api::super_event_types))
        .route("/api/superadmin/event-types/:code", axum::routing::put(api::super_event_type_set))
        .route("/api/superadmin/system", get(api::super_system))
        .route("/api/superadmin/seal", get(compliance::super_seal))
        .route("/api/superadmin/seal/backup-key", post(compliance::super_backup_key))
        .route("/api/superadmin/version", get(compliance::super_version))
        .route("/api/superadmin/system/alerts", get(api::super_system_alerts))
        .route("/api/superadmin/secrets", get(api::super_secrets_get))
        .route("/api/superadmin/secrets/recovery", post(api::super_secrets_recovery))
        .route("/api/superadmin/secrets/unlock", post(api::super_secrets_unlock))
        .route("/api/superadmin/secrets/rotate", post(api::super_secrets_rotate))
        .route("/api/superadmin/secrets/reset", post(api::super_secrets_reset))
        .route("/api/superadmin/channels", get(api::super_channels_get).post(api::super_channels_set))
        .route("/api/superadmin/device-attempts", get(api::super_device_attempts))
        .route("/api/superadmin/audit-chain/verify", get(api::audit_chain_verify)) // AC-06
        .route("/api/superadmin/audit-retention/deleted-tenants", post(api::audit_deleted_retention_run)) // AC-23
        .route("/api/superadmin/params", get(settings::platform_settings_get).post(settings::platform_settings_set))
        .route("/api/superadmin/system/settings", get(api::super_system_settings_get).post(api::super_system_settings_set))
        .route("/api/superadmin/scenarios", get(api::super_scenarios_list))
        .route("/api/superadmin/scenario-catalog", post(api::super_scenario_create))
        .route("/api/superadmin/scenario-catalog/:code", get(api::super_scenario_get).post(api::super_scenario_update).delete(api::super_scenario_delete))
        .route("/api/superadmin/tenants/:id/scenarios", get(api::super_tenant_scenarios).post(api::super_apply_scenario))
        .route("/api/superadmin/tenants/:id/scenarios/bulk", post(api::super_bulk_scenarios))
        .route("/api/superadmin/tenants/:id/map-visibility", get(api::super_map_visibility_get).post(api::super_map_visibility_set))
        .route("/api/superadmin/tenants/:id/scenarios/:code", axum::routing::delete(api::super_remove_scenario))
        .route("/api/superadmin/tenants/:id/scenarios/:code/demo", post(api::super_scenario_demo))
        .route("/api/superadmin/tenants/:id/scenarios/:code/impact", get(api::super_scenario_impact)) // IO-40
        .route("/api/superadmin/tenants/:id/tools", get(api::super_list_tools).post(api::super_set_tool))
        .route("/api/superadmin/tenants/:id/admin", post(api::super_set_tenant_admin))
        .route("/api/superadmin/tenants/:id/logo", get(api::super_get_logo).post(api::super_set_logo).delete(api::super_del_logo))
        .route("/api/superadmin/tenants/:id/impersonate", post(api::super_impersonate))
}
// Sub-router aggregato (GDPR, dashboard, escalation, safety, …): estratto per contenere la
// profondità di codegen del tipo Router (evita lo stack-overflow di rustc).
fn extra_routes() -> Router<AppState> {
    Router::new()
        // #7 GDPR
        .route("/api/gdpr/export/:uid", get(privacy::gdpr_export))
        .route("/api/devices/:id/scenario", post(api::device_scenario_set))
        .route("/api/delivery-status", get(api::delivery_status_get))
        .route("/api/_test/stale-open-watchdog", post(api::test_stale_open_watchdog))
        // CA-8/CA-14: correzione dei consuntivi
        .route("/api/timesheets/:id/lines/:lid", post(api::update_line).delete(api::delete_line))
        .route("/api/timesheets/:id/lines/:lid/rate", post(api::set_line_rate))
        .route("/api/timesheets/:id/expenses/:eid", post(api::update_expense).delete(api::delete_expense))
        .route("/api/worker/heartbeat", post(api::worker_heartbeat))
        .route("/api/gdpr/anonymize/:uid", post(privacy::gdpr_anonymize))
        .route("/api/dashboard/layout", get(dashboard::dashboard_layout_get).put(dashboard::dashboard_layout_set))
        .route("/api/settings/params", get(settings::tenant_settings_get).post(settings::tenant_settings_set))
        .route("/api/gdpr/retention", get(privacy::gdpr_retention_info))
        .route("/api/gdpr/retention/run", post(privacy::gdpr_retention_run)) // IO-28: applica adesso
        .route("/api/gdpr/users", get(privacy::gdpr_users_list))
        .route("/api/gdpr/users/export", get(privacy::gdpr_users_export))
        .route("/api/audit-log", get(privacy::audit_log_list))
        .route("/api/audit-log/export", get(privacy::audit_log_export))
        // #4 escalation nativo FASE 2 (consegna in ombra verso sink di prova): report + trigger
        .route("/api/escalation/delivery", get(api::escalation_delivery_report))
        .route("/api/escalation/delivery/run", post(api::escalation_delivery_run))
        // Worker Safety: trigger di sicurezza (vista+config aggregata) — tenant_admin
        .route("/api/safety/triggers", get(api::safety_triggers_get).post(api::safety_triggers_set))
        // Fase C: profili di protezione (worker+device+trigger+policy escalation in un record)
        .route("/api/safety/profiles", get(api::protection_profiles_list).post(api::protection_profile_create))
        .route("/api/safety/profiles/:id", axum::routing::put(api::protection_profile_update).delete(api::protection_profile_delete))
        .route("/api/safety/profiles/:id/members", post(api::protection_profile_member_add))
        .route("/api/safety/profiles/:id/sources", post(api::profile_source_add))
        .route("/api/safety/profiles/:id/sources/:ug", axum::routing::delete(api::profile_source_del))
        .route("/api/safety/profiles/:id/members/:uid", axum::routing::delete(api::protection_profile_member_del))
        // FASE 3 cutover: lettura motore (admin) + set/rollback (superadmin)
        // ack inbound Twilio (firma validata; CSRF-exempt come /api/ingress/*)
        .route("/api/ingress/twilio/sms", post(api::twilio_ingress_sms))
        .route("/api/ingress/twilio/voice", post(api::twilio_ingress_voice))
        .route("/api/ingress/heartbeat/:token", post(api::ingest_heartbeat))
        .route("/api/ingress/email", post(api::ingest_email))
        .route("/api/heartbeat-monitors", get(api::heartbeat_list).post(api::heartbeat_create))
        .route("/api/heartbeat-monitors/:id", axum::routing::delete(api::heartbeat_del))
        .route("/api/email-inboxes", get(api::email_inbox_list).post(api::email_inbox_create))
        .route("/api/email-inboxes/:id", axum::routing::delete(api::email_inbox_del))
        .route("/api/oncall-now-native", get(api::oncall_now_native))
        // Lotto 2 AI «Centrale» (01/12/2026): suggerimento di smistamento (dispatch_hint) e passaggio di consegne
        .route("/api/incidents/:id/ai-triage", post(ai_centrale::incident_ai_triage))
        .route("/api/centrale/handover", get(ai_centrale::handover_get))
        .route("/api/centrale/handover/ai", post(ai_centrale::handover_ai))
        .route("/api/centrale/handovers", get(ai_centrale::handovers_list).post(ai_centrale::handover_save))
        .route("/api/centrale/handovers/:id", get(ai_centrale::handover_read))
        // Lotto 3 AI «Documenti» (01/12/2026): rapporto post-incidente (incident_report) e report per ambito
        .route("/api/incidents/:id/report", get(ai_documenti::incident_report_facts))
        .route("/api/incidents/:id/report/ai", post(ai_documenti::incident_report_ai))
        .route("/api/incidents/:id/reports", get(ai_documenti::incident_reports_list).post(ai_documenti::incident_report_save))
        .route("/api/ai/report-scopes", get(ai_documenti::report_scopes))
}

fn main() -> anyhow::Result<()> {
    // Runtime con stack worker grande: le fn async del motore escalation (runner, shifts) hanno
    // frame profondi; sotto carico concorrente il default tokio (2 MB) andava in stack-overflow.
    // Default YW 32 MB (era 16, marginale al picco di concorrenza: un worker sforava). Oltre allo
    // stack, i frame profondi sono ridotti con Box::pin sui leaf caldi (esc_dispatch) e con
    // l'esecuzione per-tenant su task dedicato nel ciclo di escalation (worker::escalation_loop).
    let stack = std::env::var("YW_WORKER_STACK_MB").ok().and_then(|s| s.parse::<usize>().ok()).unwrap_or(32);
    tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .thread_stack_size(stack * 1024 * 1024)
        .build()?
        .block_on(run())
}
async fn run() -> anyhow::Result<()> {
    tracing_subscriber::fmt().with_env_filter(
        tracing_subscriber::EnvFilter::try_from_default_env()
            .unwrap_or_else(|_| "info,sqlx=warn".into())).init();

    let owner_url = env("YW_DB_OWNER", "postgres://postgres:postgres@localhost:5432/youworkforce");
    let rt_url    = env("YW_DB_RT",    "postgres://app_rt:app_rt_pw@localhost:5432/youworkforce");

    // 12: i giri di consegna dell'escalation (fino a 8 insieme, worker::ESC_MAX_PARALLEL) non devono
    // togliere connessioni ai controlli che aprono gli allarmi salva-vita (check-in, immobilità, silenzio).
    let owner_pool = PgPoolOptions::new().max_connections(12)
        .after_connect(|c, _| Box::pin(async move {
            sqlx::query("SET search_path TO app, public").execute(c).await.map(|_| ()) }))
        .connect(&owner_url).await?;

    tracing::info!("running migrations");
    sqlx::migrate!("./migrations").run(&owner_pool).await?;
    bootstrap(&owner_pool).await?;

    let rt_pool = PgPoolOptions::new().max_connections(10)
        .after_connect(|c, _| Box::pin(async move {
            sqlx::query("SET search_path TO app, public").execute(c).await.map(|_| ()) }))
        .connect(&rt_url).await?;

    // review D5: margine per i picchi (una presa in carico di massa resta comunque pochi eventi)
    let (bus, _) = broadcast::channel(1024);
    let st = AppState {
        owner_pool, rt_pool,
        // SICUREZZA: test clock OFF di default. /api/_test/advance (CSRF-exempt, non autenticato)
        // è inerte in produzione; in dev/test si abilita con TEST_CLOCK=1.
        clock: Arc::new(clock::Clock::new(env("TEST_CLOCK","0")=="1")),
        bus,
        // ES-04 (audit 30/11): prima nessun timeout. Un carrier, relay email, sink o Slack che non
        // risponde bloccava il worker unico e fermava ogni escalation di tutte le aziende. Ogni
        // richiesta può alzarlo (AI 120 s, meteo 30 s).
        http: reqwest::Client::builder().connect_timeout(std::time::Duration::from_secs(5))
            .timeout(std::time::Duration::from_secs(15)).build().expect("client HTTP"),
        control_host: env("YW_CONTROL_HOST", "tenants.loneworker.eu"),
        base_domain: env("YW_BASE_DOMAIN", "loneworker.eu"),
        secrets: Arc::new(crypto::Secrets::new()),
        started: std::time::Instant::now(),
        worker_heartbeat: Arc::new(std::sync::atomic::AtomicI64::new(0)),
    };
    // IO-4: scenari IoT predefiniti nel catalogo DB (inserisce solo i mancanti)
    api::seed_scenarios(&st).await;
    // Chiave dei segreti dal DB (sigillata dal server); prima volta: generata. Poi migrazione.
    api::secrets_init(&st).await;
    api::load_delivery_channels(&st).await; // SA-11
    settings::load_platform(&st).await; // Fase P: parametri della piattaforma in memoria
    catalogs::load_event_types(&st.owner_pool).await; // SL-15
    if st.secrets.enabled() {
        if let Err(e) = crypto_migrate(&st).await { tracing::warn!("crypto migrate: {e}"); }
        tracing::info!("cifratura dei segreti attiva (chiave {:?}, {})", st.secrets.active_id(), crypto::seal_method());
    } else {
        tracing::warn!("cifratura dei segreti BLOCCATA: questo server non apre la chiave; sbloccala con la passphrase di recupero (superadmin, scheda Sistema)");
    }

    // AR-6: il worker è sorvegliato: se il suo task termina per un panic viene riavviato (i
    // watchdog salva-vita non devono fermarsi per un errore isolato); il watchdog di sistema
    // gira in un task separato e segnala il worker fermo.
    { let wst = st.clone(); tokio::spawn(async move {
        loop {
            match tokio::spawn(worker::run(wst.clone())).await {
                Err(e) => tracing::error!("worker terminato ({e}): riavvio tra 2 s"),
                Ok(()) => tracing::error!("worker uscito dal ciclo: riavvio tra 2 s"),
            }
            tokio::time::sleep(std::time::Duration::from_secs(2)).await;
        }
    }); }
    // 03/12/2026: consegna dell'escalation su un ciclo PROPRIO, sorvegliato come il worker: un canale
    // lento o irraggiungibile non ferma più i controlli che aprono gli allarmi salva-vita.
    { let est = st.clone(); tokio::spawn(async move {
        loop {
            match tokio::spawn(worker::escalation_loop(est.clone())).await {
                Err(e) => tracing::error!("ciclo di escalation terminato ({e}): riavvio tra 2 s"),
                Ok(()) => tracing::error!("ciclo di escalation uscito: riavvio tra 2 s"),
            }
            tokio::time::sleep(std::time::Duration::from_secs(2)).await;
        }
    }); }
    // App operaio M3: notifica «programma cambiato» su un ciclo PROPRIO, sorvegliato: un servizio push
    // lento o un errore qui non tocca allarmi, escalation e dispositivi.
    { let pst = st.clone(); tokio::spawn(async move {
        loop {
            match tokio::spawn(field_changes::push_loop(pst.clone())).await {
                Err(e) => tracing::error!("ciclo notifiche dei cambi terminato ({e}): riavvio tra 2 s"),
                Ok(()) => tracing::error!("ciclo notifiche dei cambi uscito: riavvio tra 2 s"),
            }
            tokio::time::sleep(std::time::Duration::from_secs(2)).await;
        }
    }); }
    // sigillo privacy e sicurezza: ricalcolo all'avvio e ogni ora
    tokio::spawn(compliance::compliance_loop(st.clone()));
    tokio::spawn(worker::system_watchdog_loop(st.clone()));
    tokio::spawn(metno::weather_loop(st.clone())); // meteo MET Norway: ciclo separato (rete lenta non ferma il worker)
    tokio::spawn(teltonika::serve(st.clone())); // edge nativo Teltonika (TCP Codec8/8E)
    tokio::spawn(mqtt::serve(st.clone())); // broker MQTT nativo IoT (TCP 1883)

    // Multi-instance live events: re-broadcast Postgres NOTIFY('yw_events') into the
    // local SSE bus, so SSE clients on ANY core instance receive events from all.
    {
        let bus = st.bus.clone();
        let url = owner_url.clone();
        tokio::spawn(async move {
            loop {
                match sqlx::postgres::PgListener::connect(&url).await {
                    Ok(mut listener) => {
                        if listener.listen("yw_events").await.is_err() {
                            tokio::time::sleep(std::time::Duration::from_secs(2)).await; continue;
                        }
                        tracing::info!("listening on NOTIFY yw_events");
                        while let Ok(n) = listener.recv().await {
                            if let Ok(v) = serde_json::from_str::<serde_json::Value>(n.payload()) {
                                if let Some(tid) = v.get("tenant_id").and_then(|x| x.as_str())
                                    .and_then(|s| Uuid::parse_str(s).ok()) {
                                    let payload = v.get("payload").cloned().unwrap_or(json!({}));
                                    let _ = bus.send(TenantEvent { tenant_id: tid, payload });
                                }
                            }
                        }
                    }
                    Err(_) => {}
                }
                tokio::time::sleep(std::time::Duration::from_secs(2)).await; // reconnect
            }
        });
    }

    let app = Router::new()
        .route("/health", get(|| async { Json(json!({"ok":true})) }))
        .route("/metrics", get(api::metrics))
        // control plane
        .merge(superadmin_routes())
        .route("/api/login-info", get(api::login_info))
        .route("/api/seal", get(compliance::seal_public))
        .route("/api/compliance", get(compliance::seal_status))
        .route("/api/compliance/recompute", post(compliance::seal_recompute))
        .route("/api/documents", post(compliance::doc_register))
        .route("/api/documents/verify", post(compliance::doc_verify))
        .route("/api/documents/:code/hash", axum::routing::put(compliance::doc_hash))
        .route("/api/system/backup-report", post(compliance::backup_report))
        .route("/api/branding", get(api::branding))
        .route("/api/branding/logo", get(api::branding_logo))
        .route("/api/impersonate/stop", post(api::impersonate_stop))
        // tenant plane
        .route("/api/invite/check", get(api::check_invite))
        .route("/api/policy", get(settings::public_policy))
        .route("/api/map-services", get(settings::map_services)) // UI-06: pubblico, solo le origini per la CSP della console
        .route("/api/map-services/config", get(settings::map_services_config)) // review D5: indirizzi completi, con accesso
        .route("/api/invite/accept", post(api::accept_invite))
        .route("/api/users/:id/invite", post(users::user_invite))
        .route("/api/users/:id/access", post(users::set_user_access)) // AC-13: disattiva/riattiva l'accesso
        .route("/api/me/password", post(users::change_own_password))
        .route("/api/login", post(api::tenant_login))
        .route("/api/auth/providers", get(api::auth_providers))
        .route("/api/my/day", get(api::my_day))
        .route("/api/my/issues", get(api::my_issues))
        .route("/api/my/changes", get(field_changes::my_changes))
        .route("/api/my/changes/seen", post(field_changes::my_changes_seen))
        .route("/api/orders/:id/changes", get(field_changes::order_changes))
        .route("/api/my/contact-reactivate", get(api::my_contact_status).post(api::my_contact_reactivate)) // ES-11
        .route("/api/my/contact-reactivate/confirm", post(api::my_contact_reactivate_confirm))
        .route("/api/push/vapid", get(api::push_vapid_key)) // SL-13
        .route("/api/push/subscribe", post(api::push_subscribe).delete(api::push_unsubscribe))
        .route("/api/push/test", post(api::push_test))
        .route("/api/auth/oidc/start", get(api::oidc_start))
        .route("/api/auth/oidc/callback", get(api::oidc_callback))
        .route("/api/auth/backchannel-logout", post(api::backchannel_logout))
        .route("/api/me", get(api::me))
        .route("/api/logout", post(api::logout))
        .route("/api/modules", get(api::list_modules))
        .route("/api/ui/features", get(api::ui_features).post(api::ui_features_set))
        .route("/api/modules/:code/tools", get(api::list_module_tools))
        .route("/api/modules/:code/tools/:tool", post(api::set_module_tool))
        .route("/api/sites", get(sites::list_sites).post(sites::create_site))
        .route("/api/sites/:id", post(sites::update_site).delete(sites::delete_site))
        .route("/api/users", get(users::list_users).post(users::create_user))
        .route("/api/users/:id", post(users::update_user).delete(users::delete_user))
        .route("/api/users/:id/sites", get(users::get_user_sites).post(users::set_user_sites))
        .route("/api/user-groups", get(groups::list_user_groups).post(groups::create_user_group))
        .route("/api/user-groups/:id", post(groups::update_user_group).delete(groups::delete_user_group))
        .route("/api/user-groups/:id/members", post(groups::user_group_member_add))
        .route("/api/user-groups/:id/members/:uid", axum::routing::delete(groups::user_group_member_del))
        .route("/api/user-groups/:id/members/:uid/role", post(groups::user_group_member_role))
        .route("/api/capabilities", get(iam::list_capabilities).post(iam::set_capability).delete(iam::reset_capabilities))
        .route("/api/custom-roles", get(iam::list_custom_roles).post(iam::create_custom_role))
        .route("/api/custom-roles/:id", post(iam::update_custom_role).delete(iam::delete_custom_role))
        .route("/api/custom-roles/:id/users", post(iam::custom_role_assign_user))
        .route("/api/custom-roles/:id/users/:uid", axum::routing::delete(iam::custom_role_unassign_user))
        .route("/api/custom-roles/:id/groups", post(iam::custom_role_assign_group))
        .route("/api/custom-roles/:id/groups/:gid", axum::routing::delete(iam::custom_role_unassign_group))
        .route("/api/patrol-routes", get(api::list_patrol_routes).post(api::create_patrol_route))
        .route("/api/patrol-routes/:id", post(api::update_patrol_route).delete(api::delete_patrol_route))
        .route("/api/patrol-routes/:id/checkpoints", post(api::create_checkpoint))
        .route("/api/patrol-routes/:id/checkpoints/import", post(api::import_checkpoint))
        .route("/api/patrol-routes/:id/rounds", post(api::start_round))
        .route("/api/patrol-checkpoints/:id", post(api::update_checkpoint).delete(api::delete_checkpoint))
        .route("/api/patrol-rounds", get(api::list_rounds))
        .route("/api/patrol-rounds/:id", get(api::get_round))
        .route("/api/patrol-rounds/:id/punch", post(api::punch))
        .route("/api/patrol-rounds/:id/close", post(api::close_round))
        .route("/api/patrol-schedules", get(api::list_patrol_schedules).post(api::create_patrol_schedule))
        .route("/api/patrol-schedules/:id", delete(api::delete_patrol_schedule).post(api::set_patrol_schedule_active))
        .route("/api/patrol-dashboard", get(api::patrol_dashboard))
        .route("/api/settings/timezone", get(api::tenant_timezone_get).put(api::tenant_timezone_set))
        .route("/api/devices", get(api::list_devices).post(api::create_device))
        .route("/api/devices/provision", post(api::provision_device))
        .route("/api/devices/onboarding-kit", post(api::device_onboarding_kit))
        .route("/api/devices/onboarding-kit/bulk", post(api::device_onboarding_kit_bulk))
        .route("/api/devices/:id", post(api::update_device).delete(api::delete_device))
        .route("/api/devices/:id/assign", post(api::assign_device))
        .route("/api/devices/:id/readiness", get(api::device_readiness))
        .route("/api/devices/:id/test-sos", post(api::device_test_sos))
        .route("/api/devices/:id/gprs-command", post(api::device_gprs_command))
        .route("/api/catalog/devices", get(api::list_catalog))
        .route("/api/event-types", get(api::event_types_public))
        .route("/api/catalog/facets", get(api::catalog_facets))
        .route("/api/assets", get(sites::list_assets).post(sites::create_asset))
        .route("/api/assets/:id", post(sites::update_asset).delete(sites::delete_asset))
        .route("/api/groups", get(api::list_groups).post(api::create_group))
        .route("/api/escalation/fallback", get(api::escalation_fallback_get).put(api::escalation_fallback_set))
        .route("/api/groups/:id", axum::routing::delete(api::delete_group))
        .route("/api/groups/:id/members", post(api::add_group_member))
        .route("/api/groups/:id/members/import", post(api::alarm_group_import_members))
        .route("/api/groups/:id/sources", post(api::alarm_group_source_add))
        .route("/api/groups/:id/sources/:ug", axum::routing::delete(api::alarm_group_source_del))
        .route("/api/groups/:id/oncall", post(api::set_group_oncall))
        .route("/api/groups/:id/policy", get(api::group_policy_get).post(api::group_policy_set))
        .route("/api/groups/:id/rotation/set-active", post(api::rotation_set_active))
        .route("/api/groups/:id/shifts", get(api::group_shifts))
        .route("/api/groups/:id/assignments", get(api::assignments_list).post(api::assignment_create))
        .route("/api/assignments/:id", axum::routing::delete(api::assignment_del))
        .route("/api/assignments/:id/members", post(api::assignment_member_add))
        .route("/api/assignments/:aid/members/:uid", axum::routing::delete(api::assignment_member_del))
        .route("/api/groups/:id/labels", post(api::group_labels_set))
        .route("/api/groups/:id/playbook", post(api::group_playbook_set))
        .route("/api/groups/:id/handoff-notes", get(api::handoff_notes_list).post(api::handoff_note_add))
        .route("/api/handoff-notes/:id", axum::routing::delete(api::handoff_note_del))
        .route("/api/groups/search", get(api::group_search))
        .route("/api/groups/:gid/members/:uid", axum::routing::delete(api::remove_group_member))
        .route("/api/routing", post(api::set_routing))
        .route("/api/sensor-rules", get(api::list_sensor_rules).post(api::create_sensor_rule))
        .route("/api/sensor-rules/:id", post(api::update_sensor_rule).delete(api::delete_sensor_rule))
        .route("/api/checkins/list", get(api::list_checkins))
        .route("/api/teams", get(api::list_teams).post(api::create_team))
        .route("/api/teams/:id", axum::routing::delete(api::delete_team))
        .route("/api/teams/:id/members", post(api::add_team_member))
        .route("/api/teams/:tid/members/:uid", axum::routing::delete(api::remove_team_member))
        .route("/api/shift-plans", get(api::list_shift_plans).post(api::create_shift_plan))
        .route("/api/shift-plans/validate", post(api::shift_plan_validate))
        .route("/api/absences", get(api::list_absences).post(api::create_absence))
        .route("/api/absences/:id", post(api::update_absence).delete(api::delete_absence))
        .route("/api/qualifications", get(api::list_qualifications).post(api::create_qualification))
        .route("/api/qualifications/:id", delete(api::delete_qualification))
        .route("/api/users/:id/qualifications", get(api::list_user_qualifications).post(api::user_qualification_add))
        .route("/api/users/:id/qualifications/:qid", delete(api::user_qualification_del))
        .route("/api/coverage", get(api::list_coverage).post(api::create_coverage))
        .route("/api/coverage/check", get(api::coverage_check))
        .route("/api/fairness", get(api::fairness_report))
        .route("/api/coverage/:id", post(api::update_coverage).delete(api::delete_coverage))
        .route("/api/shift-plans/:id", post(api::shift_plan_action).delete(api::delete_shift_plan))
        .route("/api/shift-plans/:id/substitutes", get(api::shift_substitutes))
        .route("/api/shift-plans/:id/move", post(api::shift_plan_move))
        .route("/api/shift-plans/suggest", post(api::shift_suggest))
        .route("/api/users/:id/color", post(api::user_set_color))
        // Assistenza A1: anagrafica Cliente + referenti
        .route("/api/clients", get(api::list_clients).post(api::create_client))
        .route("/api/clients/:id", get(api::get_client).post(api::update_client).delete(api::delete_client))
        .route("/api/clients/:id/contacts", post(api::create_contact))
        .route("/api/contacts/:id", delete(api::delete_contact))
        // Interventi A2: listino + valorizzazione visita
        .route("/api/price-items", get(api::list_price_items).post(api::create_price_item))
        .route("/api/price-items/:id", post(api::update_price_item).delete(api::delete_price_item))
        .route("/api/orders/:id/lines", get(api::list_order_lines).post(api::add_order_line))
        .route("/api/order-lines/:id", delete(api::delete_order_line))
        .route("/api/orders/:id/suggest-tech", get(api::suggest_order_tech))
        // Interventi A4: contratti/SLA + piani manutenzione
        .route("/api/contracts", get(api::list_contracts).post(api::create_contract))
        .route("/api/contracts/:id", post(api::update_contract).delete(api::delete_contract))
        .route("/api/maintenance-plans", get(api::list_plans).post(api::create_plan))
        .route("/api/maintenance-plans/:id", post(api::update_plan).delete(api::delete_plan))
        .route("/api/maintenance-plans/:id/generate", post(api::generate_plan_order))
        // Interventi A5: richieste/ticket
        .route("/api/requests", get(api::list_requests).post(api::create_request))
        .route("/api/requests/:id", post(api::update_request).delete(api::delete_request))
        .route("/api/requests/:id/convert", post(api::convert_request))
        .route("/api/requests/:id/attachments", get(api::request_attachments_list).post(api::request_attachment_add))
        .route("/api/requests/attachments/:aid", get(api::request_attachment_get).delete(api::request_attachment_del))
        // Modulo Cantieri: commessa -> lavorazioni (WBS) -> SAL
        .route("/api/commesse", get(api::list_commesse).post(api::create_commessa))
        .route("/api/commesse/:id", get(api::get_commessa).post(api::update_commessa).delete(api::delete_commessa))
        .route("/api/commesse/:id/lavorazioni", post(api::create_lavorazione))
        .route("/api/commesse/:id/sal", post(api::create_sal))
        .route("/api/commesse/:id/teams", post(api::commessa_assign_team))
        .route("/api/commesse/:cid/teams/:tid", delete(api::commessa_remove_team))
        .route("/api/commesse/:id/presenze/in", post(api::commessa_clock_in))
        .route("/api/commesse/:id/presenze/out", post(api::commessa_clock_out))
        .route("/api/commesse/:id/costi", post(api::add_commessa_costo))
        .route("/api/commessa-costi/:id", delete(api::delete_commessa_costo))
        .route("/api/commesse/:id/diario", post(api::add_commessa_diario))
        .route("/api/commessa-diario/:id", delete(api::delete_commessa_diario))
        .route("/api/commesse/:id/fatture", post(api::add_commessa_fattura))
        .route("/api/commessa-fatture/:id", post(api::update_commessa_fattura).delete(api::delete_commessa_fattura))
        .route("/api/commesse/:id/attachments", post(api::commessa_attachment_add))
        .route("/api/commessa-attachments/:id", get(api::commessa_attachment_get).delete(api::commessa_attachment_del))
        .route("/api/lavorazioni/:id", post(api::update_lavorazione).delete(api::delete_lavorazione))
        ;
    // catena spezzata in più statement: una singola espressione .route()* troppo lunga
    // fa esplodere lo stack di rustc in codegen (STATUS_STACK_BUFFER_OVERRUN su Windows).
    let app = app
        .route("/api/oncall", get(api::list_oncall).post(api::create_oncall))
        .route("/api/oncall/:id", post(api::update_oncall).delete(api::delete_oncall))
        // Escalation nativa: impostazioni, recapiti+verifica, assenze, manutenzione, calendario
        .route("/api/oncall-settings", get(api::oncall_settings_get).post(api::oncall_settings_set))
        .route("/api/oncall-contacts", get(api::oncall_contacts))
        .route("/api/oncall-contacts/verify", post(api::oncall_contact_verify))
        .route("/api/oncall-contacts/code", post(api::oncall_contact_code))
        .route("/api/oncall-contacts/test", post(api::oncall_contact_test))
        .route("/api/oncall-contacts/:uid/methods", get(api::user_cm_list).post(api::user_cm_add))
        .route("/api/oncall-contacts/methods/:id", axum::routing::delete(api::user_cm_del))
        .route("/api/oncall-contacts/methods/:id/verify", post(api::user_cm_verify))
        .route("/api/oncall-contacts/methods/:id/code", post(api::user_cm_code))
        .route("/api/oncall-contacts/methods/:id/test", post(api::user_cm_test))
        .route("/api/oncall-contacts/:uid/rules", post(api::user_rule_add))
        .route("/api/oncall-contacts/rules/:id", axum::routing::delete(api::user_rule_del))
        .route("/api/oncall-contacts/:uid/reactivate", post(api::user_reactivate)) // ES-11: ora «chiedi riverifica»
        .route("/api/oncall-contacts/:uid/reverify", post(api::user_reactivate))
        .route("/api/oncall-contacts/:uid/status-pref", post(api::user_status_pref_set))
        .route("/api/oncall-overrides", get(api::oncall_overrides_list).post(api::oncall_override_add))
        .route("/api/oncall-overrides/delete", post(api::oncall_override_del))
        .route("/api/oncall-overrides/update", post(api::oncall_override_update))
        .route("/api/oncall-temp-schedules", get(api::temp_schedule_list).post(api::temp_schedule_add))
        .route("/api/oncall-temp-schedules/delete", post(api::temp_schedule_del))
        .route("/api/oncall-maintenance", post(api::oncall_maintenance))
        .route("/api/oncall-calendar/url", get(api::oncall_calendar_url))
        .route("/api/oncall-calendar", delete(api::oncall_calendar_revoke))
        .route("/api/oncall-calendar.ics", get(api::oncall_calendar_ics))
        // Calendario CORE condiviso (W1)
        .route("/api/calendar/events", get(api::calendar_events))
        .route("/api/calendar/my-url", get(api::calendar_my_url))
        .route("/api/calendar.ics", get(api::calendar_ics))
        .route("/api/groups/:id/calendar/url", get(api::group_calendar_url))
        .route("/api/groups/:id/calendar", delete(api::group_calendar_revoke))
        .route("/api/group-calendar.ics", get(api::group_calendar_ics))
        .route("/api/ingest-tokens", get(api::list_ingest_tokens).post(api::create_ingest_token))
        .route("/api/ingest-tokens/:token", axum::routing::delete(api::delete_ingest_token))
        .route("/api/ingest-tokens/:token/revoke", post(api::revoke_ingest_token))
        // Dispositivi GPS/badge: policy eventi + report percorsi/soste (nativi)
        .route("/api/gps/event-policy", get(api::gps_event_policy_get).post(api::gps_event_policy_set))
        .route("/api/devices/:id/report/:kind", get(track::device_report))
        .route("/api/events", post(api::ingest_event))
        .route("/api/ingress/gps", post(api::ingest_gps_event))
        .route("/api/ingress/gps/position", post(api::ingest_gps_position))
        .route("/api/ingress/osmand", get(api::ingest_osmand).post(api::ingest_osmand))
        .route("/api/devices/:id/positions", get(api::list_device_positions))
        .route("/api/devices/:id/command", post(api::device_command))
        .route("/api/devices/:id/service", post(api::set_device_service))
        .route("/api/devices/:id/commands", get(api::list_device_commands))
        .route("/api/devices/:id/command-types", get(api::device_command_types))
        .route("/api/geofences", get(api::list_geofences).post(api::create_geofence))
        .route("/api/geofences/:id", axum::routing::delete(api::delete_geofence).put(api::update_geofence))
        .route("/api/geofences/:id/devices", axum::routing::put(api::set_geofence_devices))
        .route("/api/geofences/:id/events", axum::routing::put(api::set_geofence_events))
        .route("/api/geofences/:id/alert", axum::routing::put(api::set_geofence_alert))
        .route("/api/presence", get(api::list_presence))
        .route("/api/reports/route", get(api::report_route))
        .route("/api/reports/route.csv", get(api::report_route_csv))
        .route("/api/reports/presence", get(api::report_presence))
        .route("/api/reports/presence.csv", get(api::report_presence_csv))
        .route("/api/reports/alarms", get(api::report_alarms))
        .route("/api/reports/alarms.csv", get(api::report_alarms_csv))
        .route("/api/reports/alarms.txt", get(api::report_alarms_txt))
        .route("/api/alarms/map", get(api::alarms_map))
        .route("/api/beacons", get(api::list_beacons).post(api::save_beacon))
        .route("/api/beacons/:id", axum::routing::delete(api::delete_beacon))
        .route("/api/floorplans", get(api::list_floorplans).post(api::create_floorplan))
        .route("/api/floorplans/:id", post(api::update_floorplan).delete(api::delete_floorplan))
        .route("/api/floorplans/:id/image", get(api::get_floorplan_image))
        .route("/api/floorplans/:id/devices", get(api::floorplan_devices))
        .route("/api/beacons/:id/place", post(api::place_beacon))
        .route("/api/devices/:id/place", post(api::place_device))
        .merge(iot_routes())
        .route("/api/incidents", get(api::list_incidents))
        .route("/api/incidents/:id/timeline", get(api::incident_timeline))
        .route("/api/incidents/ack-all", post(api::incidents_ack_all))
        .route("/api/incidents/close-all", post(api::incidents_close_all))
        .route("/api/incidents/:id/ack", post(api::ack_incident))
        .route("/api/incidents/:id/close", post(api::close_incident))
        .route("/api/incidents/:id/assign", post(api::assign_incident))
        .route("/api/incidents/:id/note", post(api::add_incident_note))
        .route("/api/sos", post(api::worker_sos))
        .route("/api/worker/sos/:id", get(api::worker_sos_status)) // UX fase 0: «SOS preso in carico da…»
        .route("/api/worker/position", post(api::worker_position))
        .route("/api/checkins", post(api::create_checkin))
        .route("/api/checkins/mine", get(api::my_active_checkin))
        .route("/api/worker/immobility", get(api::worker_immobility_status))
        .route("/api/worker/immobility/ok", post(api::worker_immobility_ok))
        .route("/api/checkins/:id/confirm", post(api::confirm_checkin))
        .route("/api/shifts/start", post(api::shift_start))
        .route("/api/shifts/end", post(api::shift_end))
        .route("/api/shifts/current", get(api::shift_current))
        .route("/api/diary", post(api::diary_create).get(api::diary_list))
        // Prompt 9: ordini
        .route("/api/orders", post(api::create_order).get(api::list_orders))
        // Fase 1 Lavoro sul campo: tipi di attività, vincoli dell'intervento, mezzi, scadenziario
        .route("/api/orders/check", post(api::order_check))
        .route("/api/orders/checks", get(api::order_checks))
        .route("/api/activity-types", get(api::list_activity_types).post(api::create_activity_type))
        .route("/api/activity-types/:id", post(api::update_activity_type).delete(api::delete_activity_type))
        .route("/api/asset-bookings", get(api::list_bookings).post(api::create_booking))
        .route("/api/asset-bookings/:id", axum::routing::delete(api::delete_booking))
        .route("/api/assets/:id/deadlines", get(api::asset_deadlines).post(api::create_deadline))
        .route("/api/asset-deadlines/:id", post(api::update_deadline).delete(api::delete_deadline))
        .route("/api/deadlines", get(api::list_deadlines))
        // Fase 2 integrazioni: chiavi, inserimento/aggiornamento per codice esterno, modifiche, import CSV
        .route("/api/integration/keys", get(api::list_keys).post(api::create_key))
        .route("/api/integration/keys/:id", axum::routing::delete(api::revoke_key).put(api::update_key_ips)) // PL-18: IP ammessi
        .route("/api/integration/clients/:ref", axum::routing::put(api::put_client))
        .route("/api/integration/sites/:ref", axum::routing::put(api::put_site))
        .route("/api/integration/commesse/:ref", axum::routing::put(api::put_commessa))
        .route("/api/integration/orders/:ref", axum::routing::put(api::put_order))
        .route("/api/integration/changes", get(api::changes))
        .route("/api/integration/import/:entity", post(api::import_csv))
        // Fase 5 pianificazione automatica
        .route("/api/planning/settings", get(api::planning_settings).put(api::put_planning_settings))
        .route("/api/planning/problem", get(api::planning_problem))
        .route("/api/planning/runs", get(api::planning_runs).post(api::planning_run))
        .route("/api/planning/runs/external", post(api::planning_external))
        .route("/api/planning/backtest", post(api::planning_backtest))
        .route("/api/planning/pilot", get(api::pilot_get).post(api::pilot_create))
        .route("/api/planning/pilot/:id", axum::routing::put(api::pilot_update))
        .route("/api/planning/pilot/:id/weeks", post(api::pilot_week))
        .route("/api/planning/pilot/:id/close", post(api::pilot_close))
        .route("/api/planning/runs/:id", get(api::planning_run_get).delete(api::planning_run_discard))
        .route("/api/planning/runs/:id/apply", post(api::planning_apply))
        .route("/api/orders/:id/plan-lock", post(api::order_plan_lock))
        // Fase 4 meteo operativo
        .route("/api/integration/weather/zones/:code", axum::routing::put(api::put_weather_zone))
        .route("/api/integration/weather/slots", post(api::post_weather_slots))
        .route("/api/weather/zones/:id", axum::routing::delete(api::delete_weather_zone))
        .route("/api/weather/zones/:id/sites", post(api::set_zone_sites))
        .route("/api/weather/forecast", get(api::weather_forecast))
        .route("/api/weather/settings", get(api::weather_settings).put(api::put_weather_settings))
        .route("/api/weather/refresh", post(api::weather_refresh))
        .route("/api/weather/at-risk", get(api::weather_at_risk))
        // Fase 3 analisi e stime
        .route("/api/analytics/estimate", get(api::analytics_estimate))
        .route("/api/analytics/durations", get(api::analytics_durations))
        .route("/api/analytics/accuracy", get(api::analytics_accuracy))
        .route("/api/analytics/extras", get(api::analytics_extras))
        .route("/api/analytics/recurrences", get(api::analytics_recurrences))
        .route("/api/analytics/plan-vs-actual", get(api::analytics_plan_vs_actual))
        .route("/api/orders/:id/edit", post(api::edit_order))
        .route("/api/orders/:id/assign", post(api::order_assign))
        .route("/api/orders/:id/assign-group", post(api::order_assign_group))
        .route("/api/orders/:id/arrive", post(api::order_arrive))
        .route("/api/orders/:id/start", post(api::order_start))
        // App operaio M4: presenze a tratti sugli interventi di squadra (la propria; elenco e correzioni)
        .route("/api/orders/:id/presence", post(teams::presence_post))
        .route("/api/orders/:id/presences", get(teams::presences_get).put(teams::presences_put))
        .route("/api/orders/:id/complete", post(api::order_complete))
        .route("/api/orders/:id/cancel", post(api::order_cancel))
        .route("/api/orders/:id/report", post(api::order_report_set))
        .route("/api/orders/:id/timesheet", post(api::generate_timesheet_from_order))
        .route("/api/orders/:id/attachments", get(api::order_attachments_list).post(api::order_attachment_add))
        .route("/api/orders/:id/issues", get(api::order_issues_list).post(api::order_issue_create))
        .route("/api/orders/attachments/:aid", get(api::order_attachment_get).delete(api::order_attachment_del))
        // Prompt 9: consuntivi
        .route("/api/timesheets", post(api::create_timesheet).get(api::list_timesheets))
        .route("/api/work-hours", get(api::work_hours_report))
        .route("/api/timesheets/:id", get(api::get_timesheet))
        .route("/api/timesheets/:id/lines", post(api::add_line))
        .route("/api/timesheets/:id/expenses", post(api::add_expense))
        .route("/api/timesheets/:id/submit", post(api::submit_timesheet))
        .route("/api/timesheets/:id/approve", post(api::approve_timesheet))
        .route("/api/timesheets/:id/request-changes", post(api::request_changes))
        .route("/api/timesheets/:id/export.csv", get(api::export_timesheet_csv))
        .route("/api/assistant", post(api::assistant_query))
        // youworker.ai (AI di YouCo) agganciata ai processi: feature per-tenant + endpoint per-modulo
        .route("/api/ai/features", get(api::ai_features_get).post(api::ai_features_set))
        .route("/api/ai/agent", post(api::ai_agent))
        .route("/api/ai/agent/confirm", post(api::ai_agent_confirm))
        .route("/api/ai/memory", get(ai_strumenti::ai_memory_get).delete(ai_strumenti::ai_memory_clear))
        .route("/api/ai/reports", get(api::ai_reports_list))
        .route("/api/ai/reports/generate", post(ai_documenti::scope_report_generate))
        .route("/api/ai/reports/:id", get(api::ai_report_get))
        .route("/api/incidents/:id/ai-summary", get(api::incident_ai_summary))
        .route("/api/sensor-rules/suggest", post(api::sensor_rules_suggest))
        ;
    let app = app
        // Sub-router aggregato (GDPR/dashboard/escalation/safety): merge.
        .merge(extra_routes())
        .route("/api/setup-status", get(api::setup_status))
        .route("/api/home-tasks", get(api::home_tasks))
        .route("/api/scenarios", get(api::tenant_scenarios_list))
        .route("/api/scenarios/:code/dashboard", get(api::scenario_dashboard))
        .route("/api/scenarios/:code/aeration", post(api::scenario_aeration_set))
        .route("/api/scenarios/:code/ai-analysis", post(api::scenario_ai_analysis))
        .route("/api/checkin/ai-anomaly", get(api::checkin_ai_anomaly))
        .route("/api/orders/:id/ai-assist", get(api::work_order_ai_assist))
        .route("/api/orders/ai-draft", post(ai_campo::order_ai_draft)) // lotto 5 AI (P1-4): proposta di intervento da testo o email
        .route("/api/my/field-note", post(ai_campo::field_note_structure)) // lotto 5 AI: nota di lavoro strutturata (solo proposte)
        .route("/api/near-misses", get(ai_campo::near_misses_list)) // lotto 5 AI: mancati infortuni dal campo (sola lettura)
        .route("/api/timesheets/:id/ai-summary", get(api::consuntivo_ai_summary))
        .route("/api/diary/transcribe", post(api::diary_transcribe))
        .route("/api/stream", get(api::stream))
        .route("/api/_test/advance", post(api::test_advance))
        .route("/api/_test/push-cambi", post(field_changes::test_push_pass))
        .route("/api/_test/iot-watchdog", post(api::test_iot_watchdog))
        .route("/api/_test/maintenance-autogen", post(api::test_maintenance_autogen))
        .route("/api/_test/gps-silence-watchdog", post(api::test_gps_silence_watchdog))
        .layer(axum::middleware::from_fn(api::csrf_guard))
        .layer(axum::middleware::from_fn(api::audit_ctx_mw)) // AC-03: impersonatore nel registro attività
        .layer(axum::middleware::from_fn(api::client_ip_mw)) // IP client dal peer TCP (anti-spoof XFF, SA-4)
        .layer(axum::middleware::from_fn(api::security_headers_mw)) // AC-08/AC-09: intestazioni di sicurezza + cookie Secure
        .layer(axum::extract::DefaultBodyLimit::max(25 * 1024 * 1024)) // upload piantine indoor
        .with_state(st);

    let bind = env("YW_BIND", "0.0.0.0:8080");
    tracing::info!("core listening on {bind}");
    let listener = tokio::net::TcpListener::bind(&bind).await?;
    axum::serve(listener, app.into_make_service_with_connect_info::<std::net::SocketAddr>()).await?;
    Ok(())
}

/// Superadmin dei test automatici (qa/, qa/lib/sa.sh). Bug 02/12/2026: le suite entravano con l'account
/// superadmin vero dello sviluppo (admin@loneworker.eu); quando il suo titolare ha attivato la verifica
/// in due passaggi i test si sono rotti e la sua MFA è stata azzerata. Ora i test usano SOLO questo
/// account, che esiste e funziona SOLO in sviluppo (YW_SEED_DEMO=1). La password è di solo sviluppo.
pub const QA_SUPERADMIN_EMAIL: &str = "qa-superadmin@loneworker.local";
const QA_SUPERADMIN_PASS: &str = "qa-superadmin-dev";
/// Credenziali del superadmin dei test: presenti solo con il seed di sviluppo.
fn qa_superadmin_seed(seed_demo: bool) -> Option<(&'static str, &'static str)> {
    seed_demo.then_some((QA_SUPERADMIN_EMAIL, QA_SUPERADMIN_PASS))
}
/// In sviluppo il superadmin dei test si crea o si riporta a uno stato noto (attivo, password di
/// sviluppo, senza MFA: i test entrano dalla macchina stessa con la sola password). Senza
/// YW_SEED_DEMO=1, se esiste (database nato in sviluppo) viene disattivato e le sue sessioni chiuse.
async fn qa_superadmin_bootstrap(pool: &sqlx::PgPool, seed_demo: bool) -> anyhow::Result<()> {
    match qa_superadmin_seed(seed_demo) {
        Some((email, pass)) => {
            let row: Option<(String, bool, bool)> = sqlx::query_as(
                "SELECT pass_hash, disabled, (totp_secret IS NOT NULL OR totp_pending IS NOT NULL) FROM app.superadmins WHERE lower(email)=$1")
                .bind(email).fetch_optional(pool).await?;
            match row {
                None => {
                    sqlx::query("INSERT INTO app.superadmins(email,pass_hash,created_by) VALUES($1,$2,'sviluppo: test automatici') ON CONFLICT DO NOTHING")
                        .bind(email).bind(auth::hash_password(pass)).execute(pool).await?;
                    tracing::info!("seeded superadmin DEV dei test {email} (YW_SEED_DEMO=1)");
                }
                Some((hash, disabled, mfa)) if disabled || mfa || !auth::verify_password(pass, &hash) => {
                    sqlx::query("UPDATE app.superadmins SET disabled=false, pass_hash=$2, totp_secret=NULL, totp_pending=NULL, totp_enabled_at=NULL, totp_last_step=NULL WHERE lower(email)=$1")
                        .bind(email).bind(auth::hash_password(pass)).execute(pool).await?;
                    tracing::info!("superadmin DEV dei test {email} riportato allo stato noto");
                }
                Some(_) => {}
            }
        }
        None => {
            let r = sqlx::query("UPDATE app.superadmins SET disabled=true WHERE lower(email)=$1 AND NOT disabled")
                .bind(QA_SUPERADMIN_EMAIL).execute(pool).await?;
            if r.rows_affected() > 0 {
                sqlx::query("DELETE FROM app.sessions WHERE tenant_id IS NULL AND lower(email)=$1").bind(QA_SUPERADMIN_EMAIL).execute(pool).await?;
                tracing::warn!("superadmin dei test {QA_SUPERADMIN_EMAIL} disattivato: YW_SEED_DEMO non è 1");
            }
        }
    }
    Ok(())
}

/// Idempotent seed. SICUREZZA: nessun superadmin/tenant demo hardcoded in produzione.
/// - Superadmin iniziale: da YW_SUPERADMIN_EMAIL/YW_SUPERADMIN_PASS; in mancanza, solo se
///   YW_SEED_DEMO=1 si usa l'admin di sviluppo; altrimenti si avvisa e non si crea nulla.
/// - Tenant demo (acme/globex con password "demo"): solo con YW_SEED_DEMO=1.
async fn bootstrap(pool: &sqlx::PgPool) -> anyhow::Result<()> {
    let seed_demo = std::env::var("YW_SEED_DEMO").ok().as_deref() == Some("1");
    let n: i64 = sqlx::query_scalar("SELECT count(*) FROM app.superadmins").fetch_one(pool).await?;
    if n == 0 {
        let email = std::env::var("YW_SUPERADMIN_EMAIL").ok().filter(|s| !s.is_empty());
        let pass = std::env::var("YW_SUPERADMIN_PASS").ok().filter(|s| !s.is_empty());
        match (email, pass) {
            (Some(e), Some(p)) => {
                sqlx::query("INSERT INTO app.superadmins(email,pass_hash) VALUES($1,$2)")
                    .bind(&e).bind(auth::hash_password(&p)).execute(pool).await?;
                tracing::info!("seeded superadmin {e} (da env)");
            }
            _ if seed_demo => {
                sqlx::query("INSERT INTO app.superadmins(email,pass_hash) VALUES($1,$2)")
                    .bind("admin@loneworker.eu").bind(auth::hash_password("admin")).execute(pool).await?;
                tracing::info!("seeded superadmin DEV admin@loneworker.eu / admin (YW_SEED_DEMO=1)");
            }
            _ => tracing::warn!("nessun superadmin: imposta YW_SUPERADMIN_EMAIL/YW_SUPERADMIN_PASS (o YW_SEED_DEMO=1 in dev)"),
        }
    }
    qa_superadmin_bootstrap(pool, seed_demo).await?;
    if !seed_demo { return Ok(()); }
    let acme: Option<Uuid> = sqlx::query_scalar("SELECT id FROM app.tenants WHERE slug='acme'")
        .fetch_optional(pool).await?;
    if acme.is_none() {
        let tid: Uuid = sqlx::query_scalar("INSERT INTO app.tenants(slug,name) VALUES('acme','Acme SpA') RETURNING id")
            .fetch_one(pool).await?;
        sqlx::query("INSERT INTO app.tenant_modules(tenant_id,module_code,state)
            SELECT $1, code, CASE WHEN code IN ('loneworker','iot','consuntivi','interventi','workforce','assistant','giri') THEN 'attivo' ELSE 'non_abilitato' END
            FROM app.modules_catalog").bind(tid).execute(pool).await?;
        for (email, role) in [("admin@acme.loneworker.eu","tenant_admin"),
                              ("operatore@acme.loneworker.eu","operatore"),
                              ("pianificatore@acme.loneworker.eu","pianificatore"),
                              ("responsabile@acme.loneworker.eu","responsabile"),
                              ("mario@acme.loneworker.eu","lavoratore"),
                              ("auditor@acme.loneworker.eu","auditor")] {
            sqlx::query("INSERT INTO app.users(tenant_id,email,pass_hash,role) VALUES($1,$2,$3,$4)")
                .bind(tid).bind(email).bind(auth::hash_password("demo")).bind(role).execute(pool).await?;
        }
        let site: Uuid = sqlx::query_scalar("INSERT INTO app.sites(tenant_id,name) VALUES($1,'Milano') RETURNING id")
            .bind(tid).fetch_one(pool).await?;
        sqlx::query("INSERT INTO app.devices(tenant_id,site_id,external_id,source) VALUES($1,$2,'BADGE-001','iot')")
            .bind(tid).bind(site).execute(pool).await?;
        sqlx::query("INSERT INTO app.ingest_tokens(token,tenant_id,source) VALUES('acme-ingest-token',$1,'iot')")
            .bind(tid).execute(pool).await?;
        // second tenant to prove isolation (T02)
        let t2: Uuid = sqlx::query_scalar("INSERT INTO app.tenants(slug,name) VALUES('globex','Globex Srl') RETURNING id")
            .fetch_one(pool).await?;
        sqlx::query("INSERT INTO app.tenant_modules(tenant_id,module_code,state)
            SELECT $1, code, CASE WHEN code IN ('loneworker','interventi','giri') THEN 'attivo' ELSE 'non_abilitato' END FROM app.modules_catalog")
            .bind(t2).execute(pool).await?;
        sqlx::query("INSERT INTO app.users(tenant_id,email,pass_hash,role) VALUES($1,'admin@globex.loneworker.eu',$2,'tenant_admin')")
            .bind(t2).bind(auth::hash_password("demo")).execute(pool).await?;
        sqlx::query("INSERT INTO app.ingest_tokens(token,tenant_id,source) VALUES('globex-ingest-token',$1,'iot')")
            .bind(t2).execute(pool).await?;
        tracing::info!("seeded demo tenants acme + globex");
    }
    // Terzo tenant demo «iot» (SOLO modulo IoT, 04/12/2026): lo usano le suite iot-* e non era nel seed
    // (c'era solo nei DB locali, creato a mano): con un DB pulito, come in CI, quelle suite fallivano.
    // Creato se assente, quindi anche su DB già esistenti.
    let iot: Option<Uuid> = sqlx::query_scalar("SELECT id FROM app.tenants WHERE slug='iot'").fetch_optional(pool).await?;
    if iot.is_none() {
        let t3: Uuid = sqlx::query_scalar("INSERT INTO app.tenants(slug,name) VALUES('iot','IoT Demo Srl') RETURNING id")
            .fetch_one(pool).await?;
        sqlx::query("INSERT INTO app.users(tenant_id,email,pass_hash,role) VALUES($1,'admin@iot.loneworker.eu',$2,'tenant_admin')")
            .bind(t3).bind(auth::hash_password("demo")).execute(pool).await?;
        tracing::info!("seeded demo tenant iot");
    }
    // globex: un gruppo di allarme con l'admin, come nei DB locali (creato a mano il 12/11/2026). Le suite
    // escalation-*, osmand-ingest, device-onboarding-kit cercano il gruppo di globex con i suoi membri.
    sqlx::query("WITH t AS (SELECT id FROM app.tenants WHERE slug='globex'),
                      g AS (INSERT INTO app.alarm_groups(tenant_id,name) SELECT id,'Centrale Operativa' FROM t
                            WHERE NOT EXISTS (SELECT 1 FROM app.alarm_groups a WHERE a.tenant_id=(SELECT id FROM t)) RETURNING id, tenant_id)
                 INSERT INTO app.alarm_group_members(tenant_id,group_id,user_id)
                 SELECT g.tenant_id, g.id, u.id FROM g JOIN app.users u ON u.tenant_id=g.tenant_id AND u.email='admin@globex.loneworker.eu'")
        .execute(pool).await?;
    // Idempotente a OGNI boot: riallinea gli stati dei moduli dei tenant demo
    // all'insieme atteso. Serve perche' YW_SEED_DEMO crea i tenant solo se assenti,
    // ma un ywdb persistente puo' avere stati moduli vecchi (deriva seed). In dev i
    // tenant demo sono usa-e-getta, quindi li riportiamo sempre allo stato canonico.
    for (slug, active) in [
        ("acme",   "loneworker,iot,consuntivi,interventi,workforce,assistant,giri,cantieri,gps"),
        ("globex", "loneworker,interventi,giri"),
        ("iot",    "iot"),
    ] {
        let codes: Vec<String> = active.split(',').map(|s| s.to_string()).collect();
        sqlx::query(
            "INSERT INTO app.tenant_modules(tenant_id,module_code,state)
             SELECT t.id, m.code, CASE WHEN m.code = ANY($2) THEN 'attivo' ELSE 'non_abilitato' END
             FROM app.tenants t CROSS JOIN app.modules_catalog m
             WHERE t.slug=$1
             ON CONFLICT (tenant_id,module_code) DO UPDATE SET state=EXCLUDED.state, updated_at=now()")
            .bind(slug).bind(&codes).execute(pool).await?;
    }
    Ok(())
}

#[cfg(test)]
mod qa_superadmin_tests {
    use super::*;
    #[test]
    fn superadmin_dei_test_solo_in_sviluppo() {
        assert_eq!(qa_superadmin_seed(false), None, "senza YW_SEED_DEMO=1 il superadmin dei test non si crea");
        let (e, p) = qa_superadmin_seed(true).expect("in sviluppo esiste");
        assert_eq!(e, QA_SUPERADMIN_EMAIL);
        assert_ne!(e, "admin@loneworker.eu", "i test non usano mai il superadmin vero");
        assert!(crate::superadmin::valid_email(e) && !p.is_empty());
    }
}
