use serde_json::json;
use sqlx::Row;
use uuid::Uuid;
use chrono::{DateTime, Utc};
use crate::state::{AppState, TenantEvent};
use crate::{api, privacy};

/// Background worker (system scope, owner connection bypasses RLS).
/// 1) drains the outbox into the native escalation runner (at-least-once)
/// 2) sweeps durable check-in timers using the controllable clock
pub async fn run(st: AppState) {
    loop {
        if let Err(e) = tick(&st).await { tracing::warn!("worker tick error: {e}"); }
        tokio::time::sleep(std::time::Duration::from_secs(2)).await;
    }
}

/// AR-6: watchdog infrastrutturale (server/DB/worker) in un task INDIPENDENTE dal ciclo del
/// worker. Prima girava dentro `tick`: se il worker si bloccava (query appesa, sotto-watchdog
/// lento) si fermava anche chi doveva accorgersene. Ora il battito vecchio apre l'alert «worker».
pub async fn system_watchdog_loop(st: AppState) {
    loop {
        tokio::time::sleep(std::time::Duration::from_secs(60)).await;
        Box::pin(api::system_watchdog(&st)).await;
    }
}

// ============================================================================
// Ciclo di ESCALATION separato (03/12/2026). Prima la consegna degli avvisi ai reperibili girava
// dentro `tick`: con un canale lento o irraggiungibile (relay, sink, Twilio: fino a 8 s per invio,
// invii in fila) il ciclo del worker durava minuti e con lui si fermavano i controlli che APRONO gli
// allarmi salva-vita (check-in scaduti, immobilità, silenzio dei dispositivi) di tutte le aziende.
// Ora:
// - il worker non consegna mai: un nuovo allarme sveglia questo ciclo (`escalation_wake`);
// - ogni azienda ha il suo giro di consegna su un task proprio; il ciclo NON aspetta che finisca,
//   quindi un'azienda lenta non ritarda né le altre né il prossimo risveglio;
// - mai due giri contemporanei per la stessa azienda (il runner è idempotente, ma due giri insieme
//   raddoppierebbero le attese sullo stesso canale); un risveglio arrivato durante un giro rifà il
//   giro appena finisce, così l'allarme nuovo non aspetta la scansione completa;
// - scansione completa di tutte le aziende con allarmi aperti ogni 30 s (ripetizioni, passi
//   successivi, rete di ultima istanza), come prima;
// - battito proprio (`ESC_HEARTBEAT`), controllato dal semaforo di Sistema («Ciclo di escalation»).
// ============================================================================

pub static ESC_HEARTBEAT: std::sync::atomic::AtomicI64 = std::sync::atomic::AtomicI64::new(0);
type TidSet = std::sync::Mutex<std::collections::HashSet<Uuid>>;
static ESC_WAKE: std::sync::LazyLock<(TidSet, tokio::sync::Notify)> =
    std::sync::LazyLock::new(|| (std::sync::Mutex::new(Default::default()), tokio::sync::Notify::new()));
/// Aziende con un giro di consegna in corso (mai due insieme per la stessa azienda) e da quando:
/// un giro fermo da troppo (query bloccata) fa diventare rosso «Ciclo di consegna» in Sistema.
static ESC_RUNNING: std::sync::LazyLock<std::sync::Mutex<std::collections::HashMap<Uuid, std::time::Instant>>> =
    std::sync::LazyLock::new(Default::default);
/// Giri di consegna contemporanei al massimo (aziende diverse). Unico per il processo: se il ciclo
/// viene riavviato dal supervisore, i giri ancora in corso continuano a contare.
/// Resta sotto le connessioni del pool owner (12) così i controlli salva-vita trovano sempre posto.
const ESC_MAX_PARALLEL: usize = 8;
static ESC_SEM: std::sync::LazyLock<std::sync::Arc<tokio::sync::Semaphore>> =
    std::sync::LazyLock::new(|| std::sync::Arc::new(tokio::sync::Semaphore::new(ESC_MAX_PARALLEL)));

