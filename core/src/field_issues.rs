//! App dell'operaio M2 (decisione PO 04/12/2026): segnalazioni dal campo.
//! L'operaio, dalla scheda dell'intervento, segnala un problema o un lavoro extra con foto. La
//! segnalazione è una richiesta per il pianificatore (solo segnalazione: niente lavoro eseguito
//! senza programmazione), collegata all'intervento, alla sede e al cliente.
//! Spec: docs/superpowers/specs/2026-12-04-app-operaio-m2-design.md
use axum::{extract::{State, Path}, http::{HeaderMap, StatusCode}, Json};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;
use crate::state::{AppState, Session};
use crate::db;
use crate::api::*;

#[derive(Deserialize)]
pub struct IssueReq { pub kind: String, pub description: String, #[serde(default)] pub priority: Option<i32>,
    /// M4: segnalazione dalla coda del telefono (chiave unica per persona) e ora in cui è stata fatta.
    #[serde(default)] pub client_key: Option<String>, #[serde(default)] pub at: Option<chrono::DateTime<chrono::Utc>> }

/// Titolo della richiesta generato dal sistema (l'operaio scrive solo la descrizione):
/// «Lavoro extra · Potatura siepi · Condominio Le Querce» (senza sede: due parti).
pub(crate) fn issue_title(kind: &str, order_title: &str, site: Option<&str>) -> String {
    let k = if kind == "problema" { "Problema" } else { "Lavoro extra" };
    match site.map(str::trim).filter(|x| !x.is_empty()) {
        Some(s) => format!("{k} · {order_title} · {s}"),
        None => format!("{k} · {order_title}"),
    }
}

/// POST /api/orders/:id/issues — l'operaio segnala dall'intervento. Ammesso a chi può lavorare
/// sull'intervento (assegnatario, membro del gruppo assegnato, pianificatore della sede), anche su
/// intervento chiuso (il problema si nota anche dopo), non su intervento annullato.
pub async fn order_issue_create(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>, Json(b): Json<IssueReq>) -> R {
    let s = require_tenant(&st, &h).await?;
    let key = crate::teams::action_key(b.client_key.as_deref())?;
    if let Some(v) = crate::teams::replay(&st, &s, key).await? { return Ok(Json(v)); } // M4: già applicata = stesso esito
    let tid = order_edit_allowed(&st, &s, id).await?;
    let (when, corrected) = crate::teams::action_time(st.clock.now(), b.at);
    let kind = b.kind.trim();
    if !matches!(kind, "problema" | "extra") { return Err(err(StatusCode::BAD_REQUEST, "Tipo di segnalazione sconosciuto: scegli «Problema» o «Lavoro extra»")); }
    let descr = b.description.trim();
    if descr.is_empty() { return Err(err(StatusCode::BAD_REQUEST, "Scrivi che cosa hai visto o che cosa chiede il cliente")); }
    let priority = b.priority.unwrap_or(2);
    if !matches!(priority, 2 | 3) { return Err(err(StatusCode::BAD_REQUEST, "Urgenza non valida: normale o urgente")); }
    let o = sqlx::query("SELECT o.title,o.state,o.site_id,o.client_id,si.name AS site_name FROM app.work_orders o
            LEFT JOIN app.sites si ON si.id=o.site_id AND si.tenant_id=o.tenant_id WHERE o.id=$1 AND o.tenant_id=$2")
        .bind(id).bind(tid).fetch_optional(&st.owner_pool).await.map_err(ise)?
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "intervento inesistente"))?;
    if o.get::<String,_>("state") == "annullato" { return Err(err(StatusCode::CONFLICT, "Intervento annullato: non si segnala")); }
    let who: Option<String> = sqlx::query_scalar("SELECT COALESCE(full_name,email) FROM app.users WHERE id=$1 AND tenant_id=$2")
        .bind(s.user_id).bind(tid).fetch_optional(&st.owner_pool).await.map_err(ise)?;
    let title = issue_title(kind, &o.get::<String,_>("title"), o.try_get::<Option<String>,_>("site_name").ok().flatten().as_deref());
    let idem = crate::teams::Idem::new(key, corrected);
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    // M4: chiave d'azione presa con l'effetto (una segnalazione sola anche con due invii insieme)
    if !idem.claim(&mut tx, tid, s.user_id).await? { let _ = tx.rollback().await; return Ok(Json(idem.stored(&st, tid, s.user_id).await?)); }
    let rid: Uuid = sqlx::query_scalar("INSERT INTO app.service_requests(tenant_id,client_id,title,description,priority,requester,created_by,kind,source_order_id,site_id,reported_at)
            VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) RETURNING id")
        .bind(tid).bind(o.try_get::<Option<Uuid>,_>("client_id").ok().flatten()).bind(&title).bind(descr).bind(priority)
        .bind(who.as_deref().unwrap_or(&s.email)).bind(s.user_id).bind(kind).bind(id)
        .bind(o.try_get::<Option<Uuid>,_>("site_id").ok().flatten()).bind(when)
        .fetch_one(&mut *tx).await.map_err(ise)?;
    let out = idem.store(&mut tx, tid, s.user_id, json!({"id":rid})).await?;
    tx.commit().await.map_err(ise)?;
    audit(&st, tid, &s.email, "request_from_field", json!({"request_id":rid,"order_id":id,"kind":kind})).await;
    Ok(Json(out))
}

