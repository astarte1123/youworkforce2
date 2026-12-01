//! Encryption-at-rest dei segreti (chiavi dei provider AI).
//!
//! Decisione PO (25/11/2026): la chiave NON sta in un file di testo o in una variabile d'ambiente;
//! la genera e la custodisce YouWorkforce, la gestisce il superadmin dalla UI (scheda Sistema).
//! - La chiave dei dati (DEK, 32 byte casuali) è in `app.secret_keys`, mai in chiaro:
//!   * sigillata dal SERVER (`seal_server`): Windows = DPAPI di macchina; altri sistemi = chiave di
//!     macchina generata dal core in `YW_KEYSTORE_DIR` (file con permessi 0600, mai da scrivere a mano);
//!   * sigillata con la PASSPHRASE DI RECUPERO del superadmin (Argon2id + sale casuale), per
//!     sbloccarla su un altro server dopo un ripristino o una migrazione.
//! - Formato dei segreti: "enc:v3:<key_id>:<hex nonce>:<hex ct>". I formati precedenti si leggono
//!   ancora per la migrazione: "enc:v2" (Argon2id della vecchia YW_SECRET_KEY), "enc:v1" (sha256
//!   della vecchia YW_SECRET_KEY) e testo in chiaro; all'avvio vengono ricifrati in v3.
use chacha20poly1305::{aead::{Aead, KeyInit}, ChaCha20Poly1305, Key, Nonce};
use rand::RngCore;
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::sync::RwLock;

#[derive(Default)]
struct Inner {
    keys: HashMap<i32, ChaCha20Poly1305>,
    active: Option<i32>,
    legacy_v2: Option<ChaCha20Poly1305>,
    legacy_v1: Option<ChaCha20Poly1305>,
    /// la chiave attiva esiste nel DB ma questo server non riesce ad aprirla (serve la passphrase)
    locked: bool,
}
pub struct Secrets { inner: RwLock<Inner> }

/// Lunghezza minima della passphrase di recupero.
pub const MIN_PASSPHRASE: usize = 12;

pub fn cipher(key: &[u8]) -> ChaCha20Poly1305 { ChaCha20Poly1305::new(Key::from_slice(key)) }
pub fn random_key() -> [u8; 32] { let mut k = [0u8; 32]; rand::thread_rng().fill_bytes(&mut k); k }
fn seal_with(c: &ChaCha20Poly1305, plain: &[u8]) -> Result<Vec<u8>, String> {
    let mut nonce = [0u8; 12]; rand::thread_rng().fill_bytes(&mut nonce);
    let ct = c.encrypt(Nonce::from_slice(&nonce), plain).map_err(|_| "cifratura fallita".to_string())?;
    let mut out = nonce.to_vec(); out.extend(ct); Ok(out)
}
fn open_with(c: &ChaCha20Poly1305, blob: &[u8]) -> Result<Vec<u8>, String> {
    if blob.len() < 13 { return Err("dato sigillato non valido".into()); }
    c.decrypt(Nonce::from_slice(&blob[..12]), &blob[12..]).map_err(|_| "chiave o passphrase errata".to_string())
}
/// Argon2id della passphrase di recupero (sale casuale, 32 byte).
pub fn recovery_kek(passphrase: &str, salt: &[u8]) -> Result<ChaCha20Poly1305, String> {
    let mut out = [0u8; 32];
    argon2::Argon2::new(argon2::Algorithm::Argon2id, argon2::Version::V0x13,
        argon2::Params::new(19 * 1024, 2, 1, Some(32)).map_err(|e| e.to_string())?)
        .hash_password_into(passphrase.as_bytes(), salt, &mut out).map_err(|e| e.to_string())?;
    Ok(cipher(&out))
}
pub fn wrap_recovery(dek: &[u8], passphrase: &str) -> Result<(Vec<u8>, Vec<u8>), String> {
    let mut salt = vec![0u8; 16]; rand::thread_rng().fill_bytes(&mut salt);
    let w = seal_with(&recovery_kek(passphrase, &salt)?, dek)?;
    Ok((salt, w))
}
pub fn unwrap_recovery(salt: &[u8], wrapped: &[u8], passphrase: &str) -> Result<Vec<u8>, String> {
    open_with(&recovery_kek(passphrase, salt)?, wrapped)
}

