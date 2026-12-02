#!/usr/bin/env bash
# Audit 30/11/2026, lotto A1: nessuna configurazione spegne o declassa un allarme salva-vita.
#  SL-01/GP-02  un profilo di protezione non spegne SOS/uomo a terra/immobilità/check-in mancato
#               (né salvando dalla UI/API, né con un profilo vecchio scritto a mano nel DB, né col kit
#               di attivazione di un dispositivo più semplice); gli allarmi di area restano spegnibili
#  SL-02        una regola sensori alza un evento ma non declassa un SOS in arrivo
#  GP-03        un GPS/badge nuovo richiede il modello; la scheda «Stato» avvisa se manca
# Tenant usa-e-getta, sul core reale.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | head -1 | tr -d '[:space:]'; }
sqlq(){ docker exec -i ywdb psql -U postgres -d youworkforce -qc "$1" >/dev/null; }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' \
  -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="ls$R"
TID=$(curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$SLUG\",\"name\":\"Salvavita $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"gps\",\"iot\"]}" | py "d.get('id','')")
if [ "${KEEP:-0}" = "1" ]; then trap 'rm -rf "$J"; echo "azienda lasciata: $SLUG · a@$SLUG.test / DirectPass9"' EXIT
else trap 'curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT; fi
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"${4:+,\"client\":\"$4\"}}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
login A "a@$SLUG.test" DirectPass9
W=$(call A POST /api/users "{\"email\":\"w@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"WorkPass9\"}" | py "d['id']")
login W "w@$SLUG.test" WorkPass9 app

echo "== SL-01: un profilo non spegne i salva-vita =="
P=$(call A POST /api/safety/profiles '{"name":"Senza SOS","triggers":{"sos":false,"man_down":false,"immobilita":false,"mancato_checkin":false,"geofence":false}}' | py "d['id']")
call A POST "/api/safety/profiles/$P/members" "{\"user_id\":\"$W\"}" >/dev/null
TG=$(call A GET /api/safety/profiles | py "[p for p in d['profiles'] if p['id']=='$P'][0]['triggers']")
echo "$TG" | grep -q "'sos': True" && echo "$TG" | grep -q "'man_down': True" && echo "$TG" | grep -q "'geofence': False" \
  && ok "salvando un profilo con i salva-vita spenti restano accesi (l'area resta spenta)" || no "salvataggio profilo" "$TG"
SOS=$(call W POST /api/sos '{"lat":45.46,"lon":9.19}')
echo "$SOS" | py "bool(d.get('incident_id')) and not d.get('suppressed_by_profile')" | grep -q True \
  && ok "SOS dall'app di un lavoratore nel profilo: allarme aperto" || no "SOS soppresso" "$SOS"
