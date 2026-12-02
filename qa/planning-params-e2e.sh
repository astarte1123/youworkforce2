#!/usr/bin/env bash
# Fase P lotto pianificazione (mig 0177): criteri del pianificatore da Pianificazione → Impostazioni e
# tolleranza del pilota. Prova l'EFFETTO reale di ogni criterio sulla proposta del motore di base:
# durata predefinita; stima lunga non più tagliata a 600 min (difetto); intervento più lungo della
# giornata non pianificato col motivo; peso dello straordinario; cambio di giorno contro meteo; cambio di
# squadra; tolleranza del pilota sulla misura «accettati senza modifiche»; validazione; vecchio client
# che non manda i criteri; contratto dati; permessi. Tenant usa-e-getta, settimana futura fissa (2027).
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sqlq(){ docker exec -i ywdb psql -U postgres -d youworkforce -qc "$1" >/dev/null; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' \
  -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="pq$R"
TID=$(curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$SLUG\",\"name\":\"Pianificazione $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"interventi\",\"meteo\",\"pianificazione\"]}" | py "d.get('id','')")
if [ "${KEEP:-0}" = "1" ]; then trap 'rm -rf "$J"; echo "azienda lasciata: $SLUG · a@$SLUG.test / DirectPass9"' EXIT
else trap 'curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT; fi
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
login A "a@$SLUG.test" DirectPass9
call A PUT /api/settings/timezone '{"timezone":"Europe/Rome"}' >/dev/null
mk(){ call A POST /api/users "{\"email\":\"$1@$SLUG.test\",\"role\":\"$2\",\"password\":\"WorkPass9\"}" | py "d['id']"; }
W1=$(mk w1 lavoratore); W2=$(mk w2 lavoratore); mk pl pianificatore >/dev/null
login W "w1@$SLUG.test" WorkPass9; login P "pl@$SLUG.test" WorkPass9
G1=$(call A POST /api/user-groups '{"name":"Squadra Nord","kind":"squadra"}' | py "d['id']")
G2=$(call A POST /api/user-groups '{"name":"Squadra Centro","kind":"squadra"}' | py "d['id']")
call A POST "/api/user-groups/$G1/members" "{\"user_id\":\"$W1\"}" >/dev/null
call A POST "/api/user-groups/$G2/members" "{\"user_id\":\"$W2\"}" >/dev/null
# Parco e deposito centrale nello stesso punto (0 min di strada); deposito Nord a ~12 km (~42 min)
SP=$(call A POST /api/sites '{"name":"Parco","lat":45.464,"lon":9.190}' | py "d['id']")
DN=$(call A POST /api/sites '{"name":"Deposito Nord","lat":45.570,"lon":9.190}' | py "d['id']")
FROM="2027-02-28T23:00:00Z"; TO="2027-03-05T23:00:00Z"   # lun 1 – ven 5 marzo 2027 (Europe/Rome)
BASESET="\"depot_site_id\":\"$SP\",\"day_start\":\"07:30\",\"day_end\":\"16:30\",\"workdays\":\"1111100\",\"travel_kmh\":25,\"detour_factor\":1.3,\"setup_minutes\":5"
SET(){ call A PUT /api/planning/settings "{$BASESET,$1}"; }
# una proposta solo per la squadra scelta; ritorna l'elemento dell'intervento e scarta la bozza
RUN(){ local r; r=$(call P POST /api/planning/runs "{\"from\":\"$FROM\",\"to\":\"$TO\"$2}")
  call P DELETE "/api/planning/runs/$(echo "$r" | py "d['id']")" >/dev/null
  echo "$r" | python -c "import sys,json;d=json.load(sys.stdin);print(json.dumps([i for i in d['items'] if i['order_id']=='$1'][0]))"; }
dur(){ python -c "import sys,json,datetime as t;i=json.loads(sys.argv[1]);f=lambda x:t.datetime.fromisoformat(x.replace('Z','+00:00'));print(int((f(i['end'])-f(i['start'])).total_seconds()//60) if i['start'] else 'no')" "$1"; }
rome(){ python -c "import sys,json,datetime as t,zoneinfo as z;i=json.loads(sys.argv[1]);print(t.datetime.fromisoformat(i['start'].replace('Z','+00:00')).astimezone(z.ZoneInfo('Europe/Rome')).strftime(sys.argv[2]) if i['start'] else 'no')" "$1" "$2"; }

echo "== impostazioni: valori iniziali, validazione, permessi =="
S0=$(call A GET /api/planning/settings)
echo "$S0" | py "(d['default_minutes'],d['overtime_weight'],d['day_shift_minutes'],d['team_change_minutes'],d['weather_minutes'])" | grep -q "^(60, 2, 45, 20, 600)$" \
  && ok "valori iniziali = quelli prima cablati (60 min, ×2, 45, 20, 600)" || no "iniziali" "$S0"
C1=$(code A PUT /api/planning/settings "{$BASESET,\"max_overtime_minutes\":0,\"weather_policy\":\"evita\",\"default_minutes\":5}")
C2=$(code A PUT /api/planning/settings "{$BASESET,\"max_overtime_minutes\":0,\"weather_policy\":\"evita\",\"weather_minutes\":10}")
C3=$(code A PUT /api/planning/settings "{$BASESET,\"max_overtime_minutes\":0,\"weather_policy\":\"evita\",\"overtime_weight\":11}")
[ "$C1$C2$C3" = "400400400" ] && ok "fuori dai limiti: 400 (durata 5, meteo 10, straordinario ×11)" || no "validazione" "$C1 $C2 $C3"
C=$(code W PUT /api/planning/settings "{$BASESET,\"max_overtime_minutes\":0,\"weather_policy\":\"evita\",\"day_shift_minutes\":0}")
[ "$C" = "403" ] && ok "un lavoratore non cambia i criteri" || no "permesso" "$C"
SET '"max_overtime_minutes":0,"weather_policy":"ignora","default_minutes":90,"team_change_minutes":33' >/dev/null
SET '"max_overtime_minutes":0,"weather_policy":"ignora"' >/dev/null   # client vecchio: senza criteri
call A GET /api/planning/settings | py "(d['default_minutes'],d['team_change_minutes'])" | grep -q "^(90, 33)$" \
  && ok "salvare senza i criteri (client vecchio) li lascia come sono" || no "compatibilità" "$(call A GET /api/planning/settings)"

echo "== durata =="
OD=$(call A POST /api/orders "{\"title\":\"Sopralluogo\",\"site_id\":\"$SP\"}" | py "d['id']")
I=$(RUN $OD ",\"group_ids\":[\"$G2\"]")
[ "$(dur "$I")" = "90" ] && ok "senza stima né tipo: durata predefinita 90 min" || no "durata predefinita" "$I"
call A POST "/api/orders/$OD/plan-lock" '{"locked":true}' >/dev/null; sqlq "UPDATE app.work_orders SET state='annullato' WHERE id='$OD'"
AT=$(call A POST /api/activity-types '{"name":"Lavoro lungo","base_minutes":60,"minutes_per_unit":30,"crew_size":1}' | py "d['id']")
SET '"max_overtime_minutes":120,"weather_policy":"ignora"' >/dev/null
OL=$(call A POST /api/orders "{\"title\":\"Rifacimento aiuole\",\"site_id\":\"$SP\",\"activity_type_id\":\"$AT\",\"quantity\":20}" | py "d['id']")
I=$(RUN $OL ",\"group_ids\":[\"$G2\"]")
[ "$(dur "$I")" = "660" ] && ok "stima di 660 min pianificata per 660 (prima tagliata a 600)" || no "stima lunga" "$I"
SET '"max_overtime_minutes":100,"weather_policy":"ignora"' >/dev/null
I=$(RUN $OL ",\"group_ids\":[\"$G2\"]")
echo "$I" | py "d['start'] is None and 'più di una giornata' in d['reason'] and '640' in d['reason']" | grep -q True \
  && ok "più lungo della giornata (640 min): non pianificato, motivo chiaro" || no "troppo lungo" "$I"
sqlq "UPDATE app.work_orders SET state='annullato' WHERE id='$OL'"

echo "== peso dello straordinario =="
# due lavori da 300 min nello stesso giorno voluto: insieme = 600 min, 60 di straordinario.
# ×2: 60 min di straordinario = 120 < 45 (un giorno in più) → no, sposta il secondo; ×1 con giorno a 100 → stesso giorno
AT5=$(call A POST /api/activity-types '{"name":"Mezza giornata","base_minutes":300,"crew_size":1}' | py "d['id']")
OA=$(call A POST /api/orders "{\"title\":\"Potatura A\",\"site_id\":\"$SP\",\"activity_type_id\":\"$AT5\",\"scheduled_start\":\"2027-03-02T06:30:00Z\"}" | py "d['id']")
OB=$(call A POST /api/orders "{\"title\":\"Potatura B\",\"site_id\":\"$SP\",\"activity_type_id\":\"$AT5\",\"scheduled_start\":\"2027-03-02T11:30:00Z\"}" | py "d['id']")
SET '"max_overtime_minutes":120,"weather_policy":"ignora","overtime_weight":1,"day_shift_minutes":100' >/dev/null
IA=$(RUN $OA ",\"group_ids\":[\"$G2\"]"); IB=$(RUN $OB ",\"group_ids\":[\"$G2\"]")
[ "$(rome "$IA" %d)$(rome "$IB" %d)" = "0202" ] && ok "straordinario ×1, giorno = 100: entrambi martedì con 60 min di straordinario" || no "straordinario basso" "$(rome "$IA" %d) $(rome "$IB" %d)"
SET '"max_overtime_minutes":120,"weather_policy":"ignora","overtime_weight":5,"day_shift_minutes":100' >/dev/null
IA=$(RUN $OA ",\"group_ids\":[\"$G2\"]"); IB=$(RUN $OB ",\"group_ids\":[\"$G2\"]")
D="$(rome "$IA" %d)$(rome "$IB" %d)"; { [ "$D" = "0203" ] || [ "$D" = "0201" ] || [ "$D" = "0302" ] || [ "$D" = "0102" ]; } \
  && ok "straordinario ×5 (= 300 min) supera il giorno (100): uno passa a un giorno accanto" || no "straordinario alto" "$D"
sqlq "UPDATE app.work_orders SET state='annullato' WHERE id IN ('$OA','$OB')"

echo "== giorno voluto contro meteo sfavorevole =="
call A PUT /api/integration/weather/zones/MI '{"name":"Milano","lat":45.465,"lon":9.19}' >/dev/null
call A POST /api/integration/weather/slots '{"zone":"MI","slots":[{"from":"2027-03-01T05:00:00Z","to":"2027-03-01T17:00:00Z","rain_mm":0},{"from":"2027-03-02T05:00:00Z","to":"2027-03-02T17:00:00Z","rain_mm":0},{"from":"2027-03-03T05:00:00Z","to":"2027-03-03T17:00:00Z","rain_mm":30},{"from":"2027-03-04T05:00:00Z","to":"2027-03-04T17:00:00Z","rain_mm":0},{"from":"2027-03-05T05:00:00Z","to":"2027-03-05T17:00:00Z","rain_mm":0}]}' >/dev/null
ATW=$(call A POST /api/activity-types '{"name":"Taglio erba","base_minutes":120,"crew_size":1,"weather":{"rain_max_mm":2}}' | py "d['id']")
OW=$(call A POST /api/orders "{\"title\":\"Taglio settimanale\",\"site_id\":\"$SP\",\"activity_type_id\":\"$ATW\",\"scheduled_start\":\"2027-03-03T07:00:00Z\"}" | py "d['id']")
SET '"max_overtime_minutes":0,"weather_policy":"evita"' >/dev/null
I=$(RUN $OW ",\"group_ids\":[\"$G2\"]")
D=$(rome "$I" %d); [ -n "$D" ] && [ "$D" != "03" ] && [ "$D" != "no" ] && ok "valori iniziali: mercoledì piove, il taglio si sposta ($(rome "$I" %a))" || no "meteo iniziale" "$I"
SET '"max_overtime_minutes":0,"weather_policy":"evita","day_shift_minutes":600,"weather_minutes":60' >/dev/null
I=$(RUN $OW ",\"group_ids\":[\"$G2\"]")
[ "$(rome "$I" %d)" = "03" ] && ok "giorno = 600, meteo = 60: resta mercoledì nonostante la pioggia" || no "giorno contro meteo" "$I"
sqlq "UPDATE app.work_orders SET state='annullato' WHERE id='$OW'"

echo "== cambio di squadra =="
# l'intervento è della Squadra Nord (deposito a ~42 min); la Centro parte dal parco (0 min)
SET "\"max_overtime_minutes\":0,\"weather_policy\":\"ignora\",\"team_depots\":[{\"group_id\":\"$G1\",\"depot_site_id\":\"$DN\"}]" >/dev/null
OT=$(call A POST /api/orders "{\"title\":\"Manutenzione fontana\",\"site_id\":\"$SP\",\"assigned_group\":\"$G1\",\"scheduled_start\":\"2027-03-04T08:00:00Z\"}" | py "d['id']")
I=$(RUN $OT ',"replan":true')
echo "$I" | py "d['group_id']=='$G2'" | grep -q True && ok "cambio squadra = 20 (iniziale): passa alla Centro, ~84 min di strada in meno" || no "cambio squadra basso" "$I"
SET '"max_overtime_minutes":0,"weather_policy":"ignora","team_change_minutes":600' >/dev/null
I=$(RUN $OT ',"replan":true')
echo "$I" | py "d['group_id']=='$G1'" | grep -q True && ok "cambio squadra = 600: resta alla Nord" || no "cambio squadra alto" "$I"

echo "== contratto dati =="
call P GET "/api/planning/problem?from=$FROM&to=$TO" | py "d['settings']['costs']['team_change_minutes'], d['settings']['default_minutes'], d['settings']['costs']['unit']" | grep -q "^600 90 minuti di spostamento$" \
  && ok "contratto yw-planning/1: criteri e durata predefinita per i motori esterni" || no "contratto" "$(call P GET "/api/planning/problem?from=$FROM&to=$TO" | head -c 300)"

echo "== pilota: tolleranza sull'orario =="
C=$(code P POST /api/planning/pilot "{\"name\":\"Pilota\",\"group_ids\":[\"$G1\"],\"starts_on\":\"2027-03-01\",\"accept_tolerance_min\":300}")
[ "$C" = "400" ] && ok "tolleranza 300 min: 400" || no "validazione pilota" "$C"
PI=$(call P POST /api/planning/pilot "{\"name\":\"Pilota\",\"group_ids\":[\"$G1\"],\"starts_on\":\"2027-03-01\",\"accept_tolerance_min\":45}" | py "d['pilot']['id']")
# applico la proposta che lascia la fontana alla Nord, poi il pianificatore la sposta di 40 minuti
RR=$(call P POST /api/planning/runs "{\"from\":\"$FROM\",\"to\":\"$TO\",\"replan\":true}")
AP=$(call P POST "/api/planning/runs/$(echo "$RR" | py "d['id']")/apply" "{\"order_ids\":[\"$OT\"]}")
echo "$AP" | py "d['applied']" | grep -q "^1$" || no "applica proposta" "$AP"
sqlq "UPDATE app.work_orders SET scheduled_start=scheduled_start+interval '40 minutes', scheduled_end=scheduled_end+interval '40 minutes' WHERE id='$OT'"
# settimana futura: fuori dal totale del pilota (giusto), si legge il dettaglio della settimana
WK(){ call P GET /api/planning/pilot | py "[(w['from_plan'],w['unchanged']) for w in d['pilot']['weeks_detail'] if w['week_start']=='2027-03-01'][0]"; }
ACC(){ call P GET /api/planning/pilot | py "[m for m in d['pilot']['measures'] if m['code']=='accepted'][0]$1"; }
[ "$(WK)" = "(1, 1)" ] && ACC "['detail']" | grep -q "entro 45 minuti" && ok "tolleranza 45: spostato di 40 min conta come accettato senza modifiche" || no "tolleranza 45" "$(WK) $(ACC "['detail']")"
call P PUT "/api/planning/pilot/$PI" "{\"name\":\"Pilota\",\"group_ids\":[\"$G1\"],\"starts_on\":\"2027-03-01\",\"accept_tolerance_min\":30}" >/dev/null
[ "$(WK)" = "(1, 0)" ] && ok "tolleranza 30: lo stesso intervento non conta più" || no "tolleranza 30" "$(WK)"
call P PUT "/api/planning/pilot/$PI" "{\"name\":\"Pilota\",\"group_ids\":[\"$G1\"],\"starts_on\":\"2027-03-01\"}" >/dev/null
call P GET /api/planning/pilot | py "d['pilot']['accept_tolerance_min']" | grep -q "^30$" && ok "modifica senza tolleranza la lascia com'è" || no "tolleranza invariata" "-"

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
