//! Parametri di funzionamento gestiti da UI (Fase P del collaudo, 29/11/2026).
//!
//! Regola di prodotto: ogni parametro che un'azienda o il gestore della piattaforma può voler
//! cambiare si imposta dalla console e sta nel DB, non in variabili d'ambiente o costanti.
//! Il REGISTRO qui sotto è l'unica fonte di nome leggibile, spiegazione, limiti e valore
//! predefinito; i valori scelti stanno in `app.tenant_settings` / `app.platform_settings`
//! (migrazione 0174). Un parametro senza valore salvato vale il predefinito.
//!
//! Restano fuori, per scelta, le invarianti di sicurezza (es. tetti dell'escalation salva-vita):
//! non sono «preferenze» e nessuno deve poterle allentare da una pagina.

use axum::{extract::State, http::{HeaderMap, StatusCode}, Json};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use std::collections::HashMap;
use std::sync::{OnceLock, RwLock};
use uuid::Uuid;
use crate::state::AppState;
use crate::api::{R, require_tenant, require_super, require_cap, ise, err, audit, module_active};

#[derive(Clone, Copy, PartialEq)]
pub enum Scope { Tenant, Platform }

#[derive(Clone, Copy)]
pub enum Kind {
    /// numero intero tra min e max (inclusi); `zero_off` = 0 ammesso e significa «disattivato»
    Int { min: i64, max: i64, zero_off: bool },
    /// testo libero corto (max caratteri)
    Text { max: usize },
    /// indirizzo web http(s)
    Url,
    /// nome di dominio (es. avvisi.azienda.it)
    Domain,
}

pub struct Param {
    pub key: &'static str,
    pub scope: Scope,
    /// modulo che deve essere attivo perché il parametro abbia senso (None = sempre)
    pub module: Option<&'static str>,
    /// sezione della pagina
    pub section: &'static str,
    pub label: &'static str,
    pub help: &'static str,
    pub unit: &'static str,
    pub kind: Kind,
    /// predefinito: numero per Int, testo per gli altri ("" = non impostato)
    pub default_int: i64,
    pub default_text: &'static str,
    /// variabile d'ambiente di installazione usata SOLO se nel DB non c'è un valore (compatibilità
    /// con le installazioni esistenti; solo parametri di piattaforma)
    pub env_fallback: Option<&'static str>,
}

