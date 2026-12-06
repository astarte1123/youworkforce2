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

use axum::{extract::{State, Path}, http::{HeaderMap, StatusCode}, Json};
use chrono::{DateTime, Utc};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;
use crate::state::{AppState, Session};
use crate::api::{err, R, require_tenant, require_module};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum TeamMode { ComeOggi, TelefonoSquadra, Ognuno }

impl TeamMode {
    pub(crate) fn from_code(v: &str) -> TeamMode {
        match v { "telefono_squadra" => TeamMode::TelefonoSquadra, "ognuno" => TeamMode::Ognuno, _ => TeamMode::ComeOggi }
    }
}

impl TeamMode {
    /// Codice della modalità per l'app (`GET /api/my/day`, campo `team_mode`).
    pub(crate) fn code(self) -> &'static str {
        match self { TeamMode::ComeOggi => "come_oggi", TeamMode::TelefonoSquadra => "telefono_squadra", TeamMode::Ognuno => "ognuno" }
    }
}

/// Modalità scelta dall'azienda (Parametri → Interventi → «Come lavorano le squadre»).
pub(crate) async fn team_mode(st: &AppState, tid: Uuid) -> TeamMode {
    TeamMode::from_code(&crate::settings::tenant_text(st, tid, "campo.modo_squadre").await)
}

