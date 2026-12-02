#!/usr/bin/env bash
# Audit 30/11/2026 — Pianificazione, meteo, analisi, integrazioni: lotto medi/bassi (PL-04..PL-15).
#  - PL-04 elenco modifiche per l'ERP: una modifica in una transazione lunga (iniziata prima della
#          lettura, confermata dopo) arriva comunque; le modifiche appena fatte arrivano dopo il ritardo
#          di sicurezza (Parametri)
#  - PL-05 intervento fissato: la bozza calcolata prima non lo sposta; un motore esterno non lo sposta;
#          fuori periodo resta fuori dal problema; fissare cambia la versione
#  - PL-06 proposta esterna per persona: l'intervento viene assegnato a quella persona
#  - PL-07 oggi: una squadra che ha già un intervento iniziato riceve ancora lavoro nel resto della giornata
#  - PL-08 ERP: un intervento in corso non cambia assegnatario; i campi descrittivi sì
#  - PL-09 stime sugli ultimi mesi (Parametri), interventi oltre il limite del motore dichiarati
#  - PL-10 «primo giorno buono» sui giorni lavorativi dell'azienda (sabato lavorativo)
#  - PL-11 fasce meteo di durata diversa non si sommano; fasce sovrapposte nello stesso invio: 400
#  - PL-12 soglie in Parametri (motore, stime, meteo, integrazioni)
#  - PL-13 ogni modifica dell'intervento aggiorna updated_at (trigger)
#  - PL-14 pilota: la modifica accetta solo squadre
#  - PL-15 analisi extra: i totali coincidono con i mesi mostrati
# Tenant usa-e-getta, fuso Europe/Rome, orologio reale (PL-07 si salta a cavallo della mezzanotte).
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | head -1 | tr -d '\r'; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="pg$R"
TID=$(curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$SLUG\",\"name\":\"Pg $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"interventi\",\"pianificazione\",\"meteo\",\"analisi\",\"consuntivi\"]}" | py "d.get('id','')")
trap 'curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
param(){ call A POST /api/settings/params "{\"key\":\"$1\",\"value\":$2}" >/dev/null; }
login A "a@$SLUG.test" DirectPass9
call A PUT /api/settings/timezone '{"timezone":"Europe/Rome"}' >/dev/null
mk(){ call A POST /api/users "{\"email\":\"$1@$SLUG.test\",\"role\":\"$2\",\"password\":\"WorkPass9\"}" | py "d['id']"; }
W1=$(mk w1 lavoratore); W2=$(mk w2 lavoratore)
login W1 "w1@$SLUG.test" WorkPass9
G=$(call A POST /api/user-groups '{"name":"Squadra Verde","kind":"squadra"}' | py "d['id']")
GR=$(call A POST /api/user-groups '{"name":"Ufficio","kind":"reparto"}' | py "d['id']")
call A POST "/api/user-groups/$G/members" "{\"user_id\":\"$W1\"}" >/dev/null
DEP=$(call A POST /api/sites '{"name":"Deposito","lat":45.50,"lon":9.13}' | py "d['id']")
S=$(call A POST /api/sites '{"name":"Giardino vicino","lat":45.50,"lon":9.13}' | py "d['id']")
ver(){ sql "SELECT version FROM app.work_orders WHERE id='$1'"; }
T(){ python -c "import datetime as t;print((t.datetime.now(t.timezone.utc)+t.timedelta(minutes=$1)).strftime('%Y-%m-%dT%H:%M:%SZ'))"; }
setplan(){ call A PUT /api/planning/settings "{\"depot_site_id\":\"$DEP\",\"day_start\":\"$1\",\"day_end\":\"$2\",\"workdays\":\"$3\",\"travel_kmh\":25,\"detour_factor\":1.3,\"setup_minutes\":5,\"max_overtime_minutes\":0,\"weather_policy\":\"evita\",\"default_minutes\":15}" | py "d.get('ok')"; }

