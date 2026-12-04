#!/usr/bin/env bash
# Audit 30/11/2026 (GP-07..13): presenze nelle aree e messa in servizio dei badge.
#  - GP-10 geometria delle aree validata in creazione E in modifica
#  - GP-09 prima posizione = solo lo stato (nessuna «uscita» registrata, nessun allarme)
#  - GP-07 posizione arretrata (record vecchio del badge) = solo storico, non sposta la presenza
#  - GP-16 «dentro da» = ora della posizione, non ora di ricezione
#  - GP-08 aree indoor (coordinate della piantina) ignorate dalle posizioni GPS
#  - GP-11 operatore ristretto a una sede: niente posizioni/percorsi/presenze dei badge di altre sedi
#  - GP-12 readiness: un badge che manda solo posizioni è «in linea», non «mai visto»
# Tenant usa-e-getta.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1"; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="gp$R"
TID=$(curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$SLUG\",\"name\":\"Gp $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"gps\"]}" | py "d.get('id','')")
trap 'curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
login A "a@$SLUG.test" DirectPass9
OP=$(call A POST /api/users "{\"email\":\"op@$SLUG.test\",\"role\":\"operatore\",\"password\":\"Pass$R!x\"}" | py "d['id']")
SA=$(call A POST /api/sites '{"name":"Sede A"}' | py "d['id']"); SB=$(call A POST /api/sites '{"name":"Sede B"}' | py "d['id']")
call A POST "/api/users/$OP/sites" "{\"site_ids\":[\"$SA\"]}" >/dev/null
login OP "op@$SLUG.test" "Pass$R!x"
TOK=$(call A POST /api/ingest-tokens '{"source":"gps"}' | py "d['token']")
call A POST /api/modules/gps/tools/alarm_map '{"config":{"sos_as":"sos","max_jump_kmh":100000,"min_move_m":0}}' >/dev/null

# --- GP-10 geometria ---
C=$(code A POST /api/geofences '{"name":"rotta","kind":"circle","geom":{"lat":500,"lon":9.2,"radius":300}}'); [ "$C" = "400" ] && ok "GP-10 cerchio con latitudine 500: rifiutato" || no "lat 500" "$C"
C=$(code A POST /api/geofences '{"name":"rotta2","kind":"circle","geom":{"lat":45.5,"lon":9.2,"radius":-5}}'); [ "$C" = "400" ] && ok "GP-10 raggio negativo: rifiutato" || no "raggio" "$C"
C=$(code A POST /api/geofences '{"name":"rotta3","kind":"polygon","geom":{"points":[[45.5,"x"],[45.6,9.2],[45.6,9.3]]}}'); [ "$C" = "400" ] && ok "GP-10 poligono con coordinate non numeriche: rifiutato" || no "poligono" "$C"
G=$(call A POST /api/geofences "{\"name\":\"Area sicura $R\",\"kind\":\"circle\",\"geom\":{\"lat\":45.50,\"lon\":9.20,\"radius\":300},\"alert_on\":\"exit\"}" | py "d['id']")
C=$(code A PUT "/api/geofences/$G" '{"geom":{"lat":45.5,"lon":"nove","radius":300}}'); [ "$C" = "400" ] && ok "GP-10 modifica con geometria rotta: rifiutata (prima accettata)" || no "update rotta" "$C"
C=$(code A PUT "/api/geofences/$G" '{"geom":{"lat":45.50,"lon":9.20,"radius":350}}'); [ "$C" = "200" ] && ok "GP-10 modifica valida: accettata" || no "update valida" "$C"

# --- GP-08 area indoor (coordinate in pixel della piantina) ---
FP=$(sql "INSERT INTO app.floorplans(tenant_id,name,content_type,width,height,image) VALUES('$TID','Piano $R','image/png',1000,1000,'\\x00'::bytea) RETURNING id" | head -1)
GI=$(call A POST /api/geofences "{\"name\":\"Indoor $R\",\"kind\":\"polygon\",\"floorplan_id\":\"$FP\",\"geom\":{\"points\":[[0,0],[0,1000],[1000,1000],[1000,0]]}}" | py "d['id']")