pub const PARAMS: &[Param] = &[
    // ---------------- azienda ----------------
    Param { key: "cantieri.presence_radius_m", scope: Scope::Tenant, module: Some("cantieri"), section: "Cantieri",
        label: "Distanza massima dalla sede per la timbratura",
        help: "Quando una persona timbra l'entrata col telefono, se è più lontana di così dalla sede della commessa la presenza vale ma viene segnata «fuori area», da verificare.",
        unit: "metri", kind: Kind::Int { min: 50, max: 5000, zero_off: false }, default_int: 500, default_text: "", env_fallback: None },
    Param { key: "cantieri.presence_autoclose_h", scope: Scope::Tenant, module: Some("cantieri"), section: "Cantieri",
        label: "Chiusura d'ufficio delle presenze dimenticate",
        help: "Se una persona non timbra l'uscita, dopo queste ore la presenza viene chiusa d'ufficio a durata zero e segnata «da verificare»: le ore vanno poi corrette a mano.",
        unit: "ore", kind: Kind::Int { min: 4, max: 48, zero_off: false }, default_int: 16, default_text: "", env_fallback: None },
    Param { key: "privacy.retention_days", scope: Scope::Tenant, module: None, section: "Privacy",
        label: "Conservazione dei dati",
        help: "Dopo quanti giorni si cancellano automaticamente allarmi chiusi e segnalazioni dei dispositivi non collegate ad allarmi. 0 = non cancellare mai. Il registro attività si conserva comunque almeno 365 giorni.",
        unit: "giorni", kind: Kind::Int { min: 30, max: 3650, zero_off: true }, default_int: 0, default_text: "", env_fallback: None },
    Param { key: "ronde.abbandono_margine_min", scope: Scope::Tenant, module: Some("giri"), section: "Ronde",
        label: "Ronda abbandonata: attesa oltre la durata massima",
        help: "Una ronda avviata e mai chiusa viene chiusa d'ufficio e apre l'allarme «Ronda abbandonata» in Centrale quando supera la durata massima del percorso più questi minuti. La guardia potrebbe essere in difficoltà: un valore basso avvisa prima.",
        unit: "minuti", kind: Kind::Int { min: 5, max: 240, zero_off: false }, default_int: 60, default_text: "", env_fallback: None },
    Param { key: "ronde.abbandono_senza_durata_h", scope: Scope::Tenant, module: Some("giri"), section: "Ronde",
        label: "Ronda abbandonata: percorsi senza durata massima",
        help: "Per i percorsi senza durata massima la ronda mai chiusa è considerata abbandonata dopo queste ore. Meglio impostare la durata massima su ogni percorso: l'allarme arriva molto prima.",
        unit: "ore", kind: Kind::Int { min: 1, max: 24, zero_off: false }, default_int: 8, default_text: "", env_fallback: None },
    Param { key: "accesso.console_ore", scope: Scope::Tenant, module: None, section: "Accesso",
        label: "Durata dell'accesso alla console",
        help: "Dopo queste ore dall'accesso la console chiede di nuovo la password, anche se è in uso. Per una centrale operativa con turni lunghi conviene un valore pari alla durata del turno. Vale dal prossimo accesso.",
        unit: "ore", kind: Kind::Int { min: 1, max: 24, zero_off: false }, default_int: 12, default_text: "", env_fallback: None },
    Param { key: "accesso.app_giorni", scope: Scope::Tenant, module: None, section: "Accesso",
        label: "Accesso all'app del lavoratore: scadenza per non utilizzo",
        help: "L'app del lavoratore resta collegata mentre è in uso, anche per turni lunghi, e chiede di nuovo la password solo dopo questi giorni senza utilizzo. Così un SOS non trova mai l'app scollegata a metà turno. Non vale per chi ha permessi di amministrazione: dall'app riceve la durata della console. Vale dal prossimo accesso.",
        unit: "giorni", kind: Kind::Int { min: 1, max: 90, zero_off: false }, default_int: 30, default_text: "", env_fallback: None },
    // ---------------- piattaforma ----------------
    Param { key: "platform.public_base", scope: Scope::Platform, module: None, section: "Indirizzi",
        label: "Indirizzo pubblico della piattaforma",
        help: "L'indirizzo con cui persone e dispositivi raggiungono YouWorkforce da fuori (es. https://yw.azienda.it). Serve per i link negli SMS e nelle email, negli inviti e per le risposte alle chiamate vocali.",
        unit: "", kind: Kind::Url, default_int: 0, default_text: "", env_fallback: Some("YW_ESC_PUBLIC_BASE") },
    Param { key: "platform.email_domain", scope: Scope::Platform, module: None, section: "Indirizzi",
        label: "Dominio delle email di allarme",
        help: "Dominio usato come mittente e per le risposte alle email di allarme (es. avvisi.azienda.it).",
        unit: "", kind: Kind::Domain, default_int: 0, default_text: "alerts.youworkforce.local", env_fallback: Some("YW_EMAIL_DOMAIN") },
    Param { key: "platform.metno_contact", scope: Scope::Platform, module: None, section: "Meteo",
        label: "Contatto per il servizio meteo MET Norway",
        help: "MET Norway chiede a chi usa le sue previsioni un contatto (email o sito) nell'identificazione delle richieste. Senza contatto le richieste possono essere rifiutate.",
        unit: "", kind: Kind::Text { max: 120 }, default_int: 0, default_text: "", env_fallback: Some("YW_METNO_CONTACT") },
];

pub fn param(key: &str) -> Option<&'static Param> { PARAMS.iter().find(|p| p.key == key) }

// ---------------- valori della piattaforma: in memoria (letti in punti caldi, es. escalation) ----
static PLATFORM: OnceLock<RwLock<HashMap<String, Value>>> = OnceLock::new();
fn platform() -> &'static RwLock<HashMap<String, Value>> { PLATFORM.get_or_init(|| RwLock::new(HashMap::new())) }

/// Carica i valori della piattaforma: all'avvio, dopo ogni modifica e ogni minuto (altre istanze).
pub async fn load_platform(st: &AppState) {
    let rows = match sqlx::query("SELECT key,value FROM app.platform_settings").fetch_all(&st.owner_pool).await { Ok(r) => r, Err(_) => return };
    let m: HashMap<String, Value> = rows.iter().map(|r| (r.get::<String,_>("key"), r.get::<Value,_>("value"))).collect();
    if let Ok(mut w) = platform().write() { *w = m; }
}

