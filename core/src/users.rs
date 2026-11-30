//! Identità/utenti — servizio CORE (trasversale): anagrafica utenti del tenant (CRUD) e ACL
//! sedi-visibili per utente (operator_sites). Estratto da api.rs (Fase B). Le fondamenta di
//! login/sessione (tenant_login, /api/me, impersonazione, session_of) restano in api.rs perche'
//! legate all'autenticazione; qui vivono solo gli handler di gestione anagrafica.

use axum::{extract::{State, Path}, http::{HeaderMap, StatusCode}, Json};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;
use crate::state::AppState;
use crate::api::{conflict_or, R, require_tenant, require_cap, has_cap, require_grantable, user_caps, effective_caps, license_overage, ise, err, audit, USER_ROLES, is_e164, valid_email};
use crate::{db, auth};

/// TA-10 (25/11/2026): prima ogni utente (anche un lavoratore) leggeva email, ruolo e telefono di
/// tutti. Ora:
/// - telefono: solo a chi gestisce utenti o escalation, gestisce gli allarmi (deve poter
///   chiamare il lavoratore in emergenza) o pianifica (contattare un tecnico sul campo);
/// - elenco (email e ruolo): a chi coordina (pianifica, segue allarmi, approva, amministra…);
/// - chi non ha nessuna di queste capability vede solo sé stesso.
pub async fn list_users(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?;
    // decisione PO 25/11/2026: anche chi pianifica vede i telefoni (contattare un tecnico sul campo)
    let phones = ["users.manage","escalation.manage","incidents.handle","plan"].iter().any(|c| has_cap(&s, c));
    let directory = phones || ["plan","incidents.view","approve","timesheets.view_all","orders.view_all","devices.admin",
        "devices.manage","iot.manage","audit.view","gdpr.manage","settings.manage","dashboard.manage","config.view"]
        .iter().any(|c| has_cap(&s, c));
    let mut tx = db::begin_tenant(&st.rt_pool, s.tenant_id.unwrap()).await.map_err(ise)?;
    let rows = if directory {
        sqlx::query("SELECT id,email,role,phone,full_name,disabled_at FROM app.users ORDER BY role,email").fetch_all(&mut *tx).await
    } else {
        sqlx::query("SELECT id,email,role,phone,full_name,disabled_at FROM app.users WHERE id=$1").bind(s.user_id).fetch_all(&mut *tx).await
    }.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    let out: Vec<Value> = rows.iter().map(|r| {
        let id: Uuid = r.get("id");
        json!({
        "id": id, "email": r.get::<String,_>("email"), "role": r.get::<String,_>("role"),
        "full_name": r.try_get::<Option<String>,_>("full_name").ok().flatten(),
        // AC-13: accesso disattivato (dipendente uscito): data, nessun accesso
        "disabled_at": r.try_get::<Option<chrono::DateTime<chrono::Utc>>,_>("disabled_at").ok().flatten(),
        "phone": if phones || id == s.user_id { r.try_get::<String,_>("phone").ok() } else { None } }) }).collect();
    Ok(Json(json!(out)))
}

