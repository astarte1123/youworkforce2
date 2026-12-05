//! SL-13 (decisione PO 30/11/2026): notifica push del preavviso di immobilità «Stai bene?» all'app
//! del lavoratore, visibile anche a schermo bloccato.
//!
//! ECCEZIONE APPROVATA alla regola self-contained: la notifica passa dal servizio push del browser
//! (Google FCM, Apple, Mozilla, Microsoft). Si manda il minimo: un codice («stai_bene» o «prova») e i
//! secondi mancanti all'allarme. Nessun nome, posizione, azienda o dato personale. Il contenuto è
//! cifrato end-to-end per il telefono (RFC 8291, aes128gcm): il servizio push non lo legge.
//!
//! Standard Web Push senza librerie esterne (build offline): VAPID (RFC 8292, JWT ES256) e cifratura
//! RFC 8291/8188 con `ring` (ECDH P-256, HKDF-SHA256, AES-128-GCM, ECDSA P-256).
//! Anti-SSRF: si invia solo a indirizzi https dei servizi push noti; http://127.0.0.1 solo su
//! un'installazione di prova (orologio di test o destinazione di prova configurata).

use axum::{extract::State, http::{HeaderMap, StatusCode}, Json};
use base64::Engine as _;
use ring::{agreement, aead, hkdf, rand::{SecureRandom, SystemRandom}, signature::{self, KeyPair}};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;
use crate::api::{R, require_tenant, ise, err, audit};
use crate::state::AppState;

fn b64u(d: &[u8]) -> String { base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(d) }
fn unb64u(s: &str) -> Option<Vec<u8>> {
    base64::engine::general_purpose::URL_SAFE_NO_PAD.decode(s.trim().trim_end_matches('=').replace('+', "-").replace('/', "_")).ok()
}

struct Len(usize);
impl hkdf::KeyType for Len { fn len(&self) -> usize { self.0 } }
fn hkdf_expand(prk: &hkdf::Prk, info: &[u8], n: usize) -> Vec<u8> {
    let mut out = vec![0u8; n];
    prk.expand(&[info], Len(n)).expect("hkdf len").fill(&mut out).expect("hkdf fill");
    out
}

/// Cifratura RFC 8291 con segreto ECDH già calcolato (funzione pura: testabile con l'Appendice A).
pub(crate) fn encrypt_with(ecdh_secret: &[u8], as_public: &[u8], ua_public: &[u8], auth: &[u8], salt: &[u8; 16], plaintext: &[u8]) -> Result<Vec<u8>, String> {
    if as_public.len() != 65 || ua_public.len() != 65 || auth.len() != 16 { return Err("chiavi non valide".into()); }
    // PRK_key = HKDF-Extract(auth_secret, ecdh_secret); IKM = HKDF-Expand(PRK_key, key_info, 32)
    let prk_key = hkdf::Salt::new(hkdf::HKDF_SHA256, auth).extract(ecdh_secret);
    let mut key_info = b"WebPush: info\0".to_vec(); key_info.extend_from_slice(ua_public); key_info.extend_from_slice(as_public);
    let ikm = hkdf_expand(&prk_key, &key_info, 32);
    // PRK = HKDF-Extract(salt, IKM); CEK e NONCE (RFC 8188)
    let prk = hkdf::Salt::new(hkdf::HKDF_SHA256, salt).extract(&ikm);
    let cek = hkdf_expand(&prk, b"Content-Encoding: aes128gcm\0", 16);
    let nonce = hkdf_expand(&prk, b"Content-Encoding: nonce\0", 12);
    let key = aead::LessSafeKey::new(aead::UnboundKey::new(&aead::AES_128_GCM, &cek).map_err(|_| "cek")?);
    let mut buf = plaintext.to_vec(); buf.push(0x02); // delimitatore dell'ultimo (unico) record
    let n: [u8; 12] = nonce.as_slice().try_into().map_err(|_| "nonce")?;
    key.seal_in_place_append_tag(aead::Nonce::assume_unique_for_key(n), aead::Aad::empty(), &mut buf).map_err(|_| "seal")?;
    let mut out = Vec::with_capacity(86 + buf.len());
    out.extend_from_slice(salt); out.extend_from_slice(&4096u32.to_be_bytes()); out.push(65); out.extend_from_slice(as_public);
    out.extend_from_slice(&buf);
    Ok(out)
}

