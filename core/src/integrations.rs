//! Fase 2 «Integrazioni» (piano Idealverde, mig 0166). Un gestionale (ERP), un software turni o un
//! agente (Youco via MCP) parlano con YouWorkforce attraverso le API, con una CHIAVE DI INTEGRAZIONE:
//! - la chiave agisce per conto di chi la crea, con un sottoinsieme dei suoi permessi (se la persona
//!   perde un permesso, lo perde anche la chiave); si mostra una volta sola, in DB c'è l'impronta;
//! - CODICE ESTERNO (`external_ref`): clienti, sedi, commesse e interventi si inseriscono o
//!   aggiornano per codice dell'ERP, senza doppioni (idempotente: ripetere la stessa chiamata non
//!   crea nulla di nuovo);
//! - ELENCO DELLE MODIFICHE da una data: interventi e consuntivi cambiati, per riportarli all'ERP;
//! - IMPORTAZIONE CSV con le stesse regole, riga per riga, con il rapporto degli scarti.
//! Gli interventi passano dal controllo dei vincoli (constraints.rs) come quelli creati in console.
//! YW non chiama sistemi esterni: sono loro a chiamare YW.

use axum::{extract::{State, Path, Query}, http::{HeaderMap, StatusCode}, Json};
use chrono::{DateTime, Utc};
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use sqlx::Row;
use uuid::Uuid;
use crate::state::{AppState, Session};
use crate::api::{R, require_tenant, require_cap, require_any_cap, require_module, module_active, ise, err, audit, parse_ts, conflict_or, has_cap};
use crate::db;

/// Permessi che una chiave può avere (mai `admin`): quelli che servono a un gestionale.
pub const KEY_SCOPES: &[(&str, &str)] = &[
    ("plan", "Pianificare: clienti, commesse, interventi"),
    ("orders.view_all", "Leggere tutti gli interventi"),
    ("timesheets.view_all", "Leggere tutti i consuntivi"),
    ("approve", "Approvare i consuntivi"),
    ("costs.view", "Vedere costi e prezzi"),
    ("sites.manage", "Sedi e mezzi"),
    ("users.manage", "Persone e gruppi"),
    ("config.view", "Leggere la configurazione"),
];

fn sha(k: &str) -> String { hex::encode(Sha256::digest(k.as_bytes())) }
fn ct_eq(a: &str, b: &str) -> bool { a.len() == b.len() && a.bytes().zip(b.bytes()).fold(0u8, |acc, (x, y)| acc | (x ^ y)) == 0 }

/// PL-18: voce dell'elenco «IP ammessi»: indirizzo singolo o rete (es. 203.0.113.0/24, 2001:db8::/32).
pub(crate) fn parse_ip_entry(s: &str) -> Option<(std::net::IpAddr, u8)> {
    let t = s.trim();
    let (a, p) = match t.split_once('/') { Some((a, p)) => (a, Some(p)), None => (t, None) };
    let ip: std::net::IpAddr = a.trim().parse().ok()?;
    let max = if ip.is_ipv4() { 32 } else { 128 };
    let bits = match p { Some(p) => p.trim().parse::<u8>().ok().filter(|b| *b <= max)?, None => max };
    if ip.is_unspecified() || bits == 0 { return None; } // 0.0.0.0/0 = tutto: non è una restrizione
    Some((ip, bits))
}
fn norm_ip(ip: std::net::IpAddr) -> std::net::IpAddr {
    match ip { std::net::IpAddr::V6(v6) => v6.to_ipv4_mapped().map(std::net::IpAddr::V4).unwrap_or(ip), x => x }
}
/// L'indirizzo del chiamante è nell'elenco? Elenco vuoto = nessuna restrizione.
pub(crate) fn ip_allowed(list: &[String], client: &str) -> bool {
    if list.is_empty() { return true; }
    let Ok(c) = client.trim().parse::<std::net::IpAddr>() else { return false };
    let c = norm_ip(c);
    list.iter().filter_map(|e| parse_ip_entry(e)).any(|(net, bits)| match (norm_ip(net), c) {
        (std::net::IpAddr::V4(n), std::net::IpAddr::V4(x)) => {
            let m: u32 = if bits >= 32 { u32::MAX } else { !(u32::MAX >> bits) };
            (u32::from(n) & m) == (u32::from(x) & m) }
        (std::net::IpAddr::V6(n), std::net::IpAddr::V6(x)) => {
            let m: u128 = if bits >= 128 { u128::MAX } else { !(u128::MAX >> bits) };
            (u128::from(n) & m) == (u128::from(x) & m) }
        _ => false })
}
/// Valida e normalizza l'elenco degli IP ammessi di una chiave (al massimo 20 voci).
fn clean_ips(v: &Option<Vec<String>>) -> Result<Vec<String>, (StatusCode, String)> {
    let mut out = vec![];
    for x in v.as_deref().unwrap_or(&[]).iter().flat_map(|x| x.split(|c: char| c == ',' || c.is_whitespace())).map(str::trim).filter(|x| !x.is_empty()) {
        let (ip, bits) = parse_ip_entry(x).ok_or_else(|| err(StatusCode::BAD_REQUEST, &format!("«{x}» non è un indirizzo IP o una rete valida (es. 203.0.113.10 oppure 203.0.113.0/24)")))?;
        let full = if ip.is_ipv4() { 32 } else { 128 };
        let s = if bits == full { ip.to_string() } else { format!("{ip}/{bits}") };
        if !out.contains(&s) { out.push(s); }
    }
    if out.len() > 20 { return Err(err(StatusCode::BAD_REQUEST, "al massimo 20 indirizzi o reti per chiave")); }
    Ok(out)
}

