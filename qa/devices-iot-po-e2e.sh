#!/usr/bin/env bash
# Decisioni PO del 30/11/2026, lotto D2 (GPS/IoT): effetti reali sul core vero (senza TEST_CLOCK).
#  GP-18  Teltonika senza mappa degli ingressi: la scheda avvisa che l'ingresso 1 (DIN1) = SOS
#         (in rosso per i localizzatori di veicolo); nessun avviso per uno smartphone
#  GP-19  «Dispositivo inattivo» dal gateway HTTP: badge personale/smartphone => perdita_contatto
#         (salva-vita, priorità mai sotto «media»), anche se l'azienda l'ha messo su «ignora»;
#         veicolo => resta l'evento configurabile (dispositivo_inattivo_critico)
#  GP-20  MQTT in chiaro dal parametro della piattaforma (si spegne e si riaccende a caldo, i
#         collegamenti in chiaro aperti vengono chiusi); guida del kit con l'intestazione X-Ingest-Token,
#         token nell'indirizzo solo per OsmAnd con l'avviso
#  IO-22  regola «uomo a terra»: rifiutata senza catena di escalation; con la catena l'alert IoT è
#         «Critico» e si apre l'allarme con escalation anche SENZA il modulo Lavoratore isolato;
#         scenario con regola «uomo a terra» su azienda senza catena: la regola non si crea (e lo dice)
#  IO-39  alert di soglia: misure nella norma => «rientrato» (chiuso dal sistema, cronologia, evento
#         live); un nuovo superamento apre un alert NUOVO con notifica live; 0 = mai automatico
#  IO-40  scenario su un'azienda con sensori reali: anteprima dei sensori coinvolti, conferma
#         obbligatoria lato server (409 senza), con conferma si applica
# Revisione D2 (30/11/2026):
#  IO-39  misure ARRETRATE nella norma (buffer di un gateway) non fanno rientrare l'alert
#  IO-22  i «dati demo» di uno scenario con «uomo a terra» non aprono allarmi né chiamano nessuno
#         senza Lone Worker (solo l'alert IoT critico)
#  SL-11  azienda sospesa: l'uomo a terra da regola sensori apre l'allarme con escalation; la
#         telemetria non salva-vita non viene registrata
#  IO-40  l'anteprima elenca anche i dispositivi che mandano la misura negli EVENTI (/api/ingest)
#  GDPR   l'anonimizzazione toglie l'email della persona dalla cronologia e dagli alert IoT
# Tenant usa-e-getta (eliminati in uscita). Il parametro MQTT viene rimesso com'era.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
MQTT_HOST="${MQTT_HOST:-127.0.0.1}"; MQTT_PORT="${MQTT_PORT:-1883}"
HERE="$(cd "$(dirname "$0")" && pwd)"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)" 2>/dev/null; }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | head -1 | tr -d '[:space:]'; }
waitq(){ for i in $(seq 1 ${3:-30}); do [ "$(q "$1")" = "$2" ] && return 0; sleep 1; done; return 1; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
sa(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
sacode(){ curl -s -o "$J/last" -w "%{http_code}" -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="dio$R"; SLUG2="dib$R"
mk(){ sa POST /api/superadmin/tenants "{\"slug\":\"$1\",\"name\":\"D2 $1\",\"admin_email\":\"a@$1.test\",\"admin_password\":\"DirectPass9\",\"modules\":$2}" | py "d.get('id','')"; }
# azienda 1: SOLO IoT + GPS (niente Lavoratore isolato); azienda 2: solo IoT, senza catena di escalation
TID=$(mk "$SLUG" '["iot","gps"]'); TID2=$(mk "$SLUG2" '["iot"]')
PLAIN0=$(sa GET /api/superadmin/params | py "[p for p in d['params'] if p['key']=='mqtt.chiaro_attivo'][0]['value']")
PLAIN0_CUSTOM=$(sa GET /api/superadmin/params | py "[p for p in d['params'] if p['key']=='mqtt.chiaro_attivo'][0]['custom']")
SSEPID=""; MQPID=""
cleanup(){
  [ -n "$SSEPID" ] && kill "$SSEPID" 2>/dev/null; [ -n "$MQPID" ] && kill "$MQPID" 2>/dev/null
  # il parametro MQTT torna com'era (le altre suite MQTT dipendono da lui)
  if [ "$PLAIN0_CUSTOM" = "True" ]; then sa POST /api/superadmin/params "{\"key\":\"mqtt.chiaro_attivo\",\"value\":$PLAIN0}" >/dev/null
  else sa POST /api/superadmin/params '{"key":"mqtt.chiaro_attivo","value":null}' >/dev/null; fi
  sa POST "/api/superadmin/tenants/$TID/status" '{"status":"attivo"}' >/dev/null
  for t in "$TID:$SLUG" "$TID2:$SLUG2"; do
    curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X DELETE "$BASE/api/superadmin/tenants/${t%%:*}" -d "{\"slug\":\"${t##*:}\"}"; done
  rm -rf "$J"; }
trap cleanup EXIT
[ -n "$TID" ] && [ -n "$TID2" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $2" -d "{\"email\":\"$3\",\"password\":\"DirectPass9\"}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $2" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$3" "$BASE$4" ${5:+-d "$5"}; }
code(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -o "$J/last" -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $2" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$3" "$BASE$4" ${5:+-d "$5"}; }
A(){ call A "$SLUG" "$@"; }; Ac(){ code A "$SLUG" "$@"; }
B(){ call B "$SLUG2" "$@"; }; Bc(){ code B "$SLUG2" "$@"; }
login A "$SLUG" "a@$SLUG.test"; login B "$SLUG2" "a@$SLUG2.test"
telem(){ curl -s -X POST "$BASE/api/ingress/telemetry" -H 'content-type: application/json' -H "x-ingest-token: $1" -d "{\"values\":$2}"; }
telts(){ curl -s -X POST "$BASE/api/ingress/telemetry" -H 'content-type: application/json' -H "x-ingest-token: $1" -d "{\"ts\":\"$2\",\"values\":$3}"; }
ago(){ python -c "import datetime as d;print((d.datetime.now(d.timezone.utc)-d.timedelta(minutes=$1)).strftime('%Y-%m-%dT%H:%M:%SZ'))"; }

echo "== IO-22: regola «uomo a terra» e catena di escalation =="
C=$(Ac POST /api/sensor-rules '{"metric":"fall","op":"is_true","etype":"man_down"}')
[ "$C" = 400 ] && grep -q "catena di escalation" "$J/last" && ok "IO-22 regola «uomo a terra» rifiutata senza catena di escalation (messaggio chiaro)" || no "man_down senza catena" "$C $(cat "$J/last")"
[ "$(q "SELECT count(*) FROM app.sensor_rules WHERE tenant_id='$TID' AND etype='man_down'")" = 0 ] && ok "IO-22 nessuna regola salva-vita salvata" || no "regola salvata" "-"
C=$(Ac POST /api/sensor-rules '{"metric":"gas","op":">=","threshold":50,"etype":"sensore_critico"}')
[ "$C" = 200 ] && ok "IO-22 una regola non salva-vita si crea anche senza catena" || no "regola gas" "$C"
G=$(A POST /api/groups '{"name":"Squadra D2"}' | py "d['id']")
A POST /api/oncall-settings "{\"default_group_id\":\"$G\"}" >/dev/null
C=$(Ac POST /api/sensor-rules '{"metric":"fall","op":"is_true","etype":"man_down","label":"Caduta"}')
[ "$C" = 200 ] && ok "IO-22 con un gruppo di escalation predefinito la regola si crea" || no "man_down con catena" "$C $(cat "$J/last")"
ACT=$(A POST /api/iot/activate "{\"blueprint\":\"air-quality\",\"external_id\":\"wear-$R\",\"label\":\"Sensore indossabile $R\"}")
DW=$(echo "$ACT" | py "d['device_id']"); TW=$(echo "$ACT" | py "d['token']")
[ "$(q "SELECT count(*) FROM app.tenant_modules WHERE tenant_id='$TID' AND module_code='loneworker' AND state='attivo'")" = 0 ] && ok "IO-22 azienda SENZA modulo Lavoratore isolato" || no "loneworker attivo?" "-"
telem "$TW" '{"fall":true}' >/dev/null
waitq "SELECT severity FROM app.iot_alerts WHERE tenant_id='$TID' AND device_id='$DW' AND rule_etype='man_down'" critical 10 \
  && ok "IO-22 alert IoT dell'uomo a terra con gravità «Critico»" || no "severity" "$(q "SELECT severity FROM app.iot_alerts WHERE device_id='$DW'")"
waitq "SELECT count(*) FROM app.incidents i JOIN app.events e ON e.id=i.event_id WHERE i.tenant_id='$TID' AND e.device_id='$DW' AND i.etype='man_down'" 1 10 \
  && ok "IO-22 allarme «uomo a terra» aperto in Centrale anche senza Lavoratore isolato" || no "incidente man_down" "-"
IID=$(q "SELECT i.id FROM app.incidents i JOIN app.events e ON e.id=i.event_id WHERE i.tenant_id='$TID' AND e.device_id='$DW' AND i.etype='man_down'")
[ "$(q "SELECT count(*) FROM app.outbox WHERE tenant_id='$TID' AND kind='notify' AND payload->>'incident_id'='$IID'")" = 1 ] && ok "IO-22 richiesta di escalation registrata (outbox notify)" || no "outbox" "-"
waitq "SELECT count(*)>0 FROM app.esc_alert_state WHERE tenant_id='$TID' AND incident_id='$IID'" t 45 \
  && ok "IO-22 il motore di escalation ha preso in carico l'allarme (gruppo predefinito)" || no "escalation non partita" "-"

echo "== IO-39: rientro degli alert di soglia =="
sa GET /api/superadmin/params >/dev/null
A POST /api/settings/params '{"key":"iot.rientro_campioni","value":2}' >/dev/null
[ "$(A GET /api/settings/params | py "[p for p in d['params'] if p['key']=='iot.rientro_campioni'][0]['value']")" = 2 ] && ok "IO-39 parametro «misure nella norma per il rientro» in Parametri (impostato a 2)" || no "param rientro" "-"
ACT=$(A POST /api/iot/activate "{\"blueprint\":\"air-quality\",\"external_id\":\"gas-$R\",\"label\":\"Gas $R\"}")
DG=$(echo "$ACT" | py "d['device_id']"); TG=$(echo "$ACT" | py "d['token']")
curl -sN -b "$J/A" -H "x-tenant-slug: $SLUG" "$BASE/api/stream" > "$J/sse.txt" & SSEPID=$!
sleep 1
telem "$TG" '{"gas":80}' >/dev/null
A1=""; for i in $(seq 1 10); do A1=$(q "SELECT id FROM app.iot_alerts WHERE tenant_id='$TID' AND device_id='$DG' AND kind='soglia' AND metric='gas' AND state<>'chiuso'"); [ -n "$A1" ] && break; sleep 0.5; done
[ -n "$A1" ] && ok "IO-39 gas oltre soglia: alert aperto" || no "alert 1" "-"
A POST "/api/iot/alerts/$A1/ack" >/dev/null
telem "$TG" '{"gas":10}' >/dev/null
[ "$(q "SELECT state||':'||normal_streak FROM app.iot_alerts WHERE id='$A1'")" = "preso_in_carico:1" ] && ok "IO-39 una misura nella norma non basta (1 su 2)" || no "streak 1" "$(q "SELECT state||':'||normal_streak FROM app.iot_alerts WHERE id='$A1'")"
telem "$TG" '{"gas":85}' >/dev/null
[ "$(q "SELECT state||':'||normal_streak||':'||occurrences FROM app.iot_alerts WHERE id='$A1'")" = "preso_in_carico:0:2" ] && ok "IO-39 un nuovo superamento mentre è aperto azzera il conteggio (stesso alert)" || no "reset" "$(q "SELECT state||':'||normal_streak||':'||occurrences FROM app.iot_alerts WHERE id='$A1'")"
telem "$TG" '{"gas":12}' >/dev/null; telem "$TG" '{"gas":11}' >/dev/null
[ "$(q "SELECT state||':'||closed_by FROM app.iot_alerts WHERE id='$A1'")" = "chiuso:sistema:rientrato" ] && ok "IO-39 dopo 2 misure nella norma l'alert è «rientrato» (chiuso dal sistema)" || no "rientro" "$(q "SELECT state||':'||coalesce(closed_by,'') FROM app.iot_alerts WHERE id='$A1'")"
EV=$(A GET "/api/iot/alerts?device=$DG" | py "[e['kind'] for a in d if a['id']=='$A1' for e in a['events']]")
[ "$EV" = "['aperto', 'preso_in_carico', 'rientrato']" ] && ok "IO-39 cronologia dell'alert: aperto, preso in carico, rientrato" || no "cronologia" "$EV"
telem "$TG" '{"gas":90}' >/dev/null
A2=""; for i in $(seq 1 10); do A2=$(q "SELECT id FROM app.iot_alerts WHERE tenant_id='$TID' AND device_id='$DG' AND kind='soglia' AND metric='gas' AND state<>'chiuso'"); [ -n "$A2" ] && break; sleep 0.5; done
[ -n "$A2" ] && [ "$A2" != "$A1" ] && [ "$(q "SELECT state FROM app.iot_alerts WHERE id='$A2'")" = aperto ] && ok "IO-39 nuovo superamento dopo il rientro: alert NUOVO, aperto" || no "alert 2" "$A1 / $A2"
sleep 1; kill $SSEPID 2>/dev/null; SSEPID=""
grep -q "\"id\":\"$A2\"" "$J/sse.txt" && grep "\"id\":\"$A2\"" "$J/sse.txt" | grep -q '"iot_alert"' && ok "IO-39 notifica live (SSE iot_alert) per il nuovo alert" || no "sse nuovo alert" "$(grep -c iot_alert "$J/sse.txt")"
grep -q "\"id\":\"$A1\"" "$J/sse.txt" && grep "\"id\":\"$A1\"" "$J/sse.txt" | grep -q '"rientrato":true' && ok "IO-39 evento live del rientro (iot_alert_update rientrato)" || no "sse rientro" "-"
A POST /api/settings/params '{"key":"iot.rientro_campioni","value":0}' >/dev/null
telem "$TG" '{"gas":5}' >/dev/null; telem "$TG" '{"gas":5}' >/dev/null; telem "$TG" '{"gas":5}' >/dev/null
[ "$(q "SELECT state FROM app.iot_alerts WHERE id='$A2'")" = aperto ] && ok "IO-39 parametro a 0: l'alert resta aperto finché qualcuno non lo chiude" || no "param 0" "-"
A POST /api/settings/params '{"key":"iot.rientro_campioni","value":2}' >/dev/null
telem "$TG" '{"gas":95}' >/dev/null
telts "$TG" "$(ago 5)" '{"gas":10}' >/dev/null; telts "$TG" "$(ago 4)" '{"gas":11}' >/dev/null
[ "$(q "SELECT state||':'||normal_streak FROM app.iot_alerts WHERE id='$A2'")" = "aperto:0" ] && [ "$(q "SELECT last_attributes->>'gas' FROM app.devices WHERE id='$DG'")" = 95 ]   && ok "IO-39 due misure ARRETRATE nella norma (buffer del gateway) non fanno rientrare l'alert: l'ultimo valore (95) è ancora fuori soglia" || no "arretrate" "$(q "SELECT state||':'||normal_streak||':'||coalesce(closed_by,'') FROM app.iot_alerts WHERE id='$A2'")"
telem "$TG" '{"gas":9}' >/dev/null; telem "$TG" '{"gas":8}' >/dev/null
[ "$(q "SELECT state||':'||closed_by FROM app.iot_alerts WHERE id='$A2'")" = "chiuso:sistema:rientrato" ] && ok "IO-39 con due misure RECENTI nella norma l'alert rientra" || no "rientro recente" "$(q "SELECT state FROM app.iot_alerts WHERE id='$A2'")"

echo "== GP-19: «dispositivo inattivo» dal gateway HTTP =="
KP=$(A POST /api/devices/onboarding-kit "{\"model_code\":\"smartphone-osmand\",\"external_id\":\"tel-$R\",\"label\":\"Telefono $R\"}")
KV=$(A POST /api/devices/onboarding-kit "{\"model_code\":\"teltonika-fmb920\",\"external_id\":\"86$R$R\",\"label\":\"Furgone $R\"}")
TP=$(echo "$KP" | py "d['token']"); TV=$(echo "$KV" | py "d['token']")
DP=$(echo "$KP" | py "d['device_id']"); DV=$(echo "$KV" | py "d['device_id']")
# l'azienda mette «dispositivo inattivo» su «ignora»: per una persona resta comunque salva-vita
A POST /api/gps/event-policy '{"events":{"deviceInactive":"ignora"}}' >/dev/null
gpsev(){ curl -s -X POST "$BASE/api/ingress/gps" -H 'content-type: application/json' -H "x-ingest-token: $1" -d "{\"device\":{\"uniqueId\":\"$2\"},\"event\":{\"type\":\"deviceInactive\",\"id\":\"in-$R-$3\"}}"; }
gpsev "$TP" "tel-$R" p >/dev/null
[ "$(q "SELECT i.etype FROM app.incidents i JOIN app.events e ON e.id=i.event_id WHERE i.tenant_id='$TID' AND e.device_id='$DP'")" = perdita_contatto ] && ok "GP-19 smartphone: «dispositivo inattivo» => perdita di contatto, anche con la policy «ignora»" || no "smartphone" "$(q "SELECT etype FROM app.events WHERE tenant_id='$TID' AND device_id='$DP'")"
P=$(q "SELECT i.priority FROM app.incidents i JOIN app.events e ON e.id=i.event_id WHERE i.tenant_id='$TID' AND e.device_id='$DP'")
[ "${P:-0}" -ge 2 ] && ok "GP-19 priorità del salva-vita mai sotto «media» ($P)" || no "priorità" "$P"
A POST /api/gps/event-policy '{"events":{"deviceInactive":"critico"}}' >/dev/null
gpsev "$TV" "86$R$R" v >/dev/null
[ "$(q "SELECT i.etype FROM app.incidents i JOIN app.events e ON e.id=i.event_id WHERE i.tenant_id='$TID' AND e.device_id='$DV'")" = dispositivo_inattivo_critico ] && ok "GP-19 veicolo: resta l'evento configurabile (dispositivo inattivo, critico)" || no "veicolo" "$(q "SELECT etype FROM app.events WHERE tenant_id='$TID' AND device_id='$DV'")"

echo "== GP-18: ingresso 1 (DIN1) = SOS senza mappa degli ingressi =="
RV=$(A GET "/api/devices/$DV/readiness"); RP=$(A GET "/api/devices/$DP/readiness")
[ "$(echo "$RV" | py "d['din1_default_sos'] and d['category']=='veicolo'")" = True ] && ok "GP-18 localizzatore di veicolo Teltonika senza mappa: la scheda segnala DIN1 = SOS" || no "din1 veicolo" "$RV"
[ "$(echo "$RP" | py "d['din1_default_sos']")" = False ] && ok "GP-18 smartphone (non Teltonika): nessun avviso DIN1" || no "din1 smartphone" "$RP"

echo "== GP-20: canali e credenziali =="
echo "$KV" | py "d['ingress_url'].endswith('/api/ingress/gps') and 'token' not in d['ingress_url'] and d['ingress_header']=='X-Ingest-Token'" | grep -q True \
  && ok "GP-20 guida del kit: indirizzo JSON senza token, credenziale nell'intestazione X-Ingest-Token" || no "ingress_url" "$(echo "$KV" | py "d['ingress_url']")"
echo "$KP" | py "'token=' in d['osmand_url'] and len(d.get('osmand_warning',''))>20" | grep -q True \
  && ok "GP-20 token nell'indirizzo solo per OsmAnd, con l'avviso" || no "osmand" "-"
C=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$BASE/api/ingress/gps" -H 'content-type: application/json' -H "x-ingest-token: $TP" -d "{\"device\":{\"uniqueId\":\"tel-$R\"},\"position\":{\"latitude\":45.1,\"longitude\":9.1}}")
[ "$C" = 200 ] && ok "GP-20 invio JSON con la credenziale nell'intestazione accettato" || no "header ingest" "$C"
PP=$(sa GET /api/superadmin/params | py "[ (p['default'],p['section']) for p in d['params'] if p['key']=='mqtt.chiaro_attivo'][0]")
[ "$PP" = "(0, 'Broker MQTT dei sensori')" ] && ok "GP-20 parametro della piattaforma «Porta MQTT in chiaro», predefinito spento (0)" || no "param" "$PP"
sa POST /api/superadmin/params '{"key":"mqtt.chiaro_attivo","value":1}' >/dev/null
for i in $(seq 1 15); do (exec 3<>/dev/tcp/$MQTT_HOST/$MQTT_PORT) 2>/dev/null && break; sleep 1; done
(exec 3<>/dev/tcp/$MQTT_HOST/$MQTT_PORT) 2>/dev/null && ok "GP-20 chiaro acceso dal parametro: porta $MQTT_PORT in ascolto" || no "porta non aperta" "-"
ACTM=$(B POST /api/iot/activate "{\"blueprint\":\"air-quality\",\"external_id\":\"mq-$R\"}"); TM=$(echo "$ACTM" | py "d['token']")
python -u "$HERE/mqtt_client.py" sub "$MQTT_HOST" "$MQTT_PORT" "$TM" "yw/$TID2/mq-$R/command" 40 > "$J/mq.out" 2>&1 & MQPID=$!
sleep 2
grep -q "CONNACK 0" "$J/mq.out" && ok "GP-20 sensore collegato in chiaro" || no "connect chiaro" "$(cat "$J/mq.out")"
sa POST /api/superadmin/params '{"key":"mqtt.chiaro_attivo","value":0}' >/dev/null
CLOSED=0; for i in $(seq 1 20); do (exec 3<>/dev/tcp/$MQTT_HOST/$MQTT_PORT) 2>/dev/null || { CLOSED=1; break; }; sleep 1; done
[ "$CLOSED" = 1 ] && ok "GP-20 chiaro spento dal parametro: porta $MQTT_PORT chiusa senza riavvio" || no "porta ancora aperta" "-"
for i in $(seq 1 20); do kill -0 $MQPID 2>/dev/null || break; sleep 1; done
kill -0 $MQPID 2>/dev/null && { no "collegamento in chiaro ancora aperto" "-"; kill $MQPID 2>/dev/null; } || ok "GP-20 il sensore collegato in chiaro è stato scollegato"
MQPID=""
echo "$(B POST /api/iot/activate "{\"blueprint\":\"air-quality\",\"external_id\":\"mq2-$R\"}")" | py "d['connect']['port'] is None and 'non è attivo' in d['connect']['note']" | grep -q True \
  && ok "GP-20 con il chiaro spento (e senza TLS) la guida MQTT dice che il broker non è attivo" || no "guida mqtt spento" "-"
sa POST /api/superadmin/params "{\"key\":\"mqtt.chiaro_attivo\",\"value\":1}" >/dev/null
for i in $(seq 1 15); do (exec 3<>/dev/tcp/$MQTT_HOST/$MQTT_PORT) 2>/dev/null && break; sleep 1; done
(exec 3<>/dev/tcp/$MQTT_HOST/$MQTT_PORT) 2>/dev/null && ok "GP-20 riacceso: porta di nuovo in ascolto" || no "riaccensione" "-"

echo "== IO-40: scenari e sensori reali =="
IMP=$(sa GET "/api/superadmin/tenants/$TID2/scenarios/smart_retail/impact")
# nell'azienda 2 c'è il sensore MQTT appena attivato (senza dati) e quello dell'avviso: sono reali
ACT2=$(B POST /api/iot/activate "{\"blueprint\":\"cold-chain\",\"external_id\":\"frigo-$R\",\"label\":\"Frigo ufficio $R\"}"); TF=$(echo "$ACT2" | py "d['token']")
telem "$TF" '{"temperature":22}' >/dev/null
IMP=$(sa GET "/api/superadmin/tenants/$TID2/scenarios/smart_retail/impact")
echo "$IMP" | py "any(x['name']=='Frigo ufficio $R' and 'temperature' in x['metrics'] for x in d['real_devices'])" | grep -q True \
  && ok "IO-40 anteprima: il sensore reale che manda già la temperatura è nell'elenco" || no "anteprima" "$IMP"
C=$(sacode POST "/api/superadmin/tenants/$TID2/scenarios" '{"code":"smart_retail","with_demo":false}')
[ "$C" = 409 ] && grep -q "Frigo ufficio $R" "$J/last" && ok "IO-40 senza conferma il server rifiuta (409) e nomina i sensori reali" || no "409" "$C $(cat "$J/last")"
[ "$(q "SELECT count(*) FROM app.sensor_rules WHERE tenant_id='$TID2' AND label LIKE 'scn:smart_retail:%'")" = 0 ] && ok "IO-40 nessuna regola inserita senza conferma" || no "regole senza conferma" "-"
C=$(sacode POST "/api/superadmin/tenants/$TID2/scenarios" '{"code":"smart_retail","with_demo":false,"confirm_real":true}')
[ "$C" = 200 ] && [ "$(q "SELECT count(*)>0 FROM app.sensor_rules WHERE tenant_id='$TID2' AND label LIKE 'scn:smart_retail:%'")" = t ] && ok "IO-40 con la conferma lo scenario si applica" || no "apply confermato" "$C"
C=$(sacode POST "/api/superadmin/tenants/$TID2/scenarios/bulk" '{"action":"apply","with_demo":false}')
[ "$C" = 409 ] && ok "IO-40 anche «Attiva tutti» chiede la conferma con sensori reali" || no "bulk 409" "$C"
C=$(sacode POST "/api/superadmin/tenants/$TID2/scenarios" '{"code":"health_care","with_demo":false,"confirm_real":true}')
SK=$(py "[x['etype'] for x in d['rules_skipped']]" < "$J/last")
[ "$C" = 200 ] && [ "$SK" = "['man_down']" ] && [ "$(q "SELECT count(*) FROM app.sensor_rules WHERE tenant_id='$TID2' AND etype='man_down'")" = 0 ] \
  && ok "IO-22 scenario su azienda senza catena: la regola «uomo a terra» non si crea e la risposta lo dice" || no "scenario man_down" "$C $SK"

echo "== IO-40 (revisione): dispositivi che mandano la misura negli eventi =="
BD=$(q "INSERT INTO app.devices(tenant_id,external_id,source,label) VALUES('$TID2','badge-$R','pwa','Badge reale $R') RETURNING id")
docker exec -i ywdb psql -U postgres -d youworkforce -tAc "INSERT INTO app.events(tenant_id,source,source_event,idem_key,device_id,etype,origin_ts,payload_ref,correlation)
  VALUES('$TID2','pwa','hr-$R','hr-$R','$BD','telemetria',now(),'{\"heart_rate\":130}','hr-$R')" >/dev/null
IMP=$(sa GET "/api/superadmin/tenants/$TID2/scenarios/health_care/impact")
echo "$IMP" | py "any(x['name']=='Badge reale $R' and 'heart_rate' in x['metrics'] for x in d['real_devices'])" | grep -q True   && ok "IO-40 anteprima: elencato anche il badge che manda il battito negli eventi (/api/ingest)" || no "anteprima eventi" "$IMP"

echo "== IO-22 (revisione): dati demo di uno scenario con «uomo a terra» =="
C=$(sacode POST "/api/superadmin/tenants/$TID/scenarios" '{"code":"health_care","with_demo":true,"confirm_real":true}')
[ "$C" = 200 ] && [ "$(q "SELECT count(*)>0 FROM app.sensor_rules WHERE tenant_id='$TID' AND label LIKE 'scn:health_care:fall:%'")" = t ] && ok "IO-22 scenario con «uomo a terra» applicato (azienda con catena di escalation)" || no "apply health_care" "$C $(cat "$J/last")"
# lo scenario accende anche Lone Worker (con Lone Worker i dati demo aprono allarmi: IO-7); qui
# l'azienda lo spegne, come un'azienda che usa solo i sensori (prima si chiudono gli allarmi aperti)
for i in $(docker exec -i ywdb psql -U postgres -d youworkforce -tAc "SELECT id FROM app.incidents WHERE tenant_id='$TID' AND state<>'chiuso'"); do
  Ac POST "/api/incidents/$i/close" '{"outcome":"prova conclusa"}' >/dev/null; done
sa POST "/api/superadmin/tenants/$TID/modules" '{"module_code":"loneworker","state":"non_abilitato"}' >/dev/null
[ "$(q "SELECT count(*) FROM app.tenant_modules WHERE tenant_id='$TID' AND module_code='loneworker' AND state='attivo'")" = 0 ] && ok "IO-22 Lone Worker spento sull'azienda" || no "loneworker ancora attivo" "-"
NI0=$(q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID'"); NO0=$(q "SELECT count(*) FROM app.outbox WHERE tenant_id='$TID' AND kind='notify'")
D=$(sa POST "/api/superadmin/tenants/$TID/scenarios/health_care/demo")
sleep 1
[ "$(q "SELECT count(*) FROM app.iot_alerts a JOIN app.devices d ON d.id=a.device_id WHERE a.tenant_id='$TID' AND d.source='scenario' AND a.rule_etype='man_down' AND a.severity='critical'")" = 1 ]   && ok "IO-22 dati demo: alert IoT «uomo a terra» critico sul dispositivo demo" || no "alert demo" "$D"
[ "$(q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID'")" = "$NI0" ] && [ "$(q "SELECT count(*) FROM app.outbox WHERE tenant_id='$TID' AND kind='notify'")" = "$NO0" ]   && ok "IO-22 dati demo senza Lone Worker: nessun allarme in Centrale, nessun reperibile chiamato" || no "demo ha aperto allarmi" "$D"

echo "== SL-11 + IO-22 (revisione): azienda sospesa, uomo a terra dai sensori =="
Ac POST "/api/incidents/$IID/close" '{"outcome":"prova conclusa"}' >/dev/null
NT=$(q "SELECT count(*) FROM app.device_telemetry WHERE tenant_id='$TID'")
sa POST "/api/superadmin/tenants/$TID/status" '{"status":"sospeso"}' >/dev/null
[ "$(q "SELECT status FROM app.tenants WHERE id='$TID'")" = sospeso ] && ok "SL-11 azienda sospesa" || no "sospensione" "-"
RS=$(telem "$TW" '{"fall":true}')
[ "$(q "SELECT count(*) FROM app.incidents i JOIN app.events e ON e.id=i.event_id WHERE i.tenant_id='$TID' AND e.device_id='$DW' AND i.etype='man_down'")" = 2 ]   && ok "SL-11 da sospesa: l'uomo a terra dalla regola sensori apre un NUOVO allarme" || no "uomo a terra da sospesa" "$RS"
I2=$(q "SELECT i.id FROM app.incidents i JOIN app.events e ON e.id=i.event_id WHERE i.tenant_id='$TID' AND e.device_id='$DW' AND i.etype='man_down' AND i.id<>'$IID'")
waitq "SELECT count(*)>0 FROM app.esc_alert_state WHERE tenant_id='$TID' AND incident_id='$I2'" t 45   && ok "SL-11 da sospesa: escalation dell'uomo a terra partita" || no "escalation da sospesa" "$I2"
RG=$(telem "$TG" '{"gas":99}')
echo "$RG" | py "bool(d.get('ignored')) and d.get('stored')==0" | grep -q True && [ "$(q "SELECT count(*) FROM app.device_telemetry WHERE tenant_id='$TID'")" = "$NT" ]   && ok "SL-11 da sospesa: telemetria non salva-vita non registrata (la risposta lo dice)" || no "telemetria da sospesa" "$RG"
sa POST "/api/superadmin/tenants/$TID/status" '{"status":"attivo"}' >/dev/null

echo "== IO-39 (revisione): diritto all'oblio nella cronologia degli alert IoT =="
U2=$(B POST /api/users "{\"email\":\"a2@$SLUG2.test\",\"role\":\"tenant_admin\",\"password\":\"DirectPass9\"}" | py "d['id']")
login C "$SLUG2" "a2@$SLUG2.test"
telem "$TF" '{"temperature":25}' >/dev/null
AF=""; for i in $(seq 1 10); do AF=$(q "SELECT id FROM app.iot_alerts WHERE tenant_id='$TID2' AND kind='soglia' AND metric='temperature' AND state='aperto'"); [ -n "$AF" ] && break; sleep 0.5; done
call C "$SLUG2" POST "/api/iot/alerts/$AF/ack" >/dev/null; call C "$SLUG2" POST "/api/iot/alerts/$AF/close" >/dev/null
[ "$(q "SELECT count(*) FROM app.iot_alert_events WHERE tenant_id='$TID2' AND alert_id='$AF' AND actor='a2@$SLUG2.test'")" = 2 ] && ok "IO-39 cronologia: presa in carico e chiusura a nome della persona" || no "cronologia persona" "$AF"
C=$(Bc POST "/api/gdpr/anonymize/$U2")
[ "$C" = 200 ] && [ "$(q "SELECT count(*) FROM app.iot_alert_events WHERE tenant_id='$TID2' AND actor='a2@$SLUG2.test'")" = 0 ]   && [ "$(q "SELECT count(*) FROM app.iot_alerts WHERE tenant_id='$TID2' AND (ack_by='a2@$SLUG2.test' OR closed_by='a2@$SLUG2.test')")" = 0 ]   && [ "$(q "SELECT ack_by=closed_by AND ack_by LIKE 'anonimizzato-%' FROM app.iot_alerts WHERE id='$AF'")" = t ]   && ok "GDPR: anonimizzata la persona, la sua email sparisce da cronologia e alert IoT (pseudonimo)" || no "gdpr alert iot" "$C $(cat "$J/last")"

echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" = 0 ]