// ---- sigillo del server ----
#[cfg(windows)]
mod sealing {
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{CryptProtectData, CryptUnprotectData, CRYPT_INTEGER_BLOB,
        CRYPTPROTECT_LOCAL_MACHINE, CRYPTPROTECT_UI_FORBIDDEN};
    const ENTROPY: &[u8] = b"youworkforce/secrets/server-seal";
    fn blob(b: &[u8]) -> CRYPT_INTEGER_BLOB { CRYPT_INTEGER_BLOB { cbData: b.len() as u32, pbData: b.as_ptr() as *mut u8 } }
    fn call(data: &[u8], protect: bool) -> Result<Vec<u8>, String> {
        let input = blob(data); let ent = blob(ENTROPY);
        let mut out = CRYPT_INTEGER_BLOB { cbData: 0, pbData: std::ptr::null_mut() };
        // SAFETY: puntatori validi per la durata della chiamata; l'output è liberato con LocalFree
        let ok = unsafe {
            if protect { CryptProtectData(&input, std::ptr::null(), &ent, std::ptr::null(), std::ptr::null(),
                CRYPTPROTECT_LOCAL_MACHINE | CRYPTPROTECT_UI_FORBIDDEN, &mut out) }
            else { CryptUnprotectData(&input, std::ptr::null_mut(), &ent, std::ptr::null(), std::ptr::null(),
                CRYPTPROTECT_UI_FORBIDDEN, &mut out) }
        };
        if ok == 0 { return Err("DPAPI: sigillo del server non apribile su questa macchina".into()); }
        let v = unsafe { std::slice::from_raw_parts(out.pbData, out.cbData as usize).to_vec() };
        unsafe { LocalFree(out.pbData as _); }
        Ok(v)
    }
    pub fn seal(d: &[u8]) -> Result<Vec<u8>, String> { call(d, true) }
    pub fn open(d: &[u8]) -> Result<Vec<u8>, String> { call(d, false) }
    pub fn method() -> &'static str { "DPAPI di Windows (chiave di macchina)" }
}
#[cfg(not(windows))]
mod sealing {
    use std::io::Write;
    fn dir() -> std::path::PathBuf {
        std::env::var("YW_KEYSTORE_DIR").map(std::path::PathBuf::from).unwrap_or_else(|_| "/var/lib/youworkforce".into())
    }
    /// Chiave di macchina: generata dal core al primo avvio, file 0600, mai da scrivere a mano.
    fn machine_key() -> Result<[u8; 32], String> {
        let p = dir().join("server-seal.key");
        if let Ok(b) = std::fs::read(&p) { if b.len() == 32 { let mut k = [0u8; 32]; k.copy_from_slice(&b); return Ok(k); } }
        std::fs::create_dir_all(dir()).map_err(|e| format!("keystore {}: {e}", dir().display()))?;
        #[cfg(unix)] { use std::os::unix::fs::PermissionsExt; let _ = std::fs::set_permissions(dir(), std::fs::Permissions::from_mode(0o700)); }
        let k = super::random_key();
        let mut o = std::fs::OpenOptions::new(); o.write(true).create_new(true);
        // file creato GIÀ con permessi 0600 (mai leggibile da altri, neanche per un istante)
        #[cfg(unix)] { use std::os::unix::fs::OpenOptionsExt; o.mode(0o600); }
        let mut f = o.open(&p).map_err(|e| format!("keystore {}: {e}", p.display()))?;
        f.write_all(&k).map_err(|e| e.to_string())?;
        Ok(k)
    }
    pub fn seal(d: &[u8]) -> Result<Vec<u8>, String> { super::seal_with(&super::cipher(&machine_key()?), d) }
    pub fn open(d: &[u8]) -> Result<Vec<u8>, String> { super::open_with(&super::cipher(&machine_key()?), d) }
    pub fn method() -> &'static str { "chiave di macchina del server (keystore locale protetto)" }
}
pub fn seal_server(d: &[u8]) -> Result<Vec<u8>, String> { sealing::seal(d) }
pub fn open_server(d: &[u8]) -> Result<Vec<u8>, String> { sealing::open(d) }
pub fn seal_method() -> &'static str { sealing::method() }

