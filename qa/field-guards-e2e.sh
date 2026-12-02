#!/usr/bin/env bash
# Audit 30/11/2026 — Lavoro sul campo, lotto medi/bassi (CA-03..CA-16).
#  - CA-03 ronda mancata: uno slot rimasto senza incidente (ingest fallito) viene ripreso al giro dopo
#  - CA-04 allegati di un intervento completato/annullato: non si cancellano più
#  - CA-05 pianificatore ristretto per sede: niente assegna/annulla/suggerisci/consuntiva fuori sede
#  - CA-06 copertura e proposta turni nell'ora locale dell'azienda (non UTC)
#  - CA-07 turni annullati: non coprono, non bloccano, non si spostano
#  - CA-09 CSV del consuntivo: formule neutralizzate, a-capo tra virgolette
#  - CA-10 equità, copertura e qualifiche dei colleghi solo a chi pianifica/supervisiona
#  - CA-11 suggerimenti senza persone anonimizzate; giorno locale per carico e consuntivo generato
#  - CA-12 messaggi di conflitto con orari locali
#  - CA-13 messaggi d'errore comprensibili (niente nomi di campo)
#  - CA-14 avvio lavoro sull'orologio di dominio (verificabile solo con TEST_CLOCK=1)
#  - CA-16 ore e costo di manodopera sulla stessa base; ore chiuse in automatico «da verificare»
# (CA-15 è nell'app del lavoratore: prova cliccata a parte.) Tenant usa-e-getta, fuso Europe/Rome.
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
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="fg$R"
TID=$(curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$SLUG\",\"name\":\"Fg $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"interventi\",\"consuntivi\",\"cantieri\",\"giri\",\"workforce\",\"qualifiche\"]}" | py "d.get('id','')")
trap 'curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
upload(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  printf 'FOTO-PROVA-%s' "$R" | curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: image/png' -X POST "$BASE/api/orders/$2/attachments?kind=photo&filename=f.png" --data-binary @- | py "d.get('id','')"; }
login A "a@$SLUG.test" DirectPass9
call A PUT /api/settings/timezone '{"timezone":"Europe/Rome"}' >/dev/null
mk(){ call A POST /api/users "{\"email\":\"$1@$SLUG.test\",\"role\":\"$2\",\"password\":\"WorkPass9\"}" | py "d['id']"; }
UT=$(mk tec lavoratore); UT2=$(mk tec2 lavoratore); UX=$(mk anon lavoratore); UP=$(mk plan pianificatore)
login T "tec@$SLUG.test" WorkPass9; login T2 "tec2@$SLUG.test" WorkPass9; login P "plan@$SLUG.test" WorkPass9
S1=$(call A POST /api/sites '{"name":"Nord"}' | py "d['id']"); S2=$(call A POST /api/sites '{"name":"Sud"}' | py "d['id']")
ver(){ sql "SELECT version FROM app.work_orders WHERE id='$1'"; }

echo "== CA-04 allegati di un intervento chiuso =="
O4=$(call A POST /api/orders "{\"title\":\"Chiuso $R\",\"site_id\":\"$S1\",\"assigned_user\":\"$UT\"}" | py "d['id']")
AT1=$(upload T "$O4"); AT2=$(upload T "$O4")
C=$(code T DELETE "/api/orders/attachments/$AT2"); [ "$C" = "200" ] && ok "intervento aperto: l'autore cancella la sua foto (200)" || no "aperto delete" "$C"
sql "UPDATE app.work_orders SET state='completato' WHERE id='$O4'" >/dev/null
C=$(code T DELETE "/api/orders/attachments/$AT1"); [ "$C" = "409" ] && ok "intervento completato: l'autore non cancella più la foto (409)" || no "completato tecnico" "$C"
C=$(code A DELETE "/api/orders/attachments/$AT1"); [ "$C" = "409" ] && ok "intervento completato: nemmeno l'amministratore (409)" || no "completato admin" "$C"
sql "UPDATE app.work_orders SET state='annullato' WHERE id='$O4'" >/dev/null
C=$(code A DELETE "/api/orders/attachments/$AT1"); [ "$C" = "409" ] && ok "intervento annullato: allegato protetto (409)" || no "annullato" "$C"
[ "$(sql "SELECT count(*) FROM app.work_order_attachments WHERE id='$AT1'")" = "1" ] && ok "la foto è ancora nel DB" || no "foto sparita" "-"

echo "== CA-05 pianificatore ristretto per sede =="
call A POST "/api/users/$UP/sites" "{\"site_ids\":[\"$S1\"]}" >/dev/null; login P "plan@$SLUG.test" WorkPass9
ON=$(call A POST /api/orders "{\"title\":\"Nord $R\",\"site_id\":\"$S1\"}" | py "d['id']")
OS=$(call A POST /api/orders "{\"title\":\"Sud $R\",\"site_id\":\"$S2\"}" | py "d['id']")
C=$(code P POST "/api/orders/$OS/assign" "{\"version\":$(ver "$OS"),\"user_id\":\"$UT\"}"); [ "$C" = "403" ] && ok "assegna un ordine di altra sede: 403" || no "assign fuori sede" "$C"
C=$(code P POST "/api/orders/$OS/cancel" "{\"version\":$(ver "$OS"),\"reason\":\"x\"}"); [ "$C" = "403" ] && ok "annulla un ordine di altra sede: 403" || no "cancel fuori sede" "$C"
[ "$(sql "SELECT state FROM app.work_orders WHERE id='$OS'")" = "bozza" ] && ok "l'ordine di Sud resta in bozza" || no "stato Sud" "$(sql "SELECT state FROM app.work_orders WHERE id='$OS'")"
G=$(call A POST /api/user-groups "{\"name\":\"Squadra $R\"}" | py "d.get('id','')")
C=$(code P POST "/api/orders/$OS/assign-group" "{\"version\":$(ver "$OS"),\"group_id\":\"$G\"}"); [ "$C" = "403" ] && ok "assegna a gruppo fuori sede: 403" || no "assign-group" "$C"
C=$(code P GET "/api/orders/$OS/suggest-tech"); [ "$C" = "403" ] && ok "suggerimento tecnico fuori sede: 403" || no "suggest fuori sede" "$C"
C=$(code P POST "/api/orders/$ON/assign" "{\"version\":$(ver "$ON"),\"user_id\":\"$UT\"}"); [ "$C" = "200" ] && ok "assegna un ordine della propria sede: 200" || no "assign Nord" "$C"
OC=$(call A POST /api/orders "{\"title\":\"Sud fatto $R\",\"site_id\":\"$S2\",\"assigned_user\":\"$UT2\"}" | py "d['id']")
sql "UPDATE app.work_orders SET state='completato', work_minutes=60, work_started_at=now()-interval '2 hours' WHERE id='$OC'" >/dev/null
C=$(code P POST "/api/orders/$OC/timesheet"); [ "$C" = "403" ] && ok "consuntivo di un intervento fuori sede: 403" || no "timesheet fuori sede" "$C"

echo "== CA-13 messaggi comprensibili =="
M=$(call A POST "/api/orders/$OS/assign" "{\"version\":$(ver "$OS")}"); echo "$M" | grep -q "Scegli la persona" && ok "assegna senza persona: «Scegli la persona…»" || no "msg persona" "$M"
M=$(call A POST "/api/orders/$OS/assign-group" "{\"version\":$(ver "$OS")}"); echo "$M" | grep -q "Scegli il gruppo" && ok "assegna senza gruppo: «Scegli il gruppo…»" || no "msg gruppo" "$M"
M=$(call A POST "/api/orders/$OS/cancel" '{"version":99,"reason":"x"}'); echo "$M" | grep -q "ricarica la scheda" && ok "versione superata: dice di ricaricare la scheda" || no "msg versione" "$M"
RT=$(call A POST /api/patrol-routes "{\"name\":\"Giro $R\",\"site_id\":\"$S1\"}" | py "d['id']")
M=$(call A POST /api/patrol-schedules "{\"route_id\":\"$RT\",\"days_mask\":\"0000000\"}"); echo "$M" | grep -q "Scegli almeno un giorno" && ok "piano senza giorni: «Scegli almeno un giorno…»" || no "msg giorni" "$M"
M=$(call A POST /api/shift-plans/suggest '{"from":"x","to":"2026-12-07","cov_start":"08:00","cov_end":"17:00"}'); echo "$M" | grep -q "Data di inizio non valida" && ok "proposta turni con data errata: messaggio chiaro" || no "msg data" "$M"
M=$(call A POST /api/shift-plans/suggest '{"from":"2026-12-07","to":"2026-12-07","cov_start":"8","cov_end":"17:00"}'); echo "$M" | grep -q "Ora di inizio fascia" && ok "proposta turni con ora errata: messaggio chiaro" || no "msg ora" "$M"
echo "$M" | grep -q "cov_start" && no "nome di campo grezzo" "$M" || ok "nessun nome di campo grezzo"

echo "== CA-11 anonimizzati e giorno locale =="
C=$(code A POST "/api/gdpr/anonymize/$UX"); [ "$C" = "200" ] && ok "lavoratore anonimizzato (GDPR)" || no "anonymize" "$C"
OD=$(call A POST /api/orders "{\"title\":\"Notte $R\",\"site_id\":\"$S1\",\"scheduled_start\":\"2026-12-01T23:30:00Z\",\"scheduled_end\":\"2026-12-02T00:30:00Z\"}" | py "d['id']")
SG=$(call A GET "/api/orders/$OD/suggest-tech")
[ "$(echo "$SG" | py "d['day']")" = "2026-12-02" ] && ok "intervento alle 00:30 italiane: giorno 2026-12-02 (non quello UTC)" || no "giorno suggerimento" "$(echo "$SG" | py "d['day']")"
[ "$(echo "$SG" | py "any(c['user_id']=='$UX' for c in d['candidates'])")" = "False" ] && ok "suggerimento tecnico: niente persona anonimizzata" || no "anon in suggest" "-"
[ "$(echo "$SG" | py "any(c['user_id']=='$UT' for c in d['candidates'])")" = "True" ] && ok "suggerimento tecnico: i lavoratori attivi ci sono" || no "suggest vuoto" "$SG"
OT=$(call A POST /api/orders "{\"title\":\"Dopo mezzanotte $R\",\"site_id\":\"$S1\",\"assigned_user\":\"$UT\"}" | py "d['id']")
sql "UPDATE app.work_orders SET state='completato', work_minutes=45, work_started_at='2026-12-01T23:30:00Z' WHERE id='$OT'" >/dev/null
TS=$(call A POST "/api/orders/$OT/timesheet" | py "d.get('timesheet_id','')")
WD=$(sql "SELECT work_date FROM app.timesheet_lines WHERE timesheet_id='$TS' AND source_order_id='$OT'")
[ "$WD" = "2026-12-02" ] && ok "consuntivo generato: data del lavoro iniziato alle 00:30 = 2026-12-02" || no "work_date" "$WD"

echo "== CA-06 / CA-07 / CA-12 turni =="
call A POST /api/coverage '{"days_mask":"1111111","cov_start":"08:00","cov_end":"17:00","min_people":1}' >/dev/null
gaps(){ call A GET "/api/coverage/check?from=$1&to=$2" | py "len([g for g in d['gaps'] if g['date']=='$3'])"; }
SH=$(call A POST /api/shift-plans "{\"user_id\":\"$UT\",\"starts_at\":\"2026-12-03T07:00:00Z\",\"ends_at\":\"2026-12-03T16:00:00Z\"}" | py "d.get('id','')")
[ -n "$SH" ] && ok "turno 03/12 08:00–17:00 ora italiana creato" || no "turno" "-"
[ "$(gaps 2026-12-02T23:00:00Z 2026-12-03T22:00:00Z 2026-12-03)" = "0" ] && ok "CA-06 copertura 08–17 locale: il turno 08–17 italiano copre (nessun buco)" || no "copertura locale" "$(gaps 2026-12-02T23:00:00Z 2026-12-03T22:00:00Z 2026-12-03)"
C=$(code A POST "/api/shift-plans/$SH" '{"action":"cancel"}'); [ "$C" = "200" ] && ok "turno annullato" || no "annulla turno" "$C"
[ "$(gaps 2026-12-02T23:00:00Z 2026-12-03T22:00:00Z 2026-12-03)" = "1" ] && ok "CA-07 il turno annullato non copre più: buco segnalato" || no "annullato copre" "-"
C=$(code A POST /api/shift-plans "{\"user_id\":\"$UT\",\"starts_at\":\"2026-12-03T07:00:00Z\",\"ends_at\":\"2026-12-03T16:00:00Z\"}"); [ "$C" = "200" ] && ok "CA-07 stessa persona, stesso orario dopo l'annullamento: nessun conflitto" || no "ripianifica" "$C"
C=$(code A POST "/api/shift-plans/$SH/move" '{"starts_at":"2026-12-05T07:00:00Z","ends_at":"2026-12-05T16:00:00Z"}'); [ "$C" = "409" ] && ok "CA-07 un turno annullato non si sposta (409)" || no "move annullato" "$C"
PR=$(call A POST /api/shift-plans/suggest '{"from":"2026-12-07","to":"2026-12-07","cov_start":"08:00","cov_end":"17:00","min_people":5}')
[ "$(echo "$PR" | py "d['proposals'][0]['starts_at'][:19]")" = "2026-12-07T07:00:00" ] && ok "CA-06 proposta turni: 08:00 italiane = 07:00 UTC" || no "suggest orario" "$(echo "$PR" | py "d['proposals'][0]['starts_at']" 2>/dev/null)"
[ "$(echo "$PR" | py "any(p['user_id']=='$UX' for p in d['proposals'])")" = "False" ] && ok "CA-11 proposta turni: niente persona anonimizzata" || no "anon in proposta" "-"
SUB=$(call A GET "/api/shift-plans/$(sql "SELECT id FROM app.shift_plans WHERE tenant_id='$TID' AND state<>'annullato' LIMIT 1")/substitutes")
[ "$(echo "$SUB" | py "any(c['user_id']=='$UX' for c in d['candidates'])")" = "False" ] && ok "CA-11 sostituti: niente persona anonimizzata" || no "anon in sostituti" "-"
call A POST /api/absences "{\"user_id\":\"$UT2\",\"starts_at\":\"2026-12-03T23:00:00Z\",\"ends_at\":\"2026-12-04T23:00:00Z\",\"kind\":\"ferie\"}" >/dev/null
M=$(call A POST /api/shift-plans "{\"user_id\":\"$UT2\",\"starts_at\":\"2026-12-04T07:00:00Z\",\"ends_at\":\"2026-12-04T15:00:00Z\"}")
echo "$M" | grep -q "04/12 00:00" && echo "$M" | grep -q "05/12 00:00" && ok "CA-12 conflitto con assenza: orari locali (04/12 00:00–05/12 00:00)" || no "msg orari" "$M"

echo "== CA-10 dati dei colleghi =="
C=$(code T GET /api/fairness); [ "$C" = "403" ] && ok "lavoratore: equità (ore/notti/weekend di tutti) 403" || no "fairness" "$C"
C=$(code T GET /api/coverage/check); [ "$C" = "403" ] && ok "lavoratore: verifica copertura 403" || no "coverage" "$C"
C=$(code T GET "/api/users/$UT2/qualifications"); [ "$C" = "403" ] && ok "lavoratore: qualifiche di un collega 403" || no "qual collega" "$C"
C=$(code T GET "/api/users/$UT/qualifications"); [ "$C" = "200" ] && ok "lavoratore: le proprie qualifiche 200" || no "qual proprie" "$C"
C=$(code P GET "/api/users/$UT2/qualifications"); [ "$C" = "200" ] && ok "pianificatore: qualifiche dei lavoratori 200" || no "qual planner" "$C"
C=$(code P GET /api/fairness); [ "$C" = "200" ] && ok "pianificatore: equità 200" || no "fairness planner" "$C"

echo "== CA-09 CSV del consuntivo =="
TC=$(call T POST /api/timesheets '{"note":"csv"}' | py "d['id']")
call T POST "/api/timesheets/$TC/lines" '{"activity":"=HYPERLINK(\"http://x\",\"ok\")","work_date":"2026-12-01","minutes":30}' >/dev/null
call T POST "/api/timesheets/$TC/lines" '{"activity":"riga uno\nriga due","work_date":"2026-12-01","minutes":15}' >/dev/null
call T POST "/api/timesheets/$TC/expenses" '{"description":"@SUM(A1)","amount_cents":100}' >/dev/null
CSV=$(call T GET "/api/timesheets/$TC/export.csv")
echo "$CSV" | grep -q "^riga,\"'=HYPERLINK" && ok "attività che inizia con «=»: neutralizzata con l'apostrofo" || no "formula" "$(echo "$CSV" | head -3)"
echo "$CSV" | grep -q "^spesa,'@SUM" && ok "spesa che inizia con «@»: neutralizzata" || no "spesa @" "$CSV"
[ "$(echo "$CSV" | python -c "import sys,csv;print(sum(1 for r in csv.reader(sys.stdin) if r and r[0]=='riga'))")" = "2" ] && ok "a-capo nel testo: tra virgolette, le righe restano 2" || no "a-capo" "$CSV"

echo "== CA-16 ore e costo di manodopera =="
CM=$(call A POST /api/commesse "{\"code\":\"C$R\",\"name\":\"Cantiere $R\",\"site_id\":\"$S1\"}" | py "d['id']")
call A POST "/api/commesse/$CM" '{"labor_cost_hour":20}' >/dev/null
sql "INSERT INTO app.commessa_presenze(tenant_id,commessa_id,user_id,clock_in,clock_out,auto_closed) VALUES
  ('$TID','$CM','$UT','2026-11-20T07:00:00Z','2026-11-20T15:00:00Z',false),
  ('$TID','$CM','$UT2','2026-11-20T07:00:00Z','2026-11-20T09:00:00Z',true)" >/dev/null
CO=$(call A GET "/api/commesse/$CM")
[ "$(echo "$CO" | py "d['cost']['labor_hours']")" = "8.0" ] && ok "ore di manodopera = solo presenze chiuse dalla persona (8 h)" || no "labor_hours" "$(echo "$CO" | py "d['cost']")"
[ "$(echo "$CO" | py "d['cost']['labor_hours_unverified']")" = "2.0" ] && ok "ore chiuse in automatico a parte: 2 h da verificare" || no "unverified" "$(echo "$CO" | py "d['cost']")"
[ "$(echo "$CO" | py "d['cost']['labor_cost']")" = "160.0" ] && ok "costo = 8 h × 20 € (stessa base delle ore)" || no "labor_cost" "$(echo "$CO" | py "d['cost']")"

echo "== CA-03 ronda mancata: slot rimasto senza incidente =="
FROM=$(sql "SELECT to_char((now()-interval '20 minutes') AT TIME ZONE 'Europe/Rome','HH24:MI')")
SLOT=$(sql "SELECT (date_trunc('minute',(now()-interval '20 minutes') AT TIME ZONE 'Europe/Rome') AT TIME ZONE 'Europe/Rome')")
call A POST "/api/patrol-routes/$RT/checkpoints" '{"name":"Cancello","kind":"qr"}' >/dev/null
SCH=$(call A POST /api/patrol-schedules "{\"route_id\":\"$RT\",\"from_time\":\"$FROM\",\"to_time\":\"$FROM\",\"every_minutes\":5,\"late_min\":1}" | py "d.get('id','')")
# simula un tentativo precedente fallito: slot preso, incidente mai creato
MID=$(sql "INSERT INTO app.patrol_missed(tenant_id,schedule_id,route_id,slot_at,deadline_at) VALUES('$TID','$SCH','$RT','$SLOT','$SLOT'::timestamptz+interval '1 minute') RETURNING id")
sql "UPDATE app.patrol_schedules SET created_at=now()-interval '2 hours', active_since=now()-interval '2 hours' WHERE id='$SCH' AND tenant_id='$TID'" >/dev/null
[ -n "$MID" ] && ok "slot «preso» senza incidente (come dopo un errore dell'ingest)" || no "insert missed" "-"
INC=""; for i in $(seq 1 40); do INC=$(sql "SELECT incident_id FROM app.patrol_missed WHERE id='$MID' AND tenant_id='$TID'"); [ -n "$INC" ] && break; sleep 2; done
[ -n "$INC" ] && ok "al giro successivo l'incidente «Ronda mancata» viene creato e collegato" || no "retry" "incident_id ancora vuoto"
[ "$(sql "SELECT etype||'/'||tenant_id FROM app.incidents WHERE id='${INC:-00000000-0000-0000-0000-000000000000}'")" = "ronda_mancata/$TID" ] && ok "incidente ronda_mancata nel tenant giusto" || no "incidente" "-"
sleep 35
[ "$(sql "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND etype='ronda_mancata'")" = "1" ] && ok "nessun doppione ai giri seguenti" || no "doppioni" "$(sql "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND etype='ronda_mancata'")"

echo "== CA-14 avvio lavoro sull'orologio di dominio =="
NOW=$(curl -s -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d '{"seconds":0}' | python -c "import sys,json
try: print(json.load(sys.stdin).get('now',''))
except Exception: print('')" 2>/dev/null)
OW=$(call A POST /api/orders "{\"title\":\"Avvio $R\",\"site_id\":\"$S1\",\"assigned_user\":\"$UT\"}" | py "d['id']")
call T POST "/api/orders/$OW/arrive" >/dev/null
C=$(code T POST "/api/orders/$OW/start" "{\"version\":$(ver "$OW")}"); [ "$C" = "200" ] && ok "avvio lavoro registrato" || no "start" "$C"
if [ -n "$NOW" ]; then
  curl -s -o /dev/null -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d '{"seconds":86400}'
  OW2=$(call A POST /api/orders "{\"title\":\"Avvio2 $R\",\"site_id\":\"$S1\",\"assigned_user\":\"$UT\"}" | py "d['id']")
  call T POST "/api/orders/$OW2/arrive" >/dev/null; call T POST "/api/orders/$OW2/start" "{\"version\":$(ver "$OW2")}" >/dev/null
  [ "$(sql "SELECT work_started_at>=arrived_at AND work_started_at-arrived_at<interval '1 minute' FROM app.work_orders WHERE id='$OW2'")" = "t" ] && ok "TEST_CLOCK +1 giorno: avvio e arrivo sullo stesso orologio" || no "orologio" "$(sql "SELECT arrived_at||' / '||work_started_at FROM app.work_orders WHERE id='$OW2'")"
  curl -s -o /dev/null -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d '{"seconds":-86400}'
else
  [ "$(sql "SELECT abs(extract(epoch FROM work_started_at-arrived_at))<60 FROM app.work_orders WHERE id='$OW'")" = "t" ] && ok "avvio e arrivo coerenti (core senza TEST_CLOCK: verifica dell'orologio spostato saltata)" || no "avvio" "-"
fi

echo "== field-guards: $PASS passed, $FAIL failed =="
[ "$FAIL" = "0" ]