# profilo vecchio scritto a mano (prima della correzione): il core lo ignora comunque
sqlq "UPDATE app.protection_profiles SET triggers='{\"sos\":false,\"man_down\":false,\"immobilita\":false,\"mancato_checkin\":false,\"geofence\":false}' WHERE id='$P'"
N0=$(q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND etype='sos'")
SOS=$(call W POST /api/sos '{"lat":45.47,"lon":9.19,"idem_key":"secondo-sos"}')
N1=$(q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND etype='sos'")
[ "$N1" -gt "$N0" ] || echo "$SOS" | py "bool(d.get('incident_id'))" | grep -q True && ! echo "$SOS" | grep -q suppressed_by_profile \
  && ok "profilo vecchio con sos=false nel DB: l'SOS apre comunque l'allarme" || no "profilo vecchio" "$SOS"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='trigger_suppressed_by_profile'")" = "0" ] \
  && ok "nessuna soppressione registrata" || no "soppressione registrata" "-"

echo "== GP-02: il kit di attivazione non spegne la caduta degli altri dispositivi =="
K=$(call A POST /api/devices/onboarding-kit "{\"model_code\":\"smartphone-osmand\",\"external_id\":\"OSM-$R\",\"user_id\":\"$W\",\"make_profile\":true}")
PK=$(echo "$K" | py "d.get('profile_id') or ''")
if [ -n "$PK" ]; then
  call A GET /api/safety/profiles | py "[p for p in d['profiles'] if p['id']=='$PK'][0]['triggers']" | grep -q "'man_down': True" \
    && ok "profilo creato dal kit per un dispositivo semplice: uomo a terra resta acceso" || no "profilo kit" "$K"
else echo "SKIP  kit: nessun profilo creato per questo modello ($(echo "$K" | head -c 160))"; fi

echo "== SL-02: una regola sensori non declassa un SOS =="
TOK=$(call A POST /api/ingest-tokens '{"source":"iot"}' | py "d['token']")
call A POST /api/sensor-rules '{"metric":"battery","op":"<=","threshold":10,"etype":"batteria_critica","label":"batteria scarica"}' >/dev/null
ev(){ curl -s -X POST "$BASE/api/events" -H 'content-type: application/json' -H "x-ingest-token: $TOK" -d "$1"; }
ev "{\"etype\":\"sos\",\"source_event\":\"s-$R\",\"idem_key\":\"s-$R\",\"correlation\":\"s-$R\",\"payload\":{\"battery\":5}}" >/dev/null
[ "$(q "SELECT etype||'/'||priority FROM app.incidents WHERE tenant_id='$TID' AND correlation='s-$R'")" = "sos/3" ] \
  && ok "SOS con batteria 5%: resta SOS a priorità alta (prima diventava «batteria critica»)" || no "declassato" "$(q "SELECT etype||'/'||priority FROM app.incidents WHERE tenant_id='$TID' AND correlation='s-$R'")"
ev "{\"etype\":\"telemetria\",\"source_event\":\"t-$R\",\"idem_key\":\"t-$R\",\"correlation\":\"t-$R\",\"payload\":{\"battery\":5}}" >/dev/null
[ "$(q "SELECT etype FROM app.incidents WHERE tenant_id='$TID' AND correlation='t-$R'")" = "batteria_critica" ] \
  && ok "la regola alza ancora un evento normale (telemetria → batteria critica)" || no "regola spenta" "$(q "SELECT etype FROM app.incidents WHERE tenant_id='$TID' AND correlation='t-$R'")"

echo "== GP-03: GPS/badge con modello =="
for qq in GH5200 "gh%205200" GH-5200; do
  call A GET "/api/catalog/devices?q=$qq" | py "any(m['model_code']=='teltonika-gh-5200' for m in d)" | grep -q True || no "ricerca modello $qq" "-"; done
ok "ricerca del modello: GH5200, «gh 5200» e GH-5200 trovano il GH-5200"
C=$(code A POST /api/devices "{\"external_id\":\"86$R\",\"source\":\"gps\",\"label\":\"Badge\"}")
E=$(call A POST /api/devices "{\"external_id\":\"86$R\",\"source\":\"gps\",\"label\":\"Badge\"}")
[ "$C" = "400" ] && echo "$E" | grep -q "modello" && ok "nuovo GPS/badge senza modello: rifiutato con spiegazione" || no "senza modello" "$C $E"
D=$(call A POST /api/devices "{\"external_id\":\"86$R\",\"source\":\"gps\",\"label\":\"Badge\",\"model_code\":\"teltonika-gh-5200\"}" | py "d['id']")
[ "$(q "SELECT model_code||'|'||(config->>'category') FROM app.devices WHERE id='$D'")" != "" ] && [ "$(q "SELECT model_code FROM app.devices WHERE id='$D'")" = "teltonika-gh-5200" ] \
  && ok "con il modello: salvato con modello e categoria dal catalogo" || no "modello" "$(q "SELECT model_code FROM app.devices WHERE id='$D'")"
call A GET "/api/devices/$D/readiness" | py "d['model_unknown']" | grep -q False && ok "scheda Stato: modello noto" || no "readiness" "-"
sqlq "INSERT INTO app.devices(tenant_id,external_id,source,label) VALUES('$TID','87$R','gps','Vecchio badge')"
DV=$(q "SELECT id FROM app.devices WHERE tenant_id='$TID' AND external_id='87$R'")
call A GET "/api/devices/$DV/readiness" | py "d['model_unknown'], d['ready']" | grep -q "True False" && ok "badge vecchio senza modello: la scheda Stato lo segnala e non è «pronto»" || no "avviso" "-"
call A POST "/api/devices/$DV" "{\"external_id\":\"87$R\",\"source\":\"gps\",\"label\":\"Vecchio badge\",\"model_code\":\"teltonika-gh-5200\"}" >/dev/null
[ "$(q "SELECT model_code FROM app.devices WHERE id='$DV'")" = "teltonika-gh-5200" ] && ok "modello aggiunto modificando il dispositivo" || no "modifica modello" "-"
C=$(code A POST /api/devices "{\"external_id\":\"88$R\",\"source\":\"gps\",\"model_code\":\"inesistente\"}")
[ "$C" = "400" ] && ok "modello inesistente: 400" || no "modello inesistente" "$C"
C=$(code A POST /api/devices "{\"external_id\":\"S-$R\",\"source\":\"iot\",\"label\":\"Sensore\"}")
[ "$C" = "200" ] && ok "un sensore IoT non richiede il modello" || no "iot" "$C"

echo "== SL-07: l'app usa il proprio dispositivo, non il badge =="
# lavoratore nuovo con SOLO un badge assegnato e non in servizio (prima l'app si agganciava a quello)
W2=$(call A POST /api/users "{\"email\":\"w2@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"WorkPass9\"}" | py "d['id']")
call A POST /api/devices "{\"external_id\":\"89$R\",\"source\":\"gps\",\"label\":\"Badge di W2\",\"model_code\":\"teltonika-gh-5200\",\"assigned_user\":\"$W2\"}" >/dev/null
login W2 "w2@$SLUG.test" WorkPass9 app
HB=$(call W2 POST /api/worker/heartbeat '{}')
[ "$(q "SELECT count(*) FROM app.devices WHERE tenant_id='$TID' AND source='pwa' AND external_id='pwa-$W2' AND last_seen_at IS NOT NULL")" = "1" ]   && [ "$(q "SELECT count(*) FROM app.devices WHERE tenant_id='$TID' AND external_id='89$R' AND last_seen_at IS NOT NULL")" = "0" ]   && ok "battito dell'app sul dispositivo «app» del lavoratore, non sul badge non in servizio" || no "dispositivo app" "$HB"
sqlq "UPDATE app.devices SET enabled=false WHERE tenant_id='$TID' AND external_id='pwa-$W2'"
call W2 POST /api/worker/heartbeat '{}' | py "d['monitored'], d['app_device_enabled']" | grep -q "^False False$"   && ok "dispositivo app disabilitato: l'app non si dice sorvegliata" || no "disabilitato" "$(call W2 POST /api/worker/heartbeat '{}')"

echo "== SL-10/18: check-in =="
PC=$(call A POST /api/safety/profiles '{"name":"Check-in 20","checkin_minutes":20,"immobility_enabled":true,"immobility_after_s":300}' | py "d['id']")
call A POST "/api/safety/profiles/$PC/members" "{\"user_id\":\"$W2\"}" >/dev/null
call W2 GET /api/checkins/mine | py "d['default_minutes']" | grep -q "^20$" && ok "durata proposta dall'app = quella del profilo (20 min)" || no "durata profilo" "$(call W2 GET /api/checkins/mine)"
call W2 POST /api/checkins '{"minutes":0}' >/dev/null; call W2 POST /api/checkins '{"minutes":15}' >/dev/null
[ "$(q "SELECT count(*) FROM app.checkins WHERE tenant_id='$TID' AND user_id='$W2' AND state='attivo'")" = "1" ] && ok "un solo check-in attivo: il nuovo sostituisce il vecchio (niente falso allarme)" || no "check-in doppi" "-"
echo "== SL-09: immobilità senza posizione =="
sqlq "UPDATE app.devices SET enabled=true WHERE tenant_id='$TID' AND external_id='pwa-$W2'"
call W2 POST /api/worker/heartbeat '{}' | py "d['immobility_unwatched']" | grep -q True && ok "profilo con immobilità e posizione non condivisa: l'app lo segnala" || no "avviso immobilità" "-"
call W2 POST /api/worker/position '{"lat":45.46,"lon":9.19,"accuracy":5}' >/dev/null
call W2 POST /api/worker/heartbeat '{}' | py "d['immobility_unwatched']" | grep -q False && ok "con la posizione condivisa l'avviso sparisce" || no "avviso persistente" "-"
echo "== SL-14: pavimento della priorità nel DB =="
sqlq "INSERT INTO app.incidents(tenant_id,etype,state,priority,correlation,opened_at) VALUES('$TID','sos','aperto',1,'prio-$R',now())"
[ "$(q "SELECT priority FROM app.incidents WHERE correlation='prio-$R'")" = "2" ] && ok "SOS inserito a priorità 1 direttamente nel DB: portato a 2" || no "pavimento DB" "-"

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