# --- badge della Sede B ---
EXT="GP-$R"
D=$(call A POST /api/devices "{\"external_id\":\"$EXT\",\"source\":\"gps\",\"model_code\":\"smartphone-osmand\",\"label\":\"Badge $R\"}" | py "d['id']")
sql "UPDATE app.devices SET site_id='$SB' WHERE id='$D'" >/dev/null
pos(){ curl -s -o /dev/null -X POST "$BASE/api/ingress/gps/position?token=$TOK" -H 'content-type: application/json' \
  -d "{\"device\":{\"uniqueId\":\"$EXT\"},\"position\":{\"id\":\"$1\",\"latitude\":$2,\"longitude\":$3,\"fixTime\":\"$4\"}}"; }
T0=$(python -c "import datetime as d;print((d.datetime.now(d.timezone.utc)-d.timedelta(minutes=30)).strftime('%Y-%m-%dT%H:%M:%SZ'))")
T1=$(python -c "import datetime as d;print((d.datetime.now(d.timezone.utc)-d.timedelta(minutes=20)).strftime('%Y-%m-%dT%H:%M:%SZ'))")
T2=$(python -c "import datetime as d;print((d.datetime.now(d.timezone.utc)-d.timedelta(minutes=1)).strftime('%Y-%m-%dT%H:%M:%SZ'))")
NLOG(){ sql "SELECT count(*) FROM app.presence_log WHERE device_id='$D' AND geofence_id='$G'"; }
NOUT(){ sql "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND etype='geofence_uscita'"; }

# GP-09 prima posizione FUORI dall'area sicura
pos "p1-$R" 45.60 9.40 "$T1"; sleep 1
[ "$(NLOG)" = "0" ] && ok "GP-09 prima posizione fuori: nessuna «uscita» registrata" || no "prima obs log" "$(NLOG)"
[ "$(NOUT)" = "0" ] && ok "GP-09 prima posizione fuori: nessun allarme di uscita" || no "prima obs allarme" "$(NOUT)"
[ "$(sql "SELECT inside FROM app.device_presence WHERE device_id='$D' AND geofence_id='$G'")" = "f" ] && ok "GP-09 stato iniziale salvato (fuori)" || no "stato iniziale" "-"
[ -z "$(sql "SELECT 1 FROM app.device_presence WHERE device_id='$D' AND geofence_id='$GI' AND inside")" ] && ok "GP-08 area indoor (pixel) ignorata dalla posizione GPS" || no "indoor" "dentro"
# entra (posizione attuale)
pos "p2-$R" 45.5001 9.2001 "$T2"; sleep 1
[ "$(NLOG)" = "1" ] && ok "ingresso nell'area registrato" || no "ingresso" "$(NLOG)"
CH=$(sql "SELECT to_char(changed_at AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') FROM app.device_presence WHERE device_id='$D' AND geofence_id='$G'")
[ "$CH" = "$T2" ] && ok "GP-16 «dentro da» = ora della posizione ($CH)" || no "changed_at" "$CH vs $T2"
# GP-07 record arretrato (più vecchio) fuori dall'area
pos "p0-$R" 45.70 9.50 "$T0"; sleep 1
[ "$(NLOG)" = "1" ] && ok "GP-07 posizione arretrata: nessuna uscita registrata" || no "arretrata log" "$(NLOG)"
[ "$(NOUT)" = "0" ] && ok "GP-07 posizione arretrata: nessun allarme di uscita" || no "arretrata allarme" "$(NOUT)"
[ "$(sql "SELECT inside FROM app.device_presence WHERE device_id='$D' AND geofence_id='$G'")" = "t" ] && ok "GP-07 la presenza resta «dentro»" || no "arretrata stato" "-"
[ "$(sql "SELECT count(*) FROM app.device_positions WHERE device_id='$D'")" = "3" ] && ok "GP-07 la posizione arretrata resta nello storico" || no "storico" "-"