echo "== PL-12 soglie in Parametri =="
KEYS=$(call A GET /api/settings/params | python -c "import sys,json;d=json.load(sys.stdin);ps=d.get('params',d) if isinstance(d,dict) else d;print(' '.join(sorted(p['key'] for p in ps)))")
miss=""; for k in pianificazione.tempo_calcolo_s pianificazione.passaggi_miglioramento pianificazione.interventi_max analisi.storico_mesi analisi.storico_max analisi.minimo_sede analisi.minimo_squadra analisi.minimo_tipo analisi.scala_quantita_pct analisi.ricorrenza_ritardo_pct analisi.ricorrenza_rada_pct analisi.ricorrenza_fitta_pct meteo.copertura_min_pct meteo.asciutto_pioggia_decimi meteo.giorno_buono_giorni integrazione.modifiche_margine_s; do
  echo " $KEYS " | grep -q " $k " || miss="$miss $k"; done
[ -z "$miss" ] && ok "16 soglie di motore, stime, meteo e integrazioni nella pagina Parametri" || no "parametri mancanti" "$miss"
C=$(code A POST /api/settings/params '{"key":"pianificazione.tempo_calcolo_s","value":600}'); [ "$C" = "400" ] && ok "tempo di calcolo oltre 60 s rifiutato (400)" || no "limite tempo" "$C"

echo "== PL-13 updated_at sempre aggiornato =="
O13=$(call A POST /api/orders "{\"title\":\"Avvio $R\",\"site_id\":\"$S\",\"assigned_user\":\"$W1\"}" | py "d['id']")
sql "UPDATE app.work_orders SET updated_at=now()-interval '1 hour' WHERE id='$O13'" >/dev/null
sql "UPDATE app.work_orders SET work_started_at=now() WHERE id='$O13'" >/dev/null
[ "$(sql "SELECT updated_at > now()-interval '5 minutes' FROM app.work_orders WHERE id='$O13'")" = "t" ] && ok "una scrittura che dimentica updated_at lo aggiorna comunque (trigger)" || no "trigger updated_at" "$(sql "SELECT updated_at FROM app.work_orders WHERE id='$O13'")"
O13b=$(call A POST /api/orders "{\"title\":\"Avvio app $R\",\"site_id\":\"$S\",\"assigned_user\":\"$W1\"}" | py "d['id']")
C=$(code W1 POST "/api/orders/$O13b/start" "{\"version\":$(ver "$O13b")}")
[ "$C" = "200" ] && [ "$(sql "SELECT state='in_corso' AND work_started_at IS NOT NULL AND updated_at > now() - interval '1 minute' FROM app.work_orders WHERE id='$O13b'")" = "t" ] \
  && ok "avvio dall'app: «in corso» e ora di inizio nella stessa modifica" || no "avvio" "$C"

echo "== PL-04 elenco modifiche: transazioni lunghe e ritardo di sicurezza =="
O4=$(call A POST /api/orders "{\"title\":\"Lungo $R\",\"site_id\":\"$S\"}" | py "d['id']")
SINCE=$(T -5)
P0=$(call A GET "/api/integration/changes?since=$SINCE"); CUR=$(echo "$P0" | py "d['cursor']")
echo "$P0" | py "'$O4' in [o['id'] for o in d['orders']]" | grep -q False && ok "modifica di un istante fa: non ancora nell'elenco (ritardo di sicurezza 5 s)" || no "margine" "$(echo "$P0" | py "d['until']")"
# transazione di scrittura lunga: inizia, scrive, resta aperta 8 s
docker exec -i ywdb psql -U postgres -d youworkforce -qc "BEGIN; UPDATE app.work_orders SET title='Lungo modificato $R', updated_at=now() WHERE id='$O4'; SELECT pg_sleep(8); COMMIT;" >/dev/null 2>&1 &
BGP=$!
sleep 7
P1=$(call A GET "/api/integration/changes?cursor=$CUR"); CUR=$(echo "$P1" | py "d['cursor']")
U1=$(echo "$P1" | py "d['until']")
wait $BGP; sleep 6
P2=$(call A GET "/api/integration/changes?cursor=$CUR")
echo "$P2" | py "[o['title'] for o in d['orders'] if o['id']=='$O4']" | grep -q "Lungo modificato" \
  && ok "modifica confermata DOPO una lettura ma iniziata prima: arriva alla lettura successiva" || no "transazione lunga persa" "until=$U1 $(echo "$P2" | py "[o['title'] for o in d['orders']]")"