impl Secrets {
    /// Stato iniziale: nessuna chiave caricata (le carica `api::secrets_init` dal DB all'avvio).
    /// Se la vecchia YW_SECRET_KEY è ancora presente, serve SOLO a leggere i segreti v1/v2 da migrare.
    pub fn new() -> Self {
        let mut inner = Inner::default();
        if let Ok(s) = std::env::var("YW_SECRET_KEY") { if !s.is_empty() {
            inner.legacy_v1 = Some(cipher(&Sha256::digest(s.as_bytes())));
            let mut out = [0u8; 32];
            if argon2::Argon2::new(argon2::Algorithm::Argon2id, argon2::Version::V0x13,
                argon2::Params::new(19 * 1024, 2, 1, Some(32)).expect("parametri argon2"))
                .hash_password_into(s.as_bytes(), b"youworkforce/secrets/v2", &mut out).is_ok() {
                inner.legacy_v2 = Some(cipher(&out));
            }
        } }
        Secrets { inner: RwLock::new(inner) }
    }
    pub fn load_key(&self, key_id: i32, dek: &[u8], active: bool) {
        let mut g = self.inner.write().unwrap();
        g.keys.insert(key_id, cipher(dek));
        if active { g.active = Some(key_id); g.locked = false; }
    }
    pub fn forget_key(&self, key_id: i32) { self.inner.write().unwrap().keys.remove(&key_id); }
    pub fn set_locked(&self, v: bool) { self.inner.write().unwrap().locked = v; }
    pub fn locked(&self) -> bool { self.inner.read().unwrap().locked }
    pub fn enabled(&self) -> bool { let g = self.inner.read().unwrap(); g.active.is_some() && !g.locked }
    pub fn active_id(&self) -> Option<i32> { self.inner.read().unwrap().active }
    pub fn has_legacy(&self) -> bool { let g = self.inner.read().unwrap(); g.legacy_v1.is_some() || g.legacy_v2.is_some() }

    /// Cifra con la chiave attiva. Senza chiave attiva (bloccata) rifiuta: un segreto non si salva
    /// mai in chiaro.
    pub fn encrypt(&self, plain: &str) -> Result<String, String> {
        if plain.is_empty() { return Ok(String::new()); }
        let g = self.inner.read().unwrap();
        let (Some(kid), false) = (g.active, g.locked) else {
            return Err("cifratura dei segreti bloccata: sbloccala dalla scheda Sistema del superadmin".into()) };
        let c = g.keys.get(&kid).ok_or("chiave attiva non caricata")?;
        let blob = seal_with(c, plain.as_bytes())?;
        Ok(format!("enc:v3:{kid}:{}:{}", hex::encode(&blob[..12]), hex::encode(&blob[12..])))
    }

    /// Decifra qualunque formato noto. Valori non decifrabili (chiave mancante) restano come sono.
    pub fn decrypt(&self, stored: &str) -> String {
        let g = self.inner.read().unwrap();
        let (c, rest) = if let Some(r) = stored.strip_prefix("enc:v3:") {
            let mut p = r.splitn(2, ':');
            let (Some(kid), Some(rest)) = (p.next(), p.next()) else { return stored.to_string() };
            (kid.parse::<i32>().ok().and_then(|k| g.keys.get(&k)), rest)
        } else if let Some(r) = stored.strip_prefix("enc:v2:") { (g.legacy_v2.as_ref(), r) }
        else if let Some(r) = stored.strip_prefix("enc:v1:") { (g.legacy_v1.as_ref(), r) }
        else { return stored.to_string() };
        let Some(c) = c else { return stored.to_string() };
        let mut parts = rest.splitn(2, ':');
        let (Some(nh), Some(ch)) = (parts.next(), parts.next()) else { return stored.to_string() };
        let (Ok(nonce), Ok(ct)) = (hex::decode(nh), hex::decode(ch)) else { return stored.to_string() };
        if nonce.len() != 12 { return stored.to_string(); }
        match c.decrypt(Nonce::from_slice(&nonce), ct.as_ref()) {
            Ok(pt) => String::from_utf8_lossy(&pt).to_string(),
            Err(_) => stored.to_string(),
        }
    }
}

