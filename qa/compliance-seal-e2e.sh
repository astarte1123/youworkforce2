#!/usr/bin/env bash
# SIGILLO «Privacy e sicurezza verificate · GDPR · NIS2» (03/12/2026, docs/sigillo-privacy-sicurezza.md).
# Il sigillo deve essere VERO: compare solo se tutti i controlli automatici sono verdi.
#  - installazione di prova (orologio di prova, dati demo): niente sigillo all'accesso, nessun elenco esposto
#  - console: chi amministra vede i 9 controlli e cosa manca; gli altri utenti non vedono nulla
#  - conservazione proposta alle aziende nuove (Parametri della piattaforma); a 0 rosso, oltre il massimo
#    ammesso dal superadmin rosso, impostata verde subito (ricalcolo al salvataggio)
#  - regole del superadmin (04/12/2026): un controllo non richiesto non toglie il sigillo ma resta scritto
#    come non superato e non richiesto (console, pagina di accesso, documenti, verifica); cambio nel registro
#  - lingua dei documenti (SG-4): scelta dall'azienda in Parametri, non da chi genera
#  - codici di verifica dei documenti: impronta una volta sola, file identico/modificato, isolamento
#    tra aziende, ogni verifica nel registro attività
#  - esito dei backup con chiave dedicata (senza chiave 401), backup riuscito → verde, fallito → rosso
#  - collaudo della versione (compliance-gate.json): commit giusto e tutte le prove → verde; una prova
#    fallita o un altro commit → rosso
# Richiede YW_SEED_DEMO=1 (superadmin di QA). Ripristina chiave di backup e file di collaudo preesistenti.
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/lib/sa.sh"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" 2>/dev/null | head -1 | tr -d '\r'; }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
J=$(mktemp -d); R=$(python -c 'import random;print(random.randint(100000,999999))')

curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
mk_tenant(){ SA POST /api/superadmin/tenants "{\"slug\":\"$1\",\"name\":\"Prova sigillo $1\",\"admin_email\":\"a@$1.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\"]}" | py "d.get('id','')"; }
S1=cs$R; S2=cx$R
OLDKEY=$(q "SELECT key_hash||'|'||created_at FROM app.backup_report_key")
BR0=$(q "SELECT COALESCE(max(id),0) FROM app.backup_runs")
GATE=$(SA GET /api/superadmin/version | py "d.get('gate_path','')")
PB0=$(q "SELECT value #>> '{}' FROM app.platform_settings WHERE key='platform.public_base'")
# regole del sigillo com'erano (righe del DB, con autore e data): ripristinate alla fine, anche se la
# prova si interrompe
RKEYS="sigillo.richiesto_registro sigillo.richiesto_conservazione sigillo.richiesto_mfa sigillo.richiesto_https sigillo.richiesto_prova sigillo.richiesto_backup sigillo.richiesto_ai_sanitari sigillo.richiesto_canali sigillo.richiesto_prove sigillo.conservazione_max_giorni privacy.conservazione_predefinita_giorni"
RSQL="key LIKE 'sigillo.%' OR key='privacy.conservazione_predefinita_giorni'"
docker exec -i ywdb psql -U postgres -d youworkforce -qAtc "COPY (SELECT key,value,updated_by,updated_at FROM app.platform_settings WHERE $RSQL) TO STDOUT" > "$J/rules.bak"
pset(){ SA POST /api/superadmin/params "{\"key\":\"$1\",\"value\":$2}"; }
rules_restore(){
  # valori attraverso l'API (in uso subito), poi le righe identiche a prima (autore e data compresi)
  for k in $RKEYS; do v=$(awk -F'\t' -v k="$k" '$1==k{print $2}' "$J/rules.bak"); pset "$k" "${v:-null}" >/dev/null; done
  docker exec -i ywdb psql -U postgres -d youworkforce -qc "DELETE FROM app.platform_settings WHERE $RSQL" >/dev/null 2>&1
  docker exec -i ywdb psql -U postgres -d youworkforce -qc "COPY app.platform_settings(key,value,updated_by,updated_at) FROM STDIN" < "$J/rules.bak" >/dev/null 2>&1; }