param integrazione.modifiche_margine_s 0
O4b=$(call A POST /api/orders "{\"title\":\"Subito $R\",\"site_id\":\"$S\"}" | py "d['id']")
for _ in 1 2 3; do call A GET "/api/integration/changes?since=$SINCE" | py "'$O4b' in [o['id'] for o in d['orders']]" | grep -q True && break; sleep 1; done
call A GET "/api/integration/changes?since=$SINCE" | py "'$O4b' in [o['id'] for o in d['orders']]" | grep -q True && ok "ritardo di sicurezza 0 (Parametri): la modifica arriva subito" || no "margine 0" "-"

echo "== PL-08 ERP e intervento in corso =="
REF="erp-$R"
call A PUT "/api/integration/orders/$REF" "{\"title\":\"ERP $R\",\"site_ref\":null,\"assignee_email\":\"w1@$SLUG.test\"}" >/dev/null
O8=$(sql "SELECT id FROM app.work_orders WHERE tenant_id='$TID' AND external_ref='$REF'")
C=$(code W1 POST "/api/orders/$O8/start" "{\"version\":$(ver "$O8")}"); [ "$C" = "200" ] || no "avvio ERP" "$C"
C=$(code A PUT "/api/integration/orders/$REF" "{\"title\":\"ERP $R\",\"assignee_email\":\"w2@$SLUG.test\"}")
[ "$C" = "409" ] && [ "$(sql "SELECT assigned_user FROM app.work_orders WHERE id='$O8'")" = "$W1" ] && ok "in corso: il gestionale non cambia l'assegnatario (409, resta all'operaio)" || no "riassegna in corso" "$C"
C=$(code A PUT "/api/integration/orders/$REF" "{\"title\":\"ERP $R\",\"scheduled_start\":\"$(T 600)\"}")
[ "$C" = "409" ] && ok "in corso: nemmeno l'orario (409)" || no "orario in corso" "$C"
C=$(code A PUT "/api/integration/orders/$REF" "{\"title\":\"ERP rinominato $R\",\"assignee_email\":\"w1@$SLUG.test\",\"instructions\":\"cancello sul retro\"}")
[ "$C" = "200" ] && [ "$(sql "SELECT title FROM app.work_orders WHERE id='$O8'")" = "ERP rinominato $R" ] && ok "in corso: titolo e istruzioni sì (stesso assegnatario ammesso)" || no "descrittivi" "$C"