#[derive(Deserialize)]
pub struct UserSitesReq { pub site_ids: Vec<Uuid> }
pub async fn get_user_sites(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let mut tx = db::begin_tenant(&st.rt_pool, s.tenant_id.unwrap()).await.map_err(ise)?;
    let rows = sqlx::query_scalar::<_, Uuid>("SELECT site_id FROM app.operator_sites WHERE user_id=$1")
        .bind(id).fetch_all(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    Ok(Json(json!({"site_ids": rows})))
}
pub async fn set_user_sites(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>, Json(b): Json<UserSitesReq>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let tid = s.tenant_id.unwrap();
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    sqlx::query("DELETE FROM app.operator_sites WHERE user_id=$1").bind(id).execute(&mut *tx).await.map_err(ise)?;
    for sid in &b.site_ids {
        sqlx::query("INSERT INTO app.operator_sites(tenant_id,user_id,site_id) VALUES($1,$2,$3) ON CONFLICT DO NOTHING")
            .bind(tid).bind(id).bind(sid).execute(&mut *tx).await.map_err(ise)?;
    }
    tx.commit().await.map_err(ise)?;
    audit(&st, tid, &s.email, "set_user_sites", json!({"user":id,"n":b.site_ids.len()})).await;
    Ok(Json(json!({"ok":true})))
}

#[derive(Deserialize)]
pub struct NewUser { pub email: String, pub role: String, #[serde(default)] pub password: Option<String>, #[serde(default)] pub full_name: Option<String> }
/// TA-8 (decisione PO 26/11/2026): password scelte dalle persone almeno 10 caratteri; quella
/// iniziale data via API (importazioni, test) almeno 8. Fase P: minimi in superadmin → Parametri.
/// Si contano i CARATTERI (prima la password iniziale contava i byte: «àèìò» valeva 8).
pub(crate) fn min_own_password() -> usize { crate::settings::platform_int("sicurezza.password_min") as usize }
pub(crate) fn initial_password_ok(p: &str) -> Result<(), (StatusCode, String)> {
    let n = crate::settings::platform_int("sicurezza.password_iniziale_min") as usize;
    if p.chars().count() < n { return Err(err(StatusCode::BAD_REQUEST, &format!("password iniziale di almeno {n} caratteri"))); }
    Ok(())
}
pub(crate) fn invite_days() -> i64 { crate::settings::platform_int("sicurezza.invito_giorni") }
/// Crea un invito monouso (validità da parametro) per l'utente; gli inviti precedenti non usati decadono.
/// Ritorna il percorso del link (`/invite.html?slug=..&token=..`) e, se la consegna email è
/// configurata e c'è un indirizzo pubblico, prova a inviarlo per email.
pub(crate) async fn issue_invite(st: &AppState, tid: Uuid, uid: Uuid, email: &str) -> Result<Value, (StatusCode, String)> {
    let slug: String = sqlx::query_scalar("SELECT slug FROM app.tenants WHERE id=$1").bind(tid).fetch_one(&st.owner_pool).await.map_err(ise)?;
    let tok = auth::new_token();
    let days = invite_days();
    let exp = st.clock.now() + chrono::Duration::days(days);
    sqlx::query("UPDATE app.user_invites SET expires_at=LEAST(expires_at, now()) WHERE tenant_id=$1 AND user_id=$2 AND used_at IS NULL")
        .bind(tid).bind(uid).execute(&st.owner_pool).await.map_err(ise)?;
    sqlx::query("INSERT INTO app.user_invites(token_hash,tenant_id,user_id,email,expires_at) VALUES($1,$2,$3,$4,$5)")
        .bind(crate::api::hash_token(&tok)).bind(tid).bind(uid).bind(email).bind(exp).execute(&st.owner_pool).await.map_err(ise)?;
    let path = format!("/invite.html?slug={}&token={}", slug, tok);
    let mut emailed = false;
    let relay = crate::delivery::chan("YW_ESC_SMTP_RELAY_URL").unwrap_or_default();
    let base = crate::settings::platform_text("platform.public_base");
    if !relay.is_empty() && !base.trim().is_empty() {
        let link = format!("{}{}", base.trim_end_matches('/'), path);
        let body = json!({"email": {"to": email, "subject": "Invito a YouWorkforce",
            "body": format!("Sei stato invitato a YouWorkforce. Per scegliere la tua password e accedere apri questo link (vale {days} giorni, una sola volta):\n{link}")}});
        emailed = crate::delivery::deliver_email_relay(&st.http, &relay, &body).await.state == "live";
    }
    Ok(json!({"invite_path": path, "expires_at": exp.to_rfc3339(), "valid_days": days, "emailed": emailed}))
}
pub async fn create_user(State(st): State<AppState>, h: HeaderMap, Json(b): Json<NewUser>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let tid = s.tenant_id.unwrap();
    if !USER_ROLES.contains(&b.role.as_str()) { return Err(err(StatusCode::BAD_REQUEST, "ruolo non valido")); }
    // TA-1: il ruolo assegnato non può avere permessi che chi crea non ha
    require_grantable(&s, &effective_caps(&st, tid, &b.role).await)?;
    if let Some(p) = &b.password { initial_password_ok(p)?; }
    if !valid_email(&b.email) { return Err(err(StatusCode::BAD_REQUEST, "email non valida")); }
    // AC-16: l'email di accesso si salva in minuscolo (il login non distingue maiuscole e minuscole)
    let email = b.email.trim().to_lowercase();
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    // TA-8: senza password l'utente riceve un invito e la sceglie lui; fino ad allora nessun accesso
    let pw = b.password.clone().unwrap_or_else(auth::new_token);
    let full_name = clean_full_name(b.full_name.as_deref())?;
    let row = sqlx::query("INSERT INTO app.users(tenant_id,email,pass_hash,role,full_name) VALUES($1,$2,$3,$4,$5) RETURNING id")
        .bind(tid).bind(&email).bind(auth::hash_password(&pw)).bind(&b.role).bind(&full_name)
        .fetch_optional(&mut *tx).await.map_err(|e| conflict_or(e, "email gia' presente"))?;
    tx.commit().await.map_err(ise)?;
    let id = row.ok_or_else(|| err(StatusCode::CONFLICT, "email gia' presente"))?.get::<Uuid,_>("id");
    let invite = if b.password.is_none() { Some(issue_invite(&st, tid, id, &email).await?) } else { None };
    audit(&st, tid, &s.email, "create_user", json!({"email":email,"role":b.role,"invite":invite.is_some()})).await;
    // SA-6: licenze indicative -> l'utente è creato comunque, la risposta riporta l'eventuale superamento
    Ok(Json(json!({"id":id, "license_warnings": license_overage(&st, tid).await, "invite": invite})))
}

/// Nome e cognome (collaudo 27/11): facoltativo; stringa vuota = cancella; 1-120 caratteri.
fn clean_full_name(v: Option<&str>) -> Result<Option<String>, (StatusCode, String)> {
    let Some(v) = v else { return Ok(None) };
    let t = v.split_whitespace().collect::<Vec<_>>().join(" ");
    if t.is_empty() { return Ok(None); }
    if t.chars().count() > 120 { return Err(err(StatusCode::BAD_REQUEST, "nome e cognome: al massimo 120 caratteri")); }
    Ok(Some(t))
}
#[derive(Deserialize)]
pub struct UpdateUser { pub role: Option<String>, pub password: Option<String>, pub phone: Option<String>, #[serde(default)] pub full_name: Option<String> }
pub async fn update_user(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>, Json(b): Json<UpdateUser>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let tid = s.tenant_id.unwrap();
    let (cur_role, cur_caps) = user_caps(&st, tid, id).await.ok_or_else(|| err(StatusCode::NOT_FOUND, "utente inesistente"))?;
    // TA-1: chi ha più permessi di te (es. un amministratore) non si modifica: né ruolo, né password, né telefono
    if id != s.user_id { require_grantable(&s, &cur_caps)?; }
    if b.password.is_some() {
        // AC-12: la propria password si cambia solo dal profilo, con quella attuale (/api/me/password)
        if id == s.user_id { return Err(err(StatusCode::FORBIDDEN, "la tua password si cambia dal tuo profilo, con la password attuale")); }
        // AC-12: in impersonazione l'assistenza non fissa le password delle persone dell'azienda
        if s.impersonator.is_some() { return Err(err(StatusCode::FORBIDDEN, "durante l'impersonazione non si cambiano le password: manda un invito")); }
    }
    if let Some(r) = &b.role {
        if !USER_ROLES.contains(&r.as_str()) { return Err(err(StatusCode::BAD_REQUEST, "ruolo non valido")); }
        // TA-1: il nuovo ruolo non può dare permessi che chi modifica non ha (niente auto-promozione)
        require_grantable(&s, &effective_caps(&st, tid, r).await)?;
        // TA-3: mai lasciare il tenant senza amministratore (per sé o per altri)
        if cur_role == "tenant_admin" && r != "tenant_admin" { ensure_other_admin(&st, tid, id).await?; }
    }
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    if let Some(r) = &b.role {
        sqlx::query("UPDATE app.users SET role=$2 WHERE id=$1").bind(id).bind(r).execute(&mut *tx).await.map_err(ise)?;
    }
    if let Some(p) = &b.password {
        if let Err(e) = initial_password_ok(p) { let _=tx.rollback().await; return Err(e); }
        sqlx::query("UPDATE app.users SET pass_hash=$2 WHERE id=$1").bind(id).bind(auth::hash_password(p)).execute(&mut *tx).await.map_err(ise)?;
    }
    if let Some(ph) = &b.phone {
        let ph = ph.trim();
        if ph.is_empty() {
            sqlx::query("UPDATE app.users SET phone=NULL WHERE id=$1").bind(id).execute(&mut *tx).await.map_err(ise)?;
        } else {
            if !is_e164(ph) { let _=tx.rollback().await; return Err(err(StatusCode::BAD_REQUEST, "telefono: formato E.164 richiesto (es. +393331234567)")); }
            sqlx::query("UPDATE app.users SET phone=$2 WHERE id=$1").bind(id).bind(ph).execute(&mut *tx).await.map_err(ise)?;
        }
    }
    if let Some(fnm) = &b.full_name {
        let v = match clean_full_name(Some(fnm)) { Ok(v) => v, Err(e) => { let _=tx.rollback().await; return Err(e); } };
        sqlx::query("UPDATE app.users SET full_name=$2 WHERE id=$1").bind(id).bind(&v).execute(&mut *tx).await.map_err(ise)?;
    }
    tx.commit().await.map_err(ise)?;
    if b.password.is_some() {
        // AC-11: password reimpostata dall'amministratore -> chi aveva una sessione aperta (anche
        // rubata) esce subito (le sessioni stanno fuori dalla RLS: pool proprietario + tenant_id)
        sqlx::query("DELETE FROM app.sessions WHERE user_id=$1 AND tenant_id=$2").bind(id).bind(tid).execute(&st.owner_pool).await.map_err(ise)?;
    }
    // AC-11: nel registro si vede che la password è stata reimpostata (mai il valore)
    audit(&st, tid, &s.email, "update_user", json!({"id":id,"role":b.role,"full_name":b.full_name.is_some(),"password_reset":b.password.is_some()})).await;
    Ok(Json(json!({"ok":true})))
}

/// TA-8: nuovo link di accesso per un utente (primo accesso non fatto o password dimenticata).
pub async fn user_invite(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let tid = s.tenant_id.unwrap();
    let (_role, caps) = user_caps(&st, tid, id).await.ok_or_else(|| err(StatusCode::NOT_FOUND, "utente inesistente"))?;
    if id != s.user_id { require_grantable(&s, &caps)?; } // TA-1: non si prende il controllo di chi ha più permessi
    let r = sqlx::query("SELECT email, disabled_at IS NOT NULL AS disabled FROM app.users WHERE id=$1 AND tenant_id=$2 AND anonymized_at IS NULL")
        .bind(id).bind(tid).fetch_optional(&st.owner_pool).await.map_err(ise)?.ok_or_else(|| err(StatusCode::NOT_FOUND, "utente inesistente"))?;
    if r.get::<bool,_>("disabled") { return Err(err(StatusCode::CONFLICT, "l'accesso di questa persona è disattivato: riattivalo prima di mandare un invito")); }
    let email: String = r.get("email");
    let inv = issue_invite(&st, tid, id, &email).await?;
    audit(&st, tid, &s.email, "user_invite", json!({"user":id,"emailed":inv["emailed"]})).await;
    Ok(Json(inv))
}
#[derive(Deserialize)] pub struct OwnPassword { pub current: String, pub new: String }
/// TA-8: ognuno cambia la propria password (serve quella attuale); le altre sessioni si chiudono.
pub async fn change_own_password(State(st): State<AppState>, h: HeaderMap, Json(b): Json<OwnPassword>) -> R {
    let s = require_tenant(&st, &h).await?; let tid = s.tenant_id.unwrap();
    if s.impersonator.is_some() { return Err(err(StatusCode::FORBIDDEN, "durante l'impersonazione non si cambia la password dell'utente")); }
    let min = min_own_password();
    if b.new.chars().count() < min { return Err(err(StatusCode::BAD_REQUEST, &format!("la nuova password deve avere almeno {min} caratteri"))); }
    let hash: String = sqlx::query_scalar("SELECT pass_hash FROM app.users WHERE id=$1 AND tenant_id=$2").bind(s.user_id).bind(tid)
        .fetch_one(&st.owner_pool).await.map_err(ise)?;
    if !auth::verify_password(&b.current, &hash) { return Err(err(StatusCode::FORBIDDEN, "password attuale errata")); }
    sqlx::query("UPDATE app.users SET pass_hash=$3 WHERE id=$1 AND tenant_id=$2").bind(s.user_id).bind(tid).bind(auth::hash_password(&b.new))
        .execute(&st.owner_pool).await.map_err(ise)?;
    let cur = h.get(axum::http::header::COOKIE).and_then(|v| v.to_str().ok()).unwrap_or("")
        .split(';').find_map(|c| c.trim().strip_prefix("yw_session=").map(|x| x.to_string())).unwrap_or_default();
    let _ = sqlx::query("DELETE FROM app.sessions WHERE user_id=$1 AND tenant_id=$2 AND token<>$3").bind(s.user_id).bind(tid).bind(crate::api::hash_token(&cur))
        .execute(&st.owner_pool).await;
    audit(&st, tid, &s.email, "change_own_password", json!({})).await;
    Ok(Json(json!({"ok":true})))
}

pub async fn delete_user(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let tid = s.tenant_id.unwrap();
    if id == s.user_id { return Err(err(StatusCode::CONFLICT, "non puoi eliminare te stesso")); }
    let (cur_role, cur_caps) = user_caps(&st, tid, id).await.ok_or_else(|| err(StatusCode::NOT_FOUND, "utente inesistente"))?;
    require_grantable(&s, &cur_caps)?;                                   // TA-1
    if cur_role == "tenant_admin" { ensure_other_admin(&st, tid, id).await?; } // TA-3
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let n = sqlx::query("DELETE FROM app.users WHERE id=$1").bind(id).execute(&mut *tx).await
        .map_err(|e| match e.as_database_error().and_then(|d| d.code()) {
            // AC-13: prima suggeriva «cambia ruolo», ma con qualsiasi ruolo la persona entrava ancora
            Some(c) if c == "23503" => err(StatusCode::CONFLICT, "la persona ha uno storico (interventi, consuntivi, ronde…) e non si può eliminare: usa «Disattiva accesso» per toglierle l'accesso mantenendo lo storico"),
            _ => ise(e),
        })?.rows_affected();
    tx.commit().await.map_err(ise)?;
    if n==0 { return Err(err(StatusCode::NOT_FOUND, "utente inesistente")); }
    audit(&st, tid, &s.email, "delete_user", json!({"id":id})).await;
    Ok(Json(json!({"ok":true})))
}

/// TA-3: deve restare almeno un altro amministratore attivo (non anonimizzato) oltre a `except`.
async fn ensure_other_admin(st: &AppState, tid: Uuid, except: Uuid) -> Result<(), (StatusCode, String)> {
    let others: i64 = sqlx::query_scalar(
        "SELECT count(*) FROM app.users WHERE tenant_id=$1 AND role='tenant_admin' AND anonymized_at IS NULL AND disabled_at IS NULL AND id<>$2")
        .bind(tid).bind(except).fetch_one(&st.owner_pool).await.map_err(ise)?;
    if others < 1 { return Err(err(StatusCode::CONFLICT, "è l'unico amministratore del tenant: nominane un altro prima")); }
    Ok(())
}

#[derive(Deserialize)] pub struct UserAccessReq { pub enabled: bool }
/// AC-13 (audit 30/11/2026): disattiva o riattiva l'accesso di una persona SENZA cancellarne lo
/// storico (dipendente uscito, account compromesso). Disattivando: nessun accesso (console, app,
/// Autentika, chiavi di integrazione), sessioni chiuse, chiavi di integrazione revocate, inviti
/// annullati. Gli instradamenti degli allarmi (escalation, gruppi, reperibilità) NON si toccano in
/// automatico: la risposta li elenca perché l'amministratore li riassegni (un allarme non deve mai
/// restare senza destinatari per una disattivazione).
pub async fn set_user_access(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>, Json(b): Json<UserAccessReq>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let tid = s.tenant_id.unwrap();
    if id == s.user_id { return Err(err(StatusCode::CONFLICT, "non puoi disattivare il tuo accesso")); }
    let (cur_role, cur_caps) = user_caps(&st, tid, id).await.ok_or_else(|| err(StatusCode::NOT_FOUND, "utente inesistente"))?;
    require_grantable(&s, &cur_caps)?; // TA-1: non si blocca chi ha più permessi di te
    let anon: bool = sqlx::query_scalar("SELECT anonymized_at IS NOT NULL FROM app.users WHERE id=$1 AND tenant_id=$2")
        .bind(id).bind(tid).fetch_one(&st.owner_pool).await.map_err(ise)?;
    if anon { return Err(err(StatusCode::CONFLICT, "utente anonimizzato: l'accesso non si può riattivare")); }
    if !b.enabled {
        if cur_role == "tenant_admin" { ensure_other_admin(&st, tid, id).await?; } // TA-3
        let mut tx = st.owner_pool.begin().await.map_err(ise)?;
        let n = sqlx::query("UPDATE app.users SET disabled_at=now(), disabled_by=$3 WHERE id=$1 AND tenant_id=$2 AND disabled_at IS NULL")
            .bind(id).bind(tid).bind(&s.email).execute(&mut *tx).await.map_err(ise)?.rows_affected();
        sqlx::query("DELETE FROM app.sessions WHERE user_id=$1 AND tenant_id=$2").bind(id).bind(tid).execute(&mut *tx).await.map_err(ise)?;
        let keys = sqlx::query("UPDATE app.api_keys SET revoked_at=now() WHERE owner_user_id=$1 AND tenant_id=$2 AND revoked_at IS NULL")
            .bind(id).bind(tid).execute(&mut *tx).await.map_err(ise)?.rows_affected();
        sqlx::query("UPDATE app.user_invites SET expires_at=LEAST(expires_at, now()) WHERE user_id=$1 AND tenant_id=$2 AND used_at IS NULL")
            .bind(id).bind(tid).execute(&mut *tx).await.map_err(ise)?;
        tx.commit().await.map_err(ise)?;
        let routing = alarm_routing_of(&st, tid, id).await;
        if n > 0 { audit(&st, tid, &s.email, "user_access_disabled", json!({"user":id,"api_keys_revoked":keys,"routing":routing})).await; }
        return Ok(Json(json!({"ok":true,"enabled":false,"api_keys_revoked":keys,"routing":routing})));
    }
    let n = sqlx::query("UPDATE app.users SET disabled_at=NULL, disabled_by=NULL WHERE id=$1 AND tenant_id=$2 AND disabled_at IS NOT NULL")
        .bind(id).bind(tid).execute(&st.owner_pool).await.map_err(ise)?.rows_affected();
    if n > 0 { audit(&st, tid, &s.email, "user_access_enabled", json!({"user":id})).await; }
    Ok(Json(json!({"ok":true,"enabled":true})))
}

/// Dove compare ancora la persona negli instradamenti degli allarmi (conteggi per voce).
async fn alarm_routing_of(st: &AppState, tid: Uuid, uid: Uuid) -> Value {
    let now = st.clock.now();
    let mut out = serde_json::Map::new();
    for (k, sql) in [
        ("gruppi_allarme", "SELECT count(*) FROM app.alarm_group_members WHERE user_id=$1 AND tenant_id=$2"),
        ("assegnazioni_escalation", "SELECT count(*) FROM app.esc_assignment_members WHERE user_id=$1 AND tenant_id=$2"),
        ("passi_escalation", "SELECT count(*) FROM app.esc_policy_steps WHERE target_user_id=$1 AND tenant_id=$2"),
        ("profili_protezione", "SELECT count(*) FROM app.protection_profile_members WHERE user_id=$1 AND tenant_id=$2"),
    ] {
        let n: i64 = sqlx::query_scalar(sql).bind(uid).bind(tid).fetch_one(&st.owner_pool).await.unwrap_or(0);
        if n > 0 { out.insert(k.into(), json!(n)); }
    }
    let n: i64 = sqlx::query_scalar("SELECT count(*) FROM app.oncall WHERE user_id=$1 AND tenant_id=$2 AND ends_at > $3")
        .bind(uid).bind(tid).bind(now).fetch_one(&st.owner_pool).await.unwrap_or(0);
    if n > 0 { out.insert("turni_reperibilita_futuri".into(), json!(n)); }
    Value::Object(out)
}
