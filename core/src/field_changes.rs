//! App dell'operaio M3 (decisione PO 05/12/2026): cambi di programma.
//! Il registro `app.work_order_changes` lo scrive un trigger (mig 0204) per ogni via di modifica degli
//! interventi; qui: i cambi non ancora visti dall'operaio (fusi per intervento: prima = il valore già
//! visto, dopo = lo stato attuale), «Ho visto», i cambi e chi li ha visti per la console, e il ciclo
//! della notifica «Il tuo programma è cambiato».
//! Spec: docs/superpowers/specs/2026-12-05-app-operaio-m3-design.md
use axum::{extract::{State, Path}, http::{HeaderMap, StatusCode}, Json};
use chrono::{DateTime, Duration, NaiveDate, Utc};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use std::collections::{BTreeMap, HashMap, HashSet};
use uuid::Uuid;
use crate::state::AppState;
use crate::db;
use crate::api::*;

/// Fotografia dei campi che contano di un intervento (prima o dopo un cambio).
#[derive(Clone, Default)]
struct Snap { start: Option<DateTime<Utc>>, end: Option<DateTime<Utc>>, site: Option<Uuid>, instr: Option<String>,
    activity: Option<Uuid>, qty: Option<f64>, state: Option<String> }

fn ts(r: &sqlx::postgres::PgRow, c: &str) -> Option<DateTime<Utc>> { r.try_get::<Option<DateTime<Utc>>,_>(c).ok().flatten() }
fn id(r: &sqlx::postgres::PgRow, c: &str) -> Option<Uuid> { r.try_get::<Option<Uuid>,_>(c).ok().flatten() }
fn tx_(r: &sqlx::postgres::PgRow, c: &str) -> Option<String> { r.try_get::<Option<String>,_>(c).ok().flatten() }
fn fl(r: &sqlx::postgres::PgRow, c: &str) -> Option<f64> { r.try_get::<Option<f64>,_>(c).ok().flatten() }
fn uids(r: &sqlx::postgres::PgRow, c: &str) -> Vec<Uuid> { r.try_get::<Vec<Uuid>,_>(c).unwrap_or_default() }

fn snap(r: &sqlx::postgres::PgRow, p: &str) -> Snap {
    Snap { start: ts(r, &format!("{p}start")), end: ts(r, &format!("{p}end")), site: id(r, &format!("{p}site")),
        instr: tx_(r, &format!("{p}instr")), activity: id(r, &format!("{p}activity")), qty: fl(r, &format!("{p}qty")),
        state: tx_(r, &format!("{p}state")) }
}

const CHANGE_COLS: &str = "c.id, c.work_order_id, c.at, c.changed_by, c.old_start, c.new_start, c.old_end, c.new_end,
    c.old_site, c.new_site, c.old_user, c.new_user, c.old_group, c.new_group, c.old_activity, c.new_activity,
    c.old_qty::float8 AS old_qty, c.new_qty::float8 AS new_qty, c.old_state, c.new_state, c.old_instr, c.new_instr, c.old_rcpt, c.new_rcpt";

/// Nomi di sedi, tipi di attività, persone e squadre usati nei cambi (stesso tenant).
struct Names { sites: HashMap<Uuid, String>, acts: HashMap<Uuid, String>, people: HashMap<Uuid, String>, groups: HashMap<Uuid, String> }
async fn names(tx: &mut sqlx::Transaction<'_, sqlx::Postgres>, tid: Uuid, ids: &[Uuid]) -> Result<Names, (StatusCode, String)> {
    let mut n = Names { sites: HashMap::new(), acts: HashMap::new(), people: HashMap::new(), groups: HashMap::new() };
    for r in sqlx::query("SELECT id, name FROM app.sites WHERE tenant_id=$1 AND id = ANY($2)").bind(tid).bind(ids).fetch_all(&mut **tx).await.map_err(ise)? {
        n.sites.insert(r.get("id"), r.get("name")); }
    for r in sqlx::query("SELECT id, name FROM app.activity_types WHERE tenant_id=$1 AND id = ANY($2)").bind(tid).bind(ids).fetch_all(&mut **tx).await.map_err(ise)? {
        n.acts.insert(r.get("id"), r.get("name")); }
    for r in sqlx::query("SELECT id, COALESCE(NULLIF(full_name,''), email) AS name FROM app.users WHERE tenant_id=$1 AND id = ANY($2)").bind(tid).bind(ids).fetch_all(&mut **tx).await.map_err(ise)? {
        n.people.insert(r.get("id"), r.get("name")); }
    for r in sqlx::query("SELECT id, name FROM app.user_groups WHERE tenant_id=$1 AND id = ANY($2)").bind(tid).bind(ids).fetch_all(&mut **tx).await.map_err(ise)? {
        n.groups.insert(r.get("id"), r.get("name")); }
    Ok(n)
}
fn nm(m: &HashMap<Uuid, String>, k: Option<Uuid>) -> Value { k.and_then(|k| m.get(&k).cloned()).map(Value::String).unwrap_or(Value::Null) }