echo "== PL-05 intervento fissato =="
setplan 07:00 17:00 1111111 >/dev/null
FROM=$(python -c "import datetime as t;d=t.date.today()+t.timedelta(days=20);print(f'{d}T00:00:00Z')"); TO=$(python -c "import datetime as t;d=t.date.today()+t.timedelta(days=22);print(f'{d}T00:00:00Z')")
O5=$(call A POST /api/orders "{\"title\":\"Appuntamento $R\",\"site_id\":\"$S\"}" | py "d['id']")
RUN=$(call A POST /api/planning/runs "{\"from\":\"$FROM\",\"to\":\"$TO\"}"); RID=$(echo "$RUN" | py "d['id']")
echo "$RUN" | py "[i['start'] for i in d['items'] if i['order_id']=='$O5'][0] is not None" | grep -q True || no "bozza senza O5" "$(echo "$RUN" | py "d['summary']")"
V0=$(ver "$O5"); LK=$(call A POST "/api/orders/$O5/plan-lock" '{"locked":true}')
[ "$(ver "$O5")" = "$((V0+1))" ] && [ "$(echo "$LK" | py "d['version']")" = "$((V0+1))" ] && ok "fissare cambia la versione dell'intervento" || no "versione lock" "$V0 -> $(ver "$O5")"
AP=$(call A POST "/api/planning/runs/$RID/apply" "{\"order_ids\":[\"$O5\"],\"force\":true}")
echo "$AP" | py "(d['applied'], d['errors'][0]['error'] if d['errors'] else '')" | grep -q "(0, \"L'intervento è fissato" && ok "bozza calcolata prima del blocco: non sposta l'intervento fissato (anche forzando), col motivo" || no "apply locked" "$AP"
[ -z "$(sql "SELECT scheduled_start FROM app.work_orders WHERE id='$O5'")" ] && ok "l'intervento fissato è rimasto senza data" || no "spostato" "$(sql "SELECT scheduled_start FROM app.work_orders WHERE id='$O5'")"
# fissato fuori dal periodo (data oltre il periodo, senza squadra): resta fuori dal problema
O5b=$(call A POST /api/orders "{\"title\":\"Fissato dopo $R\",\"site_id\":\"$S\",\"scheduled_start\":\"$(T 60*24*40)\",\"scheduled_end\":\"$(T 60*24*40+60)\"}" | py "d['id']")
call A POST "/api/orders/$O5b/plan-lock" '{"locked":true}' >/dev/null
PR=$(call A GET "/api/planning/problem?from=$FROM&to=$TO")
echo "$PR" | py "'$O5b' in [o['id'] for o in d['orders']]" | grep -q False && ok "fissato fuori periodo senza squadra: il motore non lo tira nel periodo" || no "fissato fuori periodo" "-"
# motore esterno: un intervento fisso non si sposta
D1=$(python -c "import datetime as t;d=t.date.today()+t.timedelta(days=20);print(d)")
OF=$(call A POST /api/orders "{\"title\":\"Fisso $R\",\"site_id\":\"$S\",\"assigned_group\":\"$G\",\"scheduled_start\":\"${D1}T08:00:00Z\",\"scheduled_end\":\"${D1}T09:00:00Z\"}" | py "d['id']")
call A POST "/api/orders/$OF/plan-lock" '{"locked":true}' >/dev/null
C=$(code A POST /api/planning/runs/external "{\"from\":\"$FROM\",\"to\":\"$TO\",\"engine\":\"prova\",\"items\":[{\"order_id\":\"$OF\",\"group_id\":\"$G\",\"start\":\"${D1}T12:00:00Z\",\"end\":\"${D1}T13:00:00Z\"}]}")
[ "$C" = "400" ] && ok "motore esterno che sposta un intervento fissato: 400" || no "esterno sposta fisso" "$C"
EXS=$(call A POST /api/planning/runs/external "{\"from\":\"$FROM\",\"to\":\"$TO\",\"engine\":\"prova\",\"items\":[{\"order_id\":\"$OF\",\"group_id\":\"$G\",\"start\":\"${D1}T08:00:00Z\",\"end\":\"${D1}T09:00:00Z\"}]}")
echo "$EXS" | py "'$OF' not in [i['order_id'] for i in d['items']]" | grep -q True && ok "motore esterno che ripete il fisso identico: accettato e ignorato" || no "eco fisso" "$(echo "$EXS" | head -c 300)"

echo "== PL-06 proposta esterna per persona =="
O6=$(call A POST /api/orders "{\"title\":\"Per persona $R\",\"site_id\":\"$S\"}" | py "d['id']")
EX=$(call A POST /api/planning/runs/external "{\"from\":\"$FROM\",\"to\":\"$TO\",\"engine\":\"prova persona\",\"items\":[{\"order_id\":\"$O6\",\"user_id\":\"$W2\",\"start\":\"${D1}T10:00:00Z\",\"end\":\"${D1}T11:00:00Z\"}]}")
EXID=$(echo "$EX" | py "d['id']")
AP=$(call A POST "/api/planning/runs/$EXID/apply" "{\"order_ids\":[\"$O6\"]}")
[ "$(sql "SELECT assigned_user::text||'/'||state FROM app.work_orders WHERE id='$O6'")" = "$W2/assegnato" ] && ok "applicata: intervento assegnato alla persona proposta" || no "persona ignorata" "$AP $(sql "SELECT coalesce(assigned_user::text,'-')||'/'||state FROM app.work_orders WHERE id='$O6'")"

