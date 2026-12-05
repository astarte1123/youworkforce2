//! App dell'operaio M4 — squadre sul campo: come lavorano (modalità dell'azienda), chi guida la squadra
//! e chi può registrare arrivo, avvio e chiusura di un intervento di squadra.
//! Spec: docs/superpowers/specs/2026-12-05-app-operaio-m4-design.md · doc: docs/app-operaio.md (M4).
//!
//! - Modalità (`campo.modo_squadre`): «Come oggi» (predefinito, nulla cambia), «Un telefono per
//!   squadra» (arrivo, avvio e chiusura solo di chi guida), «Ognuno il suo telefono» (avvio e chiusura
//!   solo di chi guida; l'arrivo è la presenza di ognuno). Vale solo per gli interventi assegnati a una
//!   squadra (`assigned_group` non nullo, `assigned_user` nullo).
//! - Chi guida (calcolato, mai salvato): il caposquadra se non è assente a quell'ora, altrimenti il vice
//!   se non assente, altrimenti nessuno = chiunque della squadra (la squadra non si blocca). Le assenze si
//!   leggono all'ora dell'azione; il ruolo com'è adesso. Chi è disattivato o anonimizzato non guida.
//! - Il pianificatore (sedi permesse) può sempre tutto, come prima.

use axum::http::StatusCode;
use chrono::{DateTime, Utc};
use sqlx::Row;
use uuid::Uuid;
use crate::state::{AppState, Session};
use crate::api::err;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum TeamMode { ComeOggi, TelefonoSquadra, Ognuno }

impl TeamMode {
    pub(crate) fn from_code(v: &str) -> TeamMode {
        match v { "telefono_squadra" => TeamMode::TelefonoSquadra, "ognuno" => TeamMode::Ognuno, _ => TeamMode::ComeOggi }
    }
}

/// Modalità scelta dall'azienda (Parametri → Interventi → «Come lavorano le squadre»).
pub(crate) async fn team_mode(st: &AppState, tid: Uuid) -> TeamMode {
    TeamMode::from_code(&crate::settings::tenant_text(st, tid, "campo.modo_squadre").await)
}