/// Differenze fra due fotografie, in parti strutturate (il testo lo compone chi mostra, nella sua lingua).
fn diff(a: &Snap, b: &Snap, n: &Names) -> Vec<Value> {
    let mut v = vec![];
    if a.start != b.start || a.end != b.end {
        match (a.start, b.start) {
            (Some(_), Some(_)) => v.push(json!({"k":"orario","from_start":a.start,"from_end":a.end,"to_start":b.start,"to_end":b.end})),
            (Some(_), None) => v.push(json!({"k":"senza_data","from_start":a.start,"from_end":a.end})),
            (None, Some(_)) => v.push(json!({"k":"programmato","to_start":b.start,"to_end":b.end})),
            (None, None) => {}
        }
    }
    if a.site != b.site { v.push(json!({"k":"sede","from":nm(&n.sites, a.site),"to":nm(&n.sites, b.site)})); }
    if a.instr != b.instr { v.push(json!({"k":"istruzioni"})); }
    if a.activity != b.activity { v.push(json!({"k":"attivita","from":nm(&n.acts, a.activity),"to":nm(&n.acts, b.activity)})); }
    else if a.qty != b.qty { v.push(json!({"k":"quantita","from":a.qty,"to":b.qty})); }
    v
}
/// A chi è assegnato: la persona se c'è, altrimenti la squadra.
fn holder(n: &Names, user: Option<Uuid>, group: Option<Uuid>) -> Value {
    match user { Some(_) => nm(&n.people, user), None => nm(&n.groups, group) }
}

/// Giorni da oggi a oggi+14 nel fuso del tenant (orologio di dominio), come «La mia giornata».
async fn window(st: &AppState, tid: Uuid) -> (chrono_tz::Tz, NaiveDate, NaiveDate) {
    let tz = crate::field::tenant_tz(st, tid).await;
    let today = st.clock.now().with_timezone(&tz).date_naive();
    (tz, today, today + Duration::days(14))
}

/// I cambi non ancora visti da `uid`, fusi per intervento. Un elemento per intervento:
/// `{order_id, title, site, kind: cambiato|nuovo|tolto|annullato, parts, at, start, end}`.
pub(crate) async fn pending_for(st: &AppState, tid: Uuid, uid: Uuid) -> Result<Vec<Value>, (StatusCode, String)> {
    Ok(pending(st, tid, uid).await?.0)
}