/// Segnalazioni come le vede l'app: per intervento d'origine oppure quelle fatte da una persona
/// da una certa data. `me` = utente della sessione (per `mine`).
async fn issue_views(st: &AppState, tid: Uuid, me: Uuid, by_order: Option<Uuid>,
    by_creator: Option<(Uuid, chrono::DateTime<chrono::Utc>)>) -> Result<Vec<Value>,(StatusCode,String)> {
    let rows = sqlx::query("SELECT r.id,r.kind,r.description,r.priority,r.status,r.reported_at,r.created_at,r.created_by,r.order_id,
            r.source_order_id,o.title AS source_order_title,COALESCE(u.full_name,u.email,r.requester) AS created_by_name
         FROM app.service_requests r LEFT JOIN app.work_orders o ON o.id=r.source_order_id AND o.tenant_id=r.tenant_id
         LEFT JOIN app.users u ON u.id=r.created_by AND u.tenant_id=r.tenant_id
         WHERE r.tenant_id=$1 AND r.kind IS NOT NULL AND ($2::uuid IS NULL OR r.source_order_id=$2)
           AND ($3::uuid IS NULL OR (r.created_by=$3 AND COALESCE(r.reported_at,r.created_at) >= $4))
         ORDER BY COALESCE(r.reported_at,r.created_at) DESC")
        .bind(tid).bind(by_order).bind(by_creator.map(|x| x.0)).bind(by_creator.map(|x| x.1))
        .fetch_all(&st.owner_pool).await.map_err(ise)?;
    let ids: Vec<Uuid> = rows.iter().map(|r| r.get::<Uuid,_>("id")).collect();
    let photos = sqlx::query("SELECT id,request_id,created_at,created_by FROM app.service_request_attachments WHERE tenant_id=$1 AND request_id = ANY($2) ORDER BY created_at")
        .bind(tid).bind(&ids).fetch_all(&st.owner_pool).await.map_err(ise)?;
    Ok(rows.iter().map(|r| { let id: Uuid = r.get("id");
        json!({"id":id,"kind":r.get::<String,_>("kind"),"description":r.try_get::<String,_>("description").ok(),
            "priority":r.get::<i32,_>("priority"),"status":r.get::<String,_>("status"),
            "reported_at":r.try_get::<chrono::DateTime<chrono::Utc>,_>("reported_at").ok().unwrap_or_else(|| r.get("created_at")),
            "created_by_name":r.try_get::<String,_>("created_by_name").ok(),
            "mine": r.try_get::<Option<Uuid>,_>("created_by").ok().flatten() == Some(me),
            "order_id":r.try_get::<Uuid,_>("order_id").ok(),"source_order_id":r.try_get::<Uuid,_>("source_order_id").ok(),
            "source_order_title":r.try_get::<String,_>("source_order_title").ok(),
            "photos": photos.iter().filter(|p| p.get::<Uuid,_>("request_id") == id).map(|p| json!({
                "id":p.get::<Uuid,_>("id"),"created_at":p.get::<chrono::DateTime<chrono::Utc>,_>("created_at"),
                "mine": p.try_get::<Option<Uuid>,_>("created_by").ok().flatten() == Some(me)})).collect::<Vec<_>>() }) }).collect())
}

/// GET /api/orders/:id/issues — le segnalazioni nate dall'intervento, per chi lo può vedere
/// (anche i colleghi della squadra: nessuno segnala due volte la stessa cosa).
pub async fn order_issues_list(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?;
    let tid = order_view_allowed(&st, &s, id).await?;
    Ok(Json(json!(issue_views(&st, tid, s.user_id, Some(id), None).await?)))
}

/// GET /api/my/issues — le segnalazioni fatte dall'operaio negli ultimi 30 giorni, con lo stato.
pub async fn my_issues(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?; let tid = s.tenant_id.unwrap();
    require_module(&st, tid, "interventi").await?;
    let since = st.clock.now() - chrono::Duration::days(30);
    Ok(Json(json!(issue_views(&st, tid, s.user_id, None, Some((s.user_id, since))).await?)))
}

// ---- foto delle richieste ----
pub(crate) struct RequestMeta { pub created_by: Option<Uuid>, pub status: String, pub site_id: Option<Uuid> }
async fn request_meta(st: &AppState, tid: Uuid, rid: Uuid) -> Result<(RequestMeta, Option<Uuid>),(StatusCode,String)> {
    let r = sqlx::query("SELECT created_by,status,site_id,source_order_id FROM app.service_requests WHERE id=$1 AND tenant_id=$2")
        .bind(rid).bind(tid).fetch_optional(&st.owner_pool).await.map_err(ise)?
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "richiesta inesistente"))?;
    Ok((RequestMeta { created_by: r.try_get::<Option<Uuid>,_>("created_by").ok().flatten(), status: r.get("status"),
        site_id: r.try_get::<Option<Uuid>,_>("site_id").ok().flatten() }, r.try_get::<Option<Uuid>,_>("source_order_id").ok().flatten()))
}
/// Chi vede una richiesta (e le sue foto): chi legge le richieste (permesso + sede), chi l'ha
/// creata, chi può vedere l'intervento da cui nasce (i colleghi della squadra).
pub(crate) async fn request_view_allowed(st: &AppState, s: &Session, rid: Uuid) -> Result<(Uuid, RequestMeta),(StatusCode,String)> {
    let tid = s.tenant_id.unwrap();
    require_module(st, tid, "interventi").await?;
    let (m, src) = request_meta(st, tid, rid).await?;
    if m.created_by == Some(s.user_id) { return Ok((tid, m)); }
    if let Ok(sites) = requests_reader(st, s).await { if site_allowed(&sites, m.site_id) { return Ok((tid, m)); } }
    if let Some(o) = src { if order_view_allowed(st, s, o).await.is_ok() { return Ok((tid, m)); } }
    Err(err(StatusCode::FORBIDDEN, "non autorizzato su questa richiesta"))
}
const MSG_CONVERTITA: &str = "La richiesta è già diventata un intervento: aggiungi le foto all'intervento";
const MSG_PRESA: &str = "La richiesta è già in mano al pianificatore: le foto non si cambiano più";
/// Chi modifica le foto: chi pianifica (sede ammessa) finché la richiesta non è diventata un
/// intervento (le foto sono già state copiate); chi ha segnalato solo finché è «nuova» (poi è in mano
/// al pianificatore). Restituisce true se ammesso come pianificatore.
async fn guard_request_photo_edit(st: &AppState, s: &Session, m: &RequestMeta, owner: Option<Uuid>) -> Result<bool,(StatusCode,String)> {
    if m.status == "convertita" { return Err(err(StatusCode::CONFLICT, MSG_CONVERTITA)); }
    if is_planner(s) && site_allowed(&allowed_sites(st, s).await, m.site_id) { return Ok(true); }
    if owner == Some(s.user_id) {
        if m.status != "nuova" { return Err(err(StatusCode::CONFLICT, MSG_PRESA)); }
        return Ok(false);
    }
    Err(err(StatusCode::FORBIDDEN, "non autorizzato su questa richiesta"))
}
/// Revisione M2: lo stato si ricontrolla dentro la transazione con il blocco FOR SHARE, che aspetta
/// una conversione in corso (FOR NO KEY UPDATE): una foto non resta indietro su una richiesta appena
/// convertita, né cambia dopo la presa in carico.
async fn recheck_request_status(tx: &mut sqlx::Transaction<'_, sqlx::Postgres>, tid: Uuid, rid: Uuid, as_planner: bool) -> Result<(),(StatusCode,String)> {
    let st0: Option<String> = sqlx::query_scalar("SELECT status FROM app.service_requests WHERE id=$1 AND tenant_id=$2 FOR SHARE")
        .bind(rid).bind(tid).fetch_optional(&mut **tx).await.map_err(ise)?;
    match st0.as_deref() {
        None => Err(err(StatusCode::NOT_FOUND, "richiesta inesistente")),
        Some("convertita") => Err(err(StatusCode::CONFLICT, MSG_CONVERTITA)),
        Some(x) if !as_planner && x != "nuova" => Err(err(StatusCode::CONFLICT, MSG_PRESA)),
        _ => Ok(()),
    }
}
/// POST /api/requests/:id/attachments — corpo = byte della foto, `filename` in query.
pub async fn request_attachment_add(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>,
    axum::extract::Query(q): axum::extract::Query<std::collections::HashMap<String,String>>, body: axum::body::Bytes) -> R {
    let s = require_tenant(&st, &h).await?;
    // M4: foto della segnalazione dalla coda del telefono: chiave d'azione e ora dello scatto in query
    let key = crate::teams::action_key(q.get("client_key").map(|x| x.as_str()))?;
    if let Some(v) = crate::teams::replay(&st, &s, key).await? { return Ok(Json(v)); } // M4: già applicata = stesso esito
    let at = crate::teams::query_at(&q)?;
    let (tid, m) = request_view_allowed(&st, &s, id).await?;
    let (when, corrected) = crate::teams::action_time(st.clock.now(), at);
    let creator = m.created_by;
    let as_planner = guard_request_photo_edit(&st, &s, &m, creator).await?;
    if body.len() < 4 { return Err(err(StatusCode::BAD_REQUEST, "file vuoto")); }
    if body.len() > 10_000_000 { return Err(err(StatusCode::BAD_REQUEST, "file troppo grande (max 10MB)")); }
    // CA-01: tipo dai byte; qui solo foto
    let ct = crate::api::file_kind(&body).filter(|k| k.starts_with("image/"))
        .ok_or_else(|| err(StatusCode::BAD_REQUEST, "solo foto (JPEG, PNG o WebP)"))?;
    let filename = q.get("filename").map(|x| x.trim().to_string()).filter(|x| !x.is_empty());
    let idem = crate::teams::Idem::new(key, corrected);
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    // M4: chiave d'azione presa con l'effetto (una foto sola anche con due invii insieme)
    if !idem.claim(&mut tx, tid, s.user_id).await? { let _ = tx.rollback().await; return Ok(Json(idem.stored(&st, tid, s.user_id).await?)); }
    recheck_request_status(&mut tx, tid, id, as_planner).await?;
    let aid: Uuid = sqlx::query_scalar("INSERT INTO app.service_request_attachments(tenant_id,request_id,filename,content_type,data,created_by,created_at) VALUES($1,$2,$3,$4,$5,$6,COALESCE($7,now())) RETURNING id")
        .bind(tid).bind(id).bind(&filename).bind(ct).bind(body.as_ref()).bind(s.user_id).bind(at.map(|_| when)).fetch_one(&mut *tx).await.map_err(ise)?;
    let out = idem.store(&mut tx, tid, s.user_id, json!({"id":aid})).await?;
    tx.commit().await.map_err(ise)?;
    audit(&st, tid, &s.email, "request_attachment_add", json!({"request_id":id,"bytes":body.len()})).await;
    Ok(Json(out))
}
/// GET /api/requests/:id/attachments
pub async fn request_attachments_list(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?;
    let (tid, _) = request_view_allowed(&st, &s, id).await?;
    let rows = sqlx::query("SELECT id,filename,content_type,created_at,created_by FROM app.service_request_attachments WHERE tenant_id=$1 AND request_id=$2 ORDER BY created_at")
        .bind(tid).bind(id).fetch_all(&st.owner_pool).await.map_err(ise)?;
    Ok(Json(json!(rows.iter().map(|r| json!({"id":r.get::<Uuid,_>("id"),"filename":r.try_get::<String,_>("filename").ok(),
        "content_type":r.get::<String,_>("content_type"),"created_at":r.get::<chrono::DateTime<chrono::Utc>,_>("created_at"),
        "mine": r.try_get::<Option<Uuid>,_>("created_by").ok().flatten() == Some(s.user_id)})).collect::<Vec<_>>())))
}
async fn attachment_row(st: &AppState, s: &Session, aid: Uuid) -> Result<(Uuid, Uuid, Option<Uuid>),(StatusCode,String)> {
    let r = sqlx::query("SELECT request_id,created_by FROM app.service_request_attachments WHERE id=$1 AND tenant_id=$2")
        .bind(aid).bind(s.tenant_id.unwrap()).fetch_optional(&st.owner_pool).await.map_err(ise)?
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "foto inesistente"))?;
    Ok((aid, r.get("request_id"), r.try_get::<Option<Uuid>,_>("created_by").ok().flatten()))
}
/// GET /api/requests/attachments/:aid — i byte della foto.
pub async fn request_attachment_get(State(st): State<AppState>, h: HeaderMap, Path(aid): Path<Uuid>)
    -> Result<axum::response::Response,(StatusCode,String)> {
    let s = require_tenant(&st, &h).await?;
    let (_, rid, _) = attachment_row(&st, &s, aid).await?;
    let (tid, _) = request_view_allowed(&st, &s, rid).await?;
    let r = sqlx::query("SELECT data,filename FROM app.service_request_attachments WHERE id=$1 AND tenant_id=$2")
        .bind(aid).bind(tid).fetch_one(&st.owner_pool).await.map_err(ise)?;
    Ok(crate::api::serve_user_file(r.get("data"), r.try_get::<Option<String>,_>("filename").ok().flatten().as_deref()))
}
/// DELETE /api/requests/attachments/:aid — chi pianifica, o chi l'ha caricata finché la richiesta è «nuova».
pub async fn request_attachment_del(State(st): State<AppState>, h: HeaderMap, Path(aid): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?;
    let (_, rid, owner) = attachment_row(&st, &s, aid).await?;
    let (tid, m) = request_view_allowed(&st, &s, rid).await?;
    let as_planner = guard_request_photo_edit(&st, &s, &m, owner).await?;
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    recheck_request_status(&mut tx, tid, rid, as_planner).await?;
    sqlx::query("DELETE FROM app.service_request_attachments WHERE id=$1 AND tenant_id=$2").bind(aid).bind(tid).execute(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    audit(&st, tid, &s.email, "request_attachment_del", json!({"id":aid,"request_id":rid})).await;
    Ok(Json(json!({"ok":true})))
}

#[cfg(test)]
mod issue_title_tests {
    use super::issue_title;
    #[test]
    fn titolo_con_e_senza_sede() {
        assert_eq!(issue_title("extra", "Potatura siepi", Some("Condominio Le Querce")), "Lavoro extra · Potatura siepi · Condominio Le Querce");
        assert_eq!(issue_title("problema", "Sfalcio", None), "Problema · Sfalcio");
        assert_eq!(issue_title("problema", "Sfalcio", Some("  ")), "Problema · Sfalcio");
    }
}