/// Testo di un parametro della piattaforma: DB, poi variabile di installazione, poi predefinito.
/// Vuoto = non impostato.
pub fn platform_text(key: &str) -> String {
    let p = match param(key) { Some(p) => p, None => return String::new() };
    if let Some(v) = platform().read().ok().and_then(|m| m.get(key).and_then(|v| v.as_str().map(String::from))) {
        if !v.trim().is_empty() { return v; }
    }
    if let Some(e) = p.env_fallback { if let Ok(v) = std::env::var(e) { if !v.trim().is_empty() { return v; } } }
    p.default_text.to_string()
}
fn platform_source(key: &str) -> &'static str {
    let p = match param(key) { Some(p) => p, None => return "predefinito" };
    if platform().read().ok().map(|m| m.contains_key(key)).unwrap_or(false) { return "piattaforma"; }
    if let Some(e) = p.env_fallback { if std::env::var(e).ok().filter(|v| !v.trim().is_empty()).is_some() { return "installazione"; } }
    "predefinito"
}

/// Numero di un parametro dell'azienda (valore salvato o predefinito del registro).
pub async fn tenant_int(st: &AppState, tid: Uuid, key: &str) -> i64 {
    let def = param(key).map(|p| p.default_int).unwrap_or(0);
    let v: Option<Value> = sqlx::query_scalar("SELECT value FROM app.tenant_settings WHERE tenant_id=$1 AND key=$2")
        .bind(tid).bind(key).fetch_optional(&st.owner_pool).await.ok().flatten();
    v.and_then(|v| v.as_i64()).unwrap_or(def)
}

/// Aziende che hanno un valore diverso da zero per un parametro (es. conservazione dei dati).
pub async fn tenants_with_int(st: &AppState, key: &str) -> Vec<(Uuid, i64)> {
    let rows = sqlx::query("SELECT tenant_id, value FROM app.tenant_settings WHERE key=$1")
        .bind(key).fetch_all(&st.owner_pool).await.unwrap_or_default();
    rows.iter().filter_map(|r| {
        let v = r.get::<Value,_>("value").as_i64()?;
        if v > 0 { Some((r.get::<Uuid,_>("tenant_id"), v)) } else { None }
    }).collect()
}

/// Valida e normalizza un valore inviato dalla UI. Errori in parole, con i limiti.
fn validate(p: &Param, v: &Value) -> Result<Value, String> {
    match p.kind {
        Kind::Int { min, max, zero_off } => {
            let n = v.as_i64().or_else(|| v.as_str().and_then(|s| s.trim().parse::<i64>().ok()))
                .ok_or_else(|| format!("«{}»: serve un numero intero", p.label))?;
            if zero_off && n == 0 { return Ok(json!(0)); }
            if n < min || n > max {
                let extra = if zero_off { " (oppure 0 per disattivare)" } else { "" };
                return Err(format!("«{}»: il valore deve essere tra {min} e {max} {}{extra}", p.label, p.unit));
            }
            Ok(json!(n))
        }
        Kind::Text { max } => {
            let s = v.as_str().ok_or_else(|| format!("«{}»: serve un testo", p.label))?.trim().to_string();
            if s.chars().count() > max { return Err(format!("«{}»: al massimo {max} caratteri", p.label)); }
            if s.chars().any(|c| c.is_control()) { return Err(format!("«{}»: contiene caratteri non ammessi", p.label)); }
            Ok(json!(s))
        }
        Kind::Url => {
            let s = v.as_str().ok_or_else(|| format!("«{}»: serve un indirizzo", p.label))?.trim().trim_end_matches('/').to_string();
            let ok = (s.starts_with("https://") || s.starts_with("http://")) && s.len() <= 200
                && !s.contains(char::is_whitespace) && s.split("://").nth(1).map(|h| !h.is_empty()).unwrap_or(false);
            if !ok { return Err(format!("«{}»: indirizzo non valido, es. https://yw.azienda.it", p.label)); }
            Ok(json!(s))
        }
        Kind::Domain => {
            let s = v.as_str().ok_or_else(|| format!("«{}»: serve un dominio", p.label))?.trim().to_lowercase();
            let ok = s.len() <= 120 && s.contains('.') && !s.starts_with('.') && !s.ends_with('.')
                && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-');
            if !ok { return Err(format!("«{}»: dominio non valido, es. avvisi.azienda.it", p.label)); }
            Ok(json!(s))
        }
    }
}