/// Come `pending_for`, e in più l'istante del cambio più recente letto (`as_of`): «Ho visto» segna
/// visti solo i cambi fino a lì, non quelli arrivati mentre l'operaio guardava (revisione 05/12).
async fn pending(st: &AppState, tid: Uuid, uid: Uuid) -> Result<(Vec<Value>, Option<DateTime<Utc>>), (StatusCode, String)> {
    let (tz, d0, d1) = window(st, tid).await;
    let in_win = |t: Option<DateTime<Utc>>| t.map(|t| { let d = t.with_timezone(&tz).date_naive(); d >= d0 && d <= d1 }).unwrap_or(false);
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let rows = sqlx::query(&format!("SELECT {CHANGE_COLS} FROM app.work_order_changes c
            WHERE c.tenant_id=$1 AND c.push_state <> 'scartato' AND ($2 = ANY(c.old_rcpt) OR $2 = ANY(c.new_rcpt))
              AND NOT EXISTS (SELECT 1 FROM app.work_order_change_seen s WHERE s.user_id=$2 AND s.change_id=c.id)
            ORDER BY c.work_order_id, c.at, c.id"))
        .bind(tid).bind(uid).fetch_all(&mut *tx).await.map_err(ise)?;
    if rows.is_empty() { tx.commit().await.map_err(ise)?; return Ok((vec![], None)); }
    let as_of = rows.iter().map(|r| r.get::<DateTime<Utc>,_>("at")).max();
    let mut by_order: BTreeMap<Uuid, Vec<&sqlx::postgres::PgRow>> = BTreeMap::new();
    for r in &rows { by_order.entry(r.get("work_order_id")).or_default().push(r); }
    let oids: Vec<Uuid> = by_order.keys().cloned().collect();
    let cur = sqlx::query("SELECT o.id, o.title, o.state, o.scheduled_start AS new_start, o.scheduled_end AS new_end, o.site_id AS new_site,
            md5(COALESCE(o.instructions,'')) AS new_instr, o.activity_type_id AS new_activity, o.quantity::float8 AS new_qty, o.state AS new_state,
            o.assigned_user, o.assigned_group, app.yw_order_rcpt(o.tenant_id, o.assigned_user, o.assigned_group) AS cur_rcpt
         FROM app.work_orders o WHERE o.tenant_id=$1 AND o.id = ANY($2)").bind(tid).bind(&oids).fetch_all(&mut *tx).await.map_err(ise)?;
    let mut ids: Vec<Uuid> = vec![];
    for r in rows.iter().chain(cur.iter()) {
        for c in ["old_site","new_site","old_activity","new_activity","assigned_user","assigned_group"] { if let Some(x) = id(r, c) { ids.push(x); } }
    }
    let n = names(&mut tx, tid, &ids).await?;
    tx.commit().await.map_err(ise)?;
    let mut out = vec![];
    for o in &cur {
        let oid: Uuid = o.get("id");
        let ch = &by_order[&oid];
        let (first, last) = (ch[0], ch[ch.len() - 1]);
        let before = snap(first, "old_");
        let now = snap(o, "new_");
        if !in_win(before.start) && !in_win(now.start) { continue; }
        let was = uids(first, "old_rcpt").contains(&uid);
        let is = uids(last, "new_rcpt").contains(&uid);
        // ancora destinatario per l'ultimo cambio ma non più adesso: è uscito dalla squadra, e lasciare
        // la squadra non è un cambio di programma (i cambi fatti dopo non lo riguardano)
        if is && !uids(o, "cur_rcpt").contains(&uid) { continue; }
        let annullato = now.state.as_deref() == Some("annullato");
        let (kind, parts) = match (was, is) {
            (false, true) if !annullato && now.start.is_some() => ("nuovo", vec![json!({"k":"nuovo","to_start":now.start,"to_end":now.end})]),
            (true, false) => ("tolto", vec![json!({"k":"tolto","to":holder(&n, id(o, "assigned_user"), id(o, "assigned_group"))})]),
            (true, true) if annullato && before.state.as_deref() != Some("annullato") => ("annullato", vec![json!({"k":"annullato"})]),
            (true, true) if !annullato => { let p = diff(&before, &now, &n); if p.is_empty() { continue; } ("cambiato", p) }
            _ => continue,
        };
        out.push(json!({"order_id": oid, "title": o.get::<String,_>("title"), "site": nm(&n.sites, now.site), "kind": kind, "parts": parts,
            "at": last.get::<DateTime<Utc>,_>("at"), "start": now.start.or(before.start), "end": now.end.or(before.end)}));
    }
    out.sort_by(|a, b| a["start"].as_str().cmp(&b["start"].as_str()));
    Ok((out, as_of))
}

/// GET /api/my/changes — i cambi di programma non ancora visti dall'operaio.
pub async fn my_changes(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?; let tid = s.tenant_id.unwrap();
    require_module(&st, tid, "interventi").await?;
    let (v, as_of) = pending(&st, tid, s.user_id).await?;
    let last = v.iter().filter_map(|x| x["at"].as_str().map(String::from)).max();
    Ok(Json(json!({"count": v.len(), "last_at": last, "as_of": as_of, "changes": v})))
}

#[derive(Deserialize)]
pub struct SeenReq { #[serde(default)] pub order_ids: Vec<Uuid>, #[serde(default)] pub all: bool,
    /// `as_of` di GET /api/my/changes: si segnano visti solo i cambi fino a quell'istante
    #[serde(default)] pub as_of: Option<DateTime<Utc>> }
/// POST /api/my/changes/seen — «Ho visto» (tutti) o scheda dell'intervento aperta (quegli interventi).
pub async fn my_changes_seen(State(st): State<AppState>, h: HeaderMap, Json(b): Json<SeenReq>) -> R {
    let s = require_tenant(&st, &h).await?; let tid = s.tenant_id.unwrap();
    require_module(&st, tid, "interventi").await?;
    if !b.all && b.order_ids.is_empty() { return Err(err(StatusCode::BAD_REQUEST, "indica gli interventi visti oppure «tutti»")); }
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let n = sqlx::query("INSERT INTO app.work_order_change_seen(tenant_id, user_id, change_id, seen_at)
            SELECT $1, $2, c.id, $5 FROM app.work_order_changes c
             WHERE c.tenant_id=$1 AND ($2 = ANY(c.old_rcpt) OR $2 = ANY(c.new_rcpt)) AND ($3 OR c.work_order_id = ANY($4))
               AND ($6::timestamptz IS NULL OR c.at <= $6)
            ON CONFLICT DO NOTHING")
        .bind(tid).bind(s.user_id).bind(b.all).bind(&b.order_ids).bind(st.clock.now()).bind(b.as_of)
        .execute(&mut *tx).await.map_err(ise)?.rows_affected();
    tx.commit().await.map_err(ise)?;
    Ok(Json(json!({"ok": true, "seen": n})))
}

/// GET /api/orders/:id/changes — per chi pianifica: i cambi comunicati e, per ogni operaio coinvolto,
/// se ha visto (l'ultimo suo cambio) e se ha le notifiche attive sul telefono. Mai agli altri operai
/// (revisione 05/12: «visto alle» e notifiche sono dati di un collega), anche della stessa squadra.
pub async fn order_changes(State(st): State<AppState>, h: HeaderMap, Path(oid): Path<Uuid>) -> R {
    let s = require_tenant(&st, &h).await?; let tid = s.tenant_id.unwrap();
    require_module(&st, tid, "interventi").await?;
    if !is_planner(&s) && !has_cap(&s, "orders.view_all") { return Err(err(StatusCode::FORBIDDEN, "solo chi pianifica gli interventi")); }
    crate::field::order_view_allowed(&st, &s, oid).await?;
    let mut tx = db::begin_tenant(&st.rt_pool, tid).await.map_err(ise)?;
    let rows = sqlx::query(&format!("SELECT {CHANGE_COLS} FROM app.work_order_changes c
            WHERE c.tenant_id=$1 AND c.work_order_id=$2 AND c.push_state <> 'scartato' ORDER BY c.at DESC, c.id DESC LIMIT 30"))
        .bind(tid).bind(oid).fetch_all(&mut *tx).await.map_err(ise)?;
    let mut ids: Vec<Uuid> = vec![];
    let mut people: Vec<Uuid> = vec![];
    for r in &rows {
        for c in ["old_site","new_site","old_activity","new_activity","old_user","new_user","old_group","new_group","changed_by"] { if let Some(x) = id(r, c) { ids.push(x); } }
        for u in uids(r, "old_rcpt").into_iter().chain(uids(r, "new_rcpt")) { if !people.contains(&u) { people.push(u); } }
    }
    ids.extend(people.iter().cloned());
    let n = names(&mut tx, tid, &ids).await?;
    let cids: Vec<Uuid> = rows.iter().map(|r| r.get("id")).collect();
    let seen = sqlx::query("SELECT user_id, change_id, seen_at FROM app.work_order_change_seen WHERE tenant_id=$1 AND change_id = ANY($2)")
        .bind(tid).bind(&cids).fetch_all(&mut *tx).await.map_err(ise)?;
    let subs: HashSet<Uuid> = sqlx::query_scalar("SELECT DISTINCT user_id FROM app.push_subscriptions WHERE tenant_id=$1 AND user_id = ANY($2)")
        .bind(tid).bind(&people).fetch_all(&mut *tx).await.map_err(ise)?.into_iter().collect();
    tx.commit().await.map_err(ise)?;
    let changes: Vec<Value> = rows.iter().map(|r| {
        let (a, b) = (snap(r, "old_"), snap(r, "new_"));
        let created = uids(r, "old_rcpt").is_empty() && a.start.is_none() && a.state.is_none();
        let mut parts = if created { vec![json!({"k":"creato","to_start":b.start,"to_end":b.end})] } else { diff(&a, &b, &n) };
        if !created && (id(r, "old_user"), id(r, "old_group")) != (id(r, "new_user"), id(r, "new_group")) {
            parts.push(json!({"k":"assegnazione","from":holder(&n, id(r, "old_user"), id(r, "old_group")),"to":holder(&n, id(r, "new_user"), id(r, "new_group"))}));
        }
        if b.state.as_deref() == Some("annullato") && a.state.as_deref() != Some("annullato") { parts.push(json!({"k":"annullato"})); }
        json!({"id": r.get::<Uuid,_>("id"), "at": r.get::<DateTime<Utc>,_>("at"), "by": nm(&n.people, id(r, "changed_by")), "parts": parts})
    }).collect();
    let out: Vec<Value> = people.iter().map(|u| {
        let mine: Vec<Uuid> = rows.iter().filter(|r| uids(r, "old_rcpt").contains(u) || uids(r, "new_rcpt").contains(u)).map(|r| r.get("id")).collect();
        let at: Vec<DateTime<Utc>> = mine.iter().filter_map(|c| seen.iter().find(|x| x.get::<Uuid,_>("user_id") == *u && x.get::<Uuid,_>("change_id") == *c)
            .map(|x| x.get::<DateTime<Utc>,_>("seen_at"))).collect();
        let seen_at = if !mine.is_empty() && at.len() == mine.len() { at.into_iter().max() } else { None };
        json!({"user_id": u, "name": nm(&n.people, Some(*u)), "seen_at": seen_at, "push": subs.contains(u)})
    }).collect();
    Ok(Json(json!({"changes": changes, "people": out})))
}

/// Per «La mia giornata»: intervento → segno del cambio non visto (`{kind, parts}`).
pub(crate) async fn day_marks(st: &AppState, tid: Uuid, uid: Uuid) -> Result<HashMap<Uuid, Value>, (StatusCode, String)> {
    Ok(pending_for(st, tid, uid).await?.into_iter()
        .filter_map(|e| e["order_id"].as_str().and_then(|x| x.parse().ok()).map(|k: Uuid| (k, json!({"kind": e["kind"], "parts": e["parts"]})))).collect())
}


// ----------------------------- notifica «Il tuo programma è cambiato» -----------------------------

/// Ora locale dell'azienda nelle ore di silenzio (`campo.silenzio_dalle` .. `campo.silenzio_alle`;
/// uguali = nessun silenzio; dalle > alle = silenzio a cavallo della mezzanotte).
fn in_quiet(hour: u32, from: i64, to: i64) -> bool {
    let (h, f, t) = (hour as i64, from, to);
    if f == t { false } else if f < t { h >= f && h < t } else { h >= f || h < t }
}

/// Un passaggio della notifica dei cambi per tutte le aziende con cambi in attesa. `settle_s`:
/// secondi di quiete PER PERSONA dopo il suo ultimo cambio prima di notificarla (raggruppa la
/// pianificazione automatica: 40 spostamenti = una notifica a persona; i cambi di altri non la
/// trattengono). Attesa tecnica: orologio vero del database, di proposito. Le righe si prendono con
/// un solo UPDATE … RETURNING: con più core in esecuzione ogni cambio si notifica una volta sola.
pub(crate) async fn push_pass(st: &AppState, settle_s: i64) {
    let tenants: Vec<Uuid> = match sqlx::query_scalar("SELECT DISTINCT tenant_id FROM app.work_order_changes WHERE push_state='attesa'")
            .fetch_all(&st.owner_pool).await {
        Ok(v) => v, Err(e) => { tracing::warn!("notifica cambi: lettura in attesa fallita: {e}"); return; } };
    for tid in tenants {
        // modulo spento: i cambi non vanno né in notifica né nell'app (alla riaccensione si parte puliti).
        // Un errore del database NON vale «spento»: si riprova al giro dopo, senza scartare nulla.
        let on: Option<bool> = match sqlx::query_scalar("SELECT m.state='attivo' AND t.status<>'sospeso' FROM app.tenant_modules m
                JOIN app.tenants t ON t.id=m.tenant_id WHERE m.tenant_id=$1 AND m.module_code='interventi'")
            .bind(tid).fetch_optional(&st.owner_pool).await {
            Ok(v) => v, Err(e) => { tracing::warn!(tenant=%tid, "notifica cambi: stato del modulo non letto: {e}"); continue; } };
        if !on.unwrap_or(false) {
            let _ = sqlx::query("UPDATE app.work_order_changes SET push_state='scartato' WHERE tenant_id=$1 AND push_state='attesa'").bind(tid).execute(&st.owner_pool).await;
            continue;
        }
        if crate::settings::tenant_int(st, tid, "campo.push_cambi").await == 0 {
            let _ = sqlx::query("UPDATE app.work_order_changes SET push_state='nessuna' WHERE tenant_id=$1 AND push_state='attesa'").bind(tid).execute(&st.owner_pool).await;
            continue;
        }
        // cambi senza nessun destinatario (squadra vuota): non c'è nessuno da avvisare
        let _ = sqlx::query("UPDATE app.work_order_changes SET push_state='nessuna' WHERE tenant_id=$1 AND push_state='attesa'
                AND cardinality(old_rcpt)=0 AND cardinality(new_rcpt)=0").bind(tid).execute(&st.owner_pool).await;
        let tz = crate::field::tenant_tz(st, tid).await;
        let hour = chrono::Timelike::hour(&st.clock.now().with_timezone(&tz));
        let (f, t) = (crate::settings::tenant_int(st, tid, "campo.silenzio_dalle").await, crate::settings::tenant_int(st, tid, "campo.silenzio_alle").await);
        if in_quiet(hour, f, t) { continue; }
        // pronti: chi non ha cambi in attesa più giovani di settle_s. Si prendono (e si segnano subito
        // «fatto», così un errore d'invio non fa ripartire la notifica all'infinito) i cambi che
        // riguardano almeno un pronto: i suoi destinatari non pronti hanno per forza un cambio più
        // recente ancora in attesa, che li notificherà (e mostrerà anche questi, non ancora visti).
        let claimed: Vec<(Vec<Uuid>, Vec<Uuid>)> = match sqlx::query_as("WITH r AS (
                SELECT u, max(c.at) AS last FROM app.work_order_changes c, unnest(c.old_rcpt || c.new_rcpt) u
                 WHERE c.tenant_id=$1 AND c.push_state='attesa' GROUP BY u),
              ready AS (SELECT COALESCE(array_agg(u), '{}') AS a FROM r WHERE last <= now() - make_interval(secs => $2))
            UPDATE app.work_order_changes c SET push_state='fatto' FROM ready
             WHERE c.tenant_id=$1 AND c.push_state='attesa' AND (c.old_rcpt || c.new_rcpt) && ready.a
            RETURNING c.old_rcpt, c.new_rcpt, ready.a")
            .bind(tid).bind(settle_s as f64).fetch_all(&st.owner_pool).await
            .map(|v: Vec<(Vec<Uuid>, Vec<Uuid>, Vec<Uuid>)>| { let ready: HashSet<Uuid> = v.first().map(|x| x.2.iter().cloned().collect()).unwrap_or_default();
                v.into_iter().map(|(a, b, _)| (a.into_iter().filter(|u| ready.contains(u)).collect(), b.into_iter().filter(|u| ready.contains(u)).collect())).collect() }) {
            Ok(v) => v, Err(e) => { tracing::warn!(tenant=%tid, "notifica cambi: {e}"); continue; } };
        let mut people: Vec<Uuid> = vec![];
        for (a, b) in &claimed { for u in a.iter().chain(b.iter()) { if !people.contains(u) { people.push(*u); } } }
        let (mut sent, mut to) = (0usize, 0usize);
        for u in people {
            // solo a chi ha davvero qualcosa da vedere (andata e ritorno, già visto, fuori dai 14 giorni: niente)
            match pending_for(st, tid, u).await { Ok(v) if !v.is_empty() => {}, _ => continue }
            let (ok, n) = crate::webpush::send_to_user(st, tid, u, &json!({"k":"programma"}), 3600).await;
            sent += ok; to += n;
        }
        if to > 0 { tracing::info!(tenant=%tid, "notifica «programma cambiato»: {sent}/{to} consegnate al servizio push"); }
    }
}

/// Pulizia del registro: 90 giorni, o meno se la conservazione privacy dell'azienda è più breve.
async fn purge(st: &AppState) {
    let tenants: Vec<Uuid> = sqlx::query_scalar("SELECT DISTINCT tenant_id FROM app.work_order_changes").fetch_all(&st.owner_pool).await.unwrap_or_default();
    for tid in tenants {
        let r = crate::settings::tenant_int(st, tid, "privacy.retention_days").await;
        let days = if r > 0 { r.min(90) } else { 90 };
        let _ = sqlx::query("DELETE FROM app.work_order_changes WHERE tenant_id=$1 AND at < now() - make_interval(days => $2)")
            .bind(tid).bind(days as i32).execute(&st.owner_pool).await;
    }
}

/// Ciclo della notifica dei cambi: task proprio, sorvegliato in `main.rs`; non condivide nulla con
/// allarmi, escalation e dispositivi (un servizio push lento ferma al più questo ciclo).
pub async fn push_loop(st: AppState) {
    let mut tick: u64 = 0;
    loop {
        tokio::time::sleep(std::time::Duration::from_secs(20)).await;
        let _ = tokio::time::timeout(std::time::Duration::from_secs(120), push_pass(&st, 60)).await;
        if tick % 180 == 0 {
            let _ = tokio::time::timeout(std::time::Duration::from_secs(60), purge(&st)).await;
            // M4: esiti delle azioni dal telefono più vecchi di 7 giorni
            let _ = tokio::time::timeout(std::time::Duration::from_secs(60), crate::teams::purge(&st)).await;
        }
        tick += 1;
    }
}

/// POST /api/_test/push-cambi `{settle?}` — solo con l'orologio di prova: un passaggio con l'attesa di
/// quiete indicata (predefinita 0).
pub async fn test_push_pass(State(st): State<AppState>, b: Option<Json<Value>>) -> R {
    if !st.clock.test_mode { return Err(err(StatusCode::FORBIDDEN, "test clock disabled")); }
    let settle = b.and_then(|Json(v)| v["settle"].as_i64()).unwrap_or(0).clamp(0, 3600);
    push_pass(&st, settle).await;
    Ok(Json(json!({"ok": true})))
}

#[cfg(test)]
mod tests {
    use super::in_quiet;
    #[test]
    fn silenzio() {
        assert!(in_quiet(22, 21, 7) && in_quiet(3, 21, 7) && !in_quiet(7, 21, 7) && !in_quiet(12, 21, 7));
        assert!(in_quiet(13, 12, 14) && !in_quiet(14, 12, 14));
        assert!(!in_quiet(5, 8, 8));
    }
}