/// Sessione da `Authorization: Bearer ywk_<prefisso>_<segreto>`. None = chiave sconosciuta,
/// revocata, scaduta, persona eliminata, azienda sospesa o (PL-18) chiamata da un indirizzo IP non
/// ammesso per la chiave.
pub(crate) async fn session_from_key(st: &AppState, key: &str, client_ip: &str) -> Option<Session> {
    let mut parts = key.splitn(3, '_');
    let (Some("ywk"), Some(prefix), Some(_)) = (parts.next(), parts.next(), parts.next()) else { return None };
    // il prefisso è univoco su tutto il sistema: la chiave identifica da sola azienda e persona
    let r = sqlx::query("SELECT k.id,k.tenant_id,k.name,k.key_hash,k.scopes,k.last_used_at,k.allowed_ips,k.ip_denied_at,u.id AS uid,u.email,u.role
         FROM app.api_keys k JOIN app.users u ON u.id=k.owner_user_id AND u.tenant_id=k.tenant_id JOIN app.tenants t ON t.id=k.tenant_id
         WHERE k.prefix=$1 AND k.revoked_at IS NULL AND (k.expires_at IS NULL OR k.expires_at > now())
           AND u.anonymized_at IS NULL AND u.disabled_at IS NULL AND t.status IS DISTINCT FROM 'sospeso'")
        .bind(prefix).fetch_optional(&st.owner_pool).await.ok().flatten()?;
    if !ct_eq(&sha(key), &r.get::<String,_>("key_hash")) { return None; }
    let (tid, uid, role): (Uuid, Uuid, String) = (r.get("tenant_id"), r.get("uid"), r.get("role"));
    // PL-18: IP ammessi della chiave (vuoto = da ovunque). Un rifiuto resta nel registro attività, al
    // massimo una volta ogni 10 minuti per chiave (niente registro intasato da un gestionale che riprova).
    let ips: Vec<String> = r.try_get("allowed_ips").unwrap_or_default();
    if !ip_allowed(&ips, client_ip) {
        let kid: Uuid = r.get("id");
        let last = r.try_get::<Option<DateTime<Utc>>,_>("ip_denied_at").ok().flatten();
        if last.map(|t| Utc::now() - t > chrono::Duration::minutes(10)).unwrap_or(true) {
            let _ = sqlx::query("UPDATE app.api_keys SET ip_denied_at=now() WHERE id=$1 AND tenant_id=$2").bind(kid).bind(tid).execute(&st.owner_pool).await;
            audit(st, tid, "sistema", "api_key_ip_denied", json!({"id": kid, "name": r.get::<String,_>("name"), "ip": client_ip})).await;
        }
        tracing::warn!(tenant=%tid, key=%kid, ip=%client_ip, "chiave di integrazione usata da un indirizzo non ammesso");
        return None;
    }
    let owner_caps = crate::api::effective_caps_user(st, tid, &role, uid).await;
    let scopes: Vec<String> = r.get("scopes");
    let caps: Vec<String> = scopes.into_iter().filter(|c| owner_caps.iter().any(|o| o == c || o == "admin")).collect();
    let kid: Uuid = r.get("id");
    let stale = r.try_get::<Option<DateTime<Utc>>,_>("last_used_at").ok().flatten().map(|t| Utc::now() - t > chrono::Duration::minutes(1)).unwrap_or(true);
    if stale { let _ = sqlx::query("UPDATE app.api_keys SET last_used_at=now() WHERE id=$1 AND tenant_id=$2").bind(kid).bind(tid).execute(&st.owner_pool).await; }
    let name: String = r.get("name");
    // PL-01 (audit 30/11/2026): ruolo tecnico neutro. Prima la chiave ereditava il RUOLO del creatore:
    // gli endpoint che decidevano per nome di ruolo ignoravano i permessi scelti per la chiave.
    let _ = role;
    Some(Session { user_id: uid, tenant_id: Some(tid), email: format!("{} · chiave «{name}»", r.get::<String,_>("email")),
        role: "integrazione".into(), is_super: false, impersonator: None, caps, via_key: Some(name) })
}

fn require_person(s: &Session) -> Result<(), (StatusCode, String)> {
    if s.via_key.is_some() { return Err(err(StatusCode::FORBIDDEN, "le chiavi di integrazione si gestiscono solo dalla console")); }
    Ok(())
}

// =============================================================================================
// Chiavi
// =============================================================================================
pub async fn list_keys(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "settings.manage")?; require_person(&s)?;
    let tid = s.tenant_id.unwrap();
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let rows = sqlx::query("SELECT k.id,k.name,k.prefix,k.scopes,k.created_at,k.last_used_at,k.expires_at,k.revoked_at,k.allowed_ips,u.email
         FROM app.api_keys k LEFT JOIN app.users u ON u.id=k.owner_user_id ORDER BY k.revoked_at NULLS FIRST, k.created_at DESC")
        .fetch_all(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    // scadenza delle chiavi: orologio di sistema, come il controllo della chiave (credenziale, non dominio)
    let now = Utc::now();
    let max_days = crate::settings::tenant_int(&st, tid, "integrazione.chiave_durata_max_giorni").await.clamp(1, 730);
    let remind = crate::settings::tenant_int(&st, tid, "integrazione.chiave_promemoria_giorni").await.clamp(1, 180);
    Ok(Json(json!({"scopes": KEY_SCOPES.iter().map(|(c, l)| json!({"code": c, "label": l})).collect::<Vec<_>>(),
        "max_days": max_days, "reminder_days": remind,
        "keys": rows.iter().map(|r| {
            let exp: Option<DateTime<Utc>> = r.try_get("expires_at").ok().flatten();
            let rev: Option<DateTime<Utc>> = r.try_get("revoked_at").ok().flatten();
            let days_left = exp.map(|e| (e - now).num_hours().div_euclid(24));
            let status = if rev.is_some() { "revocata" } else if exp.map(|e| e <= now).unwrap_or(false) { "scaduta" }
                else if exp.map(|e| e - now <= chrono::Duration::days(remind)).unwrap_or(false) { "da_rinnovare" } else { "attiva" };
            json!({"id": r.get::<Uuid,_>("id"), "name": r.get::<String,_>("name"), "prefix": r.get::<String,_>("prefix"),
                "scopes": r.get::<Vec<String>,_>("scopes"), "owner": r.try_get::<String,_>("email").ok(),
                "created_at": r.get::<DateTime<Utc>,_>("created_at"), "last_used_at": r.try_get::<Option<DateTime<Utc>>,_>("last_used_at").ok().flatten(),
                "expires_at": exp, "revoked_at": rev, "days_left": days_left,
                "allowed_ips": r.try_get::<Vec<String>,_>("allowed_ips").unwrap_or_default(),
                "status": status})
        }).collect::<Vec<_>>()})))
}

#[derive(Deserialize)]
pub struct KeyReq { pub name: String, pub scopes: Vec<String>, #[serde(default)] pub expires_days: Option<i64>,
    /// PL-18: indirizzi IP o reti da cui la chiave vale (vuoto = da ovunque)
    #[serde(default)] pub allowed_ips: Option<Vec<String>> }
pub async fn create_key(State(st): State<AppState>, h: HeaderMap, Json(b): Json<KeyReq>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "settings.manage")?; require_person(&s)?;
    let tid = s.tenant_id.unwrap();
    let name = b.name.trim();
    if name.chars().count() < 2 || name.chars().count() > 80 { return Err(err(StatusCode::BAD_REQUEST, "nome della chiave: da 2 a 80 caratteri")); }
    if b.scopes.is_empty() { return Err(err(StatusCode::BAD_REQUEST, "scegli almeno un permesso")); }
    for sc in &b.scopes {
        if !KEY_SCOPES.iter().any(|(c, _)| c == sc) { return Err(err(StatusCode::BAD_REQUEST, &format!("permesso non ammesso per una chiave: {sc}"))); }
        // non si dà a una chiave ciò che non si ha
        if !has_cap(&s, sc) { return Err(err(StatusCode::FORBIDDEN, &format!("non hai il permesso «{sc}»: non puoi darlo a una chiave"))); }
    }
    // PL-18 (decisione PO 30/11/2026): scadenza obbligatoria, al massimo quella dei Parametri
    let max_days = crate::settings::tenant_int(&st, tid, "integrazione.chiave_durata_max_giorni").await.clamp(1, 730);
    let exp = match b.expires_days {
        Some(d) if (1..=max_days).contains(&d) => Utc::now() + chrono::Duration::days(d),
        _ => return Err(err(StatusCode::BAD_REQUEST, &format!("la scadenza è obbligatoria: tra 1 e {max_days} giorni (massimo fissato in Parametri → Integrazioni)"))) };
    let ips = clean_ips(&b.allowed_ips)?;
    let prefix: String = crate::auth::new_token()[..10].to_string();
    let key = format!("ywk_{prefix}_{}", crate::auth::new_token());
    let mut scopes = b.scopes.clone(); scopes.sort(); scopes.dedup();
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let id: Uuid = sqlx::query_scalar("INSERT INTO app.api_keys(tenant_id,owner_user_id,name,prefix,key_hash,scopes,expires_at,allowed_ips) VALUES($1,$2,$3,$4,$5,$6,$7,$8) RETURNING id")
        .bind(tid).bind(s.user_id).bind(name).bind(&prefix).bind(sha(&key)).bind(&scopes).bind(exp).bind(&ips)
        .fetch_one(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    audit(&st, tid, &s.email, "api_key_create", json!({"id": id, "name": name, "scopes": scopes, "expires_at": exp, "allowed_ips": ips})).await;
    Ok(Json(json!({"id": id, "key": key, "prefix": prefix, "note": "Copia la chiave adesso: non verrà più mostrata."})))
}
#[derive(Deserialize)]
pub struct KeyIpsReq { #[serde(default)] pub allowed_ips: Option<Vec<String>> }
/// PUT /api/integration/keys/:id — PL-18: cambia gli IP ammessi di una chiave (vuoto = da ovunque).
pub async fn update_key_ips(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>, Json(b): Json<KeyIpsReq>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "settings.manage")?; require_person(&s)?;
    let tid = s.tenant_id.unwrap();
    let ips = clean_ips(&b.allowed_ips)?;
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let n = sqlx::query("UPDATE app.api_keys SET allowed_ips=$2 WHERE id=$1 AND tenant_id=$3 AND revoked_at IS NULL").bind(id).bind(&ips).bind(tid)
        .execute(&mut *tx).await.map_err(ise)?.rows_affected();
    tx.commit().await.map_err(ise)?;
    if n == 0 { return Err(err(StatusCode::NOT_FOUND, "chiave inesistente o revocata")); }
    audit(&st, tid, &s.email, "api_key_ips", json!({"id": id, "allowed_ips": ips})).await;
    Ok(Json(json!({"ok": true, "allowed_ips": ips})))
}

/// PL-18: promemoria di rotazione. Ogni chiave attiva che entra nei giorni di preavviso (Parametri
/// «integrazione.chiave_promemoria_giorni») lascia UNA voce nel registro attività dell'azienda; la
/// console la mostra «da rinnovare» (pagina Integrazioni e cose da fare). Worker, ogni minuto circa.
pub async fn key_rotation_scan(st: &AppState) {
    let rows = sqlx::query("SELECT k.id, k.tenant_id, k.name, k.expires_at FROM app.api_keys k
         WHERE k.revoked_at IS NULL AND k.rotation_notified_at IS NULL AND k.expires_at > now()
           AND k.expires_at <= now() + make_interval(days => LEAST(180, GREATEST(1, COALESCE((SELECT (ts.value #>> '{}')::int FROM app.tenant_settings ts
                 WHERE ts.tenant_id=k.tenant_id AND ts.key='integrazione.chiave_promemoria_giorni'), 30))))
         ORDER BY k.expires_at LIMIT 200")
        .fetch_all(&st.owner_pool).await.unwrap_or_default();
    for r in rows {
        let (id, tid): (Uuid, Uuid) = (r.get("id"), r.get("tenant_id"));
        let exp: DateTime<Utc> = r.get("expires_at");
        let n = sqlx::query("UPDATE app.api_keys SET rotation_notified_at=now() WHERE id=$1 AND tenant_id=$2 AND rotation_notified_at IS NULL")
            .bind(id).bind(tid).execute(&st.owner_pool).await.map(|x| x.rows_affected()).unwrap_or(0);
        if n == 1 {
            audit(st, tid, "sistema", "api_key_rotation_reminder", json!({"id": id, "name": r.get::<String,_>("name"), "expires_at": exp,
                "giorni": (exp - Utc::now()).num_hours().div_euclid(24),
                "cosa_fare": "crea una nuova chiave, mettila nel sistema collegato, poi revoca questa"})).await;
        }
    }
}
pub async fn revoke_key(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "settings.manage")?; require_person(&s)?;
    let tid = s.tenant_id.unwrap();
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let n = sqlx::query("UPDATE app.api_keys SET revoked_at=COALESCE(revoked_at,now()) WHERE id=$1").bind(id).execute(&mut *tx).await.map_err(ise)?.rows_affected();
    tx.commit().await.map_err(ise)?;
    if n == 0 { return Err(err(StatusCode::NOT_FOUND, "chiave inesistente")); }
    audit(&st, tid, &s.email, "api_key_revoke", json!({"id": id})).await;
    Ok(Json(json!({"ok": true})))
}

// =============================================================================================
// Inserimento o aggiornamento per codice esterno
// =============================================================================================
fn valid_ref(r: &str) -> Result<String, (StatusCode, String)> {
    let t = r.trim();
    if t.is_empty() || t.chars().count() > 120 { return Err(err(StatusCode::BAD_REQUEST, "codice esterno: da 1 a 120 caratteri")); }
    Ok(t.to_string())
}
/// id dal codice esterno (tabelle ammesse, mai dal nome passato dall'esterno).
async fn by_ref(tx: &mut sqlx::Transaction<'_, sqlx::Postgres>, table: &str, r: &Option<String>, what: &str) -> Result<Option<Uuid>, (StatusCode, String)> {
    let Some(r) = r.as_deref().map(str::trim).filter(|x| !x.is_empty()) else { return Ok(None) };
    let t = match table { "clients" | "sites" | "commesse" | "work_orders" | "activity_types" | "user_groups" | "assets" | "users" => table, _ => return Err(err(StatusCode::INTERNAL_SERVER_ERROR, "tabella")) };
    let id: Option<Uuid> = sqlx::query_scalar(&format!("SELECT id FROM app.{t} WHERE external_ref=$1")).bind(r).fetch_optional(&mut **tx).await.map_err(ise)?;
    id.map(Some).ok_or_else(|| err(StatusCode::BAD_REQUEST, &format!("{what} con codice «{r}» inesistente")))
}
/// Tipo di attività o squadra: per codice esterno o, se non c'è, per nome esatto.
async fn by_ref_or_name(tx: &mut sqlx::Transaction<'_, sqlx::Postgres>, table: &str, v: &Option<String>, what: &str) -> Result<Option<Uuid>, (StatusCode, String)> {
    let Some(x) = v.as_deref().map(str::trim).filter(|x| !x.is_empty()) else { return Ok(None) };
    let t = match table { "activity_types" | "user_groups" => table, _ => return Err(err(StatusCode::INTERNAL_SERVER_ERROR, "tabella")) };
    let id: Option<Uuid> = sqlx::query_scalar(&format!("SELECT id FROM app.{t} WHERE external_ref=$1 OR (external_ref IS NULL AND name=$1) ORDER BY external_ref NULLS LAST LIMIT 1"))
        .bind(x).fetch_optional(&mut **tx).await.map_err(ise)?;
    id.map(Some).ok_or_else(|| err(StatusCode::BAD_REQUEST, &format!("{what} «{x}» inesistente")))
}

#[derive(Deserialize, Default)]
pub struct ClientUp { pub name: String, #[serde(default)] pub vat: Option<String>, #[serde(default)] pub address: Option<String>,
    #[serde(default)] pub phone: Option<String>, #[serde(default)] pub email: Option<String>, #[serde(default)] pub notes: Option<String>,
    #[serde(default)] pub pec: Option<String>, #[serde(default)] pub sdi: Option<String>, #[serde(default)] pub payment_terms: Option<String> }
pub(crate) async fn upsert_client(st: &AppState, s: &Session, r: &str, b: &ClientUp) -> Result<(Uuid, bool), (StatusCode, String)> {
    let tid = s.tenant_id.unwrap();
    require_module(st, tid, "interventi").await?;
    if b.name.trim().is_empty() { return Err(err(StatusCode::BAD_REQUEST, "nome del cliente richiesto")); }
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let row = sqlx::query("INSERT INTO app.clients(tenant_id,external_ref,name,vat,address,phone,email,notes,pec,sdi,payment_terms,created_by)
            VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)
         ON CONFLICT (tenant_id, external_ref) WHERE external_ref IS NOT NULL DO UPDATE SET name=EXCLUDED.name,
            vat=COALESCE(EXCLUDED.vat,clients.vat), address=COALESCE(EXCLUDED.address,clients.address), phone=COALESCE(EXCLUDED.phone,clients.phone),
            email=COALESCE(EXCLUDED.email,clients.email), notes=COALESCE(EXCLUDED.notes,clients.notes), pec=COALESCE(EXCLUDED.pec,clients.pec),
            sdi=COALESCE(EXCLUDED.sdi,clients.sdi), payment_terms=COALESCE(EXCLUDED.payment_terms,clients.payment_terms), updated_at=now()
         RETURNING id, (xmax = 0) AS created")
        .bind(tid).bind(r).bind(b.name.trim()).bind(&b.vat).bind(&b.address).bind(&b.phone).bind(&b.email).bind(&b.notes)
        .bind(&b.pec).bind(&b.sdi).bind(&b.payment_terms).bind(s.user_id)
        .fetch_one(&mut *tx).await.map_err(|e| conflict_or(e, "dati del cliente non validi"))?;
    tx.commit().await.map_err(ise)?;
    Ok((row.get("id"), row.get("created")))
}

#[derive(Deserialize, Default)]
pub struct SiteUp { pub name: String, #[serde(default)] pub address: Option<String>, #[serde(default)] pub lat: Option<f64>, #[serde(default)] pub lon: Option<f64>,
    #[serde(default)] pub access_notes: Option<String>, #[serde(default)] pub access_windows: Option<Value> }
pub(crate) async fn upsert_site(st: &AppState, s: &Session, r: &str, b: &SiteUp) -> Result<(Uuid, bool), (StatusCode, String)> {
    let tid = s.tenant_id.unwrap();
    if b.name.trim().is_empty() { return Err(err(StatusCode::BAD_REQUEST, "nome della sede richiesto")); }
    let win = b.access_windows.as_ref().map(crate::constraints::parse_windows).transpose()?;
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let row = sqlx::query("INSERT INTO app.sites(tenant_id,external_ref,name,address,lat,lon,access_notes,access_windows) VALUES($1,$2,$3,$4,$5,$6,$7,COALESCE($8,'[]'::jsonb))
         ON CONFLICT (tenant_id, external_ref) WHERE external_ref IS NOT NULL DO UPDATE SET name=EXCLUDED.name,
            address=COALESCE(EXCLUDED.address,sites.address), lat=COALESCE(EXCLUDED.lat,sites.lat), lon=COALESCE(EXCLUDED.lon,sites.lon),
            access_notes=COALESCE(EXCLUDED.access_notes,sites.access_notes), access_windows=COALESCE($8,sites.access_windows)
         RETURNING id, (xmax = 0) AS created")
        .bind(tid).bind(r).bind(b.name.trim()).bind(&b.address).bind(b.lat).bind(b.lon).bind(&b.access_notes).bind(win)
        .fetch_one(&mut *tx).await.map_err(|e| conflict_or(e, "dati della sede non validi"))?;
    tx.commit().await.map_err(ise)?;
    Ok((row.get("id"), row.get("created")))
}

#[derive(Deserialize, Default)]
pub struct CommessaUp { pub name: String, #[serde(default)] pub code: Option<String>, #[serde(default)] pub site_ref: Option<String>,
    #[serde(default)] pub client_ref: Option<String>, #[serde(default)] pub start_date: Option<String>, #[serde(default)] pub end_date: Option<String>,
    #[serde(default)] pub budget_amount: Option<f64>, #[serde(default)] pub status: Option<String>, #[serde(default)] pub note: Option<String>,
    /// CA-04b: motivo per riaprire una commessa chiusa (obbligatorio in quel caso, resta nel registro)
    #[serde(default)] pub reopen_reason: Option<String> }
pub(crate) async fn upsert_commessa(st: &AppState, s: &Session, r: &str, b: &CommessaUp) -> Result<(Uuid, bool), (StatusCode, String)> {
    let tid = s.tenant_id.unwrap();
    require_module(st, tid, "cantieri").await?;
    if b.name.trim().is_empty() { return Err(err(StatusCode::BAD_REQUEST, "nome della commessa richiesto")); }
    if let Some(x) = b.status.as_deref() { if !crate::field::COMMESSA_STATI.contains(&x) {
        return Err(err(StatusCode::BAD_REQUEST, "stato della commessa: pianificato, in_corso, sospeso o chiuso")); } }
    let d = |v: &Option<String>, n: &str| -> Result<Option<chrono::NaiveDate>, (StatusCode, String)> {
        v.as_deref().filter(|x| !x.is_empty()).map(|x| chrono::NaiveDate::parse_from_str(x, "%Y-%m-%d").map_err(|_| err(StatusCode::BAD_REQUEST, &format!("{n}: data AAAA-MM-GG")))).transpose() };
    let (sd, ed) = (d(&b.start_date, "inizio")?, d(&b.end_date, "fine")?);
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let site = by_ref(&mut tx, "sites", &b.site_ref, "sede").await?;
    let client = by_ref(&mut tx, "clients", &b.client_ref, "cliente").await?;
    let code = b.code.clone().filter(|c| !c.trim().is_empty()).unwrap_or_else(|| r.to_string());
    // CA-04b: una commessa chiusa si riapre solo col motivo (registro attività)
    let cur: Option<String> = sqlx::query_scalar("SELECT status FROM app.commesse WHERE external_ref=$1 FOR UPDATE").bind(r).fetch_optional(&mut *tx).await.map_err(ise)?;
    let reopen = cur.as_deref() == Some(crate::field::COMMESSA_CHIUSA) && b.status.as_deref().map(|x| x != crate::field::COMMESSA_CHIUSA).unwrap_or(false);
    let reason = if reopen { Some(crate::field::reopen_reason(&b.reopen_reason)?) } else { None };
    let row = sqlx::query("INSERT INTO app.commesse(tenant_id,external_ref,code,name,site_id,client_id,start_date,end_date,budget_amount,status,note,created_by)
            VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,COALESCE($10,'pianificato'),$11,$12)
         ON CONFLICT (tenant_id, external_ref) WHERE external_ref IS NOT NULL DO UPDATE SET name=EXCLUDED.name, code=EXCLUDED.code,
            site_id=COALESCE(EXCLUDED.site_id,commesse.site_id), client_id=COALESCE(EXCLUDED.client_id,commesse.client_id),
            start_date=COALESCE(EXCLUDED.start_date,commesse.start_date), end_date=COALESCE(EXCLUDED.end_date,commesse.end_date),
            budget_amount=COALESCE(EXCLUDED.budget_amount,commesse.budget_amount), status=COALESCE($10,commesse.status),
            note=COALESCE(EXCLUDED.note,commesse.note), updated_at=now()
         RETURNING id, (xmax = 0) AS created")
        .bind(tid).bind(r).bind(code.trim()).bind(b.name.trim()).bind(site).bind(client).bind(sd).bind(ed).bind(b.budget_amount)
        .bind(&b.status).bind(&b.note).bind(s.user_id)
        .fetch_one(&mut *tx).await.map_err(|e| conflict_or(e, "commessa non valida (codice già usato da un'altra commessa?)"))?;
    tx.commit().await.map_err(ise)?;
    if let Some(m) = reason {
        audit(st, tid, &s.email, "commessa_riaperta", json!({"id": row.get::<Uuid,_>("id"), "ref": r, "da": cur, "a": b.status, "motivo": m})).await;
    }
    Ok((row.get("id"), row.get("created")))
}

#[derive(Deserialize, Default)]
pub struct OrderUp { pub title: String, #[serde(default)] pub site_ref: Option<String>, #[serde(default)] pub client_ref: Option<String>,
    /// tipo di attività e squadra: codice esterno o nome
    #[serde(default)] pub activity_type: Option<String>, #[serde(default)] pub team: Option<String>,
    #[serde(default)] pub assignee_email: Option<String>, #[serde(default)] pub quantity: Option<f64>,
    #[serde(default)] pub scheduled_start: Option<String>, #[serde(default)] pub scheduled_end: Option<String>,
    #[serde(default)] pub priority: Option<i32>, #[serde(default)] pub instructions: Option<String>,
    /// lavoro extra (fuori contratto o programma), per l'analisi degli extra
    #[serde(default)] pub extra: Option<bool> }
/// Intervento per codice esterno. Nuovo: come «Nuovo intervento» in console; esistente: aggiornato
/// nei campi passati, mai se già completato o annullato. Vincoli controllati (duri = 409 salvo forza).
pub(crate) async fn upsert_order(st: &AppState, s: &Session, r: &str, b: &OrderUp, forced: &crate::constraints::ForceReq) -> Result<(Uuid, bool, Value), (StatusCode, String)> {
    let tid = s.tenant_id.unwrap();
    require_module(st, tid, "interventi").await?;
    if b.title.trim().is_empty() { return Err(err(StatusCode::BAD_REQUEST, "titolo dell'intervento richiesto")); }
    if b.quantity.map(|q| q < 0.0).unwrap_or(false) { return Err(err(StatusCode::BAD_REQUEST, "quantità non negativa")); }
    let ss = b.scheduled_start.as_deref().filter(|x| !x.is_empty()).map(parse_ts).transpose()?;
    let mut se = b.scheduled_end.as_deref().filter(|x| !x.is_empty()).map(parse_ts).transpose()?;
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let site = by_ref(&mut tx, "sites", &b.site_ref, "sede").await?;
    let client = by_ref(&mut tx, "clients", &b.client_ref, "cliente").await?;
    let at = by_ref_or_name(&mut tx, "activity_types", &b.activity_type, "tipo di attività").await?;
    let group = by_ref_or_name(&mut tx, "user_groups", &b.team, "squadra").await?;
    let user: Option<Uuid> = match b.assignee_email.as_deref().map(str::trim).filter(|x| !x.is_empty()) {
        None => None,
        Some(e) => Some(sqlx::query_scalar("SELECT id FROM app.users WHERE lower(email)=lower($1) AND anonymized_at IS NULL").bind(e)
            .fetch_optional(&mut *tx).await.map_err(ise)?.ok_or_else(|| err(StatusCode::BAD_REQUEST, &format!("persona «{e}» inesistente")))?),
    };
    let cur = sqlx::query("SELECT id,state,version,site_id,client_id,activity_type_id,quantity::float8 AS qty,scheduled_start,scheduled_end,assigned_user,assigned_group
         FROM app.work_orders WHERE external_ref=$1").bind(r).fetch_optional(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    if let Some(c) = &cur { let stt: String = c.get("state");
        if stt == "completato" || stt == "annullato" { return Err(err(StatusCode::CONFLICT, &format!("intervento «{r}» {stt}: non si modifica"))); } }
    let g = |col: &str| cur.as_ref().and_then(|c| c.try_get::<Option<Uuid>,_>(col).ok().flatten());
    let gt = |col: &str| cur.as_ref().and_then(|c| c.try_get::<Option<DateTime<Utc>>,_>(col).ok().flatten());
    // PL-08 (audit 30/11/2026): mentre l'operaio ci lavora (in corso) il gestionale non cambia
    // assegnatario, squadra, sede né orari (l'app non glielo mostrerebbe più come suo e ore e
    // consuntivo finirebbero altrove). I campi descrittivi si aggiornano; valori uguali a quelli
    // attuali sono ammessi (un ERP che rimanda il record intero non riceve errori).
    let in_corso = cur.as_ref().map(|c| c.get::<String,_>("state") == "in_corso").unwrap_or(false);
    if in_corso {
        let ch = |new: Option<Uuid>, col: &str| new.is_some() && new != g(col);
        let cht = |new: Option<DateTime<Utc>>, col: &str| new.is_some() && new != gt(col);
        let explicit_end = b.scheduled_end.as_deref().filter(|x| !x.is_empty()).map(parse_ts).transpose()?;
        if ch(site, "site_id") || ch(user, "assigned_user") || ch(group, "assigned_group") || cht(ss, "scheduled_start") || cht(explicit_end, "scheduled_end") {
            return Err(err(StatusCode::CONFLICT, &format!("intervento «{r}» in corso: assegnatario, squadra, sede e orari non si cambiano mentre l'operaio ci lavora (si aggiornano solo titolo, istruzioni, priorità, quantità e lavoro extra)")));
        }
        se = gt("scheduled_end"); // la durata stimata non sposta la fine di un lavoro già iniziato
    }
    let at2 = at.or(g("activity_type_id"));
    let qty = b.quantity.or(cur.as_ref().and_then(|c| c.try_get::<Option<f64>,_>("qty").ok().flatten()));
    let est = crate::constraints::activity_estimate(st, tid, at2, qty).await?;
    let start = ss.or(cur.as_ref().and_then(|c| c.try_get::<Option<DateTime<Utc>>,_>("scheduled_start").ok().flatten()));
    if se.is_none() { se = cur.as_ref().and_then(|c| c.try_get::<Option<DateTime<Utc>>,_>("scheduled_end").ok().flatten()); }
    if !in_corso && (se.is_none() || ss.is_some() && b.scheduled_end.is_none() && b.quantity.is_some()) && est.is_some() && start.is_some() {
        se = Some(start.unwrap() + chrono::Duration::minutes(est.unwrap() as i64)); }
    if let (Some(a), Some(z)) = (start, se) { if z <= a { return Err(err(StatusCode::BAD_REQUEST, "la fine deve essere dopo l'inizio")); } }
    let plan = crate::constraints::OrderPlan { order_id: cur.as_ref().map(|c| c.get("id")), site_id: site.or(g("site_id")), activity_type_id: at2,
        start, end: se, user: user.or(g("assigned_user")), group: group.or(g("assigned_group")), asset_ids: None };
    let mut vs = crate::constraints::check_order(st, tid, &plan).await?;
    // revisione D3: su un intervento esistente il vincolo duro dei limiti meteo di sicurezza vale solo
    // se l'aggiornamento cambia la pianificazione (orario, persona, squadra, sede, tipo di attività).
    // Un gestionale che aggiorna titolo, istruzioni o priorità (anche di un intervento in corso, PL-08)
    // riceve l'avviso, non un 409.
    if cur.is_some() {
        let replans = plan.start != gt("scheduled_start") || plan.end != gt("scheduled_end") || plan.user != g("assigned_user")
            || plan.group != g("assigned_group") || plan.site_id != g("site_id") || plan.activity_type_id != g("activity_type_id");
        if !replans { crate::constraints::soften_safety(&mut vs); }
    }
    // PL-17: anche dal gestionale un limite meteo di sicurezza si forza solo col motivo (x-force-note)
    let forced_safety = crate::constraints::enforce_safety(forced, &vs, &format!("gestionale, intervento «{r}»"))?;
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let (id, created) = if let Some(c) = cur {
        let id: Uuid = c.get("id");
        let n = sqlx::query("UPDATE app.work_orders SET title=$2, site_id=COALESCE($3,site_id), client_id=COALESCE($4,client_id),
                activity_type_id=COALESCE($5,activity_type_id), quantity=COALESCE($6::numeric,quantity), estimated_minutes=COALESCE($7,estimated_minutes),
                scheduled_start=COALESCE($8,scheduled_start), scheduled_end=COALESCE($9,scheduled_end),
                assigned_user=COALESCE($10,assigned_user), assigned_group=COALESCE($11,assigned_group), priority=COALESCE($12,priority),
                instructions=COALESCE($13,instructions), is_extra=COALESCE($14,is_extra),
                state=CASE WHEN state='bozza' AND ($10 IS NOT NULL OR $11 IS NOT NULL) THEN 'assegnato' ELSE state END,
                version=version+1, updated_at=now()
             WHERE id=$1 AND version=$15 AND state NOT IN ('completato','annullato')")
            .bind(id).bind(b.title.trim()).bind(site).bind(client).bind(at).bind(b.quantity).bind(est).bind(ss).bind(se)
            .bind(user).bind(group).bind(b.priority.map(|p| p.clamp(1, 3))).bind(&b.instructions).bind(b.extra).bind(c.get::<i32,_>("version"))
            .execute(&mut *tx).await.map_err(|e| conflict_or(e, "dati dell'intervento non validi"))?.rows_affected();
        // PL-08: lettura e scrittura non sono nella stessa transazione: se nel frattempo l'intervento
        // è cambiato (es. chiuso dall'operaio) non si sovrascrive
        if n == 0 { return Err(err(StatusCode::CONFLICT, &format!("intervento «{r}» modificato nel frattempo (o chiuso): rileggilo e riprova"))); }
        if !in_corso { if let (Some(a), Some(z)) = (start, se) { crate::constraints::move_order_bookings(&mut tx, id, a, z).await?; } }
        (id, false)
    } else {
        let state = if user.is_some() || group.is_some() { "assegnato" } else { "bozza" };
        let id: Uuid = sqlx::query_scalar("INSERT INTO app.work_orders(tenant_id,external_ref,title,site_id,client_id,activity_type_id,quantity,estimated_minutes,
                scheduled_start,scheduled_end,assigned_user,assigned_group,priority,instructions,state,created_by,checklist,origin,is_extra)
             VALUES($1,$2,$3,$4,$5,$6,$7::numeric,$8,$9,$10,$11,$12,COALESCE($13,2),$14,$15,$16,'[]'::jsonb,'integrazione',COALESCE($17,false)) RETURNING id")
            .bind(tid).bind(r).bind(b.title.trim()).bind(site).bind(client).bind(at).bind(b.quantity).bind(est).bind(ss).bind(se)
            .bind(user).bind(group).bind(b.priority.map(|p| p.clamp(1, 3))).bind(&b.instructions).bind(state).bind(s.user_id).bind(b.extra)
            .fetch_one(&mut *tx).await.map_err(|e| conflict_or(e, "dati dell'intervento non validi"))?;
        (id, true)
    };
    tx.commit().await.map_err(ise)?;
    // PL-17: la forzatura si registra solo a intervento salvato, con il suo id
    if let Some(f) = forced_safety { f.log(st, tid, &s.email, id).await; }
    Ok((id, created, crate::constraints::vjson(&vs)))
}

pub async fn put_client(State(st): State<AppState>, h: HeaderMap, Path(r): Path<String>, Json(b): Json<ClientUp>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "plan")?; require_module(&st, s.tenant_id.unwrap(), "interventi").await?;
    let r = valid_ref(&r)?; let (id, created) = upsert_client(&st, &s, &r, &b).await?;
    audit(&st, s.tenant_id.unwrap(), &s.email, "integration_client", json!({"ref": r, "created": created})).await;
    Ok(Json(json!({"id": id, "ref": r, "created": created})))
}
pub async fn put_site(State(st): State<AppState>, h: HeaderMap, Path(r): Path<String>, Json(b): Json<SiteUp>) -> R {
    let s = require_tenant(&st, &h).await?; require_any_cap(&s, &["sites.manage", "users.manage"])?;
    let r = valid_ref(&r)?; let (id, created) = upsert_site(&st, &s, &r, &b).await?;
    audit(&st, s.tenant_id.unwrap(), &s.email, "integration_site", json!({"ref": r, "created": created})).await;
    Ok(Json(json!({"id": id, "ref": r, "created": created})))
}
pub async fn put_commessa(State(st): State<AppState>, h: HeaderMap, Path(r): Path<String>, Json(b): Json<CommessaUp>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "plan")?;
    let r = valid_ref(&r)?; let (id, created) = upsert_commessa(&st, &s, &r, &b).await?;
    audit(&st, s.tenant_id.unwrap(), &s.email, "integration_commessa", json!({"ref": r, "created": created})).await;
    Ok(Json(json!({"id": id, "ref": r, "created": created})))
}
pub async fn put_order(State(st): State<AppState>, h: HeaderMap, Path(r): Path<String>, Json(b): Json<OrderUp>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "plan")?;
    let r = valid_ref(&r)?; let (id, created, w) = upsert_order(&st, &s, &r, &b, &crate::constraints::force_req(&h)).await?;
    audit(&st, s.tenant_id.unwrap(), &s.email, "integration_order", json!({"ref": r, "created": created})).await;
    Ok(Json(json!({"id": id, "ref": r, "created": created, "warnings": w})))
}

// =============================================================================================
// Elenco delle modifiche (verso l'ERP)
// =============================================================================================
#[derive(Deserialize)]
pub struct ChangesQ { #[serde(default)] pub since: Option<String>, #[serde(default)] pub limit: Option<i64>,
    /// PL-03: cursore opaco restituito dalla chiamata precedente (da preferire a `since`)
    #[serde(default)] pub cursor: Option<String> }
// PL-03 (audit 30/11/2026): prima il prossimo `since` era la modifica PIÙ VECCHIA restituita (il
// cursore avanzava di un istante per volta) e con più di `limit` modifiche nello stesso istante (es.
// una proposta di pianificazione applicata in una transazione) il resto si perdeva. Ora un cursore
// composto (istante, id) per ciascun elenco.
const MAX_UUID: Uuid = Uuid::from_u128(u128::MAX);
fn enc_cursor(o: (DateTime<Utc>, Uuid), t: (DateTime<Utc>, Uuid)) -> String {
    format!("v1.{}.{}.{}.{}", o.0.timestamp_micros(), o.1.simple(), t.0.timestamp_micros(), t.1.simple())
}
fn dec_cursor(c: &str) -> Option<((DateTime<Utc>, Uuid), (DateTime<Utc>, Uuid))> {
    let p: Vec<&str> = c.split('.').collect();
    if p.len() != 5 || p[0] != "v1" { return None; }
    let ts = |x: &str| x.parse::<i64>().ok().and_then(DateTime::<Utc>::from_timestamp_micros);
    Some(((ts(p[1])?, Uuid::parse_str(p[2]).ok()?), (ts(p[3])?, Uuid::parse_str(p[4]).ok()?)))
}
/// GET /api/integration/changes?since=… — interventi e consuntivi cambiati dopo `since`, fino a
/// `until` (da usare come prossimo `since`). Al massimo `limit` per tipo (1..1000, default 500): se
/// `more` è vero si richiama subito con il nuovo `since`.
pub async fn changes(State(st): State<AppState>, h: HeaderMap, Query(q): Query<ChangesQ>) -> R {
    let s = require_tenant(&st, &h).await?; require_any_cap(&s, &["orders.view_all", "plan"])?;
    let tid = s.tenant_id.unwrap();
    let (co, ct) = match (&q.cursor, &q.since) {
        (Some(c), _) => dec_cursor(c).ok_or_else(|| err(StatusCode::BAD_REQUEST, "cursore non valido"))?,
        (None, Some(sn)) => { let t = parse_ts(sn)?; ((t, MAX_UUID), (t, MAX_UUID)) }
        (None, None) => return Err(err(StatusCode::BAD_REQUEST, "serve since oppure cursor")),
    };
    let since = co.0.min(ct.0);
    let limit = q.limit.unwrap_or(500).clamp(1, 1000);
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    // PL-04 (audit 30/11/2026): prima `until` era now() della lettura. Chi scrive mette
    // updated_at=now() = INIZIO della sua transazione: una scrittura iniziata prima della lettura e
    // confermata dopo restava sotto `until` e alla chiamata successiva era già superata → persa.
    // Ora `until` si ferma prima della più vecchia transazione di scrittura ancora aperta e, per le
    // transazioni appena iniziate che non hanno ancora scritto, qualche secondo prima (Parametri).
    let margin = crate::settings::tenant_int(&st, tid, "integrazione.modifiche_margine_s").await.clamp(0, 600);
    let until: DateTime<Utc> = sqlx::query_scalar("SELECT LEAST(now() - make_interval(secs => $1), COALESCE(app.yw_oldest_write_xact() - interval '1 microsecond', 'infinity'::timestamptz))")
        .bind(margin as f64).fetch_one(&mut *tx).await.map_err(ise)?;
    let orders = if module_active(&st, tid, "interventi").await {
        sqlx::query("SELECT o.id,o.external_ref,o.title,o.state,o.outcome,o.outcome_kind,o.scheduled_start,o.scheduled_end,o.arrived_at,o.work_started_at,
                o.work_minutes,o.signed_by,o.updated_at,s.external_ref AS site_ref,c.external_ref AS client_ref,at.name AS activity_type,g.name AS team,u.email AS assignee
             FROM app.work_orders o LEFT JOIN app.sites s ON s.id=o.site_id LEFT JOIN app.clients c ON c.id=o.client_id
             LEFT JOIN app.activity_types at ON at.id=o.activity_type_id LEFT JOIN app.user_groups g ON g.id=o.assigned_group LEFT JOIN app.users u ON u.id=o.assigned_user
             WHERE (o.updated_at, o.id) > ($1, $4) AND o.updated_at <= $2 ORDER BY o.updated_at, o.id LIMIT $3")
            .bind(co.0).bind(until).bind(limit).bind(co.1).fetch_all(&mut *tx).await.map_err(ise)?
    } else { vec![] };
    let sheets = if module_active(&st, tid, "consuntivi").await && (has_cap(&s, "timesheets.view_all") || has_cap(&s, "approve")) {
        sqlx::query("SELECT t.id,t.state,t.updated_at,t.work_order_id,o.external_ref AS order_ref,u.email,
                (SELECT COALESCE(sum(l.minutes),0) FROM app.timesheet_lines l WHERE l.timesheet_id=t.id)::int AS minutes
             FROM app.timesheets t LEFT JOIN app.work_orders o ON o.id=t.work_order_id LEFT JOIN app.users u ON u.id=t.user_id
             WHERE (t.updated_at, t.id) > ($1, $4) AND t.updated_at <= $2 ORDER BY t.updated_at, t.id LIMIT $3")
            .bind(ct.0).bind(until).bind(limit).bind(ct.1).fetch_all(&mut *tx).await.map_err(ise)?
    } else { vec![] };
    tx.commit().await.map_err(ise)?;
    let (om, sm) = (orders.len() as i64 == limit, sheets.len() as i64 == limit);
    let more = om || sm;
    let last = |rows: &Vec<sqlx::postgres::PgRow>| rows.last().map(|r| (r.get::<DateTime<Utc>,_>("updated_at"), r.get::<Uuid,_>("id")));
    // elenco pieno: riparte dall'ultima riga restituita; elenco esaurito: da `until`
    // (PL-04: il cursore non torna mai indietro, anche se `until` è prima della posizione attuale)
    let no = if om { last(&orders).unwrap_or(co) } else { co.max((until, MAX_UUID)) };
    let nt = if sm { last(&sheets).unwrap_or(ct) } else { ct.max((until, MAX_UUID)) };
    let cursor = enc_cursor(no, nt);
    // `until` resta per i client che usano ancora `since` (con `more` è l'istante più vecchio da cui ripartire)
    let next = no.0.min(nt.0);
    let ts = |r: &sqlx::postgres::PgRow, c: &str| r.try_get::<Option<DateTime<Utc>>,_>(c).ok().flatten();
    Ok(Json(json!({"since": since, "until": next, "more": more, "cursor": cursor,
        "orders": orders.iter().map(|r| json!({"id": r.get::<Uuid,_>("id"), "ref": r.try_get::<Option<String>,_>("external_ref").ok().flatten(),
            "title": r.get::<String,_>("title"), "state": r.get::<String,_>("state"), "outcome": r.try_get::<Option<String>,_>("outcome").ok().flatten(),
            "outcome_kind": r.try_get::<Option<String>,_>("outcome_kind").ok().flatten(),
            "scheduled_start": ts(r, "scheduled_start"), "scheduled_end": ts(r, "scheduled_end"), "arrived_at": ts(r, "arrived_at"),
            "work_started_at": ts(r, "work_started_at"), "work_minutes": r.try_get::<Option<i32>,_>("work_minutes").ok().flatten(),
            "signed_by": r.try_get::<Option<String>,_>("signed_by").ok().flatten(), "updated_at": r.get::<DateTime<Utc>,_>("updated_at"),
            "site_ref": r.try_get::<Option<String>,_>("site_ref").ok().flatten(), "client_ref": r.try_get::<Option<String>,_>("client_ref").ok().flatten(),
            "activity_type": r.try_get::<Option<String>,_>("activity_type").ok().flatten(), "team": r.try_get::<Option<String>,_>("team").ok().flatten(),
            "assignee": r.try_get::<Option<String>,_>("assignee").ok().flatten()})).collect::<Vec<_>>(),
        "timesheets": sheets.iter().map(|r| json!({"id": r.get::<Uuid,_>("id"), "state": r.get::<String,_>("state"),
            "order_id": r.try_get::<Option<Uuid>,_>("work_order_id").ok().flatten(), "order_ref": r.try_get::<Option<String>,_>("order_ref").ok().flatten(),
            "person": r.try_get::<Option<String>,_>("email").ok().flatten(), "minutes": r.try_get::<i32,_>("minutes").unwrap_or(0),
            "updated_at": r.get::<DateTime<Utc>,_>("updated_at")})).collect::<Vec<_>>() })))
}

// =============================================================================================
// Importazione CSV
// =============================================================================================
/// CSV con intestazione; separatore `;` o `,` (dedotto dalla prima riga); campi tra virgolette.
pub(crate) fn parse_csv(text: &str) -> Vec<Vec<String>> {
    let text = text.trim_start_matches('\u{feff}');
    let sep = if text.lines().next().map(|l| l.matches(';').count() > l.matches(',').count()).unwrap_or(false) { ';' } else { ',' };
    let mut rows = vec![]; let mut row = vec![]; let mut cur = String::new(); let mut q = false;
    let mut it = text.chars().peekable();
    while let Some(c) = it.next() {
        match c {
            '"' if q && it.peek() == Some(&'"') => { cur.push('"'); it.next(); }
            '"' => q = !q,
            c if c == sep && !q => { row.push(cur.trim().to_string()); cur.clear(); }
            '\r' if !q => {}
            '\n' if !q => { row.push(cur.trim().to_string()); cur.clear(); if row.iter().any(|x| !x.is_empty()) { rows.push(std::mem::take(&mut row)); } else { row.clear(); } }
            c => cur.push(c),
        }
    }
    row.push(cur.trim().to_string()); if row.iter().any(|x| !x.is_empty()) { rows.push(row); }
    rows
}

/// POST /api/integration/import/:entity (clients | sites | commesse | orders), corpo CSV.
/// Colonna obbligatoria `ref` (codice esterno); le altre hanno i nomi dei campi dell'API.
/// Ogni riga si inserisce o aggiorna da sola: gli errori non fermano le altre righe.
pub async fn import_csv(State(st): State<AppState>, h: HeaderMap, Path(entity): Path<String>, body: String) -> R {
    let s = require_tenant(&st, &h).await?;
    match entity.as_str() {
        "sites" => require_any_cap(&s, &["sites.manage", "users.manage"])?,
        "clients" | "commesse" | "orders" => require_cap(&s, "plan")?,
        _ => return Err(err(StatusCode::NOT_FOUND, "si importano: clients, sites, commesse, orders")),
    }
    let rows = parse_csv(&body);
    if rows.len() < 2 { return Err(err(StatusCode::BAD_REQUEST, "il file deve avere l'intestazione e almeno una riga")); }
    if rows.len() > 5001 { return Err(err(StatusCode::BAD_REQUEST, "al massimo 5000 righe per importazione")); }
    let head: Vec<String> = rows[0].iter().map(|x| x.trim().to_lowercase()).collect();
    let ri = head.iter().position(|x| x == "ref").ok_or_else(|| err(StatusCode::BAD_REQUEST, "manca la colonna «ref» (codice esterno)"))?;
    let forced = crate::constraints::force_req(&h);
    let (mut created, mut updated) = (0, 0); let mut errors: Vec<Value> = vec![]; let mut warnings = 0;
    for (n, row) in rows.iter().enumerate().skip(1) {
        let get = |k: &str| head.iter().position(|x| x == k).and_then(|i| row.get(i)).map(|x| x.trim().to_string()).filter(|x| !x.is_empty());
        let num = |k: &str| get(k).and_then(|x| x.replace(',', ".").parse::<f64>().ok());
        let r = match row.get(ri).map(|x| x.trim()).filter(|x| !x.is_empty()) { Some(x) => x.to_string(), None => { errors.push(json!({"row": n + 1, "error": "codice «ref» vuoto"})); continue } };
        let res: Result<bool, (StatusCode, String)> = match entity.as_str() {
            "clients" => upsert_client(&st, &s, &r, &ClientUp { name: get("name").unwrap_or_default(), vat: get("vat"), address: get("address"), phone: get("phone"),
                email: get("email"), notes: get("notes"), pec: get("pec"), sdi: get("sdi"), payment_terms: get("payment_terms") }).await.map(|x| x.1),
            "sites" => upsert_site(&st, &s, &r, &SiteUp { name: get("name").unwrap_or_default(), address: get("address"), lat: num("lat"), lon: num("lon"),
                access_notes: get("access_notes"), access_windows: None }).await.map(|x| x.1),
            "commesse" => upsert_commessa(&st, &s, &r, &CommessaUp { name: get("name").unwrap_or_default(), code: get("code"), site_ref: get("site_ref"),
                client_ref: get("client_ref"), start_date: get("start_date"), end_date: get("end_date"), budget_amount: num("budget_amount"),
                status: get("status"), note: get("note"), reopen_reason: get("reopen_reason") }).await.map(|x| x.1),
            _ => upsert_order(&st, &s, &r, &OrderUp { title: get("title").unwrap_or_default(), site_ref: get("site_ref"), client_ref: get("client_ref"),
                activity_type: get("activity_type"), team: get("team"), assignee_email: get("assignee_email"), quantity: num("quantity"),
                scheduled_start: get("scheduled_start"), scheduled_end: get("scheduled_end"), priority: num("priority").map(|p| p as i32),
                instructions: get("instructions"), extra: get("extra").map(|x| ["1","si","sì","true","x"].contains(&x.to_lowercase().as_str())) }, &forced).await.map(|x| { if x.2.as_array().map(|a| !a.is_empty()).unwrap_or(false) { warnings += 1; } x.1 }),
        };
        match res { Ok(true) => created += 1, Ok(false) => updated += 1,
            Err((_, m)) => errors.push(json!({"row": n + 1, "ref": r, "error": serde_json::from_str::<Value>(&m).ok().and_then(|v| v["error"].as_str().map(String::from)).unwrap_or(m)})) }
    }
    audit(&st, s.tenant_id.unwrap(), &s.email, "integration_import", json!({"entity": entity, "created": created, "updated": updated, "errors": errors.len()})).await;
    Ok(Json(json!({"entity": entity, "rows": rows.len() - 1, "created": created, "updated": updated, "with_warnings": warnings, "errors": errors})))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn csv_semicolon_quotes() {
        let r = parse_csv("ref;name;note\nC1;\"Rossi; Bianchi\";\"dice \"\"ciao\"\"\"\n\nC2;Verdi;\n");
        assert_eq!(r.len(), 3);
        assert_eq!(r[1], vec!["C1", "Rossi; Bianchi", "dice \"ciao\""]);
        assert_eq!(r[2][0], "C2");
    }
    #[test] fn csv_comma_bom() {
        let r = parse_csv("\u{feff}ref,name\r\nA,Uno\r\nB,Due");
        assert_eq!(r, vec![vec!["ref","name"], vec!["A","Uno"], vec!["B","Due"]].iter().map(|v| v.iter().map(|x| x.to_string()).collect::<Vec<_>>()).collect::<Vec<_>>());
    }
    #[test] fn hash_compare() {
        assert!(ct_eq(&sha("ywk_a_b"), &sha("ywk_a_b")));
        assert!(!ct_eq(&sha("ywk_a_b"), &sha("ywk_a_c")));
    }
    /// PL-18: IP ammessi per chiave (indirizzo singolo, rete IPv4/IPv6, IPv4 dentro IPv6, elenco vuoto)
    #[test] fn allowed_ips_match() {
        let l = |v: &[&str]| v.iter().map(|x| x.to_string()).collect::<Vec<_>>();
        assert!(ip_allowed(&[], "198.51.100.7"), "elenco vuoto = da ovunque");
        assert!(ip_allowed(&l(&["198.51.100.7"]), "198.51.100.7"));
        assert!(!ip_allowed(&l(&["198.51.100.7"]), "198.51.100.8"));
        assert!(ip_allowed(&l(&["203.0.113.0/24"]), "203.0.113.200"));
        assert!(!ip_allowed(&l(&["203.0.113.0/24"]), "203.0.114.1"));
        assert!(ip_allowed(&l(&["127.0.0.1"]), "::ffff:127.0.0.1"), "IPv4 scritto come IPv6");
        assert!(ip_allowed(&l(&["2001:db8::/32"]), "2001:db8:1::5"));
        assert!(!ip_allowed(&l(&["2001:db8::/32"]), "2001:db9::5"));
        assert!(!ip_allowed(&l(&["10.0.0.1"]), ""), "indirizzo del chiamante sconosciuto: rifiutato");
        assert!(parse_ip_entry("0.0.0.0/0").is_none() && parse_ip_entry("10.0.0.0/33").is_none() && parse_ip_entry("pippo").is_none());
        assert_eq!(clean_ips(&Some(vec!["10.0.0.1, 10.0.0.0/8".into(), "10.0.0.1".into()])).unwrap(), vec!["10.0.0.1".to_string(), "10.0.0.0/8".to_string()]);
        assert!(clean_ips(&Some(vec!["0.0.0.0/0".into()])).is_err());
    }
}