// =============================================================================================
// Inventario UNICO delle colonne cifrate (bug 01/12/2026: la rotazione conosceva solo alcune
// colonne; la chiave VAPID, il segreto del client Autentika e l'id_token delle sessioni restavano
// con la chiave vecchia, che la pulizia eliminava dopo 5 minuti: segreti persi per sempre).
// Lo usano TUTTI e tre i punti che devono conoscere i segreti:
//  - `crypto_migrate` (main.rs): ricifra con la chiave attiva;
//  - `secrets_sync` (superadmin.rs): una chiave vecchia si elimina solo se nessuna colonna la usa;
//  - `super_secrets_reset` (superadmin.rs): con la chiave persa svuota i segreti illeggibili.
// Ogni nuova `secrets.encrypt(` che scrive in una colonna DEVE avere la colonna qui:
// lo controlla qa/secret-columns-check.sh (marcatore `// segreto: app.<tabella>.<colonna>`).
// L'SQL di manutenzione si costruisce SOLO da queste costanti (identificatori [a-z_], test sotto),
// mai da dati dell'utente. Sono query di sistema su tutte le righe di tutte le aziende.
// =============================================================================================

/// Cosa fare di un segreto illeggibile quando la chiave è persa (azzeramento).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OnLost {
    /// colonna NOT NULL: si svuota ('') e va reinserita dal superadmin
    Empty,
    /// si mette a NULL
    Null,
    /// a NULL insieme ad altre colonne della stessa riga (assegnazioni costanti)
    NullWith(&'static str),
    /// si elimina la riga
    DeleteRow,
    /// coppia VAPID: si elimina (al prossimo uso se ne genera una nuova) e si eliminano le iscrizioni
    /// push dei telefoni, fatte con la vecchia chiave pubblica (le app si riscrivono da sole)
    VapidReset,
}

/// Una colonna che contiene segreti cifrati (`enc:v3:<key_id>:…`).
#[derive(Clone, Copy, Debug)]
pub struct SecretColumn {
    pub table: &'static str,
    /// chiave primaria (per il confronto-e-scambio riga per riga) e il suo tipo SQL
    pub pk: &'static str,
    pub pk_type: &'static str,
    pub col: &'static str,
    /// true: un valore NON `enc:` è un segreto in chiaro di una versione vecchia, da cifrare.
    /// false: si toccano solo i valori `enc:` (es. i canali di consegna hanno anche valori non segreti)
    pub plain_legacy: bool,
    pub on_lost: OnLost,
    /// testo per il registro attività
    pub label: &'static str,
}

pub const SECRET_COLUMNS: &[SecretColumn] = &[
    SecretColumn { table: "ai_connections", pk: "tenant_id", pk_type: "uuid", col: "api_key", plain_legacy: true, on_lost: OnLost::Empty, label: "chiave del fornitore AI" },
    SecretColumn { table: "superadmins", pk: "id", pk_type: "uuid", col: "totp_secret", plain_legacy: false,
        on_lost: OnLost::NullWith("totp_enabled_at=NULL, totp_last_step=NULL"), label: "MFA del superadmin" },
    SecretColumn { table: "superadmins", pk: "id", pk_type: "uuid", col: "totp_pending", plain_legacy: false, on_lost: OnLost::Null, label: "MFA del superadmin in attivazione" },
    SecretColumn { table: "delivery_channels", pk: "key", pk_type: "text", col: "value", plain_legacy: false, on_lost: OnLost::DeleteRow, label: "segreto di un canale di consegna" },
    SecretColumn { table: "webpush_vapid", pk: "id", pk_type: "smallint", col: "private_enc", plain_legacy: false, on_lost: OnLost::VapidReset, label: "chiave VAPID delle notifiche push" },
    SecretColumn { table: "auth_providers", pk: "tenant_id", pk_type: "uuid", col: "client_secret", plain_legacy: false, on_lost: OnLost::Empty, label: "segreto del client Autentika" },
    SecretColumn { table: "sessions", pk: "token", pk_type: "text", col: "auth_id_token", plain_legacy: false, on_lost: OnLost::Null, label: "id_token di Autentika delle sessioni" },
];