/// Cifra per un'iscrizione: chiave effimera P-256 nuova per ogni messaggio.
pub(crate) fn encrypt(ua_public: &[u8], auth: &[u8], plaintext: &[u8]) -> Result<Vec<u8>, String> {
    let rng = SystemRandom::new();
    let eph = agreement::EphemeralPrivateKey::generate(&agreement::ECDH_P256, &rng).map_err(|_| "chiave effimera")?;
    let as_public = eph.compute_public_key().map_err(|_| "pubblica")?.as_ref().to_vec();
    let mut salt = [0u8; 16]; rng.fill(&mut salt).map_err(|_| "rng")?;
    let peer = agreement::UnparsedPublicKey::new(&agreement::ECDH_P256, ua_public);
    let secret = agreement::agree_ephemeral(eph, &peer, |s| s.to_vec()).map_err(|_| "chiave del telefono non valida")?;
    encrypt_with(&secret, &as_public, ua_public, auth, &salt, plaintext)
}

/// JWT VAPID (ES256) per l'origine del servizio push. `sub` = contatto del gestore della piattaforma.
pub(crate) fn vapid_jwt(pkcs8: &[u8], aud: &str, sub: &str, exp: i64) -> Result<String, String> {
    let rng = SystemRandom::new();
    let kp = signature::EcdsaKeyPair::from_pkcs8(&signature::ECDSA_P256_SHA256_FIXED_SIGNING, pkcs8, &rng).map_err(|_| "chiave VAPID non valida")?;
    let h = b64u(br#"{"typ":"JWT","alg":"ES256"}"#);
    let c = b64u(json!({"aud":aud,"exp":exp,"sub":sub}).to_string().as_bytes());
    let msg = format!("{h}.{c}");
    let sig = kp.sign(&rng, msg.as_bytes()).map_err(|_| "firma")?;
    Ok(format!("{msg}.{}", b64u(sig.as_ref())))
}

/// Coppia VAPID della piattaforma: creata una volta, la privata cifrata con la chiave dei segreti
/// (colonna nell'inventario unico `crypto::SECRET_COLUMNS`, ricifrata a ogni rotazione).
pub(crate) async fn vapid_keys(st: &AppState) -> Option<(String, Vec<u8>)> {
    let load = || async {
        sqlx::query("SELECT public_key, private_enc FROM app.webpush_vapid WHERE id=1").fetch_optional(&st.owner_pool).await.ok().flatten()
    };
    let mut row = load().await;
    // al massimo una rigenerazione per chiamata
    for _ in 0..2 {
        if row.is_none() {
            let rng = SystemRandom::new();
            let pk = signature::EcdsaKeyPair::generate_pkcs8(&signature::ECDSA_P256_SHA256_FIXED_SIGNING, &rng).ok()?;
            let kp = signature::EcdsaKeyPair::from_pkcs8(&signature::ECDSA_P256_SHA256_FIXED_SIGNING, pk.as_ref(), &rng).ok()?;
            // segreto: app.webpush_vapid.private_enc (inventario crypto::SECRET_COLUMNS)
            let enc = match st.secrets.encrypt(&hex::encode(pk.as_ref())) { Ok(e) => e, Err(e) => { tracing::warn!("push: chiave VAPID non creata: {e}"); return None; } };
            let _ = sqlx::query("INSERT INTO app.webpush_vapid(id,public_key,private_enc) VALUES(1,$1,$2) ON CONFLICT (id) DO NOTHING")
                .bind(b64u(kp.public_key().as_ref())).bind(enc).execute(&st.owner_pool).await;
            row = load().await;
        }
        let r = row.as_ref()?;
        let enc: String = r.get("private_enc");
        let dec = st.secrets.decrypt(&enc);
        if !dec.starts_with("enc:") { return Some((r.get("public_key"), hex::decode(dec).ok()?)); }
        // non decifrabile. Chiave dei segreti bloccata su questo server: si aspetta lo sblocco, MAI
        // rigenerare (la coppia è buona, i telefoni iscritti funzionerebbero ancora).
        if !st.secrets.enabled() { tracing::warn!("push: chiave VAPID non decifrabile (chiave dei segreti bloccata?)"); return None; }
        // Autoriparazione (bug 01/12/2026): cifrata con una chiave che NON esiste più in
        // app.secret_keys (eliminata dalla pulizia prima che la VAPID fosse nell'inventario): è persa
        // per sempre. Si genera una coppia nuova e si tolgono le iscrizioni fatte con la vecchia
        // chiave pubblica (l'app del lavoratore si riscrive da sola al prossimo avvio).
        let Some(kid) = crate::crypto::key_id_of(&enc) else { tracing::warn!("push: chiave VAPID in un formato non leggibile"); return None; };
        let exists: bool = sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM app.secret_keys WHERE key_id=$1)").bind(kid)
            .fetch_one(&st.owner_pool).await.ok()?;
        if exists { tracing::warn!("push: chiave VAPID non decifrabile con la chiave {kid} (non caricata su questo server?)"); return None; }
        // confronto-e-scambio: se un'altra istanza l'ha già rigenerata non la si tocca
        let gone = sqlx::query("DELETE FROM app.webpush_vapid WHERE id=1 AND private_enc=$1").bind(&enc).execute(&st.owner_pool).await.ok()?.rows_affected();
        if gone > 0 {
            // manutenzione di sistema: le iscrizioni di TUTTE le aziende sono legate alla coppia della piattaforma
            let subs = sqlx::query("DELETE FROM app.push_subscriptions").execute(&st.owner_pool).await.map(|r| r.rows_affected()).unwrap_or(0);
            tracing::warn!("push: chiave VAPID persa (cifrata con la chiave dei segreti {kid}, che non esiste più): coppia rigenerata, {subs} iscrizioni dei telefoni rimosse");
            let _ = sqlx::query("INSERT INTO app.audit_log(tenant_id,actor,action,detail) VALUES(NULL,'sistema','push_vapid_regenerated',$1)")
                .bind(json!({"motivo": "chiave privata VAPID non più decifrabile: la chiave dei segreti con cui era cifrata è stata eliminata",
                             "chiave_segreti": kid, "iscrizioni_push_eliminate": subs})).execute(&st.owner_pool).await;
        }
        row = load().await;
    }
    None
}