# stato di partenza noto: predefiniti di prodotto (tutti richiesti, massimo 3650, proposta 1825)
for k in $RKEYS; do pset "$k" null >/dev/null; done
[ -n "$GATE" ] && [ -f "$GATE" ] && cp "$GATE" "$J/gate.bak"
T1=$(mk_tenant "$S1"); T2=$(mk_tenant "$S2")
cleanup(){
  rules_restore
  if [ -n "$PB0" ]; then SA POST /api/superadmin/params "{\"key\":\"platform.public_base\",\"value\":\"$PB0\"}" >/dev/null
  else SA POST /api/superadmin/params '{"key":"platform.public_base","value":null}' >/dev/null; fi
  if [ -f "$J/gate.bak" ]; then cp "$J/gate.bak" "$GATE"; elif [ -n "$GATE" ]; then rm -f "$GATE"; fi
  docker exec -i ywdb psql -U postgres -d youworkforce -qc "DELETE FROM app.backup_runs WHERE id > ${BR0:-0}" >/dev/null 2>&1
  if [ -n "$OLDKEY" ]; then
    docker exec -i ywdb psql -U postgres -d youworkforce -qc "UPDATE app.backup_report_key SET key_hash=split_part('$OLDKEY','|',1), created_at=split_part('$OLDKEY','|',2)::timestamptz" >/dev/null 2>&1
  else docker exec -i ywdb psql -U postgres -d youworkforce -qc "DELETE FROM app.backup_report_key" >/dev/null 2>&1; fi
  [ -n "$T1" ] && SA DELETE "/api/superadmin/tenants/$T1" "{\"slug\":\"$S1\"}" >/dev/null
  [ -n "$T2" ] && SA DELETE "/api/superadmin/tenants/$T2" "{\"slug\":\"$S2\"}" >/dev/null
  SA GET /api/superadmin/seal >/dev/null   # ricalcolo con lo stato ripristinato
  rm -rf "$J"; }
trap cleanup EXIT INT TERM
[ -n "$T1" ] && [ -n "$T2" ] && ok "due aziende di prova create" || { no "aziende" "T1=$T1 T2=$T2"; exit 1; }

login(){ curl -s -o /dev/null -c "$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $2" -d "{\"email\":\"$3\",\"password\":\"$4\"}"; }
as(){ local jar=$1 slug=$2; shift 2; curl -s -b "$jar" -H "x-tenant-slug: $slug" -H "x-csrf-token: $(awk '$6=="yw_csrf"{print $7}' "$jar" | tail -1)" -H 'content-type: application/json' "$@"; }
login "$J/a1" "$S1" "a@$S1.test" DirectPass9; login "$J/a2" "$S2" "a@$S2.test" DirectPass9
as "$J/a1" "$S1" -X POST "$BASE/api/users" -d "{\"email\":\"w@$S1.test\",\"role\":\"lavoratore\",\"password\":\"WorkPass9x\"}" >/dev/null
login "$J/w1" "$S1" "w@$S1.test" WorkPass9x

echo "== Accesso: installazione di prova, niente sigillo =="
P=$(curl -s "$BASE/api/seal")
echo "$P" | py "d['sealed']==False and 'checks' not in d" | grep -q True && ok "pagina di accesso: nessun sigillo e nessun elenco dei controlli esposto" || no "sigillo pubblico" "$P"

echo "== Console: chi amministra vede i 9 controlli, gli altri nulla =="
C=$(as "$J/a1" "$S1" -X POST "$BASE/api/compliance/recompute")
echo "$C" | py "d['sealed']==False and d['admin']==True and len(d['checks'])==9" | grep -q True && ok "amministratore: 9 controlli, sigillo assente" || no "stato admin" "$(echo "$C" | head -c 300)"
echo "$C" | py "[c['ok'] for c in d['checks'] if c['key']=='prova'][0]==False and 'prova' in [c for c in d['checks'] if c['key']=='prova'][0]['detail']" | grep -q True \
  && ok "«Nessuna modalità di prova attiva» rosso con la spiegazione" || no "controllo prova" "-"