/// Chi guida la squadra all'istante `at`: (id, nome, ruolo). None = nessuno, guida chiunque della squadra.
/// I ruoli contano solo nei gruppi di tipo «squadra»: un gruppo diventato reparto, zona… non ha chi guida.
pub(crate) async fn lead_row(st: &AppState, tid: Uuid, gid: Uuid, at: DateTime<Utc>) -> Option<(Uuid, String, String)> {
    let r = sqlx::query("SELECT m.user_id, COALESCE(u.full_name, u.email) AS name, m.role
         FROM app.user_group_members m JOIN app.users u ON u.id = m.user_id AND u.tenant_id = m.tenant_id
         JOIN app.user_groups g ON g.id = m.group_id AND g.tenant_id = m.tenant_id AND g.kind = 'squadra'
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

// ---- Presenze a tratti sugli interventi di squadra (M4) ----
// Una riga di `app.work_order_presence` per tratto (entrata → uscita; chi esce e rientra ne ha più d'uno,
// le pause non contano). In «Ognuno il suo telefono» ognuno segna la sua («Sono arrivato» / «Vado via»);
// in «Un telefono per squadra» le segna chi guida per tutti («Chi c'è oggi»); il pianificatore le corregge
// sempre. Alla chiusura dell'intervento i tratti aperti si chiudono all'ora di chiusura (ogni modalità).
// I tratti chiusi di un intervento di squadra completato sono le ore di ognuno in `app.work_hours`.

/// Apre un tratto di `uid` dall'istante `at` se la persona non ne ha uno aperto né uno che finisce dopo
/// `at` (nessuna sovrapposizione). `true` = aperto. Usato da arrivo (Ognuno) e avvio di chi guida.
/// Aperto il tratto, la persona lascia gli altri interventi (`leave_other_orders`).
///
/// Arrivo rimasto in coda e arrivato tardi (decisione PO 06/12): una persona è in un posto alla volta anche
/// all'indietro. Se a `at` era già su un altro intervento (tratto chiuso che copre `at`, segnato da chi guida o
/// dall'ufficio), il tratto parte da quando l'ha lasciato; se dopo `at` comincia un suo tratto su un altro
/// intervento, il nuovo tratto finisce lì (nasce già chiuso).
pub(crate) async fn open_presence(tx: &mut Tx<'_>, tid: Uuid, oid: Uuid, uid: Uuid, at: DateTime<Utc>, by: Uuid) -> Result<bool, (StatusCode, String)> {
    let (start, until) = fit_presence(tx, tid, oid, uid, at).await?;
    let r = sqlx::query("INSERT INTO app.work_order_presence(tenant_id,work_order_id,user_id,in_at,out_at,set_by)
             SELECT $1,$2,$3,$4,$6,$5 WHERE NOT EXISTS (SELECT 1 FROM app.work_order_presence
                 WHERE work_order_id=$2 AND user_id=$3 AND (out_at IS NULL OR out_at > $4))")
        .bind(tid).bind(oid).bind(uid).bind(start).bind(by).bind(until).execute(&mut **tx).await.map_err(crate::api::ise)?;
    let opened = r.rows_affected() > 0;
    if opened { leave_other_orders(tx, tid, oid, uid, start).await?; }
    Ok(opened)
}

/// Dove sta un tratto che comincia a `at` senza sovrapporsi ai tratti della persona su altri interventi:
/// (inizio, fine se nasce già chiuso). Vedi `open_presence`.
pub(crate) async fn fit_presence(tx: &mut Tx<'_>, tid: Uuid, oid: Uuid, uid: Uuid, at: DateTime<Utc>) -> Result<(DateTime<Utc>, Option<DateTime<Utc>>), (StatusCode, String)> {
    let mut start = at;
    // tratti chiusi altrove che coprono l'inizio: si salta alla loro fine (più tratti in fila: al più pochi giri)
    for _ in 0..8 {
        let end: Option<DateTime<Utc>> = sqlx::query_scalar("SELECT max(out_at) FROM app.work_order_presence
                 WHERE tenant_id=$1 AND user_id=$2 AND work_order_id<>$3 AND in_at <= $4 AND out_at > $4")
            .bind(tid).bind(uid).bind(oid).bind(start).fetch_one(&mut **tx).await.map_err(crate::api::ise)?;
        match end { Some(e) => start = e, None => break }
    }
    let until: Option<DateTime<Utc>> = sqlx::query_scalar("SELECT min(in_at) FROM app.work_order_presence
             WHERE tenant_id=$1 AND user_id=$2 AND work_order_id<>$3 AND in_at > $4")
        .bind(tid).bind(uid).bind(oid).bind(start).fetch_one(&mut **tx).await.map_err(crate::api::ise)?;
    Ok((start, until))
}

/// Una persona è in un posto alla volta (revisione finale M4, F2): quando le si apre un tratto su `oid` da
/// `at`, i suoi tratti ancora aperti su ALTRI interventi dell'azienda, cominciati entro `at`, finiscono a `at`.
/// Così le ore non contano due volte (es. «Sono arrivato» sul secondo intervento mentre il primo è ancora
/// aperto e lo chiuderà più tardi qualcun altro). Un tratto aperto altrove cominciato DOPO `at` resta com'è:
/// un arrivo vecchio arrivato in ritardo dalla coda non cancella un tratto vero più recente.
pub(crate) async fn leave_other_orders(tx: &mut Tx<'_>, tid: Uuid, oid: Uuid, uid: Uuid, at: DateTime<Utc>) -> Result<(), (StatusCode, String)> {
    sqlx::query("UPDATE app.work_order_presence SET out_at=GREATEST(in_at,$4), updated_at=now()
             WHERE tenant_id=$1 AND user_id=$3 AND work_order_id<>$2 AND out_at IS NULL AND in_at <= $4")
        .bind(tid).bind(oid).bind(uid).bind(at).execute(&mut **tx).await.map_err(crate::api::ise)?;
    Ok(())
}

/// Chiusura dell'intervento: chi è ancora presente esce all'ora di chiusura (mai prima della sua entrata) o,
/// se prima, all'inizio del suo tratto successivo su un altro intervento (F2: niente ore contate due volte).
pub(crate) async fn close_presences(tx: &mut Tx<'_>, tid: Uuid, oid: Uuid, at: DateTime<Utc>) -> Result<(), (StatusCode, String)> {
    sqlx::query("UPDATE app.work_order_presence p SET updated_at=now(), out_at=GREATEST(p.in_at, LEAST($3,
             (SELECT min(q.in_at) FROM app.work_order_presence q
               WHERE q.tenant_id=$1 AND q.user_id=p.user_id AND q.work_order_id<>p.work_order_id AND q.in_at >= p.in_at)))
         WHERE p.tenant_id=$1 AND p.work_order_id=$2 AND p.out_at IS NULL")
        .bind(tid).bind(oid).bind(at).execute(&mut **tx).await.map_err(crate::api::ise)?;
    Ok(())
}

/// La squadra dell'intervento per le presenze: 404 se non esiste nell'azienda, 409 se non è di squadra.
async fn presence_team(st: &AppState, tid: Uuid, oid: Uuid) -> Result<Uuid, (StatusCode, String)> {
    let r = sqlx::query("SELECT assigned_user, assigned_group FROM app.work_orders WHERE id=$1 AND tenant_id=$2")
        .bind(oid).bind(tid).fetch_optional(&st.owner_pool).await.map_err(crate::api::ise)?
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "intervento inesistente"))?;
    match (r.try_get::<Option<Uuid>,_>("assigned_user").ok().flatten(), r.try_get::<Option<Uuid>,_>("assigned_group").ok().flatten()) {
        (None, Some(g)) => Ok(g),
        _ => Err(err(StatusCode::CONFLICT, "Le presenze si segnano solo sugli interventi di una squadra")),
    }
}

fn hm(t: DateTime<Utc>, tz: chrono_tz::Tz) -> String { t.with_timezone(&tz).format("%H:%M").to_string() }

/// Corpo di `POST /api/orders/:id/presence`: la propria entrata («in») o uscita («out»).
#[derive(Deserialize)]
pub struct PresenceReq { pub action: String, #[serde(default)] pub at: Option<DateTime<Utc>>, #[serde(default)] pub client_key: Option<String> }

/// La propria presenza. «in»: solo membri attuali della squadra e solo con «Ognuno il suo telefono»; un
/// tratto alla volta, mai sovrapposto ai precedenti; il primo arrivo della squadra vale come arrivo
/// dell'intervento. «out»: chiude il tratto aperto (anche a chi nel frattempo è stato tolto dalla squadra).
pub async fn presence_post(State(st): State<AppState>, h: HeaderMap, Path(oid): Path<Uuid>, Json(b): Json<PresenceReq>) -> R {
    let s = require_tenant(&st, &h).await?;
    let key = action_key(b.client_key.as_deref())?;
    if let Some(v) = replay(&st, &s, key).await? { return Ok(Json(v)); } // azione già applicata = stesso esito
    let tid = s.tenant_id.unwrap();
    require_module(&st, tid, "interventi").await?;
    let inn = match b.action.as_str() { "in" => true, "out" => false,
        _ => return Err(err(StatusCode::BAD_REQUEST, "Presenza non riconosciuta: «in» per l'arrivo, «out» per l'uscita")) };
    let gid = presence_team(&st, tid, oid).await?;
    let member = crate::api::user_in_group(&st, s.user_id, gid).await;
    if inn {
        if !member { return Err(err(StatusCode::FORBIDDEN, "Puoi segnare la tua presenza solo sugli interventi della tua squadra")); }
        if team_mode(&st, tid).await != TeamMode::Ognuno {
            return Err(err(StatusCode::CONFLICT, "In questa azienda le presenze della squadra le segna chi guida: la propria presenza non si segna"));
        }
    }
    let (when, corrected) = action_time(st.clock.now(), b.at);
    let tz = crate::field::tenant_tz(&st, tid).await;
    let idem = Idem::new(key, corrected);
    let mut tx = crate::db::begin_tenant_by(&st.rt_pool, tid, s.user_id).await.map_err(crate::api::ise)?;
    if !idem.claim(&mut tx, tid, s.user_id).await? { let _ = tx.rollback().await; return Ok(Json(idem.stored(&st, tid, s.user_id).await?)); }
    // una scrittura di presenze alla volta per intervento (e con lo stato che non cambia sotto)
    let state: String = sqlx::query_scalar("SELECT state FROM app.work_orders WHERE id=$1 FOR UPDATE")
        .bind(oid).fetch_optional(&mut *tx).await.map_err(crate::api::ise)?
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "intervento inesistente"))?;
    let out = if inn {
        if !matches!(state.as_str(), "assegnato" | "in_corso") { let _ = tx.rollback().await; return Err(state_refusal(&state)); }
        let open: bool = sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM app.work_order_presence WHERE work_order_id=$1 AND user_id=$2 AND out_at IS NULL)")
            .bind(oid).bind(s.user_id).fetch_one(&mut *tx).await.map_err(crate::api::ise)?;
        if open { let _ = tx.rollback().await; return Err(err(StatusCode::CONFLICT, "Sei già segnato come presente su questo intervento: prima segna l'uscita")); }
        // arrivo arrivato tardi dalla coda: non dentro né sopra i tratti già segnati altrove (PO 06/12)
        let (start, until) = fit_presence(&mut tx, tid, oid, s.user_id, when).await?;
        // un tratto aperto da `start` si sovrappone a ogni tratto che finisce dopo `start`
        let overlap: bool = sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM app.work_order_presence WHERE work_order_id=$1 AND user_id=$2 AND out_at > $3)")
            .bind(oid).bind(s.user_id).bind(start).fetch_one(&mut *tx).await.map_err(crate::api::ise)?;
        if overlap { let _ = tx.rollback().await; return Err(err(StatusCode::CONFLICT, "L'entrata si sovrappone a una tua presenza già segnata su questo intervento")); }
        let id: Uuid = sqlx::query_scalar("INSERT INTO app.work_order_presence(tenant_id,work_order_id,user_id,in_at,out_at,set_by) VALUES($1,$2,$3,$4,$5,$3) RETURNING id")
            .bind(tid).bind(oid).bind(s.user_id).bind(start).bind(until).fetch_one(&mut *tx).await.map_err(crate::api::ise)?;
        let arrived: Option<DateTime<Utc>> = sqlx::query_scalar("UPDATE app.work_orders SET arrived_at=COALESCE(arrived_at,$2), updated_at=now() WHERE id=$1 RETURNING arrived_at")
            .bind(oid).bind(start).fetch_one(&mut *tx).await.map_err(crate::api::ise)?;
        leave_other_orders(&mut tx, tid, oid, s.user_id, start).await?; // F2: lascia gli altri interventi
        json!({"ok":true,"presence":{"id":id,"in_at":start.to_rfc3339(),"out_at":until.map(|t| t.to_rfc3339())},"arrived_at":arrived.map(|t| t.to_rfc3339())})
    } else {
        let open = sqlx::query("SELECT id, in_at FROM app.work_order_presence WHERE work_order_id=$1 AND user_id=$2 AND out_at IS NULL FOR UPDATE")
            .bind(oid).bind(s.user_id).fetch_optional(&mut *tx).await.map_err(crate::api::ise)?;
        match open {
            Some(r) => {
                let (id, in_at): (Uuid, DateTime<Utc>) = (r.get("id"), r.get("in_at"));
                if when < in_at {
                    let _ = tx.rollback().await;
                    return Err(err(StatusCode::BAD_REQUEST, &format!("L'uscita non può essere prima dell'entrata ({})", hm(in_at, tz))));
                }
                // l'uscita è un dato della persona: un tratto segnato o corretto da chi guida o dal pianificatore
                // resta «corretto da» chi l'ha scritto (set_by e corrected non cambiano)
                sqlx::query("UPDATE app.work_order_presence SET out_at=$2, set_by=CASE WHEN corrected THEN set_by ELSE $3 END, updated_at=now() WHERE id=$1")
                    .bind(id).bind(when).bind(s.user_id).execute(&mut *tx).await.map_err(crate::api::ise)?;
                json!({"ok":true,"presence":{"id":id,"in_at":in_at.to_rfc3339(),"out_at":when.to_rfc3339()}})
            }
            None if !member => { let _ = tx.rollback().await; return Err(err(StatusCode::FORBIDDEN, "Puoi segnare la tua presenza solo sugli interventi della tua squadra")); }
            None if state == "completato" => {
                // uscita fatta senza rete prima della chiusura e arrivata dopo: il tratto chiuso dalla chiusura
                // finisce invece all'ora dell'uscita, ma solo se è un tratto suo (mai uno segnato o corretto da chi
                // guida o dal pianificatore: quello resta com'è); altrimenti è già fatto
                let fixed: Option<Uuid> = sqlx::query_scalar("UPDATE app.work_order_presence p SET out_at=$3, set_by=$2, updated_at=now()
                         FROM app.work_orders o WHERE o.id=p.work_order_id AND p.work_order_id=$1 AND p.user_id=$2
                           AND p.out_at=o.completed_at AND p.in_at <= $3 AND $3 < p.out_at
                           AND NOT p.corrected AND (p.set_by IS NULL OR p.set_by=$2) RETURNING p.id")
                    .bind(oid).bind(s.user_id).bind(when).fetch_optional(&mut *tx).await.map_err(crate::api::ise)?;
                match fixed { Some(id) => json!({"ok":true,"presence":{"id":id,"out_at":when.to_rfc3339()}}), None => json!({"ok":true,"already":true}) }
            }
            None => { let _ = tx.rollback().await; return Err(err(StatusCode::CONFLICT, "Non risulti presente su questo intervento: non c'è un'uscita da segnare")); }
        }
    };
    let out = idem.store(&mut tx, tid, s.user_id, out).await?;
    tx.commit().await.map_err(crate::api::ise)?;
    crate::api::audit(&st, tid, &s.email, if inn { "presence_in" } else { "presence_out" },
        json!({"order":oid,"at":when.to_rfc3339(),"time_corrected":corrected})).await;
    Ok(Json(out))
}

/// Può chi chiama cambiare le presenze degli altri su questo intervento? Il pianificatore (sedi permesse)
/// sempre, tranne sugli interventi annullati; con «Come oggi» nessun altro (le presenze sono dell'ufficio:
/// revisione finale M4, F1); nelle altre modalità chi guida la squadra all'ora dell'azione `at` (o chiunque
/// della squadra se nessuno guida) finché l'intervento è aperto e, dopo la chiusura, fino alla fine del giorno
/// di chiusura: fuso dell'azienda, giorno di ADESSO dall'orologio di dominio (mai l'ora mandata dal telefono,
/// che sposterebbe la finestra fino a 24 ore). `Ok(true)` = è il pianificatore.
async fn presence_editor(st: &AppState, s: &Session, oid: Uuid, gid: Uuid, at: DateTime<Utc>,
    state: &str, completed_at: Option<DateTime<Utc>>) -> Result<bool, (StatusCode, String)> {
    let tid = s.tenant_id.unwrap();
    if state == "annullato" { return Err(state_refusal(state)); }
    if crate::field::planner_on_order(st, s, oid).await.is_ok() { return Ok(true); }
    if !crate::api::user_in_group(st, s.user_id, gid).await { return Err(err(StatusCode::FORBIDDEN, "non autorizzato su questo ordine")); }
    if team_mode(st, tid).await == TeamMode::ComeOggi {
        return Err(err(StatusCode::FORBIDDEN, "Con «Come oggi» le presenze le segna l'ufficio"));
    }
    if let Some((uid, name, _)) = lead_row(st, tid, gid, at).await {
        if uid != s.user_id { return Err(err(StatusCode::FORBIDDEN, &format!("Le presenze della squadra le segna chi guida, {name}"))); }
    }
    if state == "completato" {
        let tz = crate::field::tenant_tz(st, tid).await;
        let closed_day = completed_at.map(|t| t.with_timezone(&tz).date_naive());
        if closed_day != Some(st.clock.now().with_timezone(&tz).date_naive()) {
            return Err(err(StatusCode::FORBIDDEN, "Dopo il giorno di chiusura le presenze le corregge l'ufficio"));
        }
    }
    Ok(false)
}

/// Tratti di una persona in un `PUT`: ordinati, controllati. `closed` = intervento chiuso (ogni tratto ha
/// l'uscita). Regole: uscita non prima dell'entrata, niente orari nel futuro (tolleranza 2 minuti, come
/// l'ora del telefono), al più un tratto aperto e solo l'ultimo, tratti non sovrapposti.
pub(crate) fn check_intervals(now: DateTime<Utc>, ivs: &[PresenceIv], closed: bool) -> Result<Vec<(DateTime<Utc>, Option<DateTime<Utc>>)>, &'static str> {
    if ivs.len() > 48 { return Err("Troppe presenze per una persona su un intervento"); }
    let limit = now + chrono::Duration::minutes(2);
    let mut v: Vec<(DateTime<Utc>, Option<DateTime<Utc>>)> = ivs.iter().map(|i| (i.in_at, i.out_at)).collect();
    v.sort_by_key(|x| x.0);
    for (k, (i, o)) in v.iter().enumerate() {
        if *i > limit || o.is_some_and(|o| o > limit) { return Err("Orari nel futuro: entrata e uscita non possono essere dopo adesso"); }
        match o {
            Some(o) if o < i => return Err("L'uscita non può essere prima dell'entrata"),
            None if closed => return Err("L'intervento è chiuso: ogni presenza ha anche l'uscita"),
            None if k + 1 < v.len() => return Err("Due presenze della stessa persona si sovrappongono"),
            _ => {}
        }
        if k > 0 && v[k - 1].1.is_some_and(|po| *i < po) { return Err("Due presenze della stessa persona si sovrappongono"); }
    }
    Ok(v)
}