/// Sincronizzazione di ogni minuto: se la coppia VAPID esiste ed è persa, la si ripara subito (senza
/// aspettare la prossima notifica). Non crea una coppia dove non c'è.
pub(crate) async fn vapid_self_check(st: &AppState) {
    let exists: bool = sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM app.webpush_vapid WHERE id=1)").fetch_one(&st.owner_pool).await.unwrap_or(false);
    if exists && st.secrets.enabled() { let _ = vapid_keys(st).await; }
}

/// Installazione di prova: come per l'ingresso Twilio non firmato (orologio di test o sink di prova).
fn test_install() -> bool {
    std::env::var("TEST_CLOCK").map(|v| v == "1").unwrap_or(false)
        || !std::env::var("YW_ESC_SINK_URL").unwrap_or_default().trim().is_empty()
}
const PUSH_HOSTS: &[&str] = &["fcm.googleapis.com", "android.googleapis.com", "push.services.mozilla.com", "push.apple.com", "notify.windows.com"];
/// Anti-SSRF: solo https verso i servizi push noti; http://127.0.0.1 solo in prova.
pub(crate) fn endpoint_allowed(endpoint: &str, test: bool) -> bool {
    let Ok(u) = reqwest::Url::parse(endpoint) else { return false };
    let host = u.host_str().unwrap_or("").to_ascii_lowercase();
    if u.username() != "" || u.password().is_some() { return false; }
    match u.scheme() {
        "https" => u.port().is_none() && PUSH_HOSTS.iter().any(|h| host == *h || host.ends_with(&format!(".{h}"))),
        "http" => test && host == "127.0.0.1",
        _ => false,
    }
}