/// Chi guida la squadra all'istante `at`: (id, nome, ruolo). None = nessuno, guida chiunque della squadra.
async fn lead_row(st: &AppState, tid: Uuid, gid: Uuid, at: DateTime<Utc>) -> Option<(Uuid, String, String)> {
    let r = sqlx::query("SELECT m.user_id, COALESCE(u.full_name, u.email) AS name, m.role
         FROM app.user_group_members m JOIN app.users u ON u.id = m.user_id AND u.tenant_id = m.tenant_id
         WHERE m.tenant_id = $1 AND m.group_id = $2 AND m.role IN ('caposquadra','vice')
           AND u.disabled_at IS NULL AND u.anonymized_at IS NULL
           AND NOT EXISTS (SELECT 1 FROM app.worker_absences w
                 WHERE w.tenant_id = $1 AND w.user_id = m.user_id AND w.starts_at <= $3 AND w.ends_at > $3)
         ORDER BY (m.role = 'caposquadra') DESC LIMIT 1")
        .bind(tid).bind(gid).bind(at).fetch_optional(&st.owner_pool).await;
    match r {
        Ok(r) => r.map(|r| (r.get("user_id"), r.get("name"), r.get("role"))),
        Err(e) => { tracing::warn!(tenant=%tid, group=%gid, "chi guida la squadra non letto: {e}"); None }
    }
}

/// Id e nome di chi guida la squadra all'istante `at` (None = chiunque della squadra).
pub(crate) async fn leader_of(st: &AppState, tid: Uuid, gid: Uuid, at: DateTime<Utc>) -> Option<(Uuid, String)> {
    lead_row(st, tid, gid, at).await.map(|(id, name, _)| (id, name))
}

/// La squadra dell'intervento, se è un intervento di squadra (assegnato a un gruppo e a nessuna persona).
pub(crate) async fn team_order(st: &AppState, tid: Uuid, oid: Uuid) -> Option<Uuid> {
    sqlx::query_scalar::<_, Option<Uuid>>("SELECT assigned_group FROM app.work_orders WHERE id=$1 AND tenant_id=$2 AND assigned_user IS NULL")
        .bind(oid).bind(tid).fetch_optional(&st.owner_pool).await.ok().flatten().flatten()
}

/// Può chi chiama registrare avvio e chiusura (e in «Un telefono per squadra» anche l'arrivo) di questo
/// intervento all'istante `at`? Sì per: interventi di una persona, modalità «Come oggi», pianificatore,
/// chi guida, chiunque se nessuno guida. Altrimenti 403 con il nome di chi guida.
/// Chi chiama controlla prima `order_edit_allowed` (membro della squadra o assegnatario).
pub(crate) async fn may_lead(st: &AppState, s: &Session, oid: Uuid, at: DateTime<Utc>) -> Result<(), (StatusCode, String)> {
    let mode = team_mode(st, s.tenant_id.unwrap()).await;
    may_lead_in(st, s, oid, at, mode).await
}

/// Come `may_lead`, con la modalità già letta da chi chiama.
pub(crate) async fn may_lead_in(st: &AppState, s: &Session, oid: Uuid, at: DateTime<Utc>, mode: TeamMode) -> Result<(), (StatusCode, String)> {
    let tid = s.tenant_id.unwrap();
    if mode == TeamMode::ComeOggi { return Ok(()); }
    let gid = match team_order(st, tid, oid).await { Some(g) => g, None => return Ok(()) };
    if crate::field::planner_on_order(st, s, oid).await.is_ok() { return Ok(()); }
    match lead_row(st, tid, gid, at).await {
        None => Ok(()),
        Some((uid, _, _)) if uid == s.user_id => Ok(()),
        Some((_, name, role)) => Err(err(StatusCode::FORBIDDEN, &refusal(mode, &role, &name))),
    }
}

// ---- Azioni dalla coda del telefono (uso senza rete) ----
// L'app mette in coda arrivo, avvio, chiusura, rapporto, foto e segnalazioni con una chiave d'azione
// (`client_key`, unica per persona) e l'ora del telefono (`at`), e le rimanda quando torna la rete.
// Il server ricorda per 7 giorni l'esito delle azioni applicate (`app.client_actions`): un invio
// ripetuto riceve lo stesso esito senza rifare nulla. I rifiuti non si ricordano: un nuovo invio
// li rivaluta.

/// Ora dell'azione: quella del telefono se plausibile (al più 2 minuti nel futuro, al più 24 ore fa,
/// rispetto all'ora di dominio `now`), altrimenti `now`. Il `bool` dice se il server l'ha corretta.
pub(crate) fn action_time(now: DateTime<Utc>, at: Option<DateTime<Utc>>) -> (DateTime<Utc>, bool) {
    match at {
        None => (now, false),
        Some(a) if a <= now + chrono::Duration::minutes(2) && a >= now - chrono::Duration::hours(24) => (a, false),
        Some(_) => (now, true),
    }
}

/// M4: una transizione dalla coda è «già fatta» se l'intervento è già nello stato richiesto o più
/// avanti sulla strada assegnato → in corso → completato (due telefoni che avviano e chiudono lo stesso
/// intervento senza rete: il secondo non riceve un errore).
pub(crate) fn already_done(cur: &str, to: &str) -> bool {
    let rank = |x: &str| match x { "assegnato" => Some(1), "in_corso" => Some(2), "completato" => Some(3), _ => None };
    cur == to || matches!((rank(cur), rank(to)), (Some(c), Some(t)) if t >= 2 && c > t)
}

/// Chiave d'azione valida (da 1 a 200 caratteri) o nessuna; controllata prima di toccare il database.
pub(crate) fn action_key(k: Option<&str>) -> Result<Option<&str>, (StatusCode, String)> {
    match k {
        None => Ok(None),
        Some(x) if (1..=200).contains(&x.chars().count()) => Ok(Some(x)),
        Some(_) => Err(err(StatusCode::BAD_REQUEST, "Azione dal telefono non riconoscibile: il suo codice deve avere da 1 a 200 caratteri")),
    }
}

/// Ora dell'azione passata in query (`at`, foto): assente = nessuna; illeggibile = 400.
pub(crate) fn query_at(q: &std::collections::HashMap<String, String>) -> Result<Option<DateTime<Utc>>, (StatusCode, String)> {
    match q.get("at").map(|x| x.trim()).filter(|x| !x.is_empty()) {
        None => Ok(None),
        Some(x) => DateTime::parse_from_rfc3339(x).map(|t| Some(t.with_timezone(&Utc)))
            .map_err(|_| err(StatusCode::BAD_REQUEST, "Ora dell'azione illeggibile")),
    }
}

/// Esito già dato a questa azione (stessa persona, stessa chiave), se c'è.
pub(crate) async fn idem_get(st: &AppState, tid: Uuid, uid: Uuid, key: &str) -> Result<Option<serde_json::Value>, (StatusCode, String)> {
    sqlx::query_scalar("SELECT result FROM app.client_actions WHERE tenant_id=$1 AND user_id=$2 AND client_key=$3")
        .bind(tid).bind(uid).bind(key).fetch_optional(&st.owner_pool).await.map_err(crate::api::ise)
}

/// Esito già dato a questa azione di chi chiama (chiave presente e già vista), se c'è. Si chiede subito
/// dopo l'autenticazione, prima dei controlli su intervento e permessi: l'azione è già stata applicata e
/// autorizzata al primo invio; un invio ripetuto (risposta persa per la rete) riceve lo stesso esito anche se
/// nel frattempo l'intervento è passato ad altri. L'esito è solo di chi chiama (azienda e persona).
/// Via veloce: la garanzia di «una volta sola» è `Idem::claim`, nella transazione dell'effetto.
pub(crate) async fn replay(st: &AppState, s: &Session, key: Option<&str>) -> Result<Option<serde_json::Value>, (StatusCode, String)> {
    match (key, s.tenant_id) {
        (Some(k), Some(tid)) => idem_get(st, tid, s.user_id, k).await,
        _ => Ok(None),
    }
}

type Tx<'c> = sqlx::Transaction<'c, sqlx::Postgres>;

/// Chiave d'azione e ora corretta di un'azione dal telefono, legate alla transazione dell'effetto.
/// Uso: `claim` all'inizio della transazione (prima dell'effetto), `store` dopo l'effetto e prima del
/// commit. La riga in `app.client_actions` nasce e si conferma con l'effetto (stessa transazione, con
/// l'azienda impostata: RLS): due invii contemporanei con la stessa chiave si mettono in fila sulla chiave
/// primaria, il secondo vede la riga dell'altro e non rifà nulla; un rifiuto o un errore annullano anche
/// la chiave (un nuovo invio rivaluta).
pub(crate) struct Idem<'a> { pub key: Option<&'a str>, pub corrected: bool }

