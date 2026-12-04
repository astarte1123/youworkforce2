#!/usr/bin/env bash
# Fase P (29/11/2026), ronde: regole corrette e soglie da UI (mig 0176, settings «ronde.*»).
# Difetti riprodotti prima della correzione (e ora verificati):
#  1) una ronda copriva DUE orari consecutivi (finestre sovrapposte): ora ogni ronda vale per uno;
#  2) una ronda avviata e chiusa senza tappe contava come «svolta»: ora conta solo con almeno una
#     tappa punzonata o se è ancora in corso (decisione PO) -> «Ronda mancata»;
#  3) di notte, dopo mezzanotte, il cruscotto mostrava la notte DOPO e nascondeva quella in corso;
#  4) ronda abbandonata chiusa in silenzio: ora allarme «Ronda abbandonata» in Centrale (decisione
#     PO) con la guardia indicata; attesa oltre la durata massima impostabile in Parametri.
# Metodo: azienda usa-e-getta in un fuso dove ADESSO sono le 03:xx, ronde retrodatate nel DB.
# Gira sul core reale (non serve TEST_CLOCK): aspetta i controlli periodici (~30-60 s).
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  (${2:-})"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | head -1 | tr -d '[:space:]'; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' \
  -d "{\"email\":\"$SA_EMAIL\",\"password\":\"$SA_PASS\"}"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
R=$RANDOM$RANDOM; SLUG="pr$R"
TID=$(curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$SLUG\",\"name\":\"Pr $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"giri\"]}" | py "d.get('id','')")
# KEEP=1: l'azienda di prova resta (per guardarla nella console); altrimenti si cancella alla fine
if [ "${KEEP:-0}" = "1" ]; then trap 'echo "azienda di prova: $SLUG  (a@$SLUG.test / DirectPass9)"; rm -rf "$J"' EXIT
else trap 'curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT; fi
[ -n "$TID" ] || { echo "FAIL crea azienda"; exit 1; }
curl -s -o /dev/null -c "$J/a" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"a@$SLUG.test\",\"password\":\"DirectPass9\"}"
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/a" | tail -1); curl -s -b "$J/a" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
UIDA=$(q "SELECT id FROM app.users WHERE tenant_id='$TID' LIMIT 1")

# «adesso» è l'ora del core (orologio di test), non quella di questo pc: in run-all le suite prima la fanno
# avanzare e lo spostamento si somma (04/12/2026: +2h32, ronde delle 03:00 e 04:00 già «mancate»)
SKEW=$(curl -s -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d '{"seconds":0}' | python -I -c "
import sys,json,datetime as d
try: n=d.datetime.fromisoformat(json.load(sys.stdin)['now'].replace('Z','+00:00')); print(int((n-d.datetime.now(d.timezone.utc)).total_seconds()))
except Exception: print(0)")
NOWPY="(d.datetime.now(d.timezone.utc)+d.timedelta(seconds=$SKEW))"
# fuso in cui adesso sono le 03:xx
TZN=$(python -I -c "import datetime as d;h=$NOWPY.hour;o=(3-h)%24;o=o-24 if o>14 else o;print('Etc/GMT'+('-' if o>0 else '+')+str(abs(o)) if o else 'Etc/GMT')")
call PUT /api/settings/timezone "{\"timezone\":\"$TZN\"}" >/dev/null
OFF=$(python -I -c "import sys;z=sys.argv[1];print(0 if z=='Etc/GMT' else -int(z[7:]))" "$TZN")
# istante UTC (SQL) di un'ora locale di IERI sera o di OGGI notte: L <ora> <minuti> [ieri]
L(){ python -I -c "
import sys,datetime as d
off=int(sys.argv[1]);h,m=int(sys.argv[2]),int(sys.argv[3]);ieri=len(sys.argv)>4
now=$NOWPY+d.timedelta(hours=off)
day=now.date()-d.timedelta(days=1) if ieri else now.date()
t=d.datetime(day.year,day.month,day.day,h,m)-d.timedelta(hours=off)
print(t.strftime('%Y-%m-%d %H:%M:00+00'))" "$OFF" "$@"; }
echo "fuso di prova $TZN: ora locale $(python -I -c "import datetime as d;print(($NOWPY+d.timedelta(hours=$OFF)).strftime('%H:%M'))")"

# percorso A, piano 22:00-06:00 ogni 60 min, creato «ieri alle 21:00»
RA=$(call POST /api/patrol-routes "{\"name\":\"Notte A\"}" | py "d['id']")
CPA=$(call POST "/api/patrol-routes/$RA/checkpoints" '{"name":"Cancello","kind":"qr"}' | py "d['id']")
E=$(call POST /api/patrol-schedules "{\"route_id\":\"$RA\",\"from_time\":\"22:00\",\"to_time\":\"06:00\",\"every_minutes\":60,\"late_min\":900}")
echo "$E" | grep -q "ritardo ammesso: tra 1 e 720" && ok "ritardo ammesso fuori limiti rifiutato in parole" || no "validazione ritardo" "$E"
SA=$(call POST /api/patrol-schedules "{\"route_id\":\"$RA\",\"from_time\":\"22:00\",\"to_time\":\"06:00\",\"every_minutes\":60}" | py "d['id']")
docker exec -i ywdb psql -U postgres -d youworkforce -qc "UPDATE app.patrol_schedules SET created_at='$(L 21 0 ieri)', active_since='$(L 21 0 ieri)' WHERE id='$SA'" >/dev/null
round(){ # inizio [con_tappa] -> ronda chiusa retrodatata
  local rid; rid=$(q "INSERT INTO app.patrol_rounds(tenant_id,route_id,user_id,started_at,ended_at,status) VALUES('$TID','$RA','$UIDA','$1','$1'::timestamptz+interval '20 minutes','incompleto') RETURNING id")
  [ -n "${2:-}" ] && docker exec -i ywdb psql -U postgres -d youworkforce -qc "INSERT INTO app.patrol_punches(tenant_id,round_id,checkpoint_id,user_id,method,ok,punched_at) VALUES('$TID','$rid','$CPA','$UIDA','qr',true,'$1'::timestamptz+interval '5 minutes')" >/dev/null; }
round "$(L 22 45 ieri)" tappa      # una ronda alle 22:45 (con tappa): prima copriva le 22:00 E le 23:00
round "$(L 0 10)"                   # avviata e chiusa senza tappe
round "$(L 1 5)" tappa              # regolare

D=$(call GET /api/patrol-dashboard)
ST=$(echo "$D" | py "' '.join(s['local_time']+'='+s['status'] for s in d['slots'] if s['route_name']=='Notte A')")
echo "   cruscotto: $ST"
echo "$ST" | grep -q "22:00=svolta" && echo "$ST" | grep -q "23:00=mancante" \
  && ok "una ronda alle 22:45 vale per le 22:00, non anche per le 23:00" || no "una ronda per un orario" "$ST"
echo "$ST" | grep -q "00:00=mancante" && ok "ronda chiusa senza tappe: l'orario delle 00:00 resta mancante" || no "ronda vuota" "$ST"
echo "$ST" | grep -q "01:00=svolta" && ok "ronda con una tappa: orario delle 01:00 svolto" || no "ronda regolare" "$ST"
echo "$ST" | grep -q "03:00=attesa" && ok "alle 03:xx il cruscotto mostra la notte in corso (03:00 in attesa)" || no "notte in corso" "$ST"
echo "$D" | py "[s for s in d['slots'] if s['route_name']=='Notte A' and s['local_time']=='22:00'][0]['local_date']!=d['today_local']" | grep -q True \
  && ok "gli orari di ieri sera portano la loro data" || no "data della notte" "-"

# Ronda mancata dal controllo periodico: 23:00, 00:00, 02:00 (non 22:00 né 01:00)
MISS=""; for i in $(seq 1 30); do MISS=$(q "SELECT count(*) FROM app.patrol_missed WHERE schedule_id='$SA'"); [ "${MISS:-0}" -ge 3 ] && break; sleep 3; done
LIST=$(docker exec -i ywdb psql -U postgres -d youworkforce -tAc "SELECT to_char(slot_at + interval '$OFF hours','HH24:MI') FROM app.patrol_missed WHERE schedule_id='$SA' ORDER BY slot_at" | tr '\n' ' ')
[ "$LIST" = "23:00 00:00 02:00 " ] && ok "allarmi «Ronda mancata» solo per 23:00, 00:00, 02:00" || no "ronde mancate" "$LIST"
[ "$(q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND etype='ronda_mancata'")" = "3" ] && ok "3 allarmi in Centrale" || no "incidenti ronda_mancata" "-"

# Ronda abbandonata: margine 5 min oltre la durata massima (Parametri)
E=$(call POST /api/settings/params '{"key":"ronde.abbandono_margine_min","value":1}')
echo "$E" | grep -q "tra 5 e 240 minuti" && ok "Parametri: margine fuori limiti rifiutato" || no "validazione margine" "$E"
call POST /api/settings/params '{"key":"ronde.abbandono_margine_min","value":5}' | grep -q '"value":5' && ok "Parametri: margine dell'abbandono a 5 minuti" || no "salvataggio margine" "-"
RB=$(call POST /api/patrol-routes "{\"name\":\"Corta B\",\"window_minutes\":30}" | py "d['id']")
RC=$(call POST /api/patrol-routes "{\"name\":\"Lunga C\",\"window_minutes\":200}" | py "d['id']")
RDB=$(q "INSERT INTO app.patrol_rounds(tenant_id,route_id,user_id,started_at) VALUES('$TID','$RB','$UIDA',now()-interval '2 hours') RETURNING id")
RDC=$(q "INSERT INTO app.patrol_rounds(tenant_id,route_id,user_id,started_at) VALUES('$TID','$RC','$UIDA',now()-interval '2 hours') RETURNING id")
STB=""; for i in $(seq 1 40); do STB=$(q "SELECT status FROM app.patrol_rounds WHERE id='$RDB'"); [ "$STB" = "abbandonata" ] && break; sleep 3; done
[ "$STB" = "abbandonata" ] && ok "ronda oltre 30+5 min: chiusa come abbandonata" || no "abbandono" "$STB"
[ "$(q "SELECT status FROM app.patrol_rounds WHERE id='$RDC'")" = "in_corso" ] && ok "ronda entro la durata massima (200 min): resta in corso" || no "abbandono prematuro" "-"
INC=$(q "SELECT id FROM app.incidents WHERE tenant_id='$TID' AND etype='ronda_abbandonata'")
[ -n "$INC" ] && ok "allarme «Ronda abbandonata» in Centrale" || no "incidente abbandono" "-"
[ "$(q "SELECT worker_user_id FROM app.incidents WHERE id='$INC'")" = "$UIDA" ] && ok "sull'allarme c'è la guardia da cercare" || no "guardia sull'allarme" "-"
call GET /api/incidents | py "[i for i in d if i['id']=='$INC'][0]['priority']" | grep -q 2 && ok "priorità media (non salva-vita)" || no "priorità" "-"

echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ]