fn kind_json(k: &Kind) -> Value {
    match *k {
        Kind::Int { min, max, zero_off } => json!({"type":"int","min":min,"max":max,"zero_off":zero_off}),
        Kind::Text { max } => json!({"type":"text","max":max}),
        Kind::Url => json!({"type":"url"}),
        Kind::Domain => json!({"type":"domain"}),
    }
}
fn default_json(p: &Param) -> Value {
    match p.kind { Kind::Int { .. } => json!(p.default_int), _ => json!(p.default_text) }
}

// ---------------- API azienda ----------------
pub async fn tenant_settings_get(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "settings.manage")?;
    let tid = s.tenant_id.unwrap();
    let rows = sqlx::query("SELECT key,value,updated_by,updated_at FROM app.tenant_settings WHERE tenant_id=$1")
        .bind(tid).fetch_all(&st.owner_pool).await.map_err(ise)?;
    let saved: HashMap<String, (Value, Option<String>, chrono::DateTime<chrono::Utc>)> = rows.iter()
        .map(|r| (r.get("key"), (r.get("value"), r.get("updated_by"), r.get("updated_at")))).collect();
    let mut out = vec![];
    for p in PARAMS.iter().filter(|p| p.scope == Scope::Tenant) {
        if let Some(m) = p.module { if !module_active(&st, tid, m).await { continue; } }
        let sv = saved.get(p.key);
        out.push(json!({"key":p.key,"section":p.section,"label":p.label,"help":p.help,"unit":p.unit,
            "kind":kind_json(&p.kind),"default":default_json(p),
            "value": sv.map(|x| x.0.clone()).unwrap_or_else(|| default_json(p)),
            "custom": sv.is_some(), "updated_by": sv.and_then(|x| x.1.clone()), "updated_at": sv.map(|x| x.2)}));
    }
    Ok(Json(json!({"params": out})))
}

#[derive(Deserialize)] pub struct SetReq { pub key: String, #[serde(default)] pub value: Option<Value> }

pub async fn tenant_settings_set(State(st): State<AppState>, h: HeaderMap, Json(b): Json<SetReq>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "settings.manage")?;
    let tid = s.tenant_id.unwrap();
    let p = param(&b.key).filter(|p| p.scope == Scope::Tenant).ok_or_else(|| err(StatusCode::BAD_REQUEST, "parametro sconosciuto"))?;
    if let Some(m) = p.module { if !module_active(&st, tid, m).await { return Err(err(StatusCode::FORBIDDEN, "il modulo di questo parametro non è attivo")); } }
    match b.value.as_ref().filter(|v| !v.is_null()) {
        None => {
            sqlx::query("DELETE FROM app.tenant_settings WHERE tenant_id=$1 AND key=$2").bind(tid).bind(p.key)
                .execute(&st.owner_pool).await.map_err(ise)?;
            audit(&st, tid, &s.email, "setting_reset", json!({"key":p.key})).await;
        }
        Some(v) => {
            let val = validate(p, v).map_err(|e| err(StatusCode::BAD_REQUEST, &e))?;
            sqlx::query("INSERT INTO app.tenant_settings(tenant_id,key,value,updated_by) VALUES($1,$2,$3,$4)
                    ON CONFLICT (tenant_id,key) DO UPDATE SET value=EXCLUDED.value, updated_by=EXCLUDED.updated_by, updated_at=now()")
                .bind(tid).bind(p.key).bind(&val).bind(&s.email).execute(&st.owner_pool).await.map_err(ise)?;
            audit(&st, tid, &s.email, "setting_set", json!({"key":p.key,"value":val})).await;
        }
    }
    tenant_settings_get(State(st), h).await
}