impl<'a> Idem<'a> {
    pub(crate) fn new(key: Option<&'a str>, corrected: bool) -> Self { Idem { key, corrected } }
    /// Nessuna chiave: azione normale (console, app di oggi).
    pub(crate) fn none() -> Self { Idem { key: None, corrected: false } }
    pub(crate) fn queued(&self) -> bool { self.key.is_some() }

    /// Prende la chiave dentro la transazione. `false` = un altro invio con la stessa chiave l'ha già
    /// applicata (attesa sul suo commit): annullare la transazione e rispondere con `stored`.
    pub(crate) async fn claim(&self, tx: &mut Tx<'_>, tid: Uuid, uid: Uuid) -> Result<bool, (StatusCode, String)> {
        let Some(k) = self.key else { return Ok(true) };
        let r: Option<i32> = sqlx::query_scalar("INSERT INTO app.client_actions(tenant_id,user_id,client_key,result) VALUES($1,$2,$3,'{}'::jsonb)
                 ON CONFLICT DO NOTHING RETURNING 1")
            .bind(tid).bind(uid).bind(k).fetch_optional(&mut **tx).await.map_err(crate::api::ise)?;
        Ok(r.is_some())
    }

    /// Risposta finale dell'azione riuscita: segna l'ora corretta dal server e, con una chiave, la
    /// salva sulla riga presa da `claim` (stessa transazione).
    pub(crate) async fn store(&self, tx: &mut Tx<'_>, tid: Uuid, uid: Uuid, mut out: serde_json::Value) -> Result<serde_json::Value, (StatusCode, String)> {
        if self.corrected { out["time_corrected"] = serde_json::Value::Bool(true); }
        if let Some(k) = self.key {
            sqlx::query("UPDATE app.client_actions SET result=$4 WHERE tenant_id=$1 AND user_id=$2 AND client_key=$3")
                .bind(tid).bind(uid).bind(k).bind(&out).execute(&mut **tx).await.map_err(crate::api::ise)?;
        }
        Ok(out)
    }

    /// Esito dell'altro invio con la stessa chiave (dopo un `claim` perso).
    pub(crate) async fn stored(&self, st: &AppState, tid: Uuid, uid: Uuid) -> Result<serde_json::Value, (StatusCode, String)> {
        let k = self.key.unwrap_or_default();
        idem_get(st, tid, uid, k).await?
            .ok_or_else(|| err(StatusCode::CONFLICT, "Questa azione è già in invio: riprova tra poco"))
    }
}

/// Rifiuto in parole di un passo dell'operaio su un intervento nello stato `cur` (azione «non applicata»).
pub(crate) fn state_refusal(cur: &str) -> (StatusCode, String) {
    match cur {
        "annullato" => err(StatusCode::CONFLICT, "L'intervento è stato annullato dal pianificatore: azione non applicata"),
        "completato" => err(StatusCode::CONFLICT, "L'intervento è già stato chiuso: azione non applicata"),
        _ => err(StatusCode::CONFLICT, "L'intervento non è nello stato giusto per questo passo: azione non applicata"),
    }
}

/// Pulizia: esiti delle azioni dal telefono più vecchi di 7 giorni, azienda per azienda
/// (chiamata dal ciclo di `field_changes::push_loop`).
pub(crate) async fn purge(st: &AppState) {
    let tenants: Vec<Uuid> = sqlx::query_scalar("SELECT DISTINCT tenant_id FROM app.client_actions")
        .fetch_all(&st.owner_pool).await.unwrap_or_default();
    for tid in tenants {
        if let Err(e) = sqlx::query("DELETE FROM app.client_actions WHERE tenant_id=$1 AND at < now() - interval '7 days'")
            .bind(tid).execute(&st.owner_pool).await {
            tracing::warn!(tenant=%tid, "pulizia delle azioni dal telefono non riuscita: {e}");
        }
    }
}

/// Messaggio di rifiuto in parole, con chi guida.
fn refusal(mode: TeamMode, role: &str, name: &str) -> String {
    match (mode, role == "vice") {
        (TeamMode::TelefonoSquadra, false) => format!("Arrivo, avvio e chiusura di questo intervento li registra il caposquadra, {name}, dal suo telefono"),
        (TeamMode::TelefonoSquadra, true) => format!("Arrivo, avvio e chiusura di questo intervento li registra oggi il vice caposquadra, {name}, dal suo telefono"),
        (_, false) => format!("Avvio e chiusura di questo intervento li registra il caposquadra, {name}"),
        (_, true) => format!("Avvio e chiusura di questo intervento li registra oggi il vice caposquadra, {name}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn mode_codes() {
        assert_eq!(TeamMode::from_code("telefono_squadra"), TeamMode::TelefonoSquadra);
        assert_eq!(TeamMode::from_code("ognuno"), TeamMode::Ognuno);
        assert_eq!(TeamMode::from_code("come_oggi"), TeamMode::ComeOggi);
        assert_eq!(TeamMode::from_code(""), TeamMode::ComeOggi, "valore assente: come oggi");
    }
    #[test]
    fn ora_azione() {
        let now = Utc::now();
        let h = chrono::Duration::hours(1);
        assert_eq!(action_time(now, Some(now - h)), (now - h, false), "un'ora fa: vale l'ora del telefono");
        let s90 = chrono::Duration::seconds(90);
        assert_eq!(action_time(now, Some(now + s90)), (now + s90, false), "90 s avanti: dentro la tolleranza");
        assert_eq!(action_time(now, Some(now + chrono::Duration::minutes(5))), (now, true), "5 min nel futuro: ora del server");
        assert_eq!(action_time(now, Some(now - chrono::Duration::hours(25))), (now, true), "25 ore fa: ora del server");
        assert_eq!(action_time(now, None), (now, false), "nessuna ora: ora del server, non corretta");
    }
    #[test]
    fn gia_fatto() {
        assert!(already_done("in_corso", "in_corso") && already_done("completato", "completato"));
        assert!(already_done("completato", "in_corso"), "avvio dopo la chiusura di un collega: già fatto");
        assert!(!already_done("assegnato", "in_corso") && !already_done("annullato", "completato"));
        assert!(!already_done("in_corso", "assegnato"), "assegnare non è un passo dell'operaio");
    }
    #[test]
    fn chiave_azione() {
        assert_eq!(action_key(None).unwrap(), None);
        assert_eq!(action_key(Some("k1")).unwrap(), Some("k1"));
        assert!(action_key(Some("")).is_err(), "chiave vuota");
        assert!(action_key(Some(&"è".repeat(200))).is_ok(), "200 caratteri (non byte)");
        assert!(action_key(Some(&"k".repeat(201))).is_err(), "oltre 200 caratteri");
    }
    #[test]
    fn refusal_names_the_leader() {
        let m = refusal(TeamMode::TelefonoSquadra, "caposquadra", "Marco Bianchi");
        assert!(m.contains("Marco Bianchi") && m.contains("Arrivo"));
        assert!(refusal(TeamMode::Ognuno, "vice", "Luca Ferri").contains("vice caposquadra, Luca Ferri"));
        assert!(!refusal(TeamMode::Ognuno, "caposquadra", "X").contains("Arrivo"), "in «ognuno» l'arrivo è libero");
    }
}