/// Un lock avvelenato (panic altrove mentre era tenuto) non deve fermare le consegne per sempre.
fn esc_lock<T>(m: &std::sync::Mutex<T>) -> std::sync::MutexGuard<'_, T> { m.lock().unwrap_or_else(|e| e.into_inner()) }

/// Chiede un giro di consegna subito per l'azienda (nuovo allarme, presa in carico, chiusura...).
pub fn escalation_wake(tid: Uuid) {
    esc_lock(&ESC_WAKE.0).insert(tid);
    ESC_WAKE.1.notify_one();
}

/// Il giro in corso da più tempo, in secondi (0 se nessuno): per il semaforo di Sistema.
pub fn escalation_longest_run_secs() -> u64 {
    esc_lock(&ESC_RUNNING).values().map(|t| t.elapsed().as_secs()).max().unwrap_or(0)
}

/// Toglie l'azienda dai giri in corso anche se il giro va in panic (altrimenti resterebbe bloccata).
struct EscRunGuard(Uuid);
impl Drop for EscRunGuard {
    fn drop(&mut self) {
        esc_lock(&ESC_RUNNING).remove(&self.0);
        // risvegli arrivati durante il giro (di questa o di altre aziende in attesa di un posto):
        // il ciclo li riprende subito invece di aspettare il passaggio dei 2 s
        if !esc_lock(&ESC_WAKE.0).is_empty() { ESC_WAKE.1.notify_one(); }
    }
}

/// Segna l'azienda come «giro in corso»; None se ce n'è già uno.
fn esc_try_claim(tid: Uuid) -> Option<EscRunGuard> {
    let mut r = esc_lock(&ESC_RUNNING);
    if r.contains_key(&tid) { return None; }
    r.insert(tid, std::time::Instant::now());
    Some(EscRunGuard(tid))
}

/// Un giro di consegna per l'azienda; a fine giro, se ha inviato qualcosa, la Centrale si aggiorna
/// (lo stato degli invii compare subito, non al prossimo evento).
async fn esc_run_and_publish(st: &AppState, tid: Uuid) -> (i64, i64) {
    let last: i64 = sqlx::query_scalar("SELECT COALESCE(max(id),0) FROM app.esc_delivery_log WHERE tenant_id=$1")
        .bind(tid).fetch_one(&st.owner_pool).await.unwrap_or(0);
    let (seen, delivered) = Box::pin(api::escalation_delivery_run_tenant(st, tid)).await;
    if delivered > 0 {
        let ids: Vec<Uuid> = sqlx::query_scalar("SELECT DISTINCT incident_id FROM app.esc_delivery_log WHERE tenant_id=$1 AND id>$2 AND incident_id IS NOT NULL")
            .bind(tid).bind(last).fetch_all(&st.owner_pool).await.unwrap_or_default();
        if !ids.is_empty() {
            crate::api::publish_event(st, TenantEvent{tenant_id:tid,payload:json!({"type":"notify_sent","incident_ids":ids})}).await;
        }
    }
    (seen, delivered)
}

/// Giro di consegna chiesto a mano (pulsante dell'amministratore): rispetta la regola «un giro per
/// azienda alla volta» aspettando quello in corso (fino a 60 s), così non si sovrappone al ciclo.
pub async fn escalation_run_now(st: &AppState, tid: Uuid) -> Option<(i64, i64)> {
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(60);
    let guard = loop {
        if let Some(g) = esc_try_claim(tid) { break g; }
        if std::time::Instant::now() >= deadline { return None; }
        tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    };
    let out = esc_run_and_publish(st, tid).await;
    drop(guard);
    Some(out)
}