#[derive(Deserialize)]
pub struct PresenceIv { pub in_at: DateTime<Utc>, #[serde(default)] pub out_at: Option<DateTime<Utc>> }
#[derive(Deserialize)]
pub struct PresencePerson { pub user_id: Uuid, #[serde(default)] pub intervals: Vec<PresenceIv> }
/// Corpo di `PUT /api/orders/:id/presences`: sostituisce i tratti delle persone elencate (lista vuota = non c'era).
#[derive(Deserialize)]
pub struct PresencesPut { pub people: Vec<PresencePerson>, #[serde(default)] pub at: Option<DateTime<Utc>>, #[serde(default)] pub client_key: Option<String> }

fn ivs_json(v: &[(DateTime<Utc>, Option<DateTime<Utc>>)]) -> Value {
    json!(v.iter().map(|(i, o)| json!({"in_at":i.to_rfc3339(),"out_at":o.map(|o| o.to_rfc3339())})).collect::<Vec<_>>())
}

/// Presenze della squadra segnate o corrette da chi guida o dal pianificatore («Chi c'è oggi», correzioni).
/// I tratti rimasti uguali non si toccano; quelli nuovi di un altro sono marcati «corretti» da chi scrive.
/// Ogni cambio va nel registro attività (`presence_correct`) con prima e dopo.
pub async fn presences_put(State(st): State<AppState>, h: HeaderMap, Path(oid): Path<Uuid>, Json(b): Json<PresencesPut>) -> R {
    let s = require_tenant(&st, &h).await?;
    let key = action_key(b.client_key.as_deref())?;
    if let Some(v) = replay(&st, &s, key).await? { return Ok(Json(v)); }
    let tid = s.tenant_id.unwrap();
    require_module(&st, tid, "interventi").await?;
    if b.people.len() > 200 { return Err(err(StatusCode::BAD_REQUEST, "Troppe persone in una volta")); }
    let mut seen = std::collections::HashSet::new();
    if !b.people.iter().all(|p| seen.insert(p.user_id)) { return Err(err(StatusCode::BAD_REQUEST, "La stessa persona compare due volte")); }
    let gid = presence_team(&st, tid, oid).await?;
    let now = st.clock.now();
    let (when, corrected) = action_time(now, b.at);
    let idem = Idem::new(key, corrected);
    let mut tx = crate::db::begin_tenant_by(&st.rt_pool, tid, s.user_id).await.map_err(crate::api::ise)?;
    if !idem.claim(&mut tx, tid, s.user_id).await? { let _ = tx.rollback().await; return Ok(Json(idem.stored(&st, tid, s.user_id).await?)); }
    let r = sqlx::query("SELECT state, completed_at, COALESCE(scheduled_start, created_at) AS planned FROM app.work_orders WHERE id=$1 FOR UPDATE")
        .bind(oid).fetch_optional(&mut *tx).await.map_err(crate::api::ise)?
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "intervento inesistente"))?;
    let state: String = r.get("state");
    let planner = match presence_editor(&st, &s, oid, gid, when, &state, r.try_get("completed_at").ok().flatten()).await {
        Ok(p) => p, Err(e) => { let _ = tx.rollback().await; return Err(e); }
    };
    // F3: «Chi c'era» con qualcuno ancora presente arrivato dopo la chiusura (fatta da un collega o dall'ufficio)
    if state == "completato" && b.people.iter().any(|p| p.intervals.iter().any(|i| i.out_at.is_none())) {
        let _ = tx.rollback().await; return Err(err(StatusCode::CONFLICT, "L'intervento è già chiuso: segna anche l'uscita"));
    }
    // F1: chi non è il pianificatore non segna entrate più di 12 ore prima dell'inizio previsto (o della creazione);
    // vale per i tratti aggiunti o cambiati, non per quelli già salvati e rimandati uguali (es. dall'ufficio)
    let floor: Option<DateTime<Utc>> = (!planner).then(|| r.get::<DateTime<Utc>,_>("planned") - chrono::Duration::hours(12));
    // persone ammesse: membri attuali della squadra e chi ha già una presenza sull'intervento
    let allowed: std::collections::HashSet<Uuid> = sqlx::query_scalar(
        "SELECT user_id FROM app.user_group_members WHERE group_id=$1 UNION SELECT user_id FROM app.work_order_presence WHERE work_order_id=$2")
        .bind(gid).bind(oid).fetch_all(&mut *tx).await.map_err(crate::api::ise)?.into_iter().collect();
    if !b.people.iter().all(|p| allowed.contains(&p.user_id)) {
        let _ = tx.rollback().await; return Err(err(StatusCode::FORBIDDEN, "Puoi segnare le presenze solo delle persone della squadra"));
    }
    let mut changes = Vec::new();
    for p in &b.people {
        let new = match check_intervals(now, &p.intervals, state == "completato") {
            Ok(v) => v, Err(m) => { let _ = tx.rollback().await; return Err(err(StatusCode::BAD_REQUEST, m)); }
        };
        let old: Vec<(Uuid, DateTime<Utc>, Option<DateTime<Utc>>)> = sqlx::query_as(
            "SELECT id, in_at, out_at FROM app.work_order_presence WHERE work_order_id=$1 AND user_id=$2 ORDER BY in_at FOR UPDATE")
            .bind(oid).bind(p.user_id).fetch_all(&mut *tx).await.map_err(crate::api::ise)?;
        let gone: Vec<Uuid> = old.iter().filter(|(_, i, o)| !new.contains(&(*i, *o))).map(|x| x.0).collect();
        let add: Vec<&(DateTime<Utc>, Option<DateTime<Utc>>)> = new.iter().filter(|n| !old.iter().any(|(_, i, o)| (*i, *o) == **n)).collect();
        if gone.is_empty() && add.is_empty() { continue; }
        if floor.is_some_and(|f| add.iter().any(|(i, _)| *i < f)) {
            let _ = tx.rollback().await;
            return Err(err(StatusCode::BAD_REQUEST, "L'entrata non può essere più di 12 ore prima dell'inizio previsto dell'intervento"));
        }
        sqlx::query("DELETE FROM app.work_order_presence WHERE id = ANY($1)").bind(&gone).execute(&mut *tx).await.map_err(crate::api::ise)?;
        for (i, o) in add {
            sqlx::query("INSERT INTO app.work_order_presence(tenant_id,work_order_id,user_id,in_at,out_at,set_by,corrected) VALUES($1,$2,$3,$4,$5,$6,$7)")
                .bind(tid).bind(oid).bind(p.user_id).bind(i).bind(o).bind(s.user_id).bind(p.user_id != s.user_id)
                .execute(&mut *tx).await.map_err(crate::api::ise)?;
            // F2: segnato presente qui (tratto aperto) = lascia gli altri interventi
            if o.is_none() { leave_other_orders(&mut tx, tid, oid, p.user_id, *i).await?; }
        }
        let before: Vec<_> = old.iter().map(|(_, i, o)| (*i, *o)).collect();
        changes.push(json!({"user_id":p.user_id,"before":ivs_json(&before),"after":ivs_json(&new)}));
    }
    let out = idem.store(&mut tx, tid, s.user_id, json!({"ok":true,"changed":changes.len()})).await?;
    tx.commit().await.map_err(crate::api::ise)?;
    if !changes.is_empty() {
        crate::api::audit(&st, tid, &s.email, "presence_correct",
            json!({"order":oid,"at":when.to_rfc3339(),"time_corrected":corrected,"people":changes})).await;
    }
    Ok(Json(out))
}

/// Presenze dell'intervento: una riga per persona (membri attuali della squadra e chi ha una presenza), con i
/// suoi tratti e chi li ha corretti; `can_edit` = chi chiama può cambiarle adesso. Le leggono chi guida, la
/// squadra e chi vede l'intervento in console (pianificatore, sedi permesse).
pub async fn presences_get(State(st): State<AppState>, h: HeaderMap, Path(oid): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = s.tenant_id.unwrap();
    require_module(&st, tid, "interventi").await?;
    crate::field::order_view_allowed(&st, &s, oid).await?;
    // `mode`: modalità dell'azienda (la console nasconde la sezione con «Come oggi» se nessuno ha presenze)
    let mode = team_mode(&st, tid).await.code();
    let Some(gid) = team_order(&st, tid, oid).await else { return Ok(Json(json!({"team":false,"mode":mode,"people":[],"can_edit":false}))); };
    let now = st.clock.now();
    let o = sqlx::query("SELECT state, completed_at FROM app.work_orders WHERE id=$1 AND tenant_id=$2")
        .bind(oid).bind(tid).fetch_one(&st.owner_pool).await.map_err(crate::api::ise)?;
    let can_edit = presence_editor(&st, &s, oid, gid, now, &o.get::<String,_>("state"), o.try_get("completed_at").ok().flatten()).await.is_ok();
    let people = sqlx::query("WITH ppl AS (
             SELECT user_id FROM app.user_group_members WHERE tenant_id=$1 AND group_id=$2
             UNION SELECT user_id FROM app.work_order_presence WHERE tenant_id=$1 AND work_order_id=$3)
         SELECT u.id, COALESCE(NULLIF(btrim(u.full_name),''), u.email) AS name, m.role,
                EXISTS (SELECT 1 FROM app.worker_absences w WHERE w.tenant_id=$1 AND w.user_id=u.id AND w.starts_at <= $4 AND w.ends_at > $4) AS absent
           FROM ppl JOIN app.users u ON u.id=ppl.user_id AND u.tenant_id=$1
           LEFT JOIN app.user_group_members m ON m.tenant_id=$1 AND m.group_id=$2 AND m.user_id=u.id
          ORDER BY CASE m.role WHEN 'caposquadra' THEN 0 WHEN 'vice' THEN 1 WHEN 'membro' THEN 2 ELSE 3 END, 2")
        .bind(tid).bind(gid).bind(oid).bind(now).fetch_all(&st.owner_pool).await.map_err(crate::api::ise)?;
    let ivs = sqlx::query("SELECT p.id, p.user_id, p.in_at, p.out_at, p.corrected, COALESCE(NULLIF(btrim(b.full_name),''), b.email) AS set_by_name
           FROM app.work_order_presence p LEFT JOIN app.users b ON b.id=p.set_by AND b.tenant_id=$1
          WHERE p.tenant_id=$1 AND p.work_order_id=$2 ORDER BY p.in_at")
        .bind(tid).bind(oid).fetch_all(&st.owner_pool).await.map_err(crate::api::ise)?;
    let out: Vec<Value> = people.iter().map(|p| {
        let uid: Uuid = p.get("id");
        let mine: Vec<Value> = ivs.iter().filter(|i| i.get::<Uuid,_>("user_id") == uid).map(|i| json!({
            "id": i.get::<Uuid,_>("id"), "in_at": i.get::<DateTime<Utc>,_>("in_at").to_rfc3339(),
            "out_at": i.try_get::<Option<DateTime<Utc>>,_>("out_at").ok().flatten().map(|t| t.to_rfc3339()),
            "corrected": i.get::<bool,_>("corrected"),
            "set_by_name": i.try_get::<Option<String>,_>("set_by_name").ok().flatten()})).collect();
        json!({"user_id":uid,"name":p.get::<String,_>("name"),"role":p.try_get::<Option<String>,_>("role").ok().flatten(),
               "absent":p.get::<bool,_>("absent"),"intervals":mine})
    }).collect();
    Ok(Json(json!({"team":true,"mode":mode,"people":out,"can_edit":can_edit})))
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
        for m in [TeamMode::ComeOggi, TeamMode::TelefonoSquadra, TeamMode::Ognuno] { assert_eq!(TeamMode::from_code(m.code()), m, "codice e ritorno"); }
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
    fn tratti_controllati() {
        let now = Utc::now();
        let h = |x: i64| now - chrono::Duration::hours(x);
        let iv = |i, o: Option<DateTime<Utc>>| PresenceIv { in_at: i, out_at: o };
        let v = check_intervals(now, &[iv(h(2), Some(h(1))), iv(h(5), Some(h(3)))], true).unwrap();
        assert_eq!(v[0].0, h(5), "ordinati per entrata");
        assert!(check_intervals(now, &[iv(h(5), Some(h(3))), iv(h(3), None)], false).is_ok(), "tratti che si toccano, l'ultimo aperto");
        assert!(check_intervals(now, &[iv(h(1), Some(h(2)))], true).is_err(), "uscita prima dell'entrata");
        assert!(check_intervals(now, &[iv(h(5), Some(h(2))), iv(h(3), Some(h(1)))], true).is_err(), "sovrapposti");
        assert!(check_intervals(now, &[iv(h(5), None), iv(h(3), Some(h(1)))], false).is_err(), "aperto non ultimo");
        assert!(check_intervals(now, &[iv(h(1), None)], true).is_err(), "intervento chiuso: serve l'uscita");
        assert!(check_intervals(now, &[iv(h(1), Some(now + chrono::Duration::minutes(10)))], true).is_err(), "uscita nel futuro");
        assert!(check_intervals(now, &[iv(h(1), Some(now + chrono::Duration::seconds(90)))], true).is_ok(), "90 s: tolleranza");
        assert!(check_intervals(now, &[], true).unwrap().is_empty(), "lista vuota = non c'era");
    }
    #[test]
    fn refusal_names_the_leader() {
        let m = refusal(TeamMode::TelefonoSquadra, "caposquadra", "Marco Bianchi");
        assert!(m.contains("Marco Bianchi") && m.contains("Arrivo"));
        assert!(refusal(TeamMode::Ognuno, "vice", "Luca Ferri").contains("vice caposquadra, Luca Ferri"));
        assert!(!refusal(TeamMode::Ognuno, "caposquadra", "X").contains("Arrivo"), "in «ognuno» l'arrivo è libero");
    }
}
