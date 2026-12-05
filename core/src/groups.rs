//! Gruppi di persone condivisi — servizio CORE (trasversale): primitiva "insieme di persone"
//! riusabile da qualunque modulo (campo, allarmi, ruoli custom). Estratto da api.rs (Fase B).
//! L'import dei membri in un gruppo di allarme (bridge escalation) resta in api.rs. Vedi
//! docs/gruppi-condivisi.md e docs/architettura-moduli.md (core.groups).

use axum::{extract::{State, Path}, http::{HeaderMap, StatusCode}, Json};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use uuid::Uuid;
use crate::state::AppState;
use crate::api::{conflict_or, R, require_tenant, require_cap, require_module, ise, err, audit, MemberReq};
use chrono::TimeZone;
use crate::db;

// ---- Gruppi di persone CONDIVISI (primitiva comune, riusabile da tutti i moduli) ----
pub async fn list_user_groups(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let tid = s.tenant_id.unwrap();
    // App operaio M4: ruolo nella squadra, assenza di OGGI (fuso dell'azienda) e chi guida ADESSO
    let now = st.clock.now();
    let tz = crate::field::tenant_tz(&st, tid).await;
    let today = now.with_timezone(&tz).date_naive();
    let mid = |d: chrono::NaiveDate| tz.from_local_datetime(&d.and_hms_opt(0, 0, 0).unwrap()).earliest().map(|x| x.with_timezone(&chrono::Utc)).unwrap_or(now);
    let (a, z) = (mid(today), mid(today + chrono::Duration::days(1)));
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let groups = sqlx::query("SELECT id,name,kind,labels FROM app.user_groups ORDER BY name").fetch_all(&mut *tx).await.map_err(ise)?;
    let mems = sqlx::query("SELECT m.group_id,m.user_id,u.email,COALESCE(u.full_name,u.email) AS name,m.role,
            (SELECT w.kind FROM app.worker_absences w WHERE w.user_id=m.user_id AND w.starts_at < $2 AND w.ends_at > $1
              ORDER BY w.starts_at LIMIT 1) AS absent_kind
         FROM app.user_group_members m JOIN app.users u ON u.id=m.user_id ORDER BY u.email")
        .bind(a).bind(z).fetch_all(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    // «chi guida» solo col modulo Interventi acceso (ruoli e modalità sono suoi) e solo per le squadre
    let field_on = crate::api::module_active(&st, tid, "interventi").await;
    let mut out: Vec<Value> = vec![];
    for g in groups.iter() {
        let gid: Uuid = g.get("id");
        let members: Vec<Value> = mems.iter().filter(|m| m.get::<Uuid,_>("group_id")==gid)
            .map(|m| {
                let ak = m.try_get::<Option<String>,_>("absent_kind").ok().flatten()
                    .map(|k| if matches!(k.as_str(), "ferie"|"malattia"|"permesso") { k } else { "assenza".to_string() });
                json!({"user_id":m.get::<Uuid,_>("user_id"),"email":m.get::<String,_>("email"),"name":m.get::<String,_>("name"),
                    "role":m.get::<String,_>("role"),"absent_kind":ak})
            }).collect();
        let lead = if !field_on || g.get::<String,_>("kind") != "squadra" { Value::Null } else {
            match crate::teams::leader_of(&st, tid, gid, now).await {
                Some((uid, name)) => json!({"user_id":uid,"name":name,"anyone":false}),
                None => json!({"user_id":null,"name":null,"anyone":true}),
            }
        };
        out.push(json!({"id":gid,"name":g.get::<String,_>("name"),"kind":g.get::<String,_>("kind"),
            "labels":g.try_get::<Value,_>("labels").unwrap_or(json!({})),"members":members,"lead":lead}));
    }
    Ok(Json(json!(out)))
}
#[derive(Deserialize)] pub struct MemberRoleReq { pub role: String }
/// App operaio M4: ruolo nella squadra (caposquadra, vice, membro). Al più un caposquadra e un vice
/// per squadra (indici unici nel DB, mig 0206): un secondo dà 409 in parole.
pub async fn user_group_member_role(State(st): State<AppState>, h: HeaderMap, Path((id,uid)): Path<(Uuid,Uuid)>, Json(b): Json<MemberRoleReq>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let tid = s.tenant_id.unwrap();
    require_module(&st, tid, "interventi").await?; // ruoli e chi guida sono del modulo Interventi
    let role = b.role.trim();
    if !matches!(role, "caposquadra"|"vice"|"membro") {
        return Err(err(StatusCode::BAD_REQUEST, "Ruolo nella squadra non valido: caposquadra, vice o membro"));
    }
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let prev: Option<String> = sqlx::query_scalar("SELECT role FROM app.user_group_members WHERE group_id=$1 AND user_id=$2")
        .bind(id).bind(uid).fetch_optional(&mut *tx).await.map_err(ise)?;
    let prev = prev.ok_or_else(|| err(StatusCode::NOT_FOUND, "La persona non fa parte di questa squadra"))?;
    let r = sqlx::query("UPDATE app.user_group_members SET role=$3 WHERE group_id=$1 AND user_id=$2")
        .bind(id).bind(uid).bind(role).execute(&mut *tx).await;
    if let Err(e) = r {
        let dup = e.as_database_error().and_then(|d| d.code()).map(|c| c == "23505").unwrap_or(false);
        if !dup { return Err(ise(e)); }
        return Err(err(StatusCode::CONFLICT, if role == "caposquadra" {
            "La squadra ha già un caposquadra: prima rendi membro quello attuale"
        } else { "La squadra ha già un vice: prima rendi membro quello attuale" }));
    }
    tx.commit().await.map_err(ise)?;
    audit(&st, tid, &s.email, "group_member_role", json!({"group":id,"user":uid,"from":prev,"to":role})).await;
    Ok(Json(json!({"ok":true,"role":role})))
}
#[derive(Deserialize)] pub struct UserGroupReq { pub name: String, #[serde(default)] pub kind: Option<String>, #[serde(default)] pub labels: Option<Value> }
pub async fn create_user_group(State(st): State<AppState>, h: HeaderMap, Json(b): Json<UserGroupReq>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let tid = s.tenant_id.unwrap();
    if b.name.trim().is_empty() { return Err(err(StatusCode::BAD_REQUEST, "nome richiesto")); }
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let row = sqlx::query("INSERT INTO app.user_groups(tenant_id,name,kind,labels) VALUES($1,$2,COALESCE($3,'squadra'),COALESCE($4,'{}'::jsonb)) RETURNING id")
        .bind(tid).bind(b.name.trim()).bind(b.kind.as_deref()).bind(b.labels.as_ref())
        .fetch_optional(&mut *tx).await.map_err(|e| conflict_or(e, "gruppo già esistente (nome)"))?;
    let id = row.ok_or_else(|| err(StatusCode::CONFLICT,"già esistente"))?.get::<Uuid,_>("id");
    tx.commit().await.map_err(ise)?;
    audit(&st, tid, &s.email, "create_user_group", json!({"name":b.name})).await;
    Ok(Json(json!({"id":id})))
}
pub async fn update_user_group(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>, Json(b): Json<UserGroupReq>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let tid = s.tenant_id.unwrap();
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let n = sqlx::query("UPDATE app.user_groups SET name=$2, kind=COALESCE($3,kind), labels=COALESCE($4,labels) WHERE id=$1")
        .bind(id).bind(b.name.trim()).bind(b.kind.as_deref()).bind(b.labels.as_ref())
        .execute(&mut *tx).await.map_err(ise)?.rows_affected();
    tx.commit().await.map_err(ise)?;
    if n==0 { return Err(err(StatusCode::NOT_FOUND, "gruppo inesistente")); }
    audit(&st, tid, &s.email, "update_user_group", json!({"id":id})).await; // TA-13
    Ok(Json(json!({"ok":true})))
}
pub async fn delete_user_group(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let tid = s.tenant_id.unwrap();
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let n = sqlx::query("DELETE FROM app.user_groups WHERE id=$1").bind(id).execute(&mut *tx).await.map_err(ise)?.rows_affected();
    tx.commit().await.map_err(ise)?;
    if n==0 { return Err(err(StatusCode::NOT_FOUND, "gruppo inesistente")); }
    audit(&st, tid, &s.email, "delete_user_group", json!({"id":id})).await;
    Ok(Json(json!({"ok":true})))
}
/// AC-02 (audit 30/11/2026): permessi dei ruoli personalizzati assegnati a un gruppo. Entrare in quel
/// gruppo li dà: chi aggiunge o toglie membri deve averli già (prima chi aveva solo «gestire gli
/// utenti» poteva aggiungere SE STESSO a un gruppo con un ruolo da amministratore).
async fn group_custom_caps(st: &AppState, tid: Uuid, gid: Uuid) -> Vec<String> {
    sqlx::query_scalar("SELECT DISTINCT c.capability FROM app.user_group_custom_roles g
         JOIN app.custom_role_capabilities c ON c.role_id=g.role_id AND c.tenant_id=g.tenant_id
         WHERE g.tenant_id=$1 AND g.group_id=$2").bind(tid).bind(gid).fetch_all(&st.owner_pool).await.unwrap_or_default()
}
pub async fn user_group_member_add(State(st): State<AppState>, h: HeaderMap, Path(id): Path<Uuid>, Json(b): Json<MemberReq>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let tid = s.tenant_id.unwrap();
    crate::api::require_grantable(&s, &group_custom_caps(&st, tid, id).await)?;
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    // verifica appartenenza al tenant del gruppo e dell'utente (RLS già scopa, ma espliciti i 404)
    if sqlx::query_scalar::<_,Uuid>("SELECT id FROM app.user_groups WHERE id=$1").bind(id).fetch_optional(&mut *tx).await.map_err(ise)?.is_none() { return Err(err(StatusCode::NOT_FOUND,"gruppo inesistente")); }
    sqlx::query("INSERT INTO app.user_group_members(tenant_id,group_id,user_id) VALUES($1,$2,$3) ON CONFLICT DO NOTHING")
        .bind(tid).bind(id).bind(b.user_id).execute(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    audit(&st, tid, &s.email, "user_group_member_add", json!({"group":id,"user":b.user_id})).await; // TA-13
    Ok(Json(json!({"ok":true})))
}
pub async fn user_group_member_del(State(st): State<AppState>, h: HeaderMap, Path((id,uid)): Path<(Uuid,Uuid)>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "users.manage")?;
    let tid = s.tenant_id.unwrap();
    crate::api::require_grantable(&s, &group_custom_caps(&st, tid, id).await)?;
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    sqlx::query("DELETE FROM app.user_group_members WHERE group_id=$1 AND user_id=$2").bind(id).bind(uid).execute(&mut *tx).await.map_err(ise)?;
    tx.commit().await.map_err(ise)?;
    audit(&st, tid, &s.email, "user_group_member_del", json!({"group":id,"user":uid})).await; // TA-13
    Ok(Json(json!({"ok":true})))
}
