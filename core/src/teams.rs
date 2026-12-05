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
    let tid = s.tenant_id.unwrap();
    let gid = match team_order(st, tid, oid).await { Some(g) => g, None => return Ok(()) };
    let mode = team_mode(st, tid).await;
    if mode == TeamMode::ComeOggi { return Ok(()); }
    if crate::field::planner_on_order(st, s, oid).await.is_ok() { return Ok(()); }
    match lead_row(st, tid, gid, at).await {
        None => Ok(()),
        Some((uid, _, _)) if uid == s.user_id => Ok(()),
        Some((_, name, role)) => Err(err(StatusCode::FORBIDDEN, &refusal(mode, &role, &name))),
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
    fn refusal_names_the_leader() {
        let m = refusal(TeamMode::TelefonoSquadra, "caposquadra", "Marco Bianchi");
        assert!(m.contains("Marco Bianchi") && m.contains("Arrivo"));
        assert!(refusal(TeamMode::Ognuno, "vice", "Luca Ferri").contains("vice caposquadra, Luca Ferri"));
        assert!(!refusal(TeamMode::Ognuno, "caposquadra", "X").contains("Arrivo"), "in «ognuno» l'arrivo è libero");
    }
}