fn client() -> &'static reqwest::Client {
    static C: std::sync::OnceLock<reqwest::Client> = std::sync::OnceLock::new();
    // niente redirect (anti-SSRF), tempo massimo breve: il preavviso è utile solo subito
    C.get_or_init(|| reqwest::Client::builder().redirect(reqwest::redirect::Policy::none())
        .timeout(std::time::Duration::from_secs(8)).build().expect("client push"))
}

/// Invia `payload` a tutte le iscrizioni della persona. Ritorna (consegnate, tentate).
pub(crate) async fn send_to_user(st: &AppState, tid: Uuid, uid: Uuid, payload: &Value, ttl: u32) -> (usize, usize) {
    let subs = sqlx::query("SELECT id, endpoint, p256dh, auth FROM app.push_subscriptions WHERE tenant_id=$1 AND user_id=$2")
        .bind(tid).bind(uid).fetch_all(&st.owner_pool).await.unwrap_or_default();
    if subs.is_empty() { return (0, 0); }
    let Some((pubk, pkcs8)) = vapid_keys(st).await else { return (0, subs.len()) };
    let base = crate::settings::platform_text("platform.public_base");
    let sub_claim = if base.starts_with("https://") { base.trim_end_matches('/').to_string() } else { "mailto:push@youworkforce.invalid".to_string() };
    let test = test_install();
    let body = payload.to_string();
    let mut ok = 0;
    for s in &subs {
        let id: Uuid = s.get("id"); let ep: String = s.get("endpoint");
        let res: Result<u16, String> = async {
            if !endpoint_allowed(&ep, test) { return Err("indirizzo del servizio push non ammesso".into()); }
            let u = reqwest::Url::parse(&ep).map_err(|e| e.to_string())?;
            let aud = format!("{}://{}", u.scheme(), u.host_str().unwrap_or(""));
            let aud = match u.port() { Some(p) => format!("{aud}:{p}"), None => aud };
            let jwt = vapid_jwt(&pkcs8, &aud, &sub_claim, chrono::Utc::now().timestamp() + 12 * 3600)?;
            let ua = unb64u(&s.get::<String,_>("p256dh")).ok_or("chiave p256dh")?;
            let au = unb64u(&s.get::<String,_>("auth")).ok_or("auth")?;
            let enc = encrypt(&ua, &au, body.as_bytes())?;
            let r = client().post(u).header("TTL", ttl.to_string()).header("Urgency", "high")
                .header("Content-Encoding", "aes128gcm").header("Content-Type", "application/octet-stream")
                .header("Authorization", format!("vapid t={jwt}, k={pubk}")).body(enc).send().await.map_err(|e| e.to_string())?;
            Ok(r.status().as_u16())
        }.await;
        match res {
            Ok(c) if (200..300).contains(&c) => { ok += 1;
                let _ = sqlx::query("UPDATE app.push_subscriptions SET last_ok_at=now(), last_error=NULL, fail_count=0 WHERE id=$1 AND tenant_id=$2").bind(id).bind(tid).execute(&st.owner_pool).await; }
            Ok(404) | Ok(410) => { // iscrizione scaduta o revocata dal telefono
                let _ = sqlx::query("DELETE FROM app.push_subscriptions WHERE id=$1 AND tenant_id=$2").bind(id).bind(tid).execute(&st.owner_pool).await; }
            other => {
                let e = match other { Ok(c) => format!("risposta {c}"), Err(e) => e };
                let _ = sqlx::query("UPDATE app.push_subscriptions SET last_error=$3, fail_count=fail_count+1 WHERE id=$1 AND tenant_id=$2").bind(id).bind(tid).bind(e.chars().take(200).collect::<String>()).execute(&st.owner_pool).await; }
        }
    }
    (ok, subs.len())
}