impl SecretColumn {
    /// Righe da ricifrare: tutto ciò che non è già con la chiave attiva ($1 = 'enc:v3:<attiva>:%').
    pub fn select_to_migrate_sql(&self) -> String {
        let (t, c, pk) = (self.table, self.col, self.pk);
        let what = if self.plain_legacy { format!("{c}<>''") } else { format!("{c} LIKE 'enc:%'") };
        format!("SELECT {pk}::text AS k, {c} AS v FROM app.{t} WHERE {c} IS NOT NULL AND {what} AND {c} NOT LIKE $1")
    }
    /// Confronto-e-scambio: si scrive solo se il valore è ancora quello letto ($1 pk, $2 nuovo, $3 vecchio).
    pub fn update_cas_sql(&self) -> String {
        let (t, c, pk, ty) = (self.table, self.col, self.pk, self.pk_type);
        format!("UPDATE app.{t} SET {c}=$2 WHERE {pk}=$1::{ty} AND {c}=$3")
    }
    /// Condizione «la chiave k.key_id è ancora usata da questa colonna» (per la pulizia).
    pub fn key_in_use_sql(&self) -> String {
        let (t, c) = (self.table, self.col);
        format!("EXISTS (SELECT 1 FROM app.{t} x WHERE x.{c} LIKE 'enc:v3:'||k.key_id||':%')")
    }
    /// Azzeramento: cosa fare dei valori v3 illeggibili (chiave persa).
    pub fn clear_lost_sql(&self) -> String {
        let (t, c) = (self.table, self.col);
        let w = format!("WHERE {c} LIKE 'enc:v3:%'");
        match self.on_lost {
            OnLost::Empty => format!("UPDATE app.{t} SET {c}='' {w}"),
            OnLost::Null => format!("UPDATE app.{t} SET {c}=NULL {w}"),
            OnLost::NullWith(extra) => format!("UPDATE app.{t} SET {c}=NULL, {extra} {w}"),
            OnLost::DeleteRow | OnLost::VapidReset => format!("DELETE FROM app.{t} {w}"),
        }
    }
}

/// `enc:v3:<key_id>:…` -> key_id (None per gli altri formati).
pub fn key_id_of(stored: &str) -> Option<i32> {
    stored.strip_prefix("enc:v3:")?.split(':').next()?.parse().ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn secret_columns_inventory_is_safe() {
        let ident = |s: &str| !s.is_empty() && s.chars().all(|c| c.is_ascii_lowercase() || c == '_');
        let mut seen = std::collections::HashSet::new();
        for c in SECRET_COLUMNS {
            assert!(ident(c.table) && ident(c.col) && ident(c.pk) && ident(c.pk_type), "identificatori solo [a-z_]: {c:?}");
            if let OnLost::NullWith(x) = c.on_lost { assert!(x.chars().all(|ch| ch.is_ascii_alphabetic() || "_=, ".contains(ch)) && x.contains("=NULL"), "{x}"); }
            assert!(seen.insert((c.table, c.col)), "colonna ripetuta: {}.{}", c.table, c.col);
            for sql in [c.select_to_migrate_sql(), c.update_cas_sql(), c.key_in_use_sql(), c.clear_lost_sql()] {
                assert!(sql.contains(&format!("app.{}", c.table)), "{sql}");
            }
        }
        // le colonne del bug 01/12: devono esserci
        for (t, col) in [("webpush_vapid", "private_enc"), ("auth_providers", "client_secret"), ("sessions", "auth_id_token")] {
            assert!(SECRET_COLUMNS.iter().any(|c| c.table == t && c.col == col), "{t}.{col} manca dall'inventario");
        }
    }
    #[test]
    fn key_id_parse() {
        assert_eq!(key_id_of("enc:v3:27:aa:bb"), Some(27));
        assert_eq!(key_id_of("enc:v2:aa:bb"), None);
        assert_eq!(key_id_of("chiaro"), None);
    }
    #[test]
    fn roundtrip_v3_and_lock() {
        let s = Secrets::new();
        assert!(s.encrypt("x").is_err(), "senza chiave non si cifra");
        s.load_key(1, &random_key(), true);
        let e = s.encrypt("sk-segreto").unwrap();
        assert!(e.starts_with("enc:v3:1:"));
        assert_eq!(s.decrypt(&e), "sk-segreto");
        s.set_locked(true);
        assert!(s.encrypt("y").is_err());
    }
    #[test]
    fn recovery_wrap() {
        let dek = random_key();
        let (salt, w) = wrap_recovery(&dek, "passphrase-lunga-1").unwrap();
        assert_eq!(unwrap_recovery(&salt, &w, "passphrase-lunga-1").unwrap(), dek.to_vec());
        assert!(unwrap_recovery(&salt, &w, "sbagliata-123456").is_err());
    }
    #[test]
    fn server_seal_roundtrip() {
        let d = random_key();
        let s = seal_server(&d).unwrap();
        assert_eq!(open_server(&s).unwrap(), d.to_vec());
    }
}