# --- GP-11 ACL per sede ---
C=$(code OP GET "/api/devices/$D/positions"); [ "$C" = "404" ] && ok "GP-11 operatore Sede A: posizioni del badge di Sede B negate" || no "positions acl" "$C"
C=$(code OP GET "/api/reports/route?device=$D"); [ "$C" = "404" ] && ok "GP-11 operatore Sede A: percorso negato" || no "route acl" "$C"
N=$(call OP GET /api/presence | py "len([x for x in d if x['device_id']=='$D'])"); [ "$N" = "0" ] && ok "GP-11 presenza attuale: badge di Sede B non visibile" || no "presence acl" "$N"
N=$(call OP GET "/api/reports/presence?from=$T0" | py "len(d['events'])"); [ "$N" = "0" ] && ok "GP-11 report presenze: eventi di Sede B non visibili" || no "report presence acl" "$N"
C=$(code A GET "/api/devices/$D/positions"); N=$(call A GET /api/presence | py "len([x for x in d if x['device_id']=='$D'])")
[ "$C" = "200" ] && [ "$N" = "1" ] && ok "GP-11 l'amministratore vede tutto" || no "admin" "$C/$N"

# --- GP-14 report percorso = stesso motore della scheda (salto GPS scartato, intervallo limitato) ---
T3=$(python -c "import datetime as d;print((d.datetime.now(d.timezone.utc)-d.timedelta(seconds=30)).strftime('%Y-%m-%dT%H:%M:%SZ'))")
pos "jump-$R" 41.90 12.50 "$T3"; sleep 1   # Roma 30 s dopo Milano: salto impossibile
FROM=$(python -c "import datetime as d;print((d.datetime.now(d.timezone.utc)-d.timedelta(hours=2)).strftime('%Y-%m-%dT%H:%M:%SZ'))")
TO=$(python -c "import datetime as d;print((d.datetime.now(d.timezone.utc)+d.timedelta(minutes=1)).strftime('%Y-%m-%dT%H:%M:%SZ'))")
RT=$(call A GET "/api/reports/route?device=$D&from=$FROM&to=$TO" | py "d['total_m']")
SM=$(call A GET "/api/devices/$D/report/summary?from=$FROM&to=$TO" | py "d['distance_m']")
[ "$RT" = "$SM" ] && python -c "import sys;sys.exit(0 if float('$RT')<100000 else 1)" && ok "GP-14 pagina Report e scheda danno la stessa distanza ($RT m), salto GPS scartato" || no "route vs scheda" "$RT vs $SM"
C=$(code A GET "/api/reports/route?device=$D&from=2020-01-01T00:00:00Z&to=$TO"); [ "$C" = "400" ] && ok "GP-14 intervallo di anni rifiutato (massimo 31 giorni)" || no "range" "$C"

# --- GP-12 readiness ---
RD=$(call A GET "/api/devices/$D/readiness")
echo "$RD" | py "d['states']['connessione']" | grep -q online && ok "GP-12 badge che manda solo posizioni: «in linea» (prima «mai visto»)" || no "readiness" "$RD"
# anche l'elenco Dispositivi (04/12/2026): «Ultimo contatto» non più dai soli eventi
LS=$(call A GET /api/devices | py "(lambda x: bool(x['last_seen']) and x['last_seen'][:19]>=(x['last_pos_at'] or '')[:19])([x for x in d if x['id']=='$D'][0])")
[ "$LS" = "True" ] && ok "GP-12 elenco Dispositivi: ultimo contatto = posizione più recente (non «mai»)" || no "elenco last_seen" "$LS"

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