// ---------------- API piattaforma (superadmin) ----------------
pub async fn platform_settings_get(State(st): State<AppState>, h: HeaderMap) -> R {
    require_super(&st, &h).await?;
    let rows = sqlx::query("SELECT key,updated_by,updated_at FROM app.platform_settings").fetch_all(&st.owner_pool).await.map_err(ise)?;
    let meta: HashMap<String, (Option<String>, chrono::DateTime<chrono::Utc>)> = rows.iter()
        .map(|r| (r.get("key"), (r.get("updated_by"), r.get("updated_at")))).collect();
    let out: Vec<Value> = PARAMS.iter().filter(|p| p.scope == Scope::Platform).map(|p| {
        let m = meta.get(p.key);
        json!({"key":p.key,"section":p.section,"label":p.label,"help":p.help,"unit":p.unit,
            "kind":kind_json(&p.kind),"default":default_json(p),"value":platform_text(p.key),
            "source":platform_source(p.key),"custom":m.is_some(),
            "updated_by":m.and_then(|x| x.0.clone()),"updated_at":m.map(|x| x.1)})
    }).collect();
    Ok(Json(json!({"params": out})))
}

pub async fn platform_settings_set(State(st): State<AppState>, h: HeaderMap, Json(b): Json<SetReq>) -> R {
    let sa = require_super(&st, &h).await?;
    let p = param(&b.key).filter(|p| p.scope == Scope::Platform).ok_or_else(|| err(StatusCode::BAD_REQUEST, "parametro sconosciuto"))?;
    let actor = format!("superadmin:{}", sa.email);
    let empty = b.value.as_ref().map(|v| v.is_null() || v.as_str().map(|s| s.trim().is_empty()).unwrap_or(false)).unwrap_or(true);
    if empty {
        sqlx::query("DELETE FROM app.platform_settings WHERE key=$1").bind(p.key).execute(&st.owner_pool).await.map_err(ise)?;
    } else {
        let val = validate(p, b.value.as_ref().unwrap()).map_err(|e| err(StatusCode::BAD_REQUEST, &e))?;
        sqlx::query("INSERT INTO app.platform_settings(key,value,updated_by) VALUES($1,$2,$3)
                ON CONFLICT (key) DO UPDATE SET value=EXCLUDED.value, updated_by=EXCLUDED.updated_by, updated_at=now()")
            .bind(p.key).bind(&val).bind(&actor).execute(&st.owner_pool).await.map_err(ise)?;
    }
    let _ = sqlx::query("INSERT INTO app.audit_log(tenant_id,actor,action,detail) VALUES(NULL,$1,'platform_setting_set',$2)")
        .bind(&actor).bind(json!({"key":p.key,"set":!empty})).execute(&st.owner_pool).await;
    load_platform(&st).await;
    platform_settings_get(State(st), h).await
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn registry_keys_unique_and_well_formed() {
        let mut seen = std::collections::HashSet::new();
        for p in PARAMS {
            assert!(seen.insert(p.key), "chiave duplicata {}", p.key);
            let ok = p.key.split_once('.').map(|(a, b)| !a.is_empty() && !b.is_empty()
                && p.key.chars().all(|c| c.is_ascii_lowercase() || c == '_' || c == '.')).unwrap_or(false);
            assert!(ok, "chiave non valida {}", p.key);
            if let Kind::Int { min, max, zero_off } = p.kind {
                assert!(min <= max);
                assert!((p.default_int >= min && p.default_int <= max) || (zero_off && p.default_int == 0), "predefinito fuori limiti {}", p.key);
            }
            assert!(p.env_fallback.is_none() || p.scope == Scope::Platform, "fallback env solo per la piattaforma: {}", p.key);
        }
    }
    #[test]
    fn validation_in_words() {
        let r = param("cantieri.presence_radius_m").unwrap();
        assert_eq!(validate(r, &json!(800)).unwrap(), json!(800));
        assert!(validate(r, &json!(10)).unwrap_err().contains("tra 50 e 5000"));
        assert!(validate(r, &json!(0)).is_err());
        let ret = param("privacy.retention_days").unwrap();
        assert_eq!(validate(ret, &json!(0)).unwrap(), json!(0));
        assert!(validate(ret, &json!(5)).unwrap_err().contains("oppure 0"));
        let u = param("platform.public_base").unwrap();
        assert_eq!(validate(u, &json!("https://yw.azienda.it/")).unwrap(), json!("https://yw.azienda.it"));
        assert!(validate(u, &json!("yw.azienda.it")).is_err());
        let d = param("platform.email_domain").unwrap();
        assert!(validate(d, &json!("avvisi.azienda.it")).is_ok());
        assert!(validate(d, &json!("bad domain")).is_err());
    }
}