pub async fn escalation_loop(st: AppState) {
    let full_every = std::time::Duration::from_secs(30);
    let mut last_full: Option<std::time::Instant> = None;
    loop {
        ESC_HEARTBEAT.store(chrono::Utc::now().timestamp(), std::sync::atomic::Ordering::Relaxed);
        let mut tids: Vec<Uuid> = {
            let running: std::collections::HashSet<Uuid> = esc_lock(&ESC_RUNNING).keys().cloned().collect();
            let mut s = esc_lock(&ESC_WAKE.0);
            // si prendono solo le aziende senza un giro in corso; le altre restano in attesa
            let take: Vec<Uuid> = s.iter().filter(|t| !running.contains(t)).cloned().collect();
            for t in &take { s.remove(t); }
            take
        };
        if last_full.is_none_or(|t| t.elapsed() >= full_every) {
            last_full = Some(std::time::Instant::now());
            for t in Box::pin(api::escalation_scan_tenants(&st)).await { if !tids.contains(&t) { tids.push(t); } }
        }
        for tid in tids {
            let Ok(permit) = ESC_SEM.clone().try_acquire_owned() else {
                // troppi giri insieme: resta in attesa; si riparte quando un giro finisce (Drop del
                // guard) o al passaggio dei 2 s, senza girare a vuoto
                esc_lock(&ESC_WAKE.0).insert(tid);
                continue;
            };
            let Some(guard) = esc_try_claim(tid) else { continue; }; // giro già in corso
            let st2 = st.clone();
            tokio::spawn(async move {
                let _g = guard; let _p = permit;
                esc_run_and_publish(&st2, tid).await;
            });
        }
        // risveglio immediato su nuovo allarme, altrimenti ogni 2 s
        let _ = tokio::time::timeout(std::time::Duration::from_secs(2), ESC_WAKE.1.notified()).await;
    }
}

async fn tick(st: &AppState) -> anyhow::Result<()> {
    // heartbeat monitoring: timestamp dell'ultimo giro del worker (per il cruscotto superadmin).
    st.worker_heartbeat.store(chrono::Utc::now().timestamp(), std::sync::atomic::Ordering::Relaxed);
    // STACK: ogni sub-worker è una `async fn` con future profondo (debug: frame grandi). Se awaitati
    // direttamente, il future di `tick` conterrebbe TUTTI i loro stati come campi annidati (somma dei
    // sotto-alberi) -> il frame di poll cresce fino allo stack-overflow sotto carico. `Box::pin` sposta
    // ciascun future sullo heap: `tick` tiene solo puntatori e la profondità di stack resta limitata.
    Box::pin(drain_outbox(st)).await?;
    Box::pin(sweep_checkins(st)).await?;
    use std::sync::atomic::{AtomicU64, Ordering};
    static N: AtomicU64 = AtomicU64::new(0);
    let n = N.fetch_add(1, Ordering::Relaxed);
    // watchdog silenzio dispositivi personali (salva-vita): ~ogni 10s
    if n % 5 == 2 { if let Err(e) = Box::pin(gps_silence_watchdog(st)).await { tracing::warn!("gps silence watchdog: {e}"); } }
    // SL-2: immobilità (preavviso «Stai bene?» + allarme): ~ogni 10s
    if n % 5 == 4 { Box::pin(api::immobility_watchdog(st)).await; }
    // CA-12: ronde pianificate non svolte -> incidente «Ronda mancata» (~ogni 30 s)
    if n % 15 == 13 { Box::pin(api::patrol_missed_watchdog(st)).await; }
    if n % 30 == 23 { Box::pin(api::stale_open_watchdog(st)).await; } // CA-17
    if n % 300 == 37 { Box::pin(crate::field::maintenance_autogen(st)).await; } // CA-20: manutenzioni generate da sole (~10 min)
    // #7 conservazione dei dati per azienda (Parametri «privacy.retention_days», 0 = mai): ~ogni ora (1800 tick * 2s)
    if n % 1800 == 0 { Box::pin(privacy::purge_retention(st)).await; }
    if n % 1800 == 900 { api::purge_connect_attempts(st).await; }
    if n % 1800 == 450 { api::ai_housekeeping(st).await; } // AI-11: proposte dell'agente usate o scadute
    // (03/12/2026) la consegna dell'escalation NON gira più qui: vedi escalation_loop
    // F3 annunci Slack on-call (onchange/schedulati): ~ogni minuto, best-effort
    if n % 30 == 11 { Box::pin(api::slack_announce_scan(st)).await; }
    // S1 heartbeat monitor nativo: ~ogni 30s controlla i monitor scaduti
    if n % 15 == 3 { Box::pin(api::heartbeat_watchdog(st)).await; }
    // IoT Fase 3: watchdog offline dei device IoT (alert in vista separata) ~ogni 6s
    if n % 3 == 1 { if let Err(e) = Box::pin(api::iot_offline_watchdog(st)).await { tracing::warn!("iot watchdog: {e}"); } }
    // (AR-6) il watchdog infrastrutturale NON gira più qui: vedi system_watchdog_loop
    // SA-5: sospensioni programmate dal superadmin giunte a scadenza: ~ogni 60s
    if n % 30 == 17 { Box::pin(api::tenant_suspension_scan(st)).await; }
    if n % 30 == 19 { Box::pin(api::secrets_sync(st)).await; } // chiave dei segreti tra istanze
    if n % 30 == 29 { Box::pin(crate::integrations::key_rotation_scan(st)).await; } // PL-18: promemoria di rotazione delle chiavi
    Ok(())
}