/// Preavviso di immobilità: push «Stai bene?» se l'azienda la tiene accesa (parametro, predefinito sì).
/// In un task a parte: il controllo dell'immobilità non aspetta mai il servizio push.
pub(crate) fn push_prewarn(st: &AppState, tid: Uuid, uid: Uuid, alarm_in_s: i64) {
    let st = st.clone();
    tokio::spawn(async move {
        if crate::settings::tenant_int(&st, tid, "sicurezza.push_stai_bene").await == 0 { return; }
        let (ok, n) = send_to_user(&st, tid, uid, &json!({"k":"stai_bene","s":alarm_in_s.max(0)}), (alarm_in_s.max(30) as u32).min(300)).await;
        if n > 0 { tracing::info!(tenant=%tid, "push «Stai bene?»: {ok}/{n} consegnate al servizio push"); }
    });
}

// ----------------------------- API dell'app del lavoratore -----------------------------
/// Usi ammessi della notifica push per l'azienda (decisioni PO SL-13 30/11 e M3 05/12/2026):
/// (preavviso «Stai bene?» con immobilità attiva e parametro acceso, cambi di programma con
/// Interventi attivo e parametro acceso). I due usi sono indipendenti: spegnere un modulo non toglie l'altro.
pub(crate) async fn push_uses(st: &AppState, tid: Uuid) -> (bool, bool) {
    let mut imm = false;
    for m in crate::modules::feature_modules("immobility") { if crate::api::module_active(st, tid, m).await { imm = true; break; } }
    let stai_bene = imm && crate::settings::tenant_int(st, tid, "sicurezza.push_stai_bene").await != 0;
    let cambi = crate::api::module_active(st, tid, "interventi").await && crate::settings::tenant_int(st, tid, "campo.push_cambi").await != 0;
    (stai_bene, cambi)
}
/// Iscrizione e prova del telefono: servono i moduli di almeno uno dei due usi (i parametri spenti
/// non bloccano l'iscrizione: decidono solo se offrire e mandare la notifica).
async fn require_push_use(st: &AppState, tid: Uuid) -> Result<(), (StatusCode, String)> {
    for m in crate::modules::feature_modules("immobility").iter().chain(["interventi"].iter()) {
        if crate::api::module_active(st, tid, m).await { return Ok(()); }
    }
    Err(err(StatusCode::FORBIDDEN, "notifiche non previste per la tua azienda"))
}
pub async fn push_vapid_key(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_push_use(&st, tid).await?; // «Stai bene?» (immobilità) o cambi di programma (Interventi, M3)
    let (stai_bene, cambi) = push_uses(&st, tid).await;
    let enabled = stai_bene || cambi;
    let key = if enabled { vapid_keys(&st).await.map(|k| k.0) } else { None };
    let n: i64 = sqlx::query_scalar("SELECT count(*) FROM app.push_subscriptions WHERE tenant_id=$1 AND user_id=$2")
        .bind(tid).bind(s.user_id).fetch_one(&st.owner_pool).await.map_err(ise)?;
    Ok(Json(json!({"enabled": enabled && key.is_some(), "public_key": key, "subscriptions": n, "uses": {"stai_bene": stai_bene, "cambi": cambi}})))
}
#[derive(Deserialize)] pub struct SubKeys { pub p256dh: String, pub auth: String }
#[derive(Deserialize)] pub struct SubReq { pub endpoint: String, pub keys: SubKeys }
pub async fn push_subscribe(State(st): State<AppState>, h: HeaderMap, Json(b): Json<SubReq>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_push_use(&st, tid).await?; // «Stai bene?» (immobilità) o cambi di programma (Interventi, M3)
    if b.endpoint.len() > 1000 || !endpoint_allowed(&b.endpoint, test_install()) {
        return Err(err(StatusCode::BAD_REQUEST, "servizio di notifica del telefono non riconosciuto"));
    }
    let ok_keys = unb64u(&b.keys.p256dh).map(|k| k.len() == 65 && k[0] == 4).unwrap_or(false)
        && unb64u(&b.keys.auth).map(|k| k.len() == 16).unwrap_or(false);
    if !ok_keys { return Err(err(StatusCode::BAD_REQUEST, "chiavi dell'iscrizione non valide")); }
    // telefono condiviso: l'iscrizione passa a chi ha fatto l'accesso adesso
    sqlx::query("INSERT INTO app.push_subscriptions(tenant_id,user_id,endpoint,p256dh,auth) VALUES($1,$2,$3,$4,$5)
                 ON CONFLICT (tenant_id,endpoint) DO UPDATE SET user_id=$2, p256dh=$4, auth=$5, fail_count=0, last_error=NULL")
        .bind(tid).bind(s.user_id).bind(&b.endpoint).bind(b.keys.p256dh.trim()).bind(b.keys.auth.trim())
        .execute(&st.owner_pool).await.map_err(ise)?;
    audit(&st, tid, &s.email, "push_subscribe", json!({"servizio": reqwest::Url::parse(&b.endpoint).ok().and_then(|u| u.host_str().map(String::from))})).await;
    Ok(Json(json!({"ok":true})))
}
#[derive(Deserialize)] pub struct UnsubReq { pub endpoint: String }
pub async fn push_unsubscribe(State(st): State<AppState>, h: HeaderMap, Json(b): Json<UnsubReq>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_push_use(&st, tid).await?; // «Stai bene?» (immobilità) o cambi di programma (Interventi, M3)
    sqlx::query("DELETE FROM app.push_subscriptions WHERE tenant_id=$1 AND user_id=$2 AND endpoint=$3")
        .bind(tid).bind(s.user_id).bind(&b.endpoint).execute(&st.owner_pool).await.map_err(ise)?;
    Ok(Json(json!({"ok":true})))
}
/// Notifica di prova alla persona stessa (verifica dall'app che le notifiche arrivano).
pub async fn push_test(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_push_use(&st, tid).await?; // «Stai bene?» (immobilità) o cambi di programma (Interventi, M3)
    let (ok, n) = send_to_user(&st, tid, s.user_id, &json!({"k":"prova"}), 60).await;
    if n == 0 { return Err(err(StatusCode::BAD_REQUEST, "notifiche non attivate su questo telefono")); }
    Ok(Json(json!({"ok": ok > 0, "delivered": ok, "subscriptions": n})))
}

#[cfg(test)]
mod tests {
    use super::*;
    fn d(s: &str) -> Vec<u8> { unb64u(s).unwrap() }
    /// RFC 8291 Appendice A: stessi valori intermedi, stesso corpo cifrato.
    #[test]
    fn rfc8291_appendix_a() {
        let ecdh = d("kyrL1jIIOHEzg3sM2ZWRHDRB62YACZhhSlknJ672kSs");
        let as_pub = d("BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8");
        let ua_pub = d("BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4");
        let auth = d("BTBZMqHH6r4Tts7J_aSIgg");
        let salt: [u8; 16] = d("DGv6ra1nlYgDCS1FRnbzlw").try_into().unwrap();
        let pt = d("V2hlbiBJIGdyb3cgdXAsIEkgd2FudCB0byBiZSBhIHdhdGVybWVsb24");
        let body = encrypt_with(&ecdh, &as_pub, &ua_pub, &auth, &salt, &pt).unwrap();
        let header = d("DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8");
        let ct = d("8pfeW0KbunFT06SuDKoJH9Ql87S1QUrdirN6GcG7sFz1y1sqLgVi1VhjVkHsUoEsbI_0LpXMuGvnzQ");
        assert_eq!(&body[..86], header.as_slice(), "intestazione");
        assert_eq!(&body[86..], ct.as_slice(), "testo cifrato");
    }
    /// Andata e ritorno con ECDH vero: il destinatario ricava lo stesso segreto e decifra.
    #[test]
    fn roundtrip_with_real_ecdh() {
        let rng = SystemRandom::new();
        let ua = agreement::EphemeralPrivateKey::generate(&agreement::ECDH_P256, &rng).unwrap();
        let ua_pub = ua.compute_public_key().unwrap().as_ref().to_vec();
        let auth = [7u8; 16];
        let body = encrypt(&ua_pub, &auth, b"{\"k\":\"stai_bene\"}").unwrap();
        let salt: [u8; 16] = body[..16].try_into().unwrap();
        assert_eq!(&body[16..20], &4096u32.to_be_bytes());
        assert_eq!(body[20], 65);
        let as_pub = body[21..86].to_vec();
        let secret = agreement::agree_ephemeral(ua, &agreement::UnparsedPublicKey::new(&agreement::ECDH_P256, &as_pub), |s| s.to_vec()).unwrap();
        // ricifrare con lo stesso segreto e sale dà lo stesso corpo => il destinatario decifra
        assert_eq!(encrypt_with(&secret, &as_pub, &ua_pub, &auth, &salt, b"{\"k\":\"stai_bene\"}").unwrap(), body);
    }
    #[test]
    fn vapid_jwt_shape_and_signature() {
        let rng = SystemRandom::new();
        let pk = signature::EcdsaKeyPair::generate_pkcs8(&signature::ECDSA_P256_SHA256_FIXED_SIGNING, &rng).unwrap();
        let kp = signature::EcdsaKeyPair::from_pkcs8(&signature::ECDSA_P256_SHA256_FIXED_SIGNING, pk.as_ref(), &rng).unwrap();
        let jwt = vapid_jwt(pk.as_ref(), "https://fcm.googleapis.com", "mailto:push@youworkforce.invalid", 2_000_000_000).unwrap();
        let p: Vec<&str> = jwt.split('.').collect();
        assert_eq!(p.len(), 3);
        let h: Value = serde_json::from_slice(&d(p[0])).unwrap();
        assert_eq!(h["alg"], "ES256"); assert_eq!(h["typ"], "JWT");
        let c: Value = serde_json::from_slice(&d(p[1])).unwrap();
        assert_eq!(c["aud"], "https://fcm.googleapis.com"); assert_eq!(c["exp"], 2_000_000_000); assert!(c["sub"].as_str().unwrap().starts_with("mailto:"));
        let sig = d(p[2]); assert_eq!(sig.len(), 64);
        signature::UnparsedPublicKey::new(&signature::ECDSA_P256_SHA256_FIXED, kp.public_key().as_ref())
            .verify(format!("{}.{}", p[0], p[1]).as_bytes(), &sig).expect("firma valida");
    }
    #[test]
    fn endpoint_ssrf_guard() {
        assert!(endpoint_allowed("https://fcm.googleapis.com/fcm/send/abc", false));
        assert!(endpoint_allowed("https://web.push.apple.com/QW", false));
        assert!(endpoint_allowed("https://updates.push.services.mozilla.com/wpush/v2/x", false));
        assert!(!endpoint_allowed("https://evil.example/fcm.googleapis.com", false));
        assert!(!endpoint_allowed("https://fcm.googleapis.com.evil.example/x", false));
        assert!(!endpoint_allowed("https://fcm.googleapis.com:8443/x", false));
        assert!(!endpoint_allowed("http://127.0.0.1:9000/x", false));
        assert!(endpoint_allowed("http://127.0.0.1:9000/x", true));
        assert!(!endpoint_allowed("http://169.254.169.254/latest", true));
        assert!(!endpoint_allowed("file:///etc/passwd", true));
    }
}