echo "$C" | py "[c for c in d['checks'] if c['key']=='conservazione'][0]['ok']==True and '1825' in [c for c in d['checks'] if c['key']=='conservazione'][0]['detail']" | grep -q True \
  && ok "azienda nuova: conservazione proposta dalla piattaforma (1825 giorni), verde" || no "conservazione proposta" "$(echo "$C" | head -c 400)"
[ "$(q "SELECT value::text||'|'||(updated_by LIKE 'superadmin:%') FROM app.tenant_settings WHERE tenant_id='$T1' AND key='privacy.retention_days'")" = "1825|true" ] \
  && ok "proposta salvata nei Parametri dell'azienda (modificabile), autore il superadmin" || no "riga conservazione" "-"
[ "$(q "SELECT detail->>'conservazione_giorni' FROM app.audit_log WHERE action='create_tenant' AND detail->>'slug'='$S1'")" = "1825" ] \
  && ok "creazione dell'azienda nel registro con la conservazione proposta" || no "audit create_tenant" "-"
as "$J/a1" "$S1" -X POST "$BASE/api/settings/params" -d '{"key":"privacy.retention_days","value":0}' >/dev/null
C=$(as "$J/a1" "$S1" "$BASE/api/compliance")
echo "$C" | py "[c for c in d['checks'] if c['key']=='conservazione'][0]['ok']==False" | grep -q True && ok "conservazione a 0 (per sempre): rosso subito, senza «Ricontrolla»" || no "conservazione 0" "$(echo "$C" | head -c 300)"
echo "$C" | py "d['missing']>=1 and all('where' in c for c in d['checks'])" | grep -q True && ok "punti da completare contati, con il dove correggerli" || no "missing/where" "-"
W=$(as "$J/w1" "$S1" "$BASE/api/compliance")
[ "$(echo "$W" | py "sorted(d.keys())")" = "['sealed']" ] && ok "lavoratore: vede solo «niente sigillo», nessun dettaglio" || no "vista lavoratore" "$W"
[ "$(as "$J/w1" "$S1" -o /dev/null -w '%{http_code}' -X POST "$BASE/api/compliance/recompute")" = "403" ] && ok "lavoratore: «Ricontrolla adesso» negato" || no "recompute lavoratore" "-"

echo "$C" | py "all(('superadmin' not in c['detail'] and 'collaudo' not in c['detail']) for c in d['checks'] if c['key'] in ('mfa','prove') and not c['ok'])" | grep -q True   && ok "amministratore dell'azienda: nessun dettaglio interno dell'installazione (superadmin, prove)" || no "dettagli installazione" "$(echo "$C" | head -c 400)"

echo "== Conservazione impostata -> verde subito; oltre il massimo del superadmin -> rossa =="
as "$J/a1" "$S1" -X POST "$BASE/api/settings/params" -d '{"key":"privacy.retention_days","value":365}' >/dev/null
C=$(as "$J/a1" "$S1" "$BASE/api/compliance")
echo "$C" | py "[c for c in d['checks'] if c['key']=='conservazione'][0]['ok']" | grep -q True && ok "conservazione a 365 giorni: verde" || no "conservazione dopo" "$(echo "$C" | head -c 300)"
as "$J/a2" "$S2" -X POST "$BASE/api/settings/params" -d '{"key":"privacy.retention_days","value":0}' >/dev/null
C2=$(as "$J/a2" "$S2" "$BASE/api/compliance")
echo "$C2" | py "[c for c in d['checks'] if c['key']=='conservazione'][0]['ok']" | grep -q False && ok "l'altra azienda ha il suo esito (controlli per azienda)" || no "isolamento stato" "-"
pset sigillo.conservazione_max_giorni 300 >/dev/null; sleep 2
C=$(as "$J/a1" "$S1" "$BASE/api/compliance")
echo "$C" | py "[c for c in d['checks'] if c['key']=='conservazione'][0]['detail']" | grep -q "massimo ammesso per il sigillo è 300" && ok "massimo del superadmin a 300 giorni: 365 non basta più (ricalcolo subito)" || no "conservazione massimo" "$(echo "$C" | head -c 400)"
[ "$(q "SELECT detail->>'value' FROM app.audit_log WHERE tenant_id IS NULL AND action='platform_setting_set' AND detail->>'key'='sigillo.conservazione_max_giorni' ORDER BY at DESC LIMIT 1")" = "300" ] \
  && ok "cambio della regola nel registro della piattaforma, con il valore" || no "audit regola" "-"