// ============================================================================
// Watchdog NATIVO del silenzio dei dispositivi personali (modulo `gps`).
// Sicurezza: un badge/tracker che smette di trasmettere (spento, scarico, fuori copertura,
// manomesso) non può più segnalare SOS o caduta. Oltre la soglia `silence_after_s` dello
// strumento gps/alarm_map (default 600 s, 0 = disattivo) si apre un incidente `perdita_contatto`.
// Perimetro: SOLO i badge IN SERVIZIO (`service_state='in_servizio'`, mig 0128), cioè messi in
// servizio esplicitamente e assegnati a un lavoratore. In attesa di messa in servizio o fuori
// servizio = visibili in console, nessun allarme.
// Riferimento del conteggio = GREATEST(ultimo contatto, `silence_armed_at`): l'armamento avviene
// alla MESSA IN SERVIZIO e a ogni passaggio di consegne (trigger DB). Così un badge appena messo
// in servizio che non ha MAI trasmesso fa scattare l'allarme alla soglia (proprio il caso del badge
// consegnato spento), mentre upgrade e consegne non generano allarmi a raffica.
// Il contatto è qualsiasi pacchetto autenticato, anche senza fix: mai l'ultima posizione.
// Un episodio di silenzio = un incidente: l'idem è legato al riferimento del conteggio, quindi lo
// stesso silenzio non si duplica e un nuovo silenzio (dopo un contatto o una nuova consegna) ne
// apre uno nuovo.
// ============================================================================
pub async fn gps_silence_watchdog(st: &AppState) -> anyhow::Result<()> {
    let now = st.clock.now();
    // Q4 (PO 24/11/2026): silenzio sorvegliato solo durante il turno; vale anche per l'app.
    // Turno = turno aperto nell'app, oppure (solo badge) un turno pianificato che copre adesso.
    let rows = sqlx::query(
        "SELECT d.id AS device_id, d.tenant_id, d.source, d.external_id, d.last_lat, d.last_lon, d.last_seen_at, d.last_pos_at,
                d.silence_armed_at, sh.since AS shift_since, (SELECT u.phone FROM app.users u WHERE u.id=d.assigned_user) AS user_phone
         FROM app.devices d
         -- SL-11 (decisione PO 30/11/2026): sorvegliato anche con l'azienda sospesa (salva-vita)
         JOIN app.tenants tn ON tn.id=d.tenant_id
         LEFT JOIN LATERAL (SELECT min(x) AS since FROM (
               SELECT s.started_at AS x FROM app.shifts s
                WHERE s.tenant_id=d.tenant_id AND s.user_id=d.assigned_user AND s.state='in_corso'
               UNION ALL
               SELECT p.starts_at FROM app.shift_plans p
                WHERE d.source='gps' AND p.tenant_id=d.tenant_id AND p.user_id=d.assigned_user
                  AND p.state<>'annullato' AND p.starts_at <= $1 AND p.ends_at > $1) q) sh ON true
         WHERE COALESCE(d.enabled,true) AND d.assigned_user IS NOT NULL AND (
               (d.source='gps' AND d.service_state='in_servizio' AND d.silence_armed_at IS NOT NULL
                AND EXISTS (SELECT 1 FROM app.tenant_modules m WHERE m.tenant_id=d.tenant_id AND m.module_code=ANY($2) AND m.state='attivo'))
            OR (d.source='pwa' AND sh.since IS NOT NULL
                AND EXISTS (SELECT 1 FROM app.tenant_modules m WHERE m.tenant_id=d.tenant_id AND m.module_code=ANY($3) AND m.state='attivo')
                -- chi ha un badge in servizio è sorvegliato dal badge: l'app non raddoppia gli allarmi
                AND NOT EXISTS (SELECT 1 FROM app.devices g WHERE g.tenant_id=d.tenant_id AND g.assigned_user=d.assigned_user
                                  AND g.source='gps' AND g.service_state='in_servizio' AND COALESCE(g.enabled,true))))")
        // SL-20: moduli dalla matrice unica modules::FEATURE_MODULES
        .bind(now).bind(crate::modules::feature_modules("badge_silence")).bind(crate::modules::feature_modules("app_silence"))
        .fetch_all(&st.owner_pool).await?;
    let mut gcfg: std::collections::HashMap<Uuid, (i64, bool)> = std::collections::HashMap::new();
    let mut acfg: std::collections::HashMap<Uuid, (i64, i64)> = std::collections::HashMap::new();
    for r in rows {
        let tid: Uuid = r.get("tenant_id");
        let source: String = r.get("source");
        let app = source == "pwa";
        let shift_since: Option<DateTime<Utc>> = r.try_get("shift_since").ok().flatten();
        let last: Option<DateTime<Utc>> = r.try_get("last_seen_at").ok().flatten();
        let last_pos: Option<DateTime<Utc>> = r.try_get("last_pos_at").ok().flatten();
        let armed: Option<DateTime<Utc>> = r.try_get("silence_armed_at").ok().flatten();
        let mut warn_s = 0i64;
        let (after, reference) = if app {
            let (after, w) = match acfg.get(&tid) { Some(v) => *v, None => {
                let cfg = api::tool_config(st, tid, "loneworker", "app_silence").await;
                let v = (cfg.get("app_silence_after_s").and_then(|v| v.as_i64()).unwrap_or(900),
                         cfg.get("app_silence_warn_s").and_then(|v| v.as_i64()).unwrap_or(120));
                acfg.insert(tid, v); v } };
            warn_s = w;
            // l'app conta dall'ultimo segno di vita (battito o posizione) o dall'inizio del turno
            (after, [last, last_pos, shift_since].into_iter().flatten().max())
        } else {
            let (after, shift_only) = match gcfg.get(&tid) { Some(v) => *v, None => {
                let cfg = api::tool_config(st, tid, "gps", "alarm_map").await;
                let v = (cfg.get("silence_after_s").and_then(|v| v.as_i64()).unwrap_or(600),
                         // PO 25/11 sera: «solo in turno» è opt-in, il default è sorvegliare sempre
                         cfg.get("silence_shift_only").and_then(|v| v.as_str()).map(|s| s == "si").unwrap_or(false));
                gcfg.insert(tid, v); v } };
            if shift_only && shift_since.is_none() { continue; } // fuori turno: non sorvegliato
            (after, [last, armed, if shift_only { shift_since } else { None }].into_iter().flatten().max())
        };
        if after <= 0 { continue; }
        let Some(reference) = reference else { continue; };
        // Decisione PO 25/11 sera: prima dell'allarme di silenzio dell'app, un avviso al lavoratore
        // («Sei ancora lì?»): il telefono può aver sospeso l'app a schermo bloccato. Un SMS per
        // episodio; aprire l'app (battito) annulla tutto.
        if app && warn_s > 0 && warn_s < after && silence_exceeded(now, reference, after).is_none() {
            if let Some(silent) = silence_exceeded(now, reference, after - warn_s) {
                let dev: Uuid = r.get("device_id");
                if prewarn_once(dev, reference) {
                    if let Some(phone) = r.try_get::<Option<String>,_>("user_phone").ok().flatten().filter(|p| !p.trim().is_empty()) {
                        let text = format!("YouWorkforce: la tua app di sicurezza non dà segni di vita da {} minuti. Aprila ora: tra circa {} minuti parte l'allarme ai reperibili.",
                            silent / 60, ((after - silent).max(60)) / 60);
                        let res = api::send_worker_sms(st, &phone, &text).await;
                        tracing::info!("silenzio app: preavviso al lavoratore (tenant {tid}, esito {})", res);
                    }
                }
            }
            continue;
        }
        let Some(silent_for) = silence_exceeded(now, reference, after) else { continue; };
        let ext: String = r.get("external_id");
        let srcev = format!("{}-silence-{}-{}", if app { "app" } else { "gps" }, ext, reference.timestamp_millis());
        // già segnalato questo episodio? (evita una scrittura per tick per ogni device silente)
        let seen: Option<i32> = sqlx::query_scalar("SELECT 1 FROM app.events WHERE tenant_id=$1 AND idem_key=$2")
            .bind(tid).bind(&srcev).fetch_optional(&st.owner_pool).await?;
        if seen.is_some() { continue; }
        let res = api::persist_ingest(st, tid, api::Normalized{ device_id: None,
            source: source.clone(),
            source_event: srcev.clone(),
            idem: srcev.clone(),
            etype: "perdita_contatto".into(),
            device_external_id: Some(ext.clone()),
            site_name: None,
            lat: r.try_get("last_lat").ok(), lon: r.try_get("last_lon").ok(), accuracy_m: None,
            correlation: srcev,
            payload: json!({"watchdog":"silenzio","channel": if app { "app" } else { "badge" },
                "last_seen_at":last,"last_pos_at":last_pos,"shift_since":shift_since,
                "armed_from":armed,"never_seen":last.is_none() && last_pos.is_none(),
                "silence_after_s":after,"silent_for_s":silent_for}),
            indoor: false, beacon_uid: None, zone: None,
        }).await;
        if let Err(e) = res { tracing::error!("watchdog silenzio {ext} tenant {tid}: incidente non creato: {:?}", e); }
    }
    Ok(())
}

/// Un solo preavviso per episodio di silenzio (device + inizio del silenzio). In memoria: dopo un
/// riavvio al massimo un preavviso in più, mai un allarme in meno.
fn prewarn_once(dev: Uuid, reference: DateTime<Utc>) -> bool {
    static SEEN: std::sync::OnceLock<std::sync::Mutex<std::collections::HashMap<Uuid, DateTime<Utc>>>> = std::sync::OnceLock::new();
    let mut m = SEEN.get_or_init(|| std::sync::Mutex::new(std::collections::HashMap::new())).lock().unwrap();
    if m.get(&dev) == Some(&reference) { return false; }
    m.insert(dev, reference);
    true
}

/// Silenzio oltre la soglia? Ritorna i secondi di silenzio solo se `> after` (alla soglia esatta
/// non scatta). Pura: testata in unità.
pub fn silence_exceeded(now: DateTime<Utc>, reference: DateTime<Utc>, after: i64) -> Option<i64> {
    if after <= 0 { return None; }
    let s = (now - reference).num_seconds();
    if s > after { Some(s) } else { None }
}

#[cfg(test)]
mod silence_tests {
    use super::*;
    use chrono::TimeZone;
    fn t(s: i64) -> DateTime<Utc> { Utc.with_ymd_and_hms(2026, 1, 1, 8, 0, 0).unwrap() + chrono::Duration::seconds(s) }

    #[test]
    fn before_and_at_threshold_no_alarm() {
        assert_eq!(silence_exceeded(t(599), t(0), 600), None);
        assert_eq!(silence_exceeded(t(600), t(0), 600), None);
    }
    #[test]
    fn after_threshold_alarm() {
        assert_eq!(silence_exceeded(t(601), t(0), 600), Some(601));
    }
    #[test]
    fn disabled_threshold_never_alarms() {
        assert_eq!(silence_exceeded(t(100_000), t(0), 0), None);
    }
}


async fn drain_outbox(st: &AppState) -> anyhow::Result<()> {
    // claim with a lease so a restart doesn't drop pending sends
    let rows = sqlx::query(
        "UPDATE app.outbox SET state='in_flight', attempts=attempts+1, claimed_until=now()+interval '30 seconds'
         WHERE id IN (
            SELECT id FROM app.outbox
            WHERE (state='pending' AND next_attempt_at <= now()) OR (state='in_flight' AND claimed_until < now())
            ORDER BY created_at LIMIT 10 FOR UPDATE SKIP LOCKED)
         RETURNING id, tenant_id, kind, payload, attempts")
        .fetch_all(&st.owner_pool).await?;

    for r in rows {
        let id: Uuid = r.get("id");
        let tid: Uuid = r.get("tenant_id");
        let payload: serde_json::Value = r.get("payload");
        let attempts: i32 = r.get("attempts");
        let kind: String = r.try_get("kind").unwrap_or_else(|_| "notify".into());
        let incident_id = payload.get("incident_id").and_then(|v| v.as_str()).and_then(|s| Uuid::parse_str(s).ok());
        let _ = attempts; // lease gia' incrementato; la consegna nativa e' idempotente, nessun requeue
        // Consegna NATIVA (self-contained): 'notify' scatena subito il runner nativo
        // (escalation_delivery_run_tenant, idempotente, latenza ~drain); 'close' e' no-op (il
        // runner nativo smette da se' quando l'incidente risulta chiuso). La riga outbox si chiude.
        sqlx::query("UPDATE app.outbox SET state='done' WHERE id=$1").bind(id).execute(&st.owner_pool).await?;
        if kind == "notify" {
            if let Some(iid) = incident_id {
                let _ = sqlx::query("INSERT INTO app.incident_timeline(tenant_id,incident_id,kind,detail) VALUES($1,$2,'notify_dispatched',$3)")
                    .bind(tid).bind(iid).bind(json!({"engine":"native"})).execute(&st.owner_pool).await;
            }
            // 03/12/2026: la consegna NON gira più qui dentro. Prima il runner del tenant (invii
            // SMS/voce/email in fila, fino a 8 s l'uno con un canale lento) girava nel ciclo del
            // worker: check-in scaduti, immobilità e silenzio di TUTTE le aziende aspettavano.
            // Ora si sveglia il ciclo di escalation (escalation_loop), che consegna subito.
            escalation_wake(tid);
            crate::api::publish_event(&st, TenantEvent{tenant_id:tid,payload:json!({"type":"notify_sent","incident_id":incident_id})}).await;
        }
    }
    Ok(())
}

async fn sweep_checkins(st: &AppState) -> anyhow::Result<()> {
    // SL-5: UN check-in scaduto per transazione. Prima il check-in veniva marcato 'scaduto' in blocco
    // e l'incidente creato dopo, fuori transazione: un errore a metà lasciava il check-in scaduto
    // SENZA allarme (e non sarebbe più stato ripreso). Ora marcatura, evento, incidente e notifica
    // si confermano insieme o per niente; FOR UPDATE SKIP LOCKED evita doppioni tra istanze.
    let now = st.clock.now();
    for _ in 0..500 {
        let mut tx = st.owner_pool.begin().await?;
        let row = sqlx::query(
            "SELECT c.id, c.tenant_id, c.user_id, c.site_id FROM app.checkins c
              WHERE c.state='attivo' AND c.due_at <= $1
                -- SL-11 (decisione PO 30/11/2026): il check-in scaduto fa scattare l'allarme anche con l'azienda sospesa
              ORDER BY c.due_at LIMIT 1 FOR UPDATE SKIP LOCKED")
            .bind(now).fetch_optional(&mut *tx).await?;
        let Some(r) = row else { tx.rollback().await?; break; };
        let cid: Uuid = r.get("id");
        let tid: Uuid = r.get("tenant_id");
        let uid: Option<Uuid> = r.try_get("user_id").ok().flatten();
        sqlx::query("UPDATE app.checkins SET state='scaduto' WHERE id=$1 AND tenant_id=$2").bind(cid).bind(tid).execute(&mut *tx).await?;
        // Fase C gating: un profilo attivo del lavoratore può disabilitare il trigger mancato_checkin
        // (fail-open). Il check-in resta 'scaduto', ma non si apre l'incidente.
        if crate::api::trigger_suppressed(st, tid, uid, None, "mancato_checkin").await {
            tx.commit().await?;
            crate::api::audit(st, tid, "system", "trigger_suppressed_by_profile", json!({"etype":"mancato_checkin","user_id":uid})).await;
            continue;
        }
        // SL-6: sede del check-in, altrimenti quella del lavoratore se univoca; lavoratore sull'incidente
        let mut site_id: Option<Uuid> = r.try_get("site_id").ok().flatten();
        if site_id.is_none() { if let Some(u) = uid { site_id = crate::api::user_single_site(st, tid, u).await; } }
        let correlation = Uuid::new_v4().to_string();
        let ev = sqlx::query(
            "INSERT INTO app.events(tenant_id,source,source_event,idem_key,site_id,etype,origin_ts,received_ts,correlation)
             VALUES($1,'core',$2,$2,$3,'mancato_checkin',$4,$4,$5)
             ON CONFLICT (tenant_id,source,idem_key) DO NOTHING RETURNING id")
            .bind(tid).bind(format!("checkin-{cid}")).bind(site_id).bind(now).bind(&correlation).fetch_optional(&mut *tx).await?;
        let Some(ev) = ev else { tx.commit().await?; continue; }; // già gestito
        let eid: Uuid = ev.get("id");
        let pri = crate::api::alarm_priority(st, tid, "mancato_checkin").await;
        let irow = sqlx::query(
            "INSERT INTO app.incidents(tenant_id,event_id,site_id,etype,correlation,priority,worker_user_id) VALUES($1,$2,$3,'mancato_checkin',$4,$6,$5) RETURNING id")
            .bind(tid).bind(eid).bind(site_id).bind(&correlation).bind(uid).bind(pri).fetch_one(&mut *tx).await?;
        let iid: Uuid = irow.get("id");
        sqlx::query("INSERT INTO app.incident_timeline(tenant_id,incident_id,kind,detail) VALUES($1,$2,'notify_requested',$3)")
            .bind(tid).bind(iid).bind(json!({"etype":"mancato_checkin","checkin_id":cid})).execute(&mut *tx).await?;
        sqlx::query("INSERT INTO app.outbox(tenant_id,kind,payload) VALUES($1,'notify',$2)")
            .bind(tid).bind(json!({"incident_id":iid,"summary":format!("mancato_checkin [{}]",correlation),"dedup":correlation,"integration_key":"","etype":"mancato_checkin","details":format!("mancato check-in; correlazione={}",correlation)}))
            .execute(&mut *tx).await?;
        tx.commit().await?;
        crate::api::publish_event(&st, TenantEvent{tenant_id:tid,payload:json!({"type":"incident_opened","incident_id":iid,"etype":"mancato_checkin"})}).await;
    }
    Ok(())
}