echo "== PL-07 oggi, squadra con un intervento già iniziato =="
TODAY=$(python -c "import datetime as t,zoneinfo as z;n=t.datetime.now(z.ZoneInfo('Europe/Rome'));print(n.strftime('%H%M'), n.weekday())")
HM=${TODAY% *}; WD=${TODAY#* }
if [ "$((10#$HM))" -ge 30 ] && [ "$((10#$HM))" -le 2330 ]; then
  MASK=$(python -c "print(''.join('1' if i==$WD else '0' for i in range(7)))")
  setplan 00:00 23:59 "$MASK" >/dev/null
  sql "INSERT INTO app.work_orders(tenant_id,title,state,site_id,assigned_group,scheduled_start,scheduled_end) VALUES('$TID','Iniziato $R','assegnato','$S','$G',now()-interval '20 minutes',now()-interval '10 minutes')" >/dev/null
  O7=$(call A POST /api/orders "{\"title\":\"Urgente $R\",\"site_id\":\"$S\",\"priority\":3}" | py "d['id']")
  R7=$(call A POST /api/planning/runs "{\"from\":\"$(T -60)\",\"to\":\"$(T 60*20)\",\"group_ids\":[\"$G\"]}")
  echo "$R7" | py "[(i['team'], i['start'] is not None) for i in d['items'] if i['order_id']=='$O7'][0]" | grep -q "('Squadra Verde', True)" \
    && ok "urgenza proposta oggi alla squadra che ha già cominciato la giornata" || no "oggi impossibile" "$(echo "$R7" | py "[i for i in d['items'] if i['order_id']=='$O7']")"
  echo "$R7" | python -c "
import sys,json,datetime as t;d=json.load(sys.stdin);i=[i for i in d['items'] if i['order_id']=='$O7'][0]
print(t.datetime.fromisoformat(i['start'].replace('Z','+00:00'))>=t.datetime.now(t.timezone.utc)-t.timedelta(minutes=2))" | grep -q True && ok "proposta dopo l'intervento in corso e non nel passato" || no "orario oggi" "-"
  call A DELETE "/api/planning/runs/$(echo "$R7" | py "d['id']")" >/dev/null
else echo "SKIP  PL-07 a cavallo della mezzanotte (ora locale $HM)"; fi
setplan 07:00 17:00 1111110 >/dev/null

echo "== PL-09 storico recente e limite del motore =="
AT=$(call A POST /api/activity-types '{"name":"Sfalcio","base_minutes":60,"crew_size":1}' | py "d['id']")
for k in 1 2 3 4 5 6 7 8 9 10; do sql "INSERT INTO app.work_orders(tenant_id,title,state,site_id,activity_type_id,scheduled_start,work_started_at,work_minutes) VALUES('$TID','Vecchio $k','completato','$S','$AT',now()-interval '13 months',now()-interval '13 months',100)" >/dev/null; done
for k in 1 2 3 4 5; do sql "INSERT INTO app.work_orders(tenant_id,title,state,site_id,activity_type_id,scheduled_start,work_started_at,work_minutes) VALUES('$TID','Recente $k','completato','$DEP','$AT',now()-interval '$k days',now()-interval '$k days',300)" >/dev/null; done
param analisi.storico_mesi 6
ES=$(call A GET "/api/analytics/estimate?activity_type_id=$AT")
echo "$ES" | py "(d['minutes'], d['count'])" | grep -q "(300, 5)" && ok "stima sugli ultimi 6 mesi (Parametri): 300 min da 5 interventi recenti, non dai vecchi" || no "storico" "$ES"
param analisi.minimo_tipo 6
call A GET "/api/analytics/estimate?activity_type_id=$AT" | py "d['basis']" | grep -q standard && ok "minimo per tipo 6 (Parametri): con 5 interventi si usa la durata standard" || no "minimo tipo" "-"
sql "INSERT INTO app.work_orders(tenant_id,title,state) SELECT '$TID','Massa '||g,'bozza' FROM generate_series(1,110) g" >/dev/null
param pianificazione.interventi_max 100
R9=$(call A POST /api/planning/runs "{\"from\":\"$FROM\",\"to\":\"$TO\"}")
echo "$R9" | py "(d['summary']['excluded']>0, d['summary']['orders_limit'], d['summary']['orders']<=100)" | grep -q "(True, 100, True)" && ok "oltre il limite (100, Parametri): la proposta dice quanti interventi restano fuori ($(echo "$R9" | py "d['summary']['excluded']"))" || no "esclusi" "$(echo "$R9" | py "d.get('summary')")"
call A DELETE "/api/planning/runs/$(echo "$R9" | py "d['id']")" >/dev/null
sql "DELETE FROM app.work_orders WHERE tenant_id='$TID' AND title LIKE 'Massa %'" >/dev/null
call A GET "/api/weather/at-risk?days=7" | py "d['truncated']" | grep -q False && ok "interventi a rischio meteo: dice se l'elenco è troncato" || no "truncated" "-"

echo "== PL-10 primo giorno buono sui giorni lavorativi (sabato lavorativo) =="
call A PUT /api/integration/weather/zones/Z10 '{"name":"Zona dieci","lat":45.50,"lon":9.13}' >/dev/null
ATR=$(call A POST /api/activity-types '{"name":"Semina","base_minutes":60,"crew_size":1,"weather":{"rain_max_mm":1}}' | py "d['id']")
read FRI SAT < <(python -c "
import datetime as t,zoneinfo as z
tz=z.ZoneInfo('Europe/Rome');d=t.datetime.now(tz).date()+t.timedelta(days=1)
while d.weekday()!=4: d+=t.timedelta(days=1)
f=t.datetime(d.year,d.month,d.day,8,0,tzinfo=tz).astimezone(t.timezone.utc);s=f+t.timedelta(days=1)
print(f.strftime('%Y-%m-%dT%H:%M:%SZ'), s.strftime('%Y-%m-%dT%H:%M:%SZ'))")
SL=$(python -c "
import datetime as t
f=t.datetime.fromisoformat('$FRI'.replace('Z','+00:00'));s=f+t.timedelta(days=1)
fmt=lambda x:x.strftime('%Y-%m-%dT%H:%M:%SZ')
print('[{\"from\":\"%s\",\"to\":\"%s\",\"rain_mm\":20},{\"from\":\"%s\",\"to\":\"%s\",\"rain_mm\":0}]'%(fmt(f-t.timedelta(hours=1)),fmt(f+t.timedelta(hours=5)),fmt(s-t.timedelta(hours=1)),fmt(s+t.timedelta(hours=5))))")
call A POST /api/integration/weather/slots "{\"zone\":\"Z10\",\"slots\":$SL}" >/dev/null
O10=$(call A POST /api/orders "{\"title\":\"Semina $R\",\"site_id\":\"$S\",\"activity_type_id\":\"$ATR\",\"scheduled_start\":\"$FRI\",\"scheduled_end\":\"$(python -c "import datetime as t;print((t.datetime.fromisoformat('$FRI'.replace('Z','+00:00'))+t.timedelta(hours=1)).strftime('%Y-%m-%dT%H:%M:%SZ'))")\"}" | py "d['id']")
SUG=$(call A GET "/api/weather/at-risk?days=8" | py "[i['suggested_start'] for i in d['items'] if i['id']=='$O10']")
echo "$SUG" | grep -q "${SAT:0:16}" && ok "venerdì di pioggia, sabato lavorativo e asciutto: proposto sabato alle 08:00" || no "sabato" "$SUG (atteso $SAT)"
setplan 07:00 17:00 1111100 >/dev/null
SUG=$(call A GET "/api/weather/at-risk?days=8" | py "[i['suggested_start'] for i in d['items'] if i['id']=='$O10']")
echo "$SUG" | grep -q "${SAT:0:16}" && no "sabato non lavorativo proposto" "$SUG" || ok "sabato non lavorativo: non proposto"

echo "== PL-11 fasce meteo di durata diversa =="
call A PUT /api/integration/weather/zones/Z11 '{"name":"Zona undici","lat":46.0,"lon":10.0}' >/dev/null
D=$(python -c "import datetime as t;print(t.date.today()+t.timedelta(days=3))")
H=""; for h in 06 07 08 09 10 11; do H="$H{\"from\":\"${D}T$h:00:00Z\",\"to\":\"${D}T$(printf %02d $((10#$h+1))):00:00Z\",\"rain_mm\":0.5},"; done
call A POST /api/integration/weather/slots "{\"zone\":\"Z11\",\"slots\":[${H%,}]}" >/dev/null
call A POST /api/integration/weather/slots "{\"zone\":\"Z11\",\"slots\":[{\"from\":\"${D}T06:00:00Z\",\"to\":\"${D}T12:00:00Z\",\"rain_mm\":3}]}" >/dev/null
TOT=$(sql "SELECT sum(w.rain_mm) FROM app.weather_slots w JOIN app.weather_zones z ON z.id=w.zone_id WHERE z.tenant_id='$TID' AND z.code='Z11'")
[ "$TOT" = "3.0" ] || [ "$TOT" = "3" ] || [ "$TOT" = "3.00" ] && ok "fasce orarie poi una di 6 ore: la nuova sostituisce le vecchie (3 mm, non 5,5)" || no "doppio conteggio" "$TOT"
C=$(code A POST /api/integration/weather/slots "{\"zone\":\"Z11\",\"slots\":[{\"from\":\"${D}T06:00:00Z\",\"to\":\"${D}T09:00:00Z\",\"rain_mm\":1},{\"from\":\"${D}T08:00:00Z\",\"to\":\"${D}T10:00:00Z\",\"rain_mm\":1}]}")
[ "$C" = "400" ] && ok "fasce sovrapposte nello stesso invio: 400" || no "sovrapposte" "$C"

echo "== PL-14 pilota: solo squadre anche in modifica =="
P0=$(python -c "import datetime as t;d=t.date.today();print(d-t.timedelta(days=d.weekday()))")
PIL(){ echo "{\"name\":\"Pilota $R\",\"group_ids\":[$1],\"starts_on\":\"$P0\",\"weeks\":2,\"baseline_weeks\":2,\"baseline_planning_hours\":10}"; }
PID=$(call A POST /api/planning/pilot "$(PIL "\"$G\"")" | py "d['pilot']['id']")
C=$(code A PUT "/api/planning/pilot/$PID" "$(PIL "\"$GR\"")"); [ "$C" = "400" ] && ok "modifica con un reparto al posto di una squadra: 400" || no "pilota reparto" "$C"
C=$(code A PUT "/api/planning/pilot/$PID" "$(PIL "\"$(python -c 'import uuid;print(uuid.uuid4())')\"")"); [ "$C" = "400" ] && ok "modifica con una squadra inesistente: 400" || no "pilota inesistente" "$C"
C=$(code A PUT "/api/planning/pilot/$PID" "$(PIL "\"$G\"")"); [ "$C" = "200" ] && ok "modifica con una squadra vera: 200" || no "pilota ok" "$C"

echo "== PL-15 analisi extra: totali = mesi mostrati =="
sql "INSERT INTO app.work_orders(tenant_id,title,state,is_extra,scheduled_start) VALUES('$TID','Extra mese scorso','bozza',true,date_trunc('month', now() AT TIME ZONE 'Europe/Rome') AT TIME ZONE 'Europe/Rome' - interval '12 hours')" >/dev/null
EXT=$(call A GET "/api/analytics/extras?months=1")
echo "$EXT" | py "d['total']==sum(m['total'] for m in d['by_month']) and d['extra']==sum(m['extra'] for m in d['by_month'])" | grep -q True \
  && ok "1 mese: il totale e gli extra in testata coincidono con la barra del mese (niente mese precedente)" || no "totali" "$(echo "$EXT" | py "(d['total'], d['extra'], d['by_month'])")"

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