pset sigillo.conservazione_max_giorni null >/dev/null; sleep 2

echo "== Codici di verifica dei documenti =="
D=$(as "$J/w1" "$S1" -X POST "$BASE/api/documents" -d '{"title":"Report sicurezza 00b7 prova","format":"pdf"}')
CODE=$(echo "$D" | py "d.get('code','')")
echo "$CODE" | grep -Eq '^YW-[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}$' && ok "codice di verifica generato ($CODE)" || no "codice" "$D"
echo "$D" | py "d['sealed']" | grep -q False && ok "documento senza sigillo (controlli non tutti verdi)" || no "sealed doc" "$D"
H1=$(python -c "import hashlib;print(hashlib.sha256(b'pdf-originale-$R').hexdigest())"); H2=$(python -c "import hashlib;print(hashlib.sha256(b'pdf-modificato').hexdigest())")
[ "$(as "$J/w1" "$S1" -o /dev/null -w '%{http_code}' -X PUT "$BASE/api/documents/$CODE/hash" -d "{\"sha256\":\"$H1\"}")" = "200" ] && ok "impronta del file registrata" || no "impronta" "-"
[ "$(as "$J/w1" "$S1" -o /dev/null -w '%{http_code}' -X PUT "$BASE/api/documents/$CODE/hash" -d "{\"sha256\":\"$H2\"}")" = "409" ] && ok "impronta non sostituibile (seconda volta 409)" || no "impronta riscritta" "-"
[ "$(as "$J/a1" "$S1" -o /dev/null -w '%{http_code}' -X PUT "$BASE/api/documents/$CODE/hash" -d "{\"sha256\":\"$H2\"}")" = "409" ] && ok "un altro utente non può mettere l'impronta" || no "impronta altro utente" "-"
V=$(as "$J/a1" "$S1" -X POST "$BASE/api/documents/verify" -d "{\"code\":\"${CODE,,}\",\"sha256\":\"$H1\"}")
echo "$V" | py "d['found'] and d['file']=='identico' and d['title'].startswith('Report sicurezza')" | grep -q True && ok "verifica: autentico e identico (codice scritto in minuscolo)" || no "verifica identico" "$V"
V=$(as "$J/a1" "$S1" -X POST "$BASE/api/documents/verify" -d "{\"code\":\"$CODE\",\"sha256\":\"$H2\"}")
echo "$V" | py "d['file']" | grep -q modificato && ok "verifica: file modificato riconosciuto" || no "verifica modificato" "$V"
V=$(as "$J/a2" "$S2" -X POST "$BASE/api/documents/verify" -d "{\"code\":\"$CODE\"}")
echo "$V" | py "d['found']" | grep -q False && ok "un'altra azienda non trova il codice (isolamento)" || no "isolamento codice" "$V"
V=$(as "$J/a1" "$S1" -X POST "$BASE/api/documents/verify" -d '{"code":"YW-ZZZZ-ZZZZ-ZZZZ"}')
echo "$V" | py "d['found']" | grep -q False && ok "codice inesistente: non trovato" || no "codice inesistente" "$V"
NA=$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$T1' AND action='documento_verifica'")
[ "$NA" -ge 3 ] && ok "ogni verifica nel registro attività ($NA righe)" || no "audit verifica" "$NA"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$T2' AND action='documento_verifica' AND detail->>'trovato'='false'")" = "1" ] && ok "anche la verifica fallita dell'altra azienda è registrata (nella sua)" || no "audit altra azienda" "-"
[ "$(as "$J/a1" "$S1" -o /dev/null -w '%{http_code}' -X POST "$BASE/api/documents" -d '{"title":"x","format":"exe"}')" = "400" ] && ok "formato non previsto rifiutato" || no "formato" "-"

echo "== Lingua dei documenti scelta dall'azienda (SG-4) =="
echo "$D" | py "d.get('lang')" | grep -qx it && ok "lingua dei documenti predefinita: italiano" || no "lingua predefinita" "$D"
P=$(as "$J/a1" "$S1" "$BASE/api/settings/params" | py "[p for p in d['params'] if p['key']=='documenti.lingua'][0]")
echo "$P" | grep -q "'type': 'choice'" && echo "$P" | grep -q "'label': 'Italiano'" && echo "$P" | grep -q "'label': 'English'"   && ok "Parametri › Documenti: scelta con nomi leggibili (Italiano, English)" || no "parametro lingua" "$P"
E=$(as "$J/a1" "$S1" -X POST "$BASE/api/settings/params" -d '{"key":"documenti.lingua","value":"fr"}')
echo "$E" | grep -q "Italiano, English" && ok "lingua non prevista rifiutata con le voci ammesse" || no "lingua fr" "$E"
as "$J/a1" "$S1" -X POST "$BASE/api/settings/params" -d '{"key":"documenti.lingua","value":"en"}' >/dev/null
DE=$(as "$J/w1" "$S1" -X POST "$BASE/api/documents" -d '{"title":"Report in inglese","format":"md"}')
echo "$DE" | py "d.get('lang')" | grep -qx en && ok "documento di un lavoratore (console in italiano): lingua dell'azienda, inglese" || no "lingua en" "$DE"
DO=$(as "$J/a2" "$S2" -X POST "$BASE/api/documents" -d '{"title":"Altra azienda","format":"md"}')
echo "$DO" | py "d.get('lang')" | grep -qx it && ok "un'altra azienda resta in italiano" || no "lingua altra azienda" "$DO"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$T1' AND action='setting_set' AND detail->>'key'='documenti.lingua'")" = "1" ] && ok "cambio della lingua nel registro attività" || no "audit lingua" "-"
as "$J/a1" "$S1" -X POST "$BASE/api/settings/params" -d '{"key":"documenti.lingua","value":null}' >/dev/null
DI=$(as "$J/w1" "$S1" -X POST "$BASE/api/documents" -d '{"title":"Di nuovo italiano","format":"md"}')
echo "$DI" | py "d.get('lang')" | grep -qx it && ok "ripristinato il predefinito: di nuovo italiano" || no "lingua ripristino" "$DI"

echo "== Regole del superadmin: controlli non richiesti =="
SS=$(SA GET /api/superadmin/seal)
echo "$SS" | py "len(d['rules'])==9 and all(r['required'] for r in d['rules']) and d['retention_max_days']==3650" | grep -q True && ok "predefiniti: 9 regole, tutte richieste; massimo 3650 giorni" || no "regole predefinite" "$(echo "$SS" | head -c 300)"
[ "$(q "SELECT count(*) FROM app.platform_settings WHERE key LIKE 'sigillo.richiesto_%'")" = "9" ] || true
C=$(as "$J/a1" "$S1" -X POST "$BASE/api/compliance/recompute")
OFF=$(echo "$C" | py "' '.join(c['key'] for c in d['checks'] if not c['ok'])")
for k in $OFF; do pset "sigillo.richiesto_$k" 0 >/dev/null; done
C=$(as "$J/a1" "$S1" "$BASE/api/compliance")
echo "$C" | py "d['sealed']==True and d['missing']==0 and d['not_required']==len('$OFF'.split())" | grep -q True && ok "controlli rossi non richiesti ($OFF): il sigillo compare" || no "sigillo con regole" "$(echo "$C" | head -c 500)"
echo "$C" | py "all((not c['ok']) and c['required']==False for c in d['checks'] if c['key'] in '$OFF'.split())" | grep -q True && ok "i controlli non richiesti restano NON superati (esito vero), segnati come non richiesti" || no "esito vero" "-"
P=$(curl -s "$BASE/api/seal")
echo "$P" | py "d['sealed']==True and any(c['required']==False and not c['ok'] for c in d['checks'])" | grep -q True && ok "pagina di accesso: sigillo con l'elenco che dice cosa non è richiesto" || no "sigillo pubblico con regole" "$(echo "$P" | head -c 300)"
D=$(as "$J/w1" "$S1" -X POST "$BASE/api/documents" -d '{"title":"Documento con regole","format":"pdf"}')
CODE2=$(echo "$D" | py "d.get('code','')")
echo "$D" | py "d['sealed']==True and len(d['not_required'])==len('$OFF'.split())" | grep -q True && ok "documento con timbro e i controlli non richiesti scritti" || no "documento con regole" "$D"
V=$(as "$J/a1" "$S1" -X POST "$BASE/api/documents/verify" -d "{\"code\":\"$CODE2\"}")
echo "$V" | py "d['sealed']==True and len(d['not_required'])>=1" | grep -q True && ok "verifica del documento: dice quali controlli non erano richiesti" || no "verifica con regole" "$V"
FIRST=$(echo "$OFF" | awk '{print $1}')
pset "sigillo.richiesto_$FIRST" 1 >/dev/null
C=$(as "$J/a1" "$S1" "$BASE/api/compliance")
echo "$C" | py "d['sealed']" | grep -q False && ok "regola «$FIRST» di nuovo richiesta: il sigillo sparisce subito" || no "regola riattivata" "$(echo "$C" | head -c 300)"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id IS NULL AND action='platform_setting_set' AND detail->>'key' LIKE 'sigillo.richiesto_%' AND at > now()-interval '5 minutes'")" -ge 2 ] && ok "ogni cambio delle regole nel registro della piattaforma" || no "audit regole" "-"
[ "$(curl -s -o /dev/null -w '%{http_code}' -b "$J/a1" -H "x-tenant-slug: $S1" -H "x-csrf-token: $(awk '$6=="yw_csrf"{print $7}' "$J/a1" | tail -1)" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/params" -d '{"key":"sigillo.richiesto_prova","value":0}')" != "200" ] \
  && ok "l'amministratore di un'azienda non può cambiare le regole" || no "regole da admin azienda" "-"
for k in $OFF; do pset "sigillo.richiesto_$k" null >/dev/null; done

echo "== Backup notturno: chiave dedicata =="
[ "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/api/system/backup-report" -H 'content-type: application/json' -d '{"ok":true}')" = "401" ] && ok "esito del backup senza chiave: 401" || no "backup senza chiave" "-"
[ "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/api/system/backup-report" -H 'authorization: Bearer ywb_sbagliata' -H 'content-type: application/json' -d '{"ok":true}')" = "401" ] && ok "chiave sbagliata: 401" || no "backup chiave sbagliata" "-"
KEY=$(SA POST /api/superadmin/seal/backup-key | py "d.get('key','')")
[ "$(q "SELECT count(*) FROM app.backup_report_key WHERE key_hash LIKE '%$KEY%'")" = "0" ] && [ -n "$KEY" ] && ok "chiave creata; nel DB solo l'impronta" || no "chiave in chiaro" "-"
curl -s -o /dev/null -X POST "$BASE/api/system/backup-report" -H "authorization: Bearer $KEY" -H 'content-type: application/json' -d '{"ok":true,"size_bytes":123456,"detail":"pg_dump prova"}'
S=$(SA GET /api/superadmin/seal)
echo "$S" | py "[c for c in d['checks'] if c['key']=='backup'][0]['ok']" | grep -q True && ok "backup riuscito: «Backup della notte riuscito» verde" || no "backup verde" "$(echo "$S" | head -c 400)"
curl -s -o /dev/null -X POST "$BASE/api/system/backup-report" -H "authorization: Bearer $KEY" -H 'content-type: application/json' -d '{"ok":false,"detail":"disco pieno"}'
S=$(SA GET /api/superadmin/seal)
echo "$S" | py "[c for c in d['checks'] if c['key']=='backup'][0]['ok']" | grep -q False && ok "backup fallito: rosso subito" || no "backup rosso" "-"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id IS NULL AND action='backup_key_rotate' AND at > now()-interval '5 minutes'")" -ge 1 ] && ok "creazione della chiave nel registro della piattaforma" || no "audit chiave" "-"
# lo script vero (scripts/yw-backup.sh): pg_dump del database, rilettura con pg_restore, esito al core
BK="$J/backup"; mkdir -p "$BK"
YW_URL="$BASE" YW_BACKUP_REPORT_KEY="$KEY" YW_BACKUP_DIR="$BK" YW_BACKUP_DOCKER=ywdb bash "$HERE/../scripts/yw-backup.sh" > "$J/bk.out" 2>&1
NB=$(ls "$BK"/youworkforce-*.dump 2>/dev/null | wc -l)
[ "$NB" = "1" ] && [ "$(q "SELECT count(*) FROM app.backup_runs WHERE id > $BR0 AND ok AND size_bytes > 100000 AND detail LIKE '%pg_restore%'")" = "1" ] \
  && ok "script di backup: dump riletto e esito registrato ($(grep -oE '[0-9]+ byte' "$J/bk.out" | tail -1))" || no "script di backup" "$(tail -3 "$J/bk.out")"
S=$(SA GET /api/superadmin/seal)
echo "$S" | py "[c for c in d['checks'] if c['key']=='backup'][0]['ok']" | grep -q True && ok "dopo lo script: backup verde" || no "backup verde dopo script" "-"
YW_URL="$BASE" YW_BACKUP_REPORT_KEY="$KEY" YW_BACKUP_DIR="$BK" YW_BACKUP_DOCKER=ywdb-inesistente bash "$HERE/../scripts/yw-backup.sh" > "$J/bk2.out" 2>&1; RC2=$?
[ "$RC2" = "1" ] && ok "script di backup: dump fallito -> uscita 1 (fallito ma registrato)" || no "uscita dump fallito" "rc=$RC2"
# esito rifiutato dal core (chiave sbagliata): lo script non deve uscire come se fosse andato tutto bene
YW_URL="$BASE" YW_BACKUP_REPORT_KEY="ywb_chiave_sbagliata" YW_BACKUP_DIR="$BK" YW_BACKUP_DOCKER=ywdb-inesistente bash "$HERE/../scripts/yw-backup.sh" > "$J/bk3.out" 2>&1; RC3=$?
[ "$RC3" = "2" ] && grep -q "NON registrato" "$J/bk3.out" && ok "script di backup: esito non accettato dal core -> uscita 2 e messaggio" || no "esito non registrato" "rc=$RC3 $(tail -2 "$J/bk3.out")"
[ "$(q "SELECT count(*) FROM app.backup_runs WHERE id > $BR0 AND NOT ok AND detail LIKE 'pg_dump non riuscito%'")" = "1" ] && ok "script di backup: un dump fallito viene segnalato al core" || no "script backup fallito" "$(tail -3 "$J/bk2.out")"
S=$(SA GET /api/superadmin/seal)
echo "$S" | py "[c for c in d['checks'] if c['key']=='backup'][0]['ok']" | grep -q False && ok "dopo il dump fallito: backup rosso" || no "backup rosso dopo script" "-"

echo "== Indirizzo pubblico in https: cookie sempre sicuri =="
plain=$(curl -s -D - -o /dev/null -X POST "http://127.0.0.1:${BASE##*:}/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $S1" -d "{\"email\":\"a@$S1.test\",\"password\":\"DirectPass9\"}" | grep -i '^set-cookie: yw_session' | grep -ci 'secure')
SA POST /api/superadmin/params '{"key":"platform.public_base","value":"https://yw.collaudo.test"}' >/dev/null
sec=$(curl -s -D - -o /dev/null -X POST "http://127.0.0.1:${BASE##*:}/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $S1" -d "{\"email\":\"a@$S1.test\",\"password\":\"DirectPass9\"}" | grep -i '^set-cookie: yw_session' | grep -ci 'secure')
[ "$plain" = "0" ] && [ "$sec" = "1" ] && ok "con l'indirizzo pubblico in https il cookie di sessione è Secure anche in chiaro da indirizzo IP" || no "cookie secure https" "prima=$plain dopo=$sec"
S=$(SA GET /api/superadmin/seal)
echo "$S" | py "[c for c in d['checks'] if c['key']=='https'][0]['ok']" | grep -q True && ok "«Collegamento cifrato e cookie sicuri» verde con l'indirizzo in https" || no "https verde" "-"
if [ -n "$PB0" ]; then SA POST /api/superadmin/params "{\"key\":\"platform.public_base\",\"value\":\"$PB0\"}" >/dev/null
else SA POST /api/superadmin/params '{"key":"platform.public_base","value":null}' >/dev/null; fi

echo "== Collaudo della versione =="
COMMIT=$(SA GET /api/superadmin/version | py "d['commit']")
SUITES=$(SA GET /api/superadmin/version | py "' '.join(d['required_suites'])")
echo "$SUITES" | grep -q compliance-seal-e2e && ok "questa prova è tra quelle richieste dal collaudo" || no "suite richieste" "$SUITES"
mkgate(){ python - "$GATE" "$1" "$2" $SUITES <<'PYG'
import json,sys
p,commit,fail=sys.argv[1],sys.argv[2],sys.argv[3]
json.dump({"commit":commit,"at":"2026-12-03T10:00:00Z","passed":True,
  "suites":[{"name":n,"passed":5,"failed":(1 if n==fail else 0)} for n in sys.argv[4:]]},open(p,"w"))
PYG
}
if echo "$COMMIT" | grep -Eq '^[0-9a-f]{40}-dirty$' && [ -n "$GATE" ]; then
  # eseguibile compilato con modifiche non registrate (sviluppo): mai collaudato, anche con lo stesso commit
  mkgate "$COMMIT" none; S=$(SA GET /api/superadmin/seal)
  echo "$S" | py "[c for c in d['checks'] if c['key']=='prove'][0]['detail']" | grep -q "modifiche non registrate" && ok "eseguibile con modifiche non registrate: collaudo rosso anche con lo stesso commit" || no "collaudo dirty" "$(echo "$S" | head -c 500)"
  mkgate "0000000000000000000000000000000000000000" none; S=$(SA GET /api/superadmin/seal)
  echo "$S" | py "[c for c in d['checks'] if c['key']=='prove'][0]['ok']" | grep -q False && ok "collaudo di un'altra versione: rosso" || no "collaudo altra versione" "-"
elif echo "$COMMIT" | grep -Eq '^[0-9a-f]{40}$' && [ -n "$GATE" ]; then
  mkgate "$COMMIT" none; S=$(SA GET /api/superadmin/seal)
  echo "$S" | py "[c for c in d['checks'] if c['key']=='prove'][0]['ok']" | grep -q True && ok "collaudo di questa versione, tutte le prove: verde" || no "collaudo verde" "$(echo "$S" | head -c 500)"
  mkgate "$COMMIT" csrf-hardening; S=$(SA GET /api/superadmin/seal)
  echo "$S" | py "[c for c in d['checks'] if c['key']=='prove'][0]['detail']" | grep -q "csrf-hardening" && ok "una prova fallita: rosso e nominata" || no "collaudo prova fallita" "-"
  mkgate "0000000000000000000000000000000000000000" none; S=$(SA GET /api/superadmin/seal)
  echo "$S" | py "[c for c in d['checks'] if c['key']=='prove'][0]['ok']" | grep -q False && ok "collaudo di un'altra versione: rosso" || no "collaudo altra versione" "-"
else no "versione installata" "commit=$COMMIT gate=$GATE"; fi
echo "$S" | py "d['sealed']" | grep -q False && ok "installazione di prova: il sigillo resta spento anche con backup e collaudo" || no "sigillo superadmin" "-"

echo "compliance-seal: $PASS passed, $FAIL failed"
[ "$FAIL" = "0" ]
