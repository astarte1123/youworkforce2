//! Sigillo «Privacy e sicurezza verificate · GDPR · NIS2» (03/12/2026, docs/sigillo-privacy-sicurezza.md).
//!
//! Il sigillo compare all'accesso, nell'intestazione della console e nei documenti generati SOLO se tutti
//! i controlli automatici qui sotto sono verdi. Basta un rosso perché sparisca: nessuna scritta falsa.
//! Non è una certificazione: sono controlli tecnici del prodotto. DPIA, informative, registro dei
//! trattamenti e contratti restano a carico dell'azienda (lo dice anche la finestra «Cosa verifichiamo»).
//!
//! Due ambiti:
//! - installazione (`platform`): registro della piattaforma, secondo fattore dei superadmin, https e
//!   cookie sicuri, nessuna modalità di prova, backup della notte, nessun canale in chiaro dei
//!   dispositivi, prove della versione superate. È quello che decide il sigillo nella pagina di accesso.
//! - azienda: il proprio registro attività, la conservazione dei dati, il secondo fattore di chi
//!   amministra (Autentika), l'AI (dati sanitari solo a un server interno, collegamento cifrato).
//!   Il sigillo dentro la console e nei documenti richiede installazione E azienda tutte verdi.
//!
//! Il calcolo (`evaluate_*`) è puro sui fatti raccolti (`gather_*`): i test unitari spengono un
//! controllo alla volta e verificano che il sigillo sparisca. Ricalcolo all'avvio, ogni ora, e a
//! richiesta di chi amministra («Ricontrolla adesso»).

use axum::{extract::{Path, State}, http::{HeaderMap, StatusCode}, Json};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;

use crate::api::{audit, err, ise, require_super, require_tenant, R};
use crate::state::AppState;

/// I nove controlli, nell'ordine in cui si mostrano. (chiave, etichetta, dove si corregge)
pub const CHECKS: &[(&str, &str, &str)] = &[
    ("registro", "Registro attività integro (catena di impronte)", "Privacy e audit › Registro attività"),
    ("conservazione", "Conservazione dei dati impostata", "Parametri › Privacy"),
    ("mfa", "Secondo fattore per chi amministra", "Accesso con Autentika (amministratori dell'azienda) e codice dell'app per i superadmin"),
    ("https", "Collegamento cifrato e cookie sicuri", "Chi gestisce il server: indirizzo pubblico in https"),
    ("prova", "Nessuna modalità di prova attiva", "Chi gestisce il server: installazione di prova"),
    ("backup", "Backup della notte riuscito", "Chi gestisce il server: backup notturno"),
    ("ai_sanitari", "Dati sanitari all’AI solo su server interno", "Parametri › Intelligenza artificiale"),
    ("canali", "Nessun canale in chiaro (dispositivi, AI)", "Chi gestisce il server (dispositivi) · Parametri › Intelligenza artificiale (AI)"),
    ("prove", "Prove di privacy e sicurezza della versione superate", "Chi gestisce il server: collaudo della versione installata"),
];
/// Controlli solo dell'azienda / solo dell'installazione (gli altri valgono per entrambe).
const TENANT_ONLY: &[&str] = &["conservazione", "ai_sanitari"];
const PLATFORM_ONLY: &[&str] = &["https", "prova", "backup", "prove"];
/// Controlli che l'amministratore dell'azienda può sistemare da solo (gli altri: «avvisa chi gestisce il server»).
pub const TENANT_FIXABLE: &[&str] = &["registro", "conservazione", "mfa", "ai_sanitari", "canali"];

/// Prove automatiche di privacy e sicurezza che il collaudo della versione deve aver superato
/// (qa/compliance-gate.sh le esegue e scrive compliance-gate.json con il commit provato).
pub const REQUIRED_SUITES: &[&str] = &[
    "auth-hardening", "csrf-hardening", "ratelimit-hardening", "session-hardening", "session-duration-e2e",
    "uploads-security-e2e", "access-guards-e2e", "access-compliance-e2e", "ai-guards-e2e", "users-privacy-e2e",
    "cross-tenant-refs-e2e", "secret-key-e2e", "crypto-e2e", "superadmin-mfa-e2e", "superadmin-hardening-e2e",
    "platform-security-e2e", "autentika-login-e2e", "security-hardening2-e2e", "iam-guardrails-e2e",
    "gdpr-audit-e2e", "gdpr-anonymize-full-e2e", "hardening-audit-devices-e2e", "owner-pool-audit",
    "secret-columns-check", "real-superadmin-check", "audit-chain-check", "compliance-seal-e2e",
];

pub const GIT_COMMIT: &str = env!("YW_GIT_COMMIT");

