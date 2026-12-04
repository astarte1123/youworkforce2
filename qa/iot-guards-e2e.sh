#!/usr/bin/env bash
# Audit 30/11/2026, lotto IoT medi/bassi (IO-23..IO-37): prove sul core vero (senza TEST_CLOCK).
#  - IO-26 letture IoT: il lavoratore riceve 403, l'operatore ristretto a una sede non vede le altre
#  - IO-25 istruzioni di attivazione: HTTP senza token nell'URL, MQTT con la porta vera e l'avviso
#  - IO-33 comandi: scadenza («scaduto», non più consegnato) e conferma esplicita del dispositivo
#  - IO-34 dieci campioni insieme sopra soglia = UN solo alert (indice unico)
#  - IO-30 campione arretrato: l'ultimo contatto non torna indietro; l'allarme porta l'ora della misura
#  - IO-29/IO-35 sensore mai collegato e soglia di silenzio predefinita dell'azienda (watchdog vero)
#  - IO-31 eliminazione di una regola registrata nel registro attività
#  - IO-28 conservazione: telemetria, alert chiusi e comandi conclusi cancellati; il resto no
#  - IO-27 analisi AI dello scenario: permesso + interruttore AI (spento di base)
#  - IO-23 MQTT: token revocato => la connessione aperta si chiude; azienda sospesa => solo salva-vita (SL-11)
#  - IO-24 MQTT: limite dei collegamenti non autenticati per indirizzo; CONNECT entro il tempo
#  - IO-35 parametri MQTT/IoT nel registro Parametri
#  - IO-32 controllo owner_pool con generici annidati
# Tenant usa-e-getta.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
MQTT_HOST="${MQTT_HOST:-127.0.0.1}"; MQTT_PORT="${MQTT_PORT:-1883}"
HERE="$(cd "$(dirname "$0")" && pwd)"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1"; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
sa(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="iog$R"
TID=$(sa POST /api/superadmin/tenants "{\"slug\":\"$SLUG\",\"name\":\"Iot guards $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"iot\",\"loneworker\",\"assistant\"]}" | py "d.get('id','')")
trap 'sa POST "/api/superadmin/tenants/$TID/status" "{\"status\":\"attivo\"}" >/dev/null; curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
now_off(){ python -c "import datetime as d;print((d.datetime.now(d.timezone.utc)+d.timedelta(seconds=$1)).strftime('%Y-%m-%dT%H:%M:%SZ'))"; }

login A "a@$SLUG.test" DirectPass9
W=$(call A POST /api/users "{\"email\":\"w@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"Pass$R!x\"}" | py "d['id']")
OP=$(call A POST /api/users "{\"email\":\"op@$SLUG.test\",\"role\":\"operatore\",\"password\":\"Pass$R!x\"}" | py "d['id']")
SA_=$(call A POST /api/sites '{"name":"Sede A"}' | py "d['id']"); SB=$(call A POST /api/sites '{"name":"Sede B"}' | py "d['id']")
call A POST "/api/users/$OP/sites" "{\"site_ids\":[\"$SA_\"]}" >/dev/null
login W "w@$SLUG.test" "Pass$R!x"; login OP "op@$SLUG.test" "Pass$R!x"

# ---------------- IO-25 istruzioni di collegamento ----------------
ACT=$(call A POST /api/iot/activate "{\"blueprint\":\"cold-chain\",\"external_id\":\"cella-$R\",\"label\":\"Cella $R\",\"site_id\":\"$SB\"}")
DB_=$(echo "$ACT" | py "d['device_id']"); TOKB=$(echo "$ACT" | py "d['token']")
U=$(echo "$ACT" | py "d['connect'].get('url')"); HN=$(echo "$ACT" | py "d['connect'].get('header_name')")
[ "$U" = "/api/ingress/telemetry" ] && ok "IO-25 HTTP: indirizzo senza token ($U)" || no "url http" "$U"
[ "$HN" = "x-ingest-token" ] && [ "$(echo "$ACT" | py "d['connect'].get('header_value')==d['token']")" = "True" ] && ok "IO-25 HTTP: segreto nell'intestazione x-ingest-token" || no "header http" "$HN"
ACTM=$(call A POST /api/iot/activate "{\"blueprint\":\"air-quality\",\"external_id\":\"aria-$R\",\"site_id\":\"$SA_\"}")
DM=$(echo "$ACTM" | py "d['device_id']"); TOKM=$(echo "$ACTM" | py "d['token']")
MP=$(echo "$ACTM" | py "d['connect'].get('port')"); MT=$(echo "$ACTM" | py "d['connect'].get('tls')"); MW=$(echo "$ACTM" | py "d['connect'].get('plain_warning')")
[ "$MP" = "$MQTT_PORT" ] && ok "IO-25 MQTT: porta reale del broker ($MP)" || no "porta mqtt" "$MP"
[ "$MT" = "False" ] && [ "$MW" = "True" ] && echo "$ACTM" | py "d['connect']['note']" | grep -q "SENZA cifratura" && ok "IO-25 MQTT in chiaro: avviso «token leggibile» nelle istruzioni" || no "avviso chiaro" "$MT $MW"

# ---------------- IO-34 dedup concorrente ----------------
ing(){ curl -s -o /dev/null -w "%{http_code}" -X POST "$BASE/api/ingress/telemetry" -H "x-ingest-token: $1" -H 'content-type: application/json' -d "$2"; }
C=$(ing "$TOKB" '{"values":{"temperature":4}}'); [ "$C" = "200" ] && ok "ingest con token in intestazione: 200" || no "ingest header" "$C"
seq 10 | xargs -P10 -I{} curl -s -o /dev/null -X POST "$BASE/api/ingress/telemetry" -H "x-ingest-token: $TOKB" -H 'content-type: application/json' -d '{"values":{"temperature":20}}'
sleep 1
NA=$(sql "SELECT count(*) FROM app.iot_alerts WHERE tenant_id='$TID' AND device_id='$DB_' AND kind='soglia' AND state<>'chiuso'")
OC=$(sql "SELECT occurrences FROM app.iot_alerts WHERE tenant_id='$TID' AND device_id='$DB_' AND kind='soglia' AND state<>'chiuso'")
[ "$NA" = "1" ] && [ "$OC" = "10" ] && ok "IO-34 10 campioni insieme sopra soglia: 1 alert, 10 occorrenze" || no "dedup" "alert=$NA occ=$OC"
[ -n "$(sql "SELECT 1 FROM pg_indexes WHERE indexname='iot_alerts_open_uniq'")" ] && ok "IO-34 indice unico parziale presente" || no "indice" "-"

# ---------------- IO-26 permessi e sedi ----------------
for p in /api/iot/alerts /api/iot/alerts/summary /api/iot/monitor /api/sensor-rules "/api/iot/devices/$DB_/commands" /api/scenarios/smart_farming/dashboard; do
  C=$(code W GET "$p"); [ "$C" = "403" ] && ok "IO-26 lavoratore: $p -> 403" || no "lavoratore $p" "$C"
done
[ "$(call W GET /api/scenarios)" = "[]" ] && ok "IO-26 lavoratore: nessun cruscotto IoT nel menu" || no "scenari lavoratore" "-"
C=$(code W POST /api/scenarios/smart_farming/ai-analysis '{"save":true}'); [ "$C" = "403" ] && ok "IO-27 lavoratore: analisi AI dello scenario -> 403" || no "ai lavoratore" "$C"
[ "$(code A GET /api/iot/alerts)" = "200" ] && ok "IO-26 amministratore: alert IoT 200" || no "admin alert" "-"
NB=$(call OP GET /api/iot/alerts | py "sum(1 for a in d if a['device_id']=='$DB_')")
[ "$NB" = "0" ] && ok "IO-26 operatore della Sede A: non vede l'alert del sensore della Sede B" || no "acl alert" "$NB"
NM=$(call OP GET /api/iot/monitor | py "sorted(x['external_id'] for x in d['devices'])")
[ "$NM" = "['aria-$R']" ] && ok "IO-26 operatore della Sede A: monitoraggio solo con i sensori della sua sede" || no "acl monitor" "$NM"
# il riepilogo conta esattamente gli alert aperti che l'operatore vede (nessuno della Sede B, riga sopra);
# non «0»: con l'orologio di test avanti il sensore della Sede A, mai collegato, ha già il suo alert offline
NV=$(call OP GET /api/iot/alerts | py "sum(1 for a in d if a['state']!='chiuso')"); NS=$(call OP GET /api/iot/alerts/summary | py "d['open']")
[ -n "$NS" ] && [ "$NS" = "$NV" ] && ok "IO-26 operatore: il riepilogo non conta gli alert della Sede B ($NS = alert visibili)" || no "acl summary" "riepilogo=$NS visibili=$NV"
C=$(code OP GET "/api/iot/devices/$DB_/commands"); [ "$C" = "403" ] && ok "IO-26 operatore: comandi di un sensore di un'altra sede -> 403" || no "acl comandi" "$C"
AL=$(call A GET /api/iot/alerts | py "[a for a in d if a['device_id']=='$DB_'][0]")
echo "$AL" | grep -q "'metric_label'" && echo "$AL" | grep -q "'label': 'Temperatura cella troppo alta'" && ok "IO-36 alert con dati strutturati (nome metrica, unità, etichetta della regola)" || no "alert strutturato" "$AL"

# ---------------- IO-30 campione arretrato ----------------
# riferimento = ultimo contatto registrato + 1 min (vale anche con l'orologio di test del core)
T_NOW=$(python -c "import datetime as d;b='$(sql "SELECT to_char(COALESCE(last_telemetry_at,now()) AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') FROM app.devices WHERE id='$DB_'")';t=d.datetime.strptime(b,'%Y-%m-%dT%H:%M:%SZ')+d.timedelta(minutes=1);print(t.strftime('%Y-%m-%dT%H:%M:%SZ'))")
T_OLD=$(python -c "import datetime as d;t=d.datetime.strptime('$T_NOW','%Y-%m-%dT%H:%M:%SZ')-d.timedelta(hours=2);print(t.strftime('%Y-%m-%dT%H:%M:%SZ'))")
ing "$TOKB" "{\"ts\":\"$T_NOW\",\"values\":{\"temperature\":5}}" >/dev/null
ing "$TOKB" "{\"ts\":\"$T_OLD\",\"values\":{\"temperature\":5}}" >/dev/null
LT=$(sql "SELECT to_char(last_telemetry_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') FROM app.devices WHERE id='$DB_'")
[ "$LT" = "$T_NOW" ] && ok "IO-30 campione di 2 ore fa: l'ultimo contatto resta quello recente" || no "last_telemetry_at" "$LT vs $T_NOW"
T_M=$(now_off -60)
ing "$TOKB" "{\"ts\":\"$T_M\",\"values\":{\"temperature\":30}}" >/dev/null; sleep 1
ETS=$(sql "SELECT to_char(origin_ts AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') FROM app.events WHERE tenant_id='$TID' AND source='iot' ORDER BY received_ts DESC LIMIT 1")
[ "$ETS" = "$T_M" ] && ok "IO-30 l'allarme di sicurezza porta l'ora della misura ($ETS), non quella di arrivo" || no "ts allarme" "$ETS vs $T_M"

# ---------------- IO-33 comandi ----------------
CM=$(call A POST "/api/iot/devices/$DB_/command" '{"method":"set_out","params":{"on":true}}')
CID=$(echo "$CM" | py "d['id']")
EXM=$(sql "SELECT round(extract(epoch from expires_at-created_at)/60) FROM app.iot_commands WHERE id='$CID'")
[ "$EXM" = "60" ] && ok "IO-33 nuovo comando: scade dopo 60 minuti (predefinito)" || no "scadenza" "$EXM"
sql "UPDATE app.iot_commands SET expires_at=now()-interval '1 minute' WHERE id='$CID'" >/dev/null
P=$(curl -s "$BASE/api/ingress/pull" -H "x-ingest-token: $TOKB")
[ "$(echo "$P" | py "len(d['commands'])")" = "0" ] && ok "IO-33 comando scaduto: il pull non lo consegna" || no "pull scaduto" "$P"
[ "$(sql "SELECT status FROM app.iot_commands WHERE id='$CID'")" = "scaduto" ] && ok "IO-33 comando scaduto: stato «scaduto»" || no "stato scaduto" "-"
call A POST /api/settings/params '{"key":"iot.comandi_scadenza_min","value":5}' >/dev/null
CID2=$(call A POST "/api/iot/devices/$DB_/command" '{"method":"set_out","params":{"on":false}}' | py "d['id']")
[ "$(sql "SELECT round(extract(epoch from expires_at-created_at)/60) FROM app.iot_commands WHERE id='$CID2'")" = "5" ] && ok "IO-33 scadenza da Parametri (5 minuti)" || no "scadenza param" "-"
P=$(curl -s "$BASE/api/ingress/pull" -H "x-ingest-token: $TOKB")
[ "$(echo "$P" | py "[c['id'] for c in d['commands']]==['$CID2'] and d['ack_url']=='/api/ingress/ack'")" = "True" ] && ok "IO-33 pull: comando valido consegnato con l'indirizzo di conferma" || no "pull" "$P"
[ "$(sql "SELECT status FROM app.iot_commands WHERE id='$CID2'")" = "sent" ] && ok "IO-33 dopo il pull: «inviato, non confermato»" || no "sent" "-"
AK=$(curl -s -X POST "$BASE/api/ingress/ack" -H "x-ingest-token: $TOKM" -H 'content-type: application/json' -d "{\"ids\":[\"$CID2\"]}" | py "d.get('acked')")
[ "$AK" = "0" ] && ok "IO-33 un altro dispositivo non può confermare il comando" || no "ack altrui" "$AK"
AK=$(curl -s -X POST "$BASE/api/ingress/ack" -H "x-ingest-token: $TOKB" -H 'content-type: application/json' -d "{\"ids\":[\"$CID2\"],\"result\":\"uscita spenta\"}" | py "d.get('acked')")
[ "$AK" = "1" ] && [ "$(sql "SELECT status||'|'||result FROM app.iot_commands WHERE id='$CID2'")" = "acked|uscita spenta" ] && ok "IO-33 conferma del dispositivo: «confermato» con l'esito" || no "ack" "$AK"
ST=$(call A GET "/api/iot/devices/$DB_/commands" | py "sorted(c['status'] for c in d)")
[ "$ST" = "['acked', 'scaduto']" ] && ok "IO-33 storico comandi in console: confermato + scaduto" || no "storico" "$ST"

# ---------------- IO-31 eliminazione regola registrata ----------------
RID=$(call A POST /api/sensor-rules '{"metric":"gas","op":">=","threshold":50,"etype":"sensore_critico","label":"Gas alto"}' | py "d['id']")
C=$(code A DELETE "/api/sensor-rules/$RID")
AU=$(sql "SELECT detail->>'metric'||'|'||(detail->>'threshold')||'|'||actor FROM app.audit_log WHERE tenant_id='$TID' AND action='sensor_rule_delete' ORDER BY at DESC LIMIT 1")
[ "$C" = "200" ] && [ "$AU" = "gas|50.0|a@$SLUG.test" ] && ok "IO-31 regola eliminata: nel registro attività chi e cosa ($AU)" || no "audit delete" "$C $AU"

# ---------------- IO-29 / IO-35 watchdog offline ----------------
ACT2=$(call A POST /api/iot/activate "{\"blueprint\":\"tank-level\",\"external_id\":\"mai-$R\",\"label\":\"Serbatoio mai collegato $R\"}")
DN=$(echo "$ACT2" | py "d['device_id']")
sql "UPDATE app.devices SET offline_after_s=60, created_at=now()-interval '10 minutes' WHERE id='$DN'" >/dev/null
ACT3=$(call A POST /api/iot/activate "{\"blueprint\":\"door-contact\",\"external_id\":\"porta-$R\",\"label\":\"Porta $R\"}")
DD=$(echo "$ACT3" | py "d['device_id']")
sql "UPDATE app.devices SET offline_after_s=NULL, created_at=now()-interval '10 minutes' WHERE id='$DD'" >/dev/null
call A POST /api/settings/params '{"key":"iot.silenzio_predefinito_min","value":5}' >/dev/null
for i in $(seq 1 15); do
  N1=$(sql "SELECT count(*) FROM app.iot_alerts WHERE tenant_id='$TID' AND device_id='$DN' AND kind='offline'")
  N2=$(sql "SELECT count(*) FROM app.iot_alerts WHERE tenant_id='$TID' AND device_id='$DD' AND kind='offline'")
  [ "$N1" = "1" ] && [ "$N2" = "1" ] && break; sleep 2
done
[ "$N1" = "1" ] && ok "IO-29 sensore attivato e MAI collegato: alert «offline» dal watchdog" || no "mai collegato" "$N1"
[ "$N2" = "1" ] && ok "IO-35 sensore senza soglia propria: alert con la soglia predefinita dell'azienda (5 min)" || no "soglia predefinita" "$N2"
MON=$(call A GET /api/iot/monitor)
[ "$(echo "$MON" | py "[x for x in d['devices'] if x['id']=='$DD'][0]['silence_after_s']")" = "300" ] && ok "IO-35 monitoraggio: stessa soglia del watchdog (300 s)" || no "monitor soglia" "-"
call A POST /api/settings/params '{"key":"iot.silenzio_predefinito_min","value":0}' >/dev/null
[ "$(call A GET /api/iot/monitor | py "[x for x in d['devices'] if x['id']=='$DD'][0]['has_watchdog']")" = "False" ] && ok "IO-35 soglia predefinita 0: «nessun controllo di silenzio impostato»" || no "monitor 0" "-"

# ---------------- IO-28 conservazione ----------------
sql "INSERT INTO app.device_telemetry(tenant_id,device_id,key,ts,num) VALUES('$TID','$DB_','temperature',now()-interval '40 days',3)" >/dev/null
sql "INSERT INTO app.iot_alerts(tenant_id,device_id,kind,severity,state,message,closed_at,opened_at) VALUES('$TID','$DB_','soglia','warning','chiuso','vecchio',now()-interval '40 days',now()-interval '41 days')" >/dev/null
sql "INSERT INTO app.iot_commands(tenant_id,device_id,method,status,created_at) VALUES('$TID','$DB_','vecchio','sent',now()-interval '40 days')" >/dev/null
sql "INSERT INTO app.iot_commands(tenant_id,device_id,method,status,created_at) VALUES('$TID','$DB_','in_coda','pending',now()-interval '40 days')" >/dev/null
call A POST /api/settings/params '{"key":"privacy.retention_days","value":30}' >/dev/null
RR=$(call A POST /api/gdpr/retention/run)
OLD=$(sql "SELECT (SELECT count(*) FROM app.device_telemetry WHERE tenant_id='$TID' AND ts<now()-interval '30 days')||'|'||(SELECT count(*) FROM app.iot_alerts WHERE tenant_id='$TID' AND message='vecchio')||'|'||(SELECT count(*) FROM app.iot_commands WHERE tenant_id='$TID' AND method='vecchio')")
[ "$OLD" = "0|0|0" ] && ok "IO-28 oltre 30 giorni: telemetria, alert chiusi e comandi conclusi cancellati ($RR)" || no "purge" "$OLD $RR"
KEEP=$(sql "SELECT (SELECT count(*) FROM app.device_telemetry WHERE tenant_id='$TID')||'|'||(SELECT count(*) FROM app.iot_commands WHERE tenant_id='$TID' AND method='in_coda')||'|'||(SELECT count(*) FROM app.iot_alerts WHERE tenant_id='$TID' AND state<>'chiuso')")
python -c "a,b,c='$KEEP'.split('|');import sys;sys.exit(0 if int(a)>0 and b=='1' and int(c)>0 else 1)" && ok "IO-28 restano dati recenti, comandi in coda e alert aperti ($KEEP)" || no "purge conserva" "$KEEP"
NOTE=$(call A GET /api/gdpr/retention | py "d['note']"); echo "$NOTE" | grep -q "misure dei sensori IoT" && ok "IO-28 nota privacy aggiornata" || no "nota" "$NOTE"

# ---------------- IO-27 analisi AI ----------------
FE=$(call A GET /api/ai/features | py "('scenario_analysis' in d['features'], d['features'].get('scenario_analysis'), 'scenario_analysis' in d['personal'])")
[ "$FE" = "(True, False, True)" ] && ok "IO-27 «Analisi dei cruscotti IoT» è una funzione AI dell'azienda, spenta finché l'amministratore non la accende" || no "ai feature" "$FE"

# ---------------- IO-35 parametri nel registro ----------------
PK=$(sa GET /api/superadmin/params | py "sorted(p['key'] for p in d['params'] if p['key'].startswith(('mqtt.','teltonika.','dispositivi.orologio')))")
[ "$PK" = "['dispositivi.orologio_anticipo_s', 'mqtt.attesa_credenziale_s', 'mqtt.attesa_max', 'mqtt.attesa_per_indirizzo', 'mqtt.chiaro_attivo', 'mqtt.connessioni_max', 'mqtt.connessioni_per_azienda', 'mqtt.inattivita_s', 'mqtt.ricontrollo_credenziale_s', 'teltonika.chiaro_attivo', 'teltonika.connessioni_max']" ] && ok "IO-35 limiti MQTT/Teltonika, porta Teltonika in chiaro e tolleranza dell'orologio in Parametri della piattaforma" || no "parametri piattaforma" "$PK"
TK=$(call A GET /api/settings/params | py "sorted(p['key'] for p in d['params'] if p['key'].startswith('iot.'))")
[ "$TK" = "['iot.comandi_scadenza_min', 'iot.rientro_campioni', 'iot.silenzio_predefinito_min']" ] && ok "IO-35 parametri IoT dell'azienda in Parametri" || no "parametri azienda" "$TK"

# ---------------- IO-24 MQTT: limiti pre-autenticazione ----------------
if python "$HERE/mqtt_client.py" connrc "$MQTT_HOST" "$MQTT_PORT" "$TOKM" | grep -q "CONNACK 0"; then
  ok "MQTT: CONNECT con token valido accettata"
  LIM=$(python - "$MQTT_HOST" "$MQTT_PORT" <<'PY'
import socket, sys, time
h, p = sys.argv[1], int(sys.argv[2])
socks = []; t_open = time.time()
for i in range(14):
    s = socket.create_connection((h, p), timeout=3); socks.append(s); time.sleep(0.05)
time.sleep(0.5)
closed = 0
for s in socks[1:]:
    s.settimeout(0.05)
    try:
        if s.recv(1) == b'': closed += 1
    except socket.timeout: pass
    except Exception: closed += 1
s = socks[0]; s.settimeout(15)
try: s.recv(1)
except Exception: pass
waited = time.time() - t_open
for s in socks: s.close()
print(closed, round(waited, 1))
PY
)
  CL=${LIM% *}; WT=${LIM#* }
  [ "$CL" = "4" ] && ok "IO-24 14 collegamenti senza credenziale dallo stesso indirizzo: 4 oltre il limite (10) chiusi subito" || no "limite per indirizzo" "$LIM"
  python -c "import sys;sys.exit(0 if 3.5<=float('$WT')<=7.5 else 1)" && ok "IO-24 collegamento senza CONNECT chiuso dopo ~5 s (prima 10 s): ${WT}s" || no "timeout connect" "$WT"

  # ---------------- IO-23 revoca a connessione aperta ----------------
  START=$(date +%s)
  python -u "$HERE/mqtt_client.py" sub "$MQTT_HOST" "$MQTT_PORT" "$TOKM" "yw/$TID/aria-$R/command" 75 > "$J/sub.out" &
  SUBPID=$!
  sleep 2
  grep -q "CONNACK 0" "$J/sub.out" && ok "IO-23 sensore MQTT collegato e in ascolto dei comandi" || no "sub" "$(cat "$J/sub.out")"
  HM=$(sql "SELECT token FROM app.ingest_tokens WHERE tenant_id='$TID' AND device_id='$DM'")
  call A POST "/api/ingest-tokens/$HM/revoke" >/dev/null
  RT=$(date +%s)
  wait $SUBPID; END=$(date +%s)
  EL=$((END-RT))
  [ "$EL" -le 40 ] && ok "IO-23 token revocato: la connessione già aperta si chiude da sola (${EL}s, entro 40)" || no "revoca sessione" "${EL}s"
  python "$HERE/mqtt_client.py" connrc "$MQTT_HOST" "$MQTT_PORT" "$TOKM" | grep -q "CONNACK 5" && ok "IO-23 token revocato: nuova CONNECT rifiutata" || no "connect revocato" "-"
  # azienda sospesa
  ACT4=$(call A POST /api/iot/activate "{\"blueprint\":\"air-quality\",\"external_id\":\"aria2-$R\"}"); TOK4=$(echo "$ACT4" | py "d['token']")
  sa POST "/api/superadmin/tenants/$TID/status" '{"status":"sospeso"}' >/dev/null
  # SL-11 + IO-22 (revisione D2): da sospesa il sensore resta collegato, ma passano solo i salva-vita
  # delle regole (uomo a terra); il resto non si registra (prova dell'allarme in devices-iot-po-e2e)
  NT0=$(sql "SELECT count(*) FROM app.device_telemetry WHERE tenant_id='$TID'")
  python "$HERE/mqtt_client.py" pub "$MQTT_HOST" "$MQTT_PORT" "$TOK4" "yw/$TID/aria2-$R/telemetry" '{"values":{"co2":2500}}' | grep -q "CONNACK 0" && ok "SL-11 azienda sospesa: CONNECT MQTT accettata (per i soli salva-vita)" || no "mqtt sospeso" "-"
  C=$(ing "$TOKB" '{"values":{"temperature":4}}'); [ "$C" = "200" ] && ok "SL-11 azienda sospesa: ingest HTTP ricevuto" || no "http sospeso" "$C"
  sleep 1
  [ "$(sql "SELECT count(*) FROM app.device_telemetry WHERE tenant_id='$TID'")" = "$NT0" ] && ok "SL-11 azienda sospesa: telemetria non salva-vita NON registrata (HTTP e MQTT)" || no "telemetria registrata da sospesa" "$NT0"
  C=$(curl -s -o /dev/null -w "%{http_code}" "$BASE/api/ingress/pull" -H "x-ingest-token: $TOKB"); [ "$C" = "403" ] && ok "IO-23 azienda sospesa: pull dei comandi rifiutato" || no "pull sospeso" "$C"
  sa POST "/api/superadmin/tenants/$TID/status" '{"status":"attivo"}' >/dev/null
  python "$HERE/mqtt_client.py" connrc "$MQTT_HOST" "$MQTT_PORT" "$TOK4" | grep -q "CONNACK 0" && ok "IO-23 azienda riattivata: CONNECT di nuovo accettata" || no "mqtt riattivato" "-"
else
  echo "SKIP  broker MQTT non raggiungibile su $MQTT_HOST:$MQTT_PORT: prove IO-23/IO-24 MQTT saltate"
fi

# ---------------- IO-32 controllo owner_pool ----------------
python "$HERE/owner_pool_audit.py" >/dev/null 2>&1 && ok "IO-32 controllo owner_pool (anche generici annidati): nessuna query scoperta" || no "owner_pool_audit" "$(python "$HERE/owner_pool_audit.py" 2>&1 | tail -2)"

echo "iot-guards-e2e: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