/// `ok` è sempre l'esito vero del controllo. `required` è la regola del superadmin (Parametri della
/// piattaforma › Sigillo privacy e sicurezza): un controllo non richiesto non toglie il sigillo, ma il
/// suo esito vero resta scritto ovunque (finestra «Cosa verifichiamo», superadmin, documenti).
#[derive(Clone, Debug, PartialEq)]
pub struct Check { pub key: &'static str, pub ok: bool, pub detail: String, pub required: bool }
fn ck(key: &'static str, ok: bool, detail: impl Into<String>) -> Check { Check { key, ok, detail: detail.into(), required: true } }
impl Check {
    /// conta per il sigillo: superato, oppure non richiesto dal superadmin
    pub fn passes(&self) -> bool { self.ok || !self.required }
}
/// Sigillo presente: ci sono tutti i controlli attesi e ognuno è superato o non richiesto.
pub fn sealed_by(v: &[Check], n: usize) -> bool { v.len() == n && v.iter().all(|c| c.passes()) }

// ------------------------------------------------------------------ regole del superadmin

/// Chiave del parametro «richiesto» di un controllo.
pub fn rule_key(check: &str) -> String { format!("sigillo.richiesto_{check}") }
/// Il controllo è richiesto per il sigillo? Senza parametro registrato (o senza valori caricati) sì:
/// in dubbio il controllo conta.
pub fn required(check: &str) -> bool {
    let k = rule_key(check);
    crate::settings::param(&k).map(|_| crate::settings::platform_int(&k) != 0).unwrap_or(true)
}
/// Applica le regole correnti (lette al momento: un cambio vale subito, su tutte le istanze entro un minuto).
pub fn apply_rules(v: Vec<Check>, req: impl Fn(&str) -> bool) -> Vec<Check> {
    v.into_iter().map(|mut c| { c.required = req(c.key); c }).collect()
}
fn with_rules(v: Vec<Check>) -> Vec<Check> { apply_rules(v, required) }

// ------------------------------------------------------------------ fatti

#[derive(Clone, Debug, Default)]
pub struct GateFacts { pub found: bool, pub commit: String, pub at: String, pub suites: Vec<(String, i64, i64)>, pub problem: Option<String> }

#[derive(Clone, Debug)]
pub struct PlatformFacts {
    /// catena 'platform' del registro: (integra, spiegazione)
    pub audit: (bool, String),
    pub superadmin_mfa_required: bool,
    pub superadmins_without_mfa: i64,
    pub public_base: String,
    pub cookie_secure_off: bool,
    pub test_clock: bool,
    pub seed_demo: bool,
    pub sink_url: bool,
    /// ore dall'ultimo backup riuscito (None = mai) e se l'ultimo tentativo è fallito
    pub backup_ok_age_h: Option<i64>,
    pub backup_last_failed: bool,
    pub backup_max_h: i64,
    pub mqtt_plain: bool,
    pub teltonika_plain: bool,
    pub build_commit: String,
    pub gate: GateFacts,
}

#[derive(Clone, Debug)]
pub enum AiFacts {
    None,
    /// fornitore esterno (Internet): l'indirizzo è conforme (https), altrimenti il problema
    External { channel_ok: Result<(), String> },
    /// server dichiarato interno: indirizzi tutti nella rete interna/macchina stessa? collegamento https?
    OnPrem { internal: Result<(), String>, https: bool },
    /// collegamento AI presente ma non leggibile (errore del DB, chiave dei segreti bloccata):
    /// non si sa dove vanno i dati -> entrambi i controlli rossi
    Unknown(String),
}

#[derive(Clone, Debug)]
pub struct TenantFacts {
    pub audit: (bool, String),
    pub retention_days: i64,
    /// massimo ammesso dal superadmin (Parametri della piattaforma › Sigillo privacy e sicurezza)
    pub retention_max_days: i64,
    pub autentika_enabled: bool,
    pub ai: AiFacts,
}

// ------------------------------------------------------------------ calcolo puro

pub fn evaluate_platform(f: &PlatformFacts) -> Vec<Check> {
    let mut v = vec![];
    v.push(ck("registro", f.audit.0, f.audit.1.clone()));
    v.push(if !f.superadmin_mfa_required {
        ck("mfa", false, "il codice dell'app (secondo fattore) non è obbligatorio per i superadmin: installazione dimostrativa")
    } else if f.superadmins_without_mfa > 0 {
        ck("mfa", false, format!("{} superadmin attivi senza codice dell'app (secondo fattore)", f.superadmins_without_mfa))
    } else { ck("mfa", true, "tutti i superadmin entrano con password e codice dell'app") });
    let base = f.public_base.trim().to_lowercase();
    v.push(if !base.starts_with("https://") {
        ck("https", false, if base.is_empty() { "indirizzo pubblico dell'installazione non impostato (serve https://…)".to_string() }
            else { format!("l'indirizzo pubblico non è in https: {}", f.public_base.trim()) })
    } else if f.cookie_secure_off {
        ck("https", false, "i cookie sicuri sono spenti (Parametri della piattaforma › Rete)")
    } else { ck("https", true, "indirizzo pubblico in https, cookie di sessione solo su collegamento cifrato") });
    let mut prova = vec![];
    if f.test_clock { prova.push("orologio di prova attivo"); }
    if f.seed_demo { prova.push("dati e utenti dimostrativi attivi"); }
    if f.sink_url { prova.push("allarmi verso un ricevitore di prova"); }
    v.push(if prova.is_empty() { ck("prova", true, "installazione di produzione") }
        else { ck("prova", false, format!("installazione di prova: {}", prova.join(", "))) });
    v.push(match f.backup_ok_age_h {
        _ if f.backup_last_failed => ck("backup", false, "l'ultimo backup è fallito"),
        None => ck("backup", false, "nessun backup riuscito registrato: lo script di backup non ha mai inviato l'esito"),
        Some(h) if h > f.backup_max_h => ck("backup", false, format!("ultimo backup riuscito {h} ore fa (limite {} ore)", f.backup_max_h)),
        Some(h) => ck("backup", true, format!("ultimo backup riuscito {h} ore fa")),
    });
    let mut chiaro = vec![];
    if f.mqtt_plain { chiaro.push("porta MQTT in chiaro dei sensori accesa"); }
    if f.teltonika_plain { chiaro.push("ricezione Teltonika in chiaro (TCP senza cifratura) accesa: passa i badge alla porta cifrata e spegnila (Parametri della piattaforma › Dispositivi)"); }
    v.push(if chiaro.is_empty() { ck("canali", true, "dispositivi solo su collegamenti cifrati") }
        else { ck("canali", false, chiaro.join("; ")) });
    v.push(gate_check(&f.build_commit, &f.gate));
    v
}

fn gate_check(build: &str, g: &GateFacts) -> Check {
    // build.rs aggiunge «-dirty» se l'eseguibile è compilato con modifiche non registrate in git:
    // quel codice non è mai stato collaudato, anche se il collaudo porta lo stesso commit.
    if build.ends_with("-dirty") { return ck("prove", false, "eseguibile compilato con modifiche non registrate in git: non è la versione collaudata"); }
    if build.len() != 40 { return ck("prove", false, "versione installata sconosciuta (eseguibile compilato senza git)"); }
    if let Some(p) = &g.problem { return ck("prove", false, p.clone()); }
    if !g.found { return ck("prove", false, "nessun collaudo registrato per questa versione (manca compliance-gate.json)"); }
    if g.commit != build {
        return ck("prove", false, format!("il collaudo registrato è di un'altra versione ({} invece di {})", short(&g.commit), short(build)));
    }
    let missing: Vec<&str> = REQUIRED_SUITES.iter().filter(|s| !g.suites.iter().any(|(n, _, _)| n == *s)).cloned().collect();
    if !missing.is_empty() { return ck("prove", false, format!("prove mancanti nel collaudo: {}", missing.join(", "))); }
    let failed: Vec<String> = g.suites.iter().filter(|(n, p, f)| REQUIRED_SUITES.contains(&n.as_str()) && (*f > 0 || *p == 0))
        .map(|(n, _, _)| n.clone()).collect();
    if !failed.is_empty() { return ck("prove", false, format!("prove non superate: {}", failed.join(", "))); }
    ck("prove", true, format!("{} prove superate sulla versione {} ({})", REQUIRED_SUITES.len(), short(build), g.at))
}
fn short(c: &str) -> &str { &c[..c.len().min(10)] }

pub fn evaluate_tenant(f: &TenantFacts) -> Vec<Check> {
    let mut v = vec![];
    v.push(ck("registro", f.audit.0, f.audit.1.clone()));
    v.push(if f.retention_days <= 0 { ck("conservazione", false, "oggi i dati restano per sempre: scegli per quanti giorni tenerli") }
        else if f.retention_days > f.retention_max_days {
            ck("conservazione", false, format!("i dati si cancellano dopo {} giorni: il massimo ammesso per il sigillo è {} giorni", f.retention_days, f.retention_max_days)) }
        else { ck("conservazione", true, format!("i dati si cancellano dopo {} giorni", f.retention_days)) });
    v.push(if f.autentika_enabled { ck("mfa", true, "gli amministratori entrano con Autentika e amministrano solo se il token conferma la verifica in due passaggi") }
        else { ck("mfa", false, "gli amministratori entrano solo con la password: attiva l'accesso con Autentika") });
    let (ai_s, ai_c) = match &f.ai {
        AiFacts::None => (ck("ai_sanitari", true, "nessun collegamento all'AI"), ck("canali", true, "nessun collegamento all'AI")),
        AiFacts::Unknown(e) => (ck("ai_sanitari", false, e.clone()), ck("canali", false, e.clone())),
        AiFacts::External { channel_ok } => (
            ck("ai_sanitari", true, "fornitore AI esterno: i dati sanitari non gli vengono mai inviati (blocco nel codice)"),
            match channel_ok { Ok(()) => ck("canali", true, "AI su collegamento cifrato (https)"), Err(e) => ck("canali", false, format!("AI: {e}")) }),
        AiFacts::OnPrem { internal, https } => (
            match internal { Ok(()) => ck("ai_sanitari", true, "server AI interno: l'indirizzo è nella rete interna"),
                Err(e) => ck("ai_sanitari", false, format!("server AI dichiarato interno ma {e}")) },
            if *https { ck("canali", true, "AI interna su collegamento cifrato (https)") }
            else { ck("canali", false, "AI interna in chiaro (http): usa https anche nella rete interna") }),
    };
    v.push(ai_s); v.push(ai_c);
    v
}

/// Unisce installazione e azienda nei nove controlli (un controllo presente in entrambi è verde solo
/// se lo è in entrambi; il dettaglio mostra la parte rossa).
pub fn merge(platform: &[Check], tenant: &[Check]) -> Vec<Check> {
    CHECKS.iter().filter_map(|(k, _, _)| {
        let p = platform.iter().find(|c| c.key == *k);
        let t = tenant.iter().find(|c| c.key == *k);
        match (p, t) {
            (Some(p), Some(t)) => Some(if !p.ok { p.clone() } else if !t.ok { t.clone() }
                else { Check { required: p.required && t.required, ..ck(p.key, true, format!("{} · {}", t.detail, p.detail)) } }),
            (Some(c), None) | (None, Some(c)) => Some(c.clone()),
            (None, None) => None,
        }
    }).collect()
}

pub fn label(key: &str) -> &'static str { CHECKS.iter().find(|c| c.0 == key).map(|c| c.1).unwrap_or("") }
fn where_(key: &str) -> &'static str { CHECKS.iter().find(|c| c.0 == key).map(|c| c.2).unwrap_or("") }

// ------------------------------------------------------------------ raccolta dei fatti

async fn audit_chain(st: &AppState, chain: &str) -> (bool, String) {
    let rows: Result<Vec<Value>, _> = sqlx::query_scalar("SELECT app.yw_audit_verify($1)").bind(chain).fetch_all(&st.owner_pool).await;
    match rows {
        Err(e) => { tracing::warn!("sigillo: verifica del registro {chain} non riuscita: {e}"); (false, "verifica del registro non riuscita".into()) }
        // un registro senza righe e senza catena è proprio quello che lascerebbe chi lo cancella tutto:
        // non è «integro». L'azienda nuova lo riempie al primo accesso.
        Ok(v) if v.is_empty() => (false, if chain == "platform" { "registro della piattaforma vuoto: nessuna riga né catena da verificare".into() }
            else { "registro vuoto: nessuna attività registrata finora (si riempie dal primo accesso)".into() }),
        Ok(v) => {
            let bad: Vec<&Value> = v.iter().filter(|r| !r.get("ok").and_then(|x| x.as_bool()).unwrap_or(false)).collect();
            let rows: i64 = v.iter().filter_map(|r| r.get("rows").and_then(|x| x.as_i64())).sum();
            if let Some(b) = bad.first() {
                (false, format!("catena interrotta alla riga {}: {}", b.get("broken_at_seq").map(|x| x.to_string()).unwrap_or_else(|| "?".into()),
                    b.get("problem").and_then(|x| x.as_str()).unwrap_or("righe modificate o senza impronta")))
            } else { (true, format!("{rows} righe verificate, nessuna modificata o mancante")) }
        }
    }
}

fn gate_path() -> std::path::PathBuf {
    if let Ok(p) = std::env::var("YW_COMPLIANCE_GATE") { if !p.trim().is_empty() { return p.into(); } }
    std::env::current_exe().ok().and_then(|e| e.parent().map(|d| d.join("compliance-gate.json")))
        .unwrap_or_else(|| "compliance-gate.json".into())
}
fn read_gate() -> GateFacts {
    let p = gate_path();
    let raw = match std::fs::read_to_string(&p) { Ok(s) => s, Err(_) => return GateFacts::default() };
    let v: Value = match serde_json::from_str(&raw) { Ok(v) => v, Err(_) => return GateFacts { found: true, problem: Some("file del collaudo illeggibile".into()), ..Default::default() } };
    let suites = v.get("suites").and_then(|s| s.as_array()).map(|a| a.iter().filter_map(|s| Some((
        s.get("name")?.as_str()?.to_string(), s.get("passed")?.as_i64()?, s.get("failed")?.as_i64()?))).collect()).unwrap_or_default();
    GateFacts { found: true, commit: v.get("commit").and_then(|x| x.as_str()).unwrap_or("").to_string(),
        at: v.get("at").and_then(|x| x.as_str()).unwrap_or("").to_string(), suites, problem: None }
}

pub async fn gather_platform(st: &AppState) -> PlatformFacts {
    let env1 = |k: &str| std::env::var(k).ok().as_deref() == Some("1");
    let superadmins_without_mfa: i64 = sqlx::query_scalar("SELECT count(*) FROM app.superadmins WHERE NOT disabled AND totp_enabled_at IS NULL")
        .fetch_one(&st.owner_pool).await.unwrap_or(1);
    let last_ok: Option<chrono::DateTime<chrono::Utc>> = sqlx::query_scalar("SELECT max(at) FROM app.backup_runs WHERE ok")
        .fetch_one(&st.owner_pool).await.ok().flatten();
    let last_failed: bool = sqlx::query_scalar("SELECT NOT ok FROM app.backup_runs ORDER BY at DESC, id DESC LIMIT 1")
        .fetch_optional(&st.owner_pool).await.ok().flatten().unwrap_or(false);
    PlatformFacts {
        audit: audit_chain(st, "platform").await,
        superadmin_mfa_required: crate::api::superadmin_mfa_required(),
        superadmins_without_mfa,
        public_base: crate::settings::platform_text("platform.public_base"),
        cookie_secure_off: crate::settings::platform_int("rete.cookie_sicuri") == 0,
        test_clock: st.clock.test_mode,
        seed_demo: env1("YW_SEED_DEMO"),
        sink_url: !std::env::var("YW_ESC_SINK_URL").unwrap_or_default().trim().is_empty(),
        // ore piene dall'ultimo backup (orologio reale: è un fatto del server, non del dominio)
        backup_ok_age_h: last_ok.map(|t| (chrono::Utc::now() - t).num_hours().max(0)),
        backup_last_failed: last_failed,
        backup_max_h: crate::settings::platform_int("backup.ore_massime"),
        mqtt_plain: crate::mqtt::plain_wanted(),
        teltonika_plain: crate::teltonika::plain_wanted(),
        build_commit: GIT_COMMIT.to_string(),
        gate: read_gate(),
    }
}

pub async fn gather_tenant(st: &AppState, tid: Uuid) -> TenantFacts {
    let autentika_enabled: bool = sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM app.auth_providers WHERE tenant_id=$1 AND enabled)")
        .bind(tid).fetch_one(&st.owner_pool).await.unwrap_or(false);
    let has_ai: Result<bool, _> = sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM app.ai_connections WHERE tenant_id=$1)")
        .bind(tid).fetch_one(&st.owner_pool).await;
    let ai = match (has_ai, crate::ai::ai_conn(st, tid).await) {
        (Err(e), _) => { tracing::warn!("sigillo: collegamento AI di {tid} non leggibile: {e}"); AiFacts::Unknown("collegamento all'AI non verificabile".into()) }
        (Ok(false), _) => AiFacts::None,
        (Ok(true), None) => AiFacts::Unknown("collegamento all'AI non verificabile".into()),
        (Ok(true), Some(c)) => {
            let https = c.base_url.trim().to_lowercase().starts_with("https://");
            if c.onprem {
                // interno = ogni indirizzo in cui si risolve il nome è della rete interna o della macchina stessa
                let internal = match crate::ai::ai_base_resolve(&c.base_url, true).await {
                    Err(e) => Err(e),
                    Ok((_, addrs)) => match addrs.iter().find(|a| matches!(crate::ai::ip_class(a.ip()), crate::ai::NetClass::Public)) {
                        Some(a) => Err(format!("l'indirizzo {} è in Internet", a.ip())),
                        None => Ok(()),
                    },
                };
                AiFacts::OnPrem { internal, https }
            } else {
                AiFacts::External { channel_ok: if https { crate::ai::ai_base_check(&c.base_url, false).await } else { Err("collegamento in chiaro (http)".into()) } }
            }
        }
    };
    TenantFacts {
        audit: audit_chain(st, &tid.to_string()).await,
        retention_days: crate::settings::tenant_int(st, tid, "privacy.retention_days").await,
        retention_max_days: crate::settings::platform_int("sigillo.conservazione_max_giorni"),
        autentika_enabled,
        ai,
    }
}

fn checks_json(v: &[Check]) -> Value { json!(v.iter().map(|c| json!({"key": c.key, "ok": c.ok, "detail": c.detail, "required": c.required})).collect::<Vec<_>>()) }

/// Identità di questa istanza del core. Più istanze sullo stesso DB (stessa installazione) salvano
/// ognuna il proprio esito: env, file del collaudo e versione sono dell'istanza, non del DB.
/// `YW_INSTANCE_ID` se impostata, se no nome della macchina + indirizzo di ascolto.
pub fn instance_id() -> String {
    if let Ok(v) = std::env::var("YW_INSTANCE_ID") { if !v.trim().is_empty() { return v.trim().to_string(); } }
    let host = std::env::var("COMPUTERNAME").or_else(|_| std::env::var("HOSTNAME")).ok()
        .or_else(|| std::fs::read_to_string("/etc/hostname").ok()).map(|h| h.trim().to_string())
        .filter(|h| !h.is_empty()).unwrap_or_else(|| "core".into());
    format!("{host}@{}", std::env::var("YW_BIND").unwrap_or_else(|_| "0.0.0.0:8080".into()))
}
fn platform_scope() -> String { format!("platform:{}", instance_id()) }

/// Salva l'esito. Se non si riesce a salvarlo si cancella quello vecchio: un esito verde rimasto
/// nel DB non deve sopravvivere a un ricalcolo rosso che non è stato scritto.
async fn store(st: &AppState, scope: &str, tid: Option<Uuid>, checks: &[Check]) {
    let all_ok = !checks.is_empty() && checks.iter().all(|c| c.passes());
    let r = sqlx::query("INSERT INTO app.compliance_status(scope,tenant_id,all_ok,checks,computed_at) VALUES($1,$2,$3,$4,now())
                         ON CONFLICT (scope) DO UPDATE SET all_ok=EXCLUDED.all_ok, checks=EXCLUDED.checks, computed_at=now()")
        .bind(scope).bind(tid).bind(all_ok).bind(checks_json(checks)).execute(&st.owner_pool).await;
    if let Err(e) = r {
        tracing::warn!("sigillo: esito {scope} non salvato: {e}");
        let _ = sqlx::query("DELETE FROM app.compliance_status WHERE scope=$1").bind(scope).execute(&st.owner_pool).await;
    }
}

pub async fn recompute_platform(st: &AppState) -> Vec<Check> {
    let c = with_rules(evaluate_platform(&gather_platform(st).await));
    store(st, &platform_scope(), None, &c).await;
    c
}
pub async fn recompute_tenant(st: &AppState, tid: Uuid) -> Vec<Check> {
    let c = with_rules(evaluate_tenant(&gather_tenant(st, tid).await));
    store(st, &tid.to_string(), Some(tid), &c).await;
    c
}

/// Ricalcola tutte le aziende (ciclo orario, e subito dopo un cambio delle regole che le riguarda).
pub async fn recompute_tenants(st: &AppState) {
    let tids: Vec<Uuid> = sqlx::query_scalar("SELECT id FROM app.tenants").fetch_all(&st.owner_pool).await.unwrap_or_default();
    for t in tids { Box::pin(recompute_tenant(st, t)).await; }
}

/// Parametri della piattaforma che cambiano un controllo: dopo il salvataggio si ricalcola subito,
/// così il superadmin vede l'effetto senza aspettare l'ora.
pub fn affects_seal(key: &str) -> bool {
    key.starts_with("sigillo.") || ["backup.ore_massime", "platform.public_base", "rete.cookie_sicuri", "mqtt.chiaro_attivo", "teltonika.chiaro_attivo"].contains(&key)
}

/// Ricalcolo completo: all'avvio e ogni ora (task dedicato in main.rs).
pub async fn compliance_loop(st: AppState) {
    // esito dell'installazione salvato prima degli esiti per istanza (riga 'platform'): non vale più
    let _ = sqlx::query("DELETE FROM app.compliance_status WHERE scope='platform'").execute(&st.owner_pool).await;
    loop {
        Box::pin(recompute_platform(&st)).await;
        Box::pin(recompute_tenants(&st)).await;
        tokio::time::sleep(std::time::Duration::from_secs(3600)).await;
    }
}

fn parse_checks(v: &Value) -> Vec<Check> {
    v.as_array().map(|a| a.iter().filter_map(|c| {
        let key = CHECKS.iter().find(|k| Some(k.0) == c.get("key").and_then(|x| x.as_str()))?.0;
        Some(Check { required: c.get("required").and_then(|x| x.as_bool()).unwrap_or(true),
            ..ck(key, c.get("ok")?.as_bool()?, c.get("detail").and_then(|x| x.as_str()).unwrap_or("")) })
    }).collect()).unwrap_or_default()
}
async fn stored(st: &AppState, scope: &str) -> Option<(Vec<Check>, chrono::DateTime<chrono::Utc>)> {
    let r = sqlx::query("SELECT checks, computed_at FROM app.compliance_status WHERE scope=$1").bind(scope)
        .fetch_optional(&st.owner_pool).await.ok().flatten()?;
    Some((parse_checks(&r.get("checks")), r.get("computed_at")))
}
/// Esito valido: calcolato da meno di 2 ore (il ricalcolo è orario). Più vecchio = sigillo spento.
fn fresh(at: &chrono::DateTime<chrono::Utc>) -> bool { (chrono::Utc::now() - *at).num_minutes() <= 120 }

/// Unisce gli esiti delle istanze: un controllo è verde solo se è verde per tutte; se un'istanza non
/// ha un controllo, quel controllo manca (e il sigillo non c'è). Puro, per i test.
pub fn combine_instances(lists: &[Vec<Check>]) -> Vec<Check> {
    if lists.is_empty() { return vec![]; }
    CHECKS.iter().filter_map(|(k, _, _)| {
        let found: Vec<&Check> = lists.iter().filter_map(|l| l.iter().find(|c| c.key == *k)).collect();
        if found.len() != lists.len() { return None; }
        Some(found.iter().find(|c| !c.ok).copied().unwrap_or(found[0]).clone())
    }).collect()
}

/// Esito dell'installazione: tutte le istanze che hanno calcolato nelle ultime 2 ore (le altre sono
/// spente). Serve quella corrente; il momento è quello dell'esito più vecchio.
async fn platform_status(st: &AppState) -> Option<(Vec<Check>, chrono::DateTime<chrono::Utc>)> {
    let rows = sqlx::query("SELECT scope, checks, computed_at FROM app.compliance_status
                            WHERE scope LIKE 'platform:%' AND computed_at > now() - interval '120 minutes'")
        .fetch_all(&st.owner_pool).await.ok()?;
    let me = platform_scope();
    if !rows.iter().any(|r| r.get::<String, _>("scope") == me) { return None; }
    let lists: Vec<Vec<Check>> = rows.iter().map(|r| parse_checks(&r.get("checks"))).collect();
    let at = rows.iter().map(|r| r.get::<chrono::DateTime<chrono::Utc>, _>("computed_at")).min()?;
    Some((with_rules(combine_instances(&lists)), at))
}

/// I controlli dell'installazione che l'azienda non può sistemare non mostrano agli amministratori
/// dell'azienda dettagli interni (quanti superadmin senza secondo fattore, quali prove falliscono,
/// errori del DB): solo che va avvisato chi gestisce il server.
fn for_tenant(pc: Vec<Check>) -> Vec<Check> {
    pc.into_iter().map(|c| if !c.ok && ["registro", "mfa", "prove"].contains(&c.key) {
        ck(c.key, false, "controllo dell'installazione non superato: avvisa chi gestisce il server")
    } else { c }).collect()
}

/// Stato del sigillo dell'azienda (installazione + azienda), per la console e i documenti.
pub async fn tenant_seal(st: &AppState, tid: Uuid) -> (bool, Vec<Check>, Option<chrono::DateTime<chrono::Utc>>) {
    // primo avvio o azienda appena creata: niente esito ancora salvato -> si calcola adesso
    if platform_status(st).await.is_none() { Box::pin(recompute_platform(st)).await; }
    if stored(st, &tid.to_string()).await.is_none() { Box::pin(recompute_tenant(st, tid)).await; }
    let p = platform_status(st).await;
    let t = stored(st, &tid.to_string()).await;
    match (p, t) {
        (Some((pc, pat)), Some((tc, tat))) => {
            let m = with_rules(merge(&for_tenant(pc), &tc));
            let at = pat.min(tat);
            (fresh(&at) && sealed_by(&m, CHECKS.len()), m, Some(at))
        }
        _ => (false, vec![], None),
    }
}

fn checks_out(v: &[Check], details: bool) -> Value {
    json!(v.iter().map(|c| {
        let mut o = json!({"key": c.key, "label": label(c.key), "ok": c.ok, "required": c.required});
        if details { o["detail"] = json!(c.detail); o["where"] = json!(where_(c.key)); o["tenant_fixable"] = json!(TENANT_FIXABLE.contains(&c.key)); }
        o
    }).collect::<Vec<_>>())
}

// ------------------------------------------------------------------ endpoint

/// Pubblico (pagina di accesso): solo il sigillo dell'installazione. L'elenco dei controlli si mostra
/// solo quando sono tutti verdi; se no la risposta dice soltanto «niente sigillo».
pub async fn seal_public(State(st): State<AppState>) -> R {
    match platform_status(&st).await {
        Some((c, at)) if fresh(&at) && sealed_by(&c, 7) =>
            Ok(Json(json!({"sealed": true, "checked_at": at.to_rfc3339(), "checks": checks_out(&c, false)}))),
        _ => Ok(Json(json!({"sealed": false}))),
    }
}

fn is_admin(s: &crate::state::Session) -> bool { crate::api::admin_privileged(&s.role, &s.caps) }

/// Console: sigillo dell'azienda. Tutti vedono sigillo ed elenco; chi amministra anche cosa manca e dove.
pub async fn seal_status(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    let (sealed, checks, at) = tenant_seal(&st, tid).await;
    let admin = is_admin(&s);
    if !sealed && !admin { return Ok(Json(json!({"sealed": false}))); }
    Ok(Json(json!({"sealed": sealed, "checked_at": at.map(|a| a.to_rfc3339()), "admin": admin,
        "missing": checks.iter().filter(|c| !c.passes()).count() + CHECKS.len().saturating_sub(checks.len()),
        "not_required": checks.iter().filter(|c| !c.required).count(),
        "checks": checks_out(&checks, admin)})))
}

/// «Ricontrolla adesso» (chi amministra): dopo aver sistemato un punto non si aspetta l'ora.
pub async fn seal_recompute(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?;
    if !is_admin(&s) { return Err(err(StatusCode::FORBIDDEN, "solo chi amministra l'azienda può ricontrollare")); }
    let tid = s.tenant_id.unwrap();
    Box::pin(recompute_platform(&st)).await;
    Box::pin(recompute_tenant(&st, tid)).await;
    seal_status(State(st), h).await
}

/// Superadmin: controlli dell'installazione con dettaglio + aziende con il sigillo.
pub async fn super_seal(State(st): State<AppState>, h: HeaderMap) -> R {
    require_super(&st, &h).await?;
    let c = Box::pin(recompute_platform(&st)).await;
    // stessa regola della console: installazione (tutte le istanze) + azienda, verdi e recenti
    let plat = platform_status(&st).await;
    let rows = sqlx::query("SELECT t.slug, t.name, cs.checks, cs.computed_at FROM app.tenants t
                            LEFT JOIN app.compliance_status cs ON cs.scope=t.id::text ORDER BY t.name")
        .fetch_all(&st.owner_pool).await.map_err(ise)?;
    let tenants: Vec<(String, String, bool)> = rows.iter().map(|r| {
        let ok = match (&plat, r.try_get::<Option<Value>, _>("checks").ok().flatten(), r.try_get::<Option<chrono::DateTime<chrono::Utc>>, _>("computed_at").ok().flatten()) {
            (Some((pc, pat)), Some(tc), Some(tat)) => {
                let m = with_rules(merge(pc, &parse_checks(&tc)));
                fresh(&(*pat).min(tat)) && sealed_by(&m, CHECKS.len())
            }
            _ => false,
        };
        (r.get("slug"), r.get("name"), ok)
    }).collect();
    let last: Vec<Value> = sqlx::query("SELECT at, ok, size_bytes, detail FROM app.backup_runs ORDER BY at DESC, id DESC LIMIT 10")
        .fetch_all(&st.owner_pool).await.map_err(ise)?.iter().map(|r| json!({
            "at": r.get::<chrono::DateTime<chrono::Utc>,_>("at").to_rfc3339(), "ok": r.get::<bool,_>("ok"),
            "size_bytes": r.try_get::<Option<i64>,_>("size_bytes").ok().flatten(), "detail": r.try_get::<Option<String>,_>("detail").ok().flatten()})).collect();
    let key_at: Option<chrono::DateTime<chrono::Utc>> = sqlx::query_scalar("SELECT created_at FROM app.backup_report_key")
        .fetch_optional(&st.owner_pool).await.map_err(ise)?;
    // regole del sigillo (Parametri della piattaforma › Sigillo privacy e sicurezza), tutte e nove
    let rules: Vec<Value> = CHECKS.iter().map(|(k, l, _)| json!({"key": k, "label": l, "param": rule_key(k), "required": required(k),
        "scope": if TENANT_ONLY.contains(k) { "azienda" } else if PLATFORM_ONLY.contains(k) { "installazione" } else { "entrambe" }})).collect();
    Ok(Json(json!({"sealed": sealed_by(&c, 7), "checks": checks_out(&c, true), "commit": GIT_COMMIT, "rules": rules,
        "retention_max_days": crate::settings::platform_int("sigillo.conservazione_max_giorni"),
        "tenants": tenants.iter().map(|(s, n, ok)| json!({"slug": s, "name": n, "sealed": ok})).collect::<Vec<_>>(),
        "backup": {"runs": last, "key_created_at": key_at.map(|a| a.to_rfc3339())}})))
}

/// Superadmin: nuova chiave per lo script di backup (mostrata una volta sola; nel DB solo l'impronta).
pub async fn super_backup_key(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_super(&st, &h).await?;
    let key = format!("ywb_{}", hex::encode(rand::random::<[u8; 24]>()));
    sqlx::query("INSERT INTO app.backup_report_key(id,key_hash,created_at,created_by) VALUES(true,$1,now(),$2)
                 ON CONFLICT (id) DO UPDATE SET key_hash=EXCLUDED.key_hash, created_at=now(), created_by=EXCLUDED.created_by")
        .bind(sha256_hex(key.as_bytes())).bind(&s.email).execute(&st.owner_pool).await.map_err(ise)?;
    let _ = sqlx::query("INSERT INTO app.audit_log(tenant_id,actor,action,detail) VALUES(NULL,$1,'backup_key_rotate',$2)")
        .bind(format!("superadmin:{}", s.email)).bind(json!({})).execute(&st.owner_pool).await;
    Ok(Json(json!({"key": key, "note": "Copiala adesso nello script di backup: non si potrà più rivedere."})))
}

pub fn sha256_hex(b: &[u8]) -> String { use sha2::Digest; hex::encode(sha2::Sha256::digest(b)) }

#[derive(Deserialize)] pub struct BackupReport { pub ok: bool, pub size_bytes: Option<i64>, pub detail: Option<String> }
/// Lo script di backup notturno manda l'esito (Authorization: Bearer ywb_…). Nessuna sessione.
pub async fn backup_report(State(st): State<AppState>, h: HeaderMap, Json(b): Json<BackupReport>) -> R {
    let tok = h.get("authorization").and_then(|v| v.to_str().ok()).and_then(|v| v.strip_prefix("Bearer ")).unwrap_or("").trim().to_string();
    let stored: Option<String> = sqlx::query_scalar("SELECT key_hash FROM app.backup_report_key").fetch_optional(&st.owner_pool).await.map_err(ise)?;
    let ok_key = match stored { Some(hh) if tok.starts_with("ywb_") => {
        use subtle_eq::ct_eq; ct_eq(sha256_hex(tok.as_bytes()).as_bytes(), hh.as_bytes()) }, _ => false };
    if !ok_key { return Err(err(StatusCode::UNAUTHORIZED, "chiave del backup non valida")); }
    let detail = b.detail.map(|d| d.chars().take(500).collect::<String>());
    sqlx::query("INSERT INTO app.backup_runs(ok,size_bytes,detail) VALUES($1,$2,$3)")
        .bind(b.ok).bind(b.size_bytes).bind(&detail).execute(&st.owner_pool).await.map_err(ise)?;
    let _ = sqlx::query("INSERT INTO app.audit_log(tenant_id,actor,action,detail) VALUES(NULL,'sistema:backup','backup_report',$1)")
        .bind(json!({"ok": b.ok, "size_bytes": b.size_bytes})).execute(&st.owner_pool).await;
    Box::pin(recompute_platform(&st)).await;
    Ok(Json(json!({"ok": true})))
}
mod subtle_eq {
    /// confronto a tempo costante (niente indizi sulla chiave dai tempi di risposta)
    pub fn ct_eq(a: &[u8], b: &[u8]) -> bool { a.len() == b.len() && a.iter().zip(b).fold(0u8, |acc, (x, y)| acc | (x ^ y)) == 0 }
}

/// Versione installata e prove richieste dal collaudo (per qa/compliance-gate.sh). Superadmin.
pub async fn super_version(State(st): State<AppState>, h: HeaderMap) -> R {
    require_super(&st, &h).await?;
    Ok(Json(json!({"version": env!("CARGO_PKG_VERSION"), "commit": GIT_COMMIT, "required_suites": REQUIRED_SUITES,
        "gate_path": gate_path().to_string_lossy()})))
}

// ------------------------------------------------------------------ documenti e codice di verifica

const CODE_ALPHABET: &[u8] = b"23456789ABCDEFGHJKLMNPQRSTUVWXYZ"; // senza 0/O, 1/I
fn new_code() -> String {
    let b: [u8; 12] = rand::random();
    let s: String = b.iter().map(|x| CODE_ALPHABET[(*x as usize) % CODE_ALPHABET.len()] as char).collect();
    format!("YW-{}-{}-{}", &s[0..4], &s[4..8], &s[8..12])
}
fn norm_code(c: &str) -> String {
    let s: String = c.to_uppercase().chars().filter(|x| x.is_ascii_alphanumeric()).collect();
    let s = s.strip_prefix("YW").unwrap_or(&s).to_string();
    if s.len() != 12 { return String::new(); }
    format!("YW-{}-{}-{}", &s[0..4], &s[4..8], &s[8..12])
}

#[derive(Deserialize)] pub struct DocReq { pub title: String, pub format: String }
/// Registra un documento che si sta generando: codice di verifica + sigillo (solo se tutto è verde ora).
pub async fn doc_register(State(st): State<AppState>, h: HeaderMap, Json(b): Json<DocReq>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    if !["pdf", "xlsx", "md", "stampa"].contains(&b.format.as_str()) { return Err(err(StatusCode::BAD_REQUEST, "formato del documento non previsto")); }
    let title: String = b.title.trim().chars().take(200).collect();
    if title.is_empty() { return Err(err(StatusCode::BAD_REQUEST, "titolo del documento mancante")); }
    let (sealed, checks, at) = tenant_seal(&st, tid).await;
    // il timbro c'è grazie a controlli non superati ma non richiesti dal superadmin: si dice
    let not_required: Vec<String> = if sealed { checks.iter().filter(|c| !c.ok && !c.required).map(|c| c.key.to_string()).collect() } else { vec![] };
    let not_required_labels: Vec<&str> = not_required.iter().map(|k| label(k)).collect();
    let tname: String = sqlx::query_scalar("SELECT name FROM app.tenants WHERE id=$1").bind(tid).fetch_one(&st.owner_pool).await.map_err(ise)?;
    // SG-4 (decisione PO 04/12/2026): piè di pagina e timbro nella lingua scelta dall'azienda
    let lang = crate::settings::tenant_text(&st, tid, "documenti.lingua").await;
    for _ in 0..5 {
        let code = new_code();
        let r = sqlx::query("INSERT INTO app.issued_documents(code,tenant_id,title,format,issued_by,sealed,not_required) VALUES($1,$2,$3,$4,$5,$6,$7) RETURNING issued_at")
            .bind(&code).bind(tid).bind(&title).bind(&b.format).bind(if s.via_key.is_some() { None } else { Some(s.user_id) }).bind(sealed).bind(&not_required)
            .fetch_one(&st.owner_pool).await;
        match r {
            Ok(row) => return Ok(Json(json!({"code": code, "sealed": sealed, "not_required": not_required_labels, "tenant": tname, "lang": lang,
                "issued_at": row.get::<chrono::DateTime<chrono::Utc>,_>("issued_at").to_rfc3339(), "checked_at": at.map(|a| a.to_rfc3339())}))),
            Err(sqlx::Error::Database(e)) if e.code().as_deref() == Some("23505") => continue,
            Err(e) => return Err(ise(e)),
        }
    }
    Err(err(StatusCode::INTERNAL_SERVER_ERROR, "codice di verifica non generato"))
}

#[derive(Deserialize)] pub struct DocHash { pub sha256: String }
/// Impronta del file appena generato (una volta sola, da chi l'ha generato).
pub async fn doc_hash(State(st): State<AppState>, h: HeaderMap, Path(code): Path<String>, Json(b): Json<DocHash>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    let hh = b.sha256.trim().to_lowercase();
    if hh.len() != 64 || !hh.chars().all(|c| c.is_ascii_hexdigit()) { return Err(err(StatusCode::BAD_REQUEST, "impronta non valida")); }
    let n = sqlx::query("UPDATE app.issued_documents SET sha256=$1, hashed_at=now() WHERE code=$2 AND tenant_id=$3 AND sha256 IS NULL
                          AND issued_by IS NOT DISTINCT FROM $4 AND issued_at > now() - interval '10 minutes'")
        .bind(&hh).bind(norm_code(&code)).bind(tid).bind(if s.via_key.is_some() { None } else { Some(s.user_id) })
        .execute(&st.owner_pool).await.map_err(ise)?.rows_affected();
    if n == 0 { return Err(err(StatusCode::CONFLICT, "impronta già registrata o documento non trovato")); }
    Ok(Json(json!({"ok": true})))
}

#[derive(Deserialize)] pub struct DocVerify { pub code: String, pub sha256: Option<String> }
/// «Verifica documento»: il codice è di questa azienda? Se si carica il file, è identico all'originale?
/// Ogni verifica finisce nel registro attività.
pub async fn doc_verify(State(st): State<AppState>, h: HeaderMap, Json(b): Json<DocVerify>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    let code = norm_code(&b.code);
    let row = if code.is_empty() { None } else {
        sqlx::query("SELECT d.title, d.format, d.issued_at, d.sealed, d.not_required, d.sha256, t.name FROM app.issued_documents d JOIN app.tenants t ON t.id=d.tenant_id
                      WHERE d.code=$1 AND d.tenant_id=$2").bind(&code).bind(tid).fetch_optional(&st.owner_pool).await.map_err(ise)? };
    let given = b.sha256.as_deref().map(|x| x.trim().to_lowercase()).filter(|x| !x.is_empty());
    let out = match &row {
        None => json!({"found": false, "code": code}),
        Some(r) => {
            let stored: Option<String> = r.get("sha256");
            let file = match (&given, &stored) {
                (None, _) => Value::Null,
                (Some(_), None) => json!("senza_impronta"),
                (Some(g), Some(sh)) => json!(if g == sh { "identico" } else { "modificato" }),
            };
            json!({"found": true, "code": code, "title": r.get::<String,_>("title"), "format": r.get::<String,_>("format"),
                "tenant": r.get::<String,_>("name"), "issued_at": r.get::<chrono::DateTime<chrono::Utc>,_>("issued_at").to_rfc3339(),
                "sealed": r.get::<bool,_>("sealed"),
                "not_required": r.get::<Vec<String>,_>("not_required").iter().map(|k| label(k)).collect::<Vec<_>>(), "has_hash": stored.is_some(), "file": file})
        }
    };
    audit(&st, tid, &s.email, "documento_verifica", json!({"code": code, "trovato": row.is_some(),
        "file": out.get("file").cloned().unwrap_or(Value::Null)})).await;
    Ok(Json(out))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn green_platform() -> PlatformFacts {
        let commit = "a".repeat(40);
        PlatformFacts {
            audit: (true, "ok".into()), superadmin_mfa_required: true, superadmins_without_mfa: 0,
            public_base: "https://yw.example.it".into(), cookie_secure_off: false, test_clock: false, seed_demo: false,
            sink_url: false, backup_ok_age_h: Some(3), backup_last_failed: false, backup_max_h: 26, mqtt_plain: false,
            teltonika_plain: false, build_commit: commit.clone(),
            gate: GateFacts { found: true, commit, at: "2026-12-03".into(), problem: None,
                suites: REQUIRED_SUITES.iter().map(|s| (s.to_string(), 5, 0)).collect() },
        }
    }
    fn green_tenant() -> TenantFacts {
        TenantFacts { audit: (true, "ok".into()), retention_days: 365, retention_max_days: 3650, autentika_enabled: true, ai: AiFacts::External { channel_ok: Ok(()) } }
    }
    fn sealed(p: &PlatformFacts, t: &TenantFacts) -> bool {
        let m = merge(&evaluate_platform(p), &evaluate_tenant(t));
        sealed_by(&m, CHECKS.len())
    }

    #[test]
    fn all_green_gives_seal_with_nine_checks() {
        let m = merge(&evaluate_platform(&green_platform()), &evaluate_tenant(&green_tenant()));
        assert_eq!(m.len(), 9);
        assert!(sealed(&green_platform(), &green_tenant()));
        assert_eq!(evaluate_platform(&green_platform()).len(), 7);
    }

    /// Un controllo spento alla volta: il sigillo deve sparire ogni volta.
    #[test]
    fn each_red_check_removes_the_seal() {
        type PM = fn(&mut PlatformFacts);
        let platform: Vec<(&str, PM)> = vec![
            ("registro piattaforma", |f| f.audit = (false, "x".into())),
            ("mfa non obbligatoria", |f| f.superadmin_mfa_required = false),
            ("superadmin senza mfa", |f| f.superadmins_without_mfa = 1),
            ("indirizzo http", |f| f.public_base = "http://yw.example.it".into()),
            ("indirizzo vuoto", |f| f.public_base = String::new()),
            ("cookie insicuri", |f| f.cookie_secure_off = true),
            ("orologio di prova", |f| f.test_clock = true),
            ("dati demo", |f| f.seed_demo = true),
            ("ricevitore di prova", |f| f.sink_url = true),
            ("backup mai", |f| f.backup_ok_age_h = None),
            ("backup vecchio", |f| f.backup_ok_age_h = Some(27)),
            ("backup fallito", |f| f.backup_last_failed = true),
            ("mqtt in chiaro", |f| f.mqtt_plain = true),
            ("teltonika in chiaro", |f| f.teltonika_plain = true),
            ("collaudo assente", |f| f.gate.found = false),
            ("collaudo di altra versione", |f| f.gate.commit = "b".repeat(40)),
            ("prova fallita", |f| f.gate.suites[0].2 = 1),
            ("prova mancante", |f| { f.gate.suites.pop(); }),
            ("prova vuota", |f| f.gate.suites[3].1 = 0),
            ("versione sconosciuta", |f| f.build_commit = "sconosciuto".into()),
            ("versione con modifiche", |f| { f.build_commit = format!("{}-dirty", "a".repeat(40)); f.gate.commit = f.build_commit.clone(); }),
            ("collaudo illeggibile", |f| f.gate.problem = Some("x".into())),
        ];
        for (name, m) in platform {
            let mut p = green_platform(); m(&mut p);
            assert!(!sealed(&p, &green_tenant()), "il sigillo resta con «{name}»");
        }
        type TM = fn(&mut TenantFacts);
        let tenant: Vec<(&str, TM)> = vec![
            ("registro azienda", |f| f.audit = (false, "x".into())),
            ("conservazione per sempre", |f| f.retention_days = 0),
            ("conservazione oltre il massimo", |f| f.retention_max_days = 100),
            ("admin senza autentika", |f| f.autentika_enabled = false),
            ("AI esterna in chiaro", |f| f.ai = AiFacts::External { channel_ok: Err("http".into()) }),
            ("AI interna con indirizzo pubblico", |f| f.ai = AiFacts::OnPrem { internal: Err("pubblico".into()), https: true }),
            ("AI interna in http", |f| f.ai = AiFacts::OnPrem { internal: Ok(()), https: false }),
            ("AI non leggibile", |f| f.ai = AiFacts::Unknown("x".into())),
        ];
        for (name, m) in tenant {
            let mut t = green_tenant(); m(&mut t);
            assert!(!sealed(&green_platform(), &t), "il sigillo resta con «{name}»");
        }
    }

    #[test]
    fn backup_limit_is_inclusive_and_ai_variants_green() {
        let mut p = green_platform(); p.backup_ok_age_h = Some(26);
        assert!(sealed(&p, &green_tenant()));
        let mut t = green_tenant(); t.ai = AiFacts::None; assert!(sealed(&green_platform(), &t));
        t.ai = AiFacts::OnPrem { internal: Ok(()), https: true }; assert!(sealed(&green_platform(), &t));
    }

    /// Più istanze: basta un'istanza rossa (o senza un controllo) perché il sigillo sparisca.
    #[test]
    fn instances_combine_fail_closed() {
        let g = evaluate_platform(&green_platform());
        assert_eq!(combine_instances(&[g.clone(), g.clone()]).len(), 7);
        assert!(combine_instances(&[g.clone(), g.clone()]).iter().all(|c| c.ok));
        let mut p = green_platform(); p.seed_demo = true;
        let red = evaluate_platform(&p);
        let c = combine_instances(&[g.clone(), red]);
        assert!(!c.iter().find(|x| x.key == "prova").unwrap().ok);
        let short: Vec<Check> = g.iter().filter(|c| c.key != "backup").cloned().collect();
        assert_eq!(combine_instances(&[g.clone(), short]).len(), 6);
        assert!(combine_instances(&[]).is_empty());
        assert!(for_tenant(red_mfa()).iter().all(|c| !c.detail.contains("superadmin")));
    }
    /// Regole del superadmin: un controllo rosso non richiesto non toglie il sigillo, ma resta rosso
    /// (esito vero) e segnato come non richiesto; uno richiesto rosso lo toglie sempre.
    #[test]
    fn rules_waive_but_keep_truth() {
        let mut p = green_platform(); p.backup_ok_age_h = None; p.test_clock = true;
        let raw = merge(&evaluate_platform(&p), &evaluate_tenant(&green_tenant()));
        assert!(!sealed_by(&raw, CHECKS.len()));
        let only_backup = apply_rules(raw.clone(), |k| k != "backup");
        assert!(!sealed_by(&only_backup, CHECKS.len()), "«prova» è ancora richiesto");
        let both = apply_rules(raw.clone(), |k| k != "backup" && k != "prova");
        assert!(sealed_by(&both, CHECKS.len()));
        let b = both.iter().find(|c| c.key == "backup").unwrap();
        assert!(!b.ok && !b.required, "esito vero conservato");
        assert!(both.iter().filter(|c| c.key != "backup" && c.key != "prova").all(|c| c.required));
        // una regola non registrata conta come richiesta (in dubbio il controllo conta)
        assert!(required("inesistente"));
        // la regola letta dal JSON salvato: mancante = richiesto
        let parsed = parse_checks(&json!([{"key":"backup","ok":false,"detail":"x"},{"key":"prova","ok":false,"detail":"y","required":false}]));
        assert!(parsed[0].required && !parsed[1].required);
    }

    #[test]
    fn every_check_has_a_rule_param() {
        for (k, _, _) in CHECKS {
            let p = crate::settings::param(&rule_key(k)).unwrap_or_else(|| panic!("manca la regola per {k}"));
            assert_eq!(p.default_int, 1, "{k}: predefinito richiesto");
        }
        assert!(crate::settings::param("sigillo.conservazione_max_giorni").is_some());
    }

    fn red_mfa() -> Vec<Check> { let mut p = green_platform(); p.superadmins_without_mfa = 2; evaluate_platform(&p) }

    /// Ogni prova richiesta dal collaudo esiste davvero in qa/ (un nome sbagliato renderebbe il controllo
    /// impossibile da superare, o peggio una prova sparita non verrebbe più eseguita).
    #[test]
    fn required_suites_exist() {
        let qa = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../qa");
        for s in REQUIRED_SUITES { assert!(qa.join(format!("{s}.sh")).is_file(), "manca qa/{s}.sh"); }
    }

    #[test]
    fn codes_are_well_formed_and_normalized() {
        for _ in 0..200 {
            let c = new_code();
            assert_eq!(c.len(), 17);
            assert_eq!(norm_code(&c), c);
            assert_eq!(norm_code(&c.to_lowercase().replace('-', " ")), c);
            assert!(!c[3..].contains(['0', 'O', '1', 'I']));
        }
        assert_eq!(norm_code("YW-123"), "");
    }
}
