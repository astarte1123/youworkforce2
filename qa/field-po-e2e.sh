#!/usr/bin/env bash
# Decisioni PO del 30/11/2026, lotto D3 (Lavoro sul campo / Pianificazione), effetti reali:
#  CA-17  finestra di recupero delle ronde mancate in Parametri; dopo un fermo del sistema più lungo
#         della finestra UN solo allarme «N ronde non verificate durante il fermo del sistema» (mai una
#         raffica di allarmi vecchi, mai il silenzio); ora delle manutenzioni per piano con predefinito
#         in Parametri (prima 09:00 fisse)
#  CA-04b commessa chiusa: allegati non cancellabili, commessa non eliminabile, si aggiungono solo note
#         del giornale (niente documenti, lavorazioni, SAL, costi, fatture); riapertura solo da chi
#         pianifica e solo col motivo nel registro attività (console e gestionale); stati sconosciuti
#         rifiutati anche alla creazione e nel DB
#  PL-17  limiti meteo «di sicurezza» per tipo di attività: temporale (anche con poca pioggia), vento e
#         caldo oltre soglia = vincolo duro in pianificazione a mano, controllo, motore di base, proposta
#         esterna e applicazione; si forza solo con una nota che resta nel registro attività
#  PL-18  chiavi di integrazione: scadenza obbligatoria con massimo in Parametri, vincolo nel DB,
#         IP ammessi per chiave applicati a ogni chiamata, promemoria di rotazione (registro + console)
# Funziona sul core reale (senza TEST_CLOCK): il fermo del sistema si simula spostando indietro l'ultimo
# giro del controllo ronde DEL SOLO tenant usa-e-getta. Tenant eliminato in uscita.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | head -1 | tr -d '[:space:]'; }
sqlx(){ docker exec -i ywdb psql -U postgres -d youworkforce -v ON_ERROR_STOP=1 -qtAc "$1"; }
jget(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)" 2>/dev/null; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' "$@"; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="fp$R"
TID=$(SA -X POST "$BASE/api/superadmin/tenants" -d "{\"slug\":\"$SLUG\",\"name\":\"Campo PO $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"giri\",\"interventi\",\"cantieri\",\"meteo\",\"pianificazione\"]}" | jget "d.get('id','')")
cleanup(){ SA -o /dev/null -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"; }
trap cleanup EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
# chiamata con intestazioni in più (forza / nota): fh <sessione> <metodo> <percorso> <corpo> <intestazioni...>
fh(){ local s=$1 m=$2 p=$3 b=$4; shift 4; local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$s" | tail -1)
  curl -s -w "\n%{http_code}" -b "$J/$s" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' "$@" -X "$m" "$BASE$p" -d "$b"; }
setp(){ call A POST /api/settings/params "{\"key\":\"$1\",\"value\":$2}" >/dev/null; }
login A "a@$SLUG.test" DirectPass9
call A PUT /api/settings/timezone '{"timezone":"Europe/Rome"}' >/dev/null
mku(){ call A POST /api/users "{\"email\":\"$1@$SLUG.test\",\"role\":\"$2\",\"password\":\"WorkPass99\"}" | jget "d['id']"; }
W1=$(mku w1 lavoratore); mku pl pianificatore >/dev/null
login W "w1@$SLUG.test" WorkPass99; login P "pl@$SLUG.test" WorkPass99

# =====================================================================================
echo "== CA-17: finestra di recupero in Parametri =="
C=$(code A POST /api/settings/params '{"key":"ronde.mancata_recupero_ore","value":0}'); [ "$C" = "400" ] && ok "finestra 0 ore rifiutata (da 1 a 48)" || no "validazione finestra" "$C"
C=$(code A POST /api/settings/params '{"key":"ronde.mancata_recupero_ore","value":2}'); [ "$C" = "200" ] && ok "finestra di recupero = 2 ore salvata in Parametri" || no "finestra" "$C"
call A GET /api/settings/params | grep -q "Ronda mancata: finestra di recupero" && ok "il parametro compare nella pagina Parametri con il nome in parole" || no "parametro in elenco" "-"
SITE=$(call A POST /api/sites "{\"name\":\"Magazzino $R\",\"timezone\":\"Europe/Rome\",\"lat\":45.47,\"lon\":9.19}" | jget "d['id']")
RT=$(call A POST /api/patrol-routes "{\"name\":\"Giro notte $R\",\"site_id\":\"$SITE\"}" | jget "d['id']")
call A POST "/api/patrol-routes/$RT/checkpoints" '{"name":"Cancello","kind":"qr"}' >/dev/null
call A POST /api/patrol-schedules "{\"route_id\":\"$RT\",\"days_mask\":\"1111111\",\"from_time\":\"00:00\",\"to_time\":\"23:00\",\"every_minutes\":60}" >/dev/null
# revisione D3: un secondo percorso in un'ALTRA sede -> un riepilogo per sede
SITE2=$(call A POST /api/sites "{\"name\":\"Uffici $R\",\"timezone\":\"Europe/Rome\",\"lat\":45.48,\"lon\":9.20}" | jget "d['id']")
RT2=$(call A POST /api/patrol-routes "{\"name\":\"Giro uffici $R\",\"site_id\":\"$SITE2\"}" | jget "d['id']")
call A POST "/api/patrol-routes/$RT2/checkpoints" '{"name":"Ingresso","kind":"qr"}' >/dev/null
call A POST /api/patrol-schedules "{\"route_id\":\"$RT2\",\"days_mask\":\"1111111\",\"from_time\":\"00:00\",\"to_time\":\"23:00\",\"every_minutes\":60}" >/dev/null
# «adesso» è l'ora del core (orologio di test cumulativo: in run-all altre suite l'hanno fatta avanzare),
# non now() di Postgres: con l'orologio avanti di un'ora il fermo durava 21 ore e il conteggio dava 19
SKEW=$(curl -s -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d '{"seconds":0}' | python -I -c "
import sys,json,datetime as d
try: n=d.datetime.fromisoformat(json.load(sys.stdin)['now'].replace('Z','+00:00')); print(int((n-d.datetime.now(d.timezone.utc)).total_seconds()))
except Exception: print(0)")
CNOW="(now()+interval '$SKEW seconds')"
# pianificazione attiva da 2 giorni; il controllo ronde di QUESTO tenant si era fermato 20 ore fa
sqlx "UPDATE app.patrol_schedules SET created_at=$CNOW-interval '2 days', active_since=$CNOW-interval '2 days' WHERE tenant_id='$TID'"
sqlx "INSERT INTO app.patrol_watchdog_state(tenant_id,last_run_at) VALUES('$TID', $CNOW-interval '20 hours') ON CONFLICT (tenant_id) DO UPDATE SET last_run_at=EXCLUDED.last_run_at"
nsum(){ q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND etype='ronde_non_verificate'"; }
nmiss(){ q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND etype='ronda_mancata'"; }
for i in $(seq 1 45); do [ "$(nsum)" != "0" ] && break; sleep 1; done
sleep 2
[ "$(nsum)" = "2" ] && ok "dopo il fermo di 20 ore: UN solo allarme riepilogativo per sede (2 sedi = 2), non uno per ronda" || no "riepilogo" "$(nsum)"
[ "$(q "SELECT count(DISTINCT site_id) FROM app.incidents WHERE tenant_id='$TID' AND etype='ronde_non_verificate' AND site_id IN ('$SITE','$SITE2')")" = "2" ] \
  && ok "ogni riepilogo appartiene alla sua sede (visibilità ed escalation della sede)" || no "sede del riepilogo" "-"
N=$(q "SELECT (e.payload_ref->>'ronde_non_verificate') FROM app.events e JOIN app.incidents i ON i.correlation=e.correlation AND i.tenant_id=e.tenant_id WHERE i.tenant_id='$TID' AND i.etype='ronde_non_verificate' AND i.site_id='$SITE' LIMIT 1")
[ -n "$N" ] && [ "$N" -ge 15 ] && [ "$N" -le 18 ] && ok "il riepilogo conta le ronde del fermo: $N (scadute tra 20 e 2 ore fa)" || no "conteggio riepilogo" "N=$N"
OTHER=$(q "SELECT count(*) FROM app.events e JOIN app.incidents i ON i.correlation=e.correlation AND i.tenant_id=e.tenant_id WHERE i.tenant_id='$TID' AND i.etype='ronde_non_verificate' AND i.site_id='$SITE' AND e.payload_ref::text LIKE '%Giro uffici%'")
[ "$OTHER" = "0" ] && ok "il riepilogo di una sede non elenca percorsi e orari dell'altra" || no "dati di altra sede" "$OTHER"
MSG=$(docker exec -i ywdb psql -U postgres -d youworkforce -tAc "SELECT e.payload_ref->>'messaggio' FROM app.events e JOIN app.incidents i ON i.correlation=e.correlation AND i.tenant_id=e.tenant_id WHERE i.tenant_id='$TID' AND i.etype='ronde_non_verificate' LIMIT 1")
echo "$MSG" | grep -q "ronde non verificate durante il fermo del sistema" && ok "testo dell'allarme: «$MSG»" || no "testo" "$MSG"
M=$(nmiss); [ "$M" -ge 2 ] && [ "$M" -le 6 ] && ok "dentro la finestra di 2 ore: $M «Ronda mancata» singole (nessuna raffica di allarmi vecchi)" || no "ronde mancate nella finestra" "$M"
[ "$(q "SELECT count(*) FROM app.patrol_watchdog_state WHERE tenant_id='$TID' AND last_run_at > $CNOW-interval '2 minutes'")" = "1" ] && ok "giro del controllo registrato (il prossimo fermo si misura da qui)" || no "stato del controllo" "-"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='ronde_non_verificate'")" = "2" ] && ok "registro attività: riepilogo del fermo (uno per sede)" || no "audit fermo" "-"
call A GET /api/incidents | python -c "import sys,json;d=json.load(sys.stdin);L=d if isinstance(d,list) else d.get('incidents',[]);print(any(i.get('etype')=='ronde_non_verificate' for i in L))" | grep -q True && ok "il riepilogo compare in Centrale" || no "centrale" "-"
sleep 32
[ "$(nsum)" = "2" ] && [ "$(nmiss)" = "$M" ] && ok "al giro successivo nessun doppione" || no "doppioni" "sum=$(nsum) miss=$(nmiss)"
# fermo più breve della finestra: nessun riepilogo nuovo
sqlx "UPDATE app.patrol_watchdog_state SET last_run_at=$CNOW-interval '90 minutes' WHERE tenant_id='$TID'"
sleep 32
[ "$(nsum)" = "2" ] && ok "fermo di 90 minuti (sotto la finestra di 2 ore): nessun riepilogo, controllate una per una" || no "fermo breve" "$(nsum)"

echo "== CA-17: ora delle manutenzioni =="
C=$(code A POST /api/settings/params '{"key":"interventi.manutenzione_ora","value":24}'); [ "$C" = "400" ] && ok "ora 24 rifiutata (0-23)" || no "validazione ora" "$C"
setp interventi.manutenzione_ora 7
ND=$(python -c "import datetime as d;print((d.date.today()+d.timedelta(days=20)).isoformat())")
PL1=$(call A POST /api/maintenance-plans "{\"title\":\"Verifica estintori $R\",\"site_id\":\"$SITE\",\"every_days\":180,\"next_date\":\"$ND\",\"auto_generate\":false}" | jget "d['id']")
O=$(call A POST "/api/maintenance-plans/$PL1/generate" '{}' | jget "d['id']")
H=$(q "SELECT to_char(scheduled_start AT TIME ZONE 'Europe/Rome','HH24:MI') FROM app.work_orders WHERE id='$O' AND tenant_id='$TID'")
[ "$H" = "07:00" ] && ok "piano senza ora: appuntamento alle 07:00 dai Parametri (prima 09:00 fisse)" || no "ora predefinita" "$H"
C=$(code A POST /api/maintenance-plans "{\"title\":\"X\",\"start_time\":\"25:00\"}"); [ "$C" = "400" ] && ok "ora del piano non valida: 400" || no "validazione ora piano" "$C"
PL2=$(call A POST /api/maintenance-plans "{\"title\":\"Pulizia filtri $R\",\"site_id\":\"$SITE\",\"every_days\":30,\"next_date\":\"$ND\",\"auto_generate\":false,\"start_time\":\"06:30\"}" | jget "d['id']")
call A GET /api/maintenance-plans | jget "[p['start_time'] for p in d if p['id']=='$PL2'][0]" | grep -q "06:30" && ok "l'ora del piano si rilegge (06:30)" || no "start_time in elenco" "-"
O2=$(call A POST "/api/maintenance-plans/$PL2/generate" '{}' | jget "d['id']")
[ "$(q "SELECT to_char(scheduled_start AT TIME ZONE 'Europe/Rome','HH24:MI') FROM app.work_orders WHERE id='$O2' AND tenant_id='$TID'")" = "06:30" ] && ok "piano con ora propria: appuntamento alle 06:30 locali" || no "ora del piano" "-"
call A POST "/api/maintenance-plans/$PL2" "{\"title\":\"Pulizia filtri $R\",\"every_days\":30,\"start_time\":\"\"}" >/dev/null
[ "$(q "SELECT start_time IS NULL FROM app.maintenance_plans WHERE id='$PL2' AND tenant_id='$TID'")" = "t" ] && ok "ora tolta: il piano torna all'ora predefinita" || no "togli ora" "-"
# le manutenzioni generate qui (senza squadra, tra 20 giorni) entrerebbero nella pianificazione del
# PL-17 e, a seconda dell'ordine in cui il DB le restituisce, cambierebbero il motivo di «non pianificato»
sqlx "UPDATE app.work_orders SET state='annullato' WHERE tenant_id='$TID' AND id IN ('$O','$O2')"

# =====================================================================================
echo "== CA-04b: commessa chiusa =="
CID=$(call P POST /api/commesse "{\"code\":\"C-$R\",\"name\":\"Ristrutturazione $R\"}" | jget "d['id']")
printf 'SAL numero 1' > "$J/sal.txt"
up(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: text/plain' --data-binary @"$J/sal.txt" "$BASE/api/commesse/$CID/attachments?kind=doc&filename=$2&entity_kind=commessa" | jget "d.get('id','')"; }
A1=$(up P sal1.txt); A2=$(up P sal2.txt)
[ -n "$A1" ] && [ -n "$A2" ] && ok "due allegati caricati sulla commessa aperta" || no "upload" "$A1 $A2"
DI=$(call P POST "/api/commesse/$CID/diario" '{"body":"Getto del solaio completato"}' | jget "d['id']")
FA=$(call P POST "/api/commesse/$CID/fatture" "{\"number\":\"F-$R\",\"amount\":1200}" | jget "d['id']")
C=$(code P POST "/api/commesse/$CID" '{"status":"archiviata"}'); [ "$C" = "400" ] && ok "stato sconosciuto rifiutato" || no "stato non valido" "$C"
C=$(code P POST /api/commesse "{\"code\":\"CX-$R\",\"name\":\"Stato strano\",\"status\":\"Chiuso\"}"); [ "$C" = "400" ] && ok "anche alla creazione uno stato sconosciuto («Chiuso») è rifiutato" || no "stato in creazione" "$C"
DBX=$(docker exec -i ywdb psql -U postgres -d youworkforce -tAc "UPDATE app.commesse SET status='closed' WHERE id='$CID' AND tenant_id='$TID'" 2>&1)
echo "$DBX" | grep -q "commesse_status_known" && ok "nel DB uno stato sconosciuto è impossibile (vincolo, mig 0189)" || no "vincolo DB stato" "$DBX"
LV=$(call P POST "/api/commesse/$CID/lavorazioni" '{"name":"Scavi"}' | jget "d['id']")
KC=$(call P POST "/api/commesse/$CID/costi" '{"description":"Nolo gru","amount":350}' | jget "d['id']")
C=$(code P POST "/api/commesse/$CID" '{"status":"chiuso"}'); [ "$C" = "200" ] && ok "commessa chiusa" || no "chiusura" "$C"
C=$(code P DELETE "/api/commessa-attachments/$A1"); [ "$C" = "409" ] && ok "commessa chiusa: l'allegato non si elimina (409)" || no "cancellazione bloccata" "$C"
[ "$(q "SELECT count(*) FROM app.commessa_attachments WHERE commessa_id='$CID' AND tenant_id='$TID'")" = "2" ] && ok "gli allegati restano nel DB" || no "allegati" "-"
A3=$(up P nota-correttiva.txt); [ -z "$A3" ] && ok "a commessa chiusa non si aggiungono documenti (solo note)" || no "documento aggiunto a commessa chiusa" "$A3"
upd(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: text/plain' --data-binary @"$J/sal.txt" "$BASE/api/commesse/$CID/attachments?kind=doc&filename=$2&entity_kind=diario" | jget "d.get('id','')"; }
A4=$(upd P foto-nota.txt); [ -n "$A4" ] && ok "a commessa chiusa si allega ancora un file a una nota del giornale" || no "allegato al giornale" "-"
C=$(code P POST "/api/commesse/$CID/lavorazioni" '{"name":"Finiture"}'); [ "$C" = "409" ] && ok "commessa chiusa: nessuna lavorazione nuova (409)" || no "lavorazione nuova" "$C"
C=$(code P POST "/api/lavorazioni/$LV" '{"progress_pct":50}'); [ "$C" = "409" ] && ok "commessa chiusa: lavorazione non modificabile (409)" || no "lavorazione modificata" "$C"
C=$(code P DELETE "/api/lavorazioni/$LV"); [ "$C" = "409" ] && ok "commessa chiusa: lavorazione non eliminabile (409)" || no "lavorazione eliminata" "$C"
C=$(code P POST "/api/commesse/$CID/sal" '{"pct":100}'); [ "$C" = "409" ] && ok "commessa chiusa: nessun SAL nuovo (409)" || no "SAL nuovo" "$C"
C=$(code P POST "/api/commesse/$CID/costi" '{"description":"Altro","amount":10}'); [ "$C" = "409" ] && ok "commessa chiusa: nessun costo nuovo (409)" || no "costo nuovo" "$C"
C=$(code P DELETE "/api/commessa-costi/$KC"); [ "$C" = "409" ] && ok "commessa chiusa: costo non eliminabile (409)" || no "costo eliminato" "$C"
C=$(code P POST "/api/commesse/$CID/fatture" "{\"number\":\"F2-$R\",\"amount\":10}"); [ "$C" = "409" ] && ok "commessa chiusa: nessuna fattura nuova (409)" || no "fattura nuova" "$C"
C=$(code P DELETE "/api/commesse/$CID"); [ "$C" = "409" ] && ok "commessa chiusa: non si elimina (con lei sparirebbero i documenti)" || no "delete commessa" "$C"
C=$(code P DELETE "/api/commessa-diario/$DI"); [ "$C" = "409" ] && ok "commessa chiusa: la nota del giornale non si elimina" || no "delete nota" "$C"
C=$(code P POST "/api/commesse/$CID/diario" '{"body":"Nota a commessa chiusa: SAL 1 sostituito dalla nota correttiva"}'); [ "$C" = "200" ] && ok "commessa chiusa: si aggiunge una nota nel giornale" || no "aggiungi nota" "$C"
C=$(code P DELETE "/api/commessa-fatture/$FA"); [ "$C" = "409" ] && ok "commessa chiusa: la fattura non si cancella (si annulla)" || no "delete fattura" "$C"
C=$(code W POST "/api/commesse/$CID" '{"status":"in_corso","reason":"riapro io che sono operaio"}'); [ "$C" = "403" ] && ok "un lavoratore non riapre la commessa" || no "riapertura lavoratore" "$C"
C=$(code P POST "/api/commesse/$CID" '{"status":"in_corso"}'); [ "$C" = "409" ] && ok "riapertura senza motivo: 409" || no "riapertura senza motivo" "$C"
C=$(code P POST "/api/commesse/$CID" '{"status":"in_corso","reason":"boh"}'); [ "$C" = "409" ] && ok "motivo troppo breve: 409" || no "motivo breve" "$C"
[ "$(q "SELECT status FROM app.commesse WHERE id='$CID' AND tenant_id='$TID'")" = "chiuso" ] && ok "la commessa è rimasta chiusa" || no "stato dopo rifiuti" "-"
C=$(code P POST "/api/commesse/$CID" '{"status":"in_corso","reason":"Variante richiesta dal committente il 30/11"}'); [ "$C" = "200" ] && ok "riapertura del pianificatore col motivo" || no "riapertura" "$C"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='commessa_riaperta' AND detail->>'motivo' LIKE 'Variante richiesta%' AND actor LIKE 'pl@%'")" = "1" ] && ok "registro attività: riapertura con chi, motivo, da «chiuso» a «in corso»" || no "audit riapertura" "-"
C=$(code P DELETE "/api/commessa-attachments/$A2"); [ "$C" = "200" ] && ok "commessa riaperta: l'allegato si elimina di nuovo (tracciato)" || no "delete dopo riapertura" "$C"
C=$(code P DELETE "/api/commessa-costi/$KC"); [ "$C" = "200" ] && ok "commessa riaperta: il costo si elimina" || no "delete costo" "$C"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='commessa_costo_delete' AND detail->>'descrizione'='Nolo gru'")" = "1" ] && ok "registro attività: costo eliminato con descrizione e importo" || no "audit costo" "-"
# gestionale (chiave di integrazione): stesse regole
KP=$(call A POST /api/integration/keys '{"name":"ERP commesse","scopes":["plan"],"expires_days":30}' | jget "d['key']")
K(){ curl -s -o /dev/null -w "%{http_code}" -H "Authorization: Bearer $KP" -H 'content-type: application/json' -X PUT "$BASE/api/integration/commesse/ERP-$R" -d "$1"; }
K '{"name":"Commessa ERP","status":"chiuso"}' >/dev/null
C=$(K '{"name":"Commessa ERP","status":"in_corso"}'); [ "$C" = "409" ] && ok "gestionale: commessa chiusa non si riapre senza motivo" || no "erp senza motivo" "$C"
C=$(K '{"name":"Commessa ERP","status":"in_corso","reopen_reason":"Riaperta da ERP per fattura integrativa"}'); [ "$C" = "200" ] && ok "gestionale: riapertura col motivo (reopen_reason)" || no "erp riapertura" "$C"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='commessa_riaperta' AND detail->>'ref'='ERP-$R'")" = "1" ] && ok "registro attività: riapertura dal gestionale col motivo" || no "audit erp" "-"

# =====================================================================================
echo "== PL-17: limiti meteo di sicurezza =="
# lunedì 5/4/2027 (ora legale, UTC+2) zona Milano: 07-10 temporale con 0,3 mm; 10-11 vento 60 km/h; 11-12 38 °C; 12-18 calmo
call A PUT /api/integration/weather/zones/MI '{"name":"Milano","lat":45.465,"lon":9.19}' >/dev/null
call A PUT /api/integration/weather/zones/BG '{"name":"Bergamo","lat":45.70,"lon":9.67}' >/dev/null
call A POST /api/integration/weather/slots '{"zone":"MI","slots":[{"from":"2027-04-05T05:00:00Z","to":"2027-04-05T08:00:00Z","rain_mm":0.3,"wind_kmh":10,"temp_c":18,"condition":"temporale"},{"from":"2027-04-05T08:00:00Z","to":"2027-04-05T09:00:00Z","rain_mm":0,"wind_kmh":40,"gust_kmh":60,"temp_c":22,"condition":"sereno"},{"from":"2027-04-05T09:00:00Z","to":"2027-04-05T10:00:00Z","rain_mm":0,"wind_kmh":5,"temp_c":38,"condition":"sereno"},{"from":"2027-04-05T10:00:00Z","to":"2027-04-05T16:00:00Z","rain_mm":0,"wind_kmh":5,"temp_c":24,"condition":"sereno"}]}' >/dev/null
call A POST /api/integration/weather/slots '{"zone":"BG","slots":[{"from":"2027-04-05T04:00:00Z","to":"2027-04-05T17:00:00Z","rain_mm":0.5,"wind_kmh":10,"temp_c":20,"condition":"temporale"}]}' >/dev/null
SMI=$(call A POST /api/sites '{"name":"Parco Sempione","lat":45.472,"lon":9.177}' | jget "d['id']")
SBG=$(call A POST /api/sites '{"name":"Parco Bergamo","lat":45.70,"lon":9.67}' | jget "d['id']")
DEP=$(call A POST /api/sites '{"name":"Deposito","lat":45.50,"lon":9.13}' | jget "d['id']")
ATS=$(call A POST /api/activity-types '{"name":"Potatura con piattaforma","base_minutes":60,"crew_size":1,"weather":{"rain_max_mm":5,"safety":true}}' | jget "d['id']")
ATN=$(call A POST /api/activity-types '{"name":"Taglio erba","base_minutes":60,"crew_size":1,"weather":{"rain_max_mm":1}}' | jget "d['id']")
call A GET /api/activity-types | jget "([a['weather']['safety'] for a in d['items'] if a['id']=='$ATS'][0], d['safety_defaults']['wind_kmh'], d['safety_defaults']['temp_max_c'])" | grep -q "(True, 45.0, 35.0)" \
  && ok "tipo di attività con «limiti meteo di sicurezza» salvato; soglie predefinite 45 km/h e 35 °C" || no "tipo sicurezza" "$(call A GET /api/activity-types | head -c 300)"
CHK(){ call A POST /api/orders/check "{\"site_id\":\"$1\",\"activity_type_id\":\"$2\",\"scheduled_start\":\"$3\",\"scheduled_end\":\"$4\"}"; }
V=$(CHK $SMI $ATN 2027-04-05T06:00:00Z 2027-04-05T07:00:00Z)
echo "$V" | jget "[(x['code'],x['hard']) for x in d['violations']]" | grep -q "('weather_thunder', False)" && ok "temporale con 0,3 mm (sotto il limite di pioggia): segnalato anche per un tipo senza limiti di sicurezza (avviso)" || no "temporale avviso" "$V"
V=$(CHK $SMI $ATS 2027-04-05T06:00:00Z 2027-04-05T07:00:00Z)
echo "$V" | jget "d['hard'] and any(x['code']=='weather_thunder' and x['hard'] for x in d['violations'])" | grep -q True && ok "tipo con limiti di sicurezza + temporale: vincolo duro" || no "temporale duro" "$V"
V=$(CHK $SMI $ATS 2027-04-05T08:00:00Z 2027-04-05T09:00:00Z)
echo "$V" | jget "any(x['code']=='weather_safety_wind' and x['hard'] for x in d['violations'])" | grep -q True && ok "raffiche 60 km/h > 45: vincolo duro (lavori in quota)" || no "vento" "$V"
V=$(CHK $SMI $ATS 2027-04-05T09:00:00Z 2027-04-05T10:00:00Z)
echo "$V" | jget "any(x['code']=='weather_safety_heat' and x['hard'] for x in d['violations'])" | grep -q True && ok "38 °C > 35: vincolo duro (stress termico)" || no "caldo" "$V"
V=$(CHK $SMI $ATN 2027-04-05T08:00:00Z 2027-04-05T09:00:00Z); echo "$V" | jget "d['hard']" | grep -q False && ok "stesso vento per un tipo senza limiti di sicurezza: nessun blocco" || no "tipo normale" "$V"
V=$(CHK $SMI $ATS 2027-04-05T11:00:00Z 2027-04-05T12:00:00Z); echo "$V" | jget "d['hard']" | grep -q False && ok "fascia calma: nessun vincolo" || no "fascia calma" "$V"
setp meteo.sicurezza_vento_kmh 70
V=$(CHK $SMI $ATS 2027-04-05T08:00:00Z 2027-04-05T09:00:00Z); echo "$V" | jget "any(x['code']=='weather_safety_wind' for x in d['violations'])" | grep -q False && ok "soglia di vento in Parametri a 70: 60 km/h non blocca più" || no "soglia parametri" "$V"
call A POST "/api/activity-types/$ATS" '{"name":"Potatura con piattaforma","base_minutes":60,"crew_size":1,"weather":{"rain_max_mm":5,"safety":true,"safety_wind_kmh":50}}' >/dev/null
V=$(CHK $SMI $ATS 2027-04-05T08:00:00Z 2027-04-05T09:00:00Z); echo "$V" | jget "any(x['code']=='weather_safety_wind' and x['hard'] for x in d['violations'])" | grep -q True && ok "soglia propria del tipo (50 km/h) vince sui Parametri" || no "soglia del tipo" "$V"
# motore di base: giornata 07:30-16:30 con politica meteo «ignora» -> la sicurezza vale lo stesso
G=$(call A POST /api/user-groups '{"name":"Squadra verde","kind":"squadra"}' | jget "d['id']")
call A POST "/api/user-groups/$G/members" "{\"user_id\":\"$W1\"}" >/dev/null
call A PUT /api/planning/settings "{\"depot_site_id\":\"$DEP\",\"day_start\":\"07:30\",\"day_end\":\"16:30\",\"workdays\":\"1111111\",\"travel_kmh\":25,\"detour_factor\":1.3,\"setup_minutes\":5,\"max_overtime_minutes\":0,\"weather_policy\":\"ignora\"}" >/dev/null
OM=$(call A POST /api/orders "{\"title\":\"Potatura Sempione\",\"site_id\":\"$SMI\",\"activity_type_id\":\"$ATS\"}" | jget "d['id']")
OB=$(call A POST /api/orders "{\"title\":\"Potatura Bergamo\",\"site_id\":\"$SBG\",\"activity_type_id\":\"$ATS\"}" | jget "d['id']")
RUN=$(call P POST /api/planning/runs '{"from":"2027-04-04T22:00:00Z","to":"2027-04-05T22:00:00Z","replan":false}')
IT(){ echo "$RUN" | jget "[i for i in d['items'] if i['order_id']=='$1'][0]$2"; }
ST=$(IT $OM "['start']"); python -c "import sys;s='$ST';sys.exit(0 if s and s>='2027-04-05T10:00' else 1)" \
  && ok "motore di base: la potatura va dopo temporale, vento e caldo (inizio $ST), anche con politica meteo «ignora»" || no "motore sicurezza" "$(IT $OM "")"
IT $OB "['reason']" | grep -q "Limiti meteo di sicurezza" && ok "zona col temporale tutto il giorno: non pianificato, col motivo" || no "motivo sicurezza" "$(IT $OB "")"
call P GET "/api/planning/problem?from=2027-04-04T22:00:00Z&to=2027-04-05T22:00:00Z" | jget "([o for o in d['orders'] if o['id']=='$OB'][0]['weather_safety'], len([o for o in d['orders'] if o['id']=='$OB'][0]['weather_safety_blocked'])>0)" | grep -q "(True, True)" \
  && ok "contratto per i motori esterni: limiti di sicurezza e fasce bloccate per intervento" || no "contratto" "-"
# pianificazione a mano
NEWO="{\"title\":\"Potatura tigli\",\"site_id\":\"$SMI\",\"activity_type_id\":\"$ATS\",\"scheduled_start\":\"2027-04-05T06:00:00Z\",\"scheduled_end\":\"2027-04-05T07:00:00Z\"}"
OUT=$(fh P POST /api/orders "$NEWO"); [ "$(echo "$OUT" | tail -1)" = "409" ] && echo "$OUT" | grep -q "limite meteo di sicurezza" && ok "nuovo intervento col temporale: 409 «limite meteo di sicurezza»" || no "409 creazione" "$OUT"
OUT=$(fh P POST /api/orders "$NEWO" -H 'x-force: 1'); [ "$(echo "$OUT" | tail -1)" = "409" ] && echo "$OUT" | grep -q "scrivi il motivo" && ok "Forza senza nota: ancora 409, serve il motivo" || no "forza senza nota" "$OUT"
OUT=$(fh P POST /api/orders "$NEWO" -H 'x-force: 1' -H 'x-force-note: breve'); [ "$(echo "$OUT" | tail -1)" = "409" ] && ok "nota troppo corta: 409" || no "nota corta" "$OUT"
NOTE=$(python -c "import urllib.parse;print(urllib.parse.quote('Temporale previsto solo alle 7: si parte alle 10, verificato col preposto'))")
OUT=$(fh P POST /api/orders "$NEWO" -H 'x-force: 1' -H "x-force-note: $NOTE"); OF=$(echo "$OUT" | head -1 | jget "d.get('id','')")
[ "$(echo "$OUT" | tail -1)" = "200" ] && [ -n "$OF" ] && ok "Forza con il motivo: intervento creato" || no "forza con nota" "$OUT"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='meteo_sicurezza_forzato' AND detail->>'nota' LIKE 'Temporale previsto solo alle 7: si parte alle 10, verificato col preposto' AND detail::text LIKE '%weather_thunder%'")" = "1" ] \
  && ok "registro attività: forzatura con la nota (accenti compresi) e il limite superato" || no "audit forzatura" "$(q "SELECT detail FROM app.audit_log WHERE tenant_id='$TID' AND action='meteo_sicurezza_forzato' LIMIT 1")"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='meteo_sicurezza_forzato' AND detail->>'intervento'='$OF'")" = "1" ] && ok "la forzatura alla creazione porta l'id dell'intervento creato" || no "id nella forzatura" "-"
NF(){ q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='meteo_sicurezza_forzato'"; }
NF0=$(NF)
OUT=$(fh P POST "/api/orders/$OF/assign" "{\"version\":999,\"user_id\":\"$W1\"}" -H 'x-force: 1' -H "x-force-note: $NOTE"); [ "$(echo "$OUT" | tail -1)" = "409" ] && [ "$(NF)" = "$NF0" ] \
  && ok "assegnazione forzata che poi fallisce (versione superata): nessuna forzatura nel registro" || no "audit su assegnazione fallita" "$(echo "$OUT" | tail -1) $(NF)/$NF0"
VF=$(q "SELECT version FROM app.work_orders WHERE id='$OF' AND tenant_id='$TID'")
OUT=$(fh P POST "/api/orders/$OF/edit" "{\"version\":$VF,\"title\":\"Potatura tigli (viale)\"}")
[ "$(echo "$OUT" | tail -1)" = "200" ] && echo "$OUT" | head -1 | jget "any(w['code']=='weather_thunder' and not w['hard'] for w in d['warnings'])" | grep -q True \
  && ok "cambio del solo titolo di un intervento nel temporale: salvato, il limite resta un avviso" || no "edit solo titolo" "$OUT"
OUT=$(fh P POST "/api/orders/$OF/edit" "{\"version\":$((VF+1)),\"scheduled_start\":\"2027-04-05T06:30:00Z\",\"scheduled_end\":\"2027-04-05T07:30:00Z\"}"); [ "$(echo "$OUT" | tail -1)" = "409" ] \
  && ok "spostarlo di nuovo nel temporale: 409 (la pianificazione si ricontrolla)" || no "edit orario nel temporale" "$OUT"
OX=$(call P POST /api/orders "{\"title\":\"Potatura pomeriggio\",\"site_id\":\"$SMI\",\"activity_type_id\":\"$ATS\",\"scheduled_start\":\"2027-04-05T11:00:00Z\",\"scheduled_end\":\"2027-04-05T12:00:00Z\"}" | jget "d['id']")
V=$(q "SELECT version FROM app.work_orders WHERE id='$OX' AND tenant_id='$TID'")
OUT=$(fh P POST "/api/orders/$OX/edit" "{\"version\":$V,\"scheduled_start\":\"2027-04-05T09:00:00Z\",\"scheduled_end\":\"2027-04-05T10:00:00Z\"}"); [ "$(echo "$OUT" | tail -1)" = "409" ] && ok "spostamento nell'ora dei 38 °C: 409" || no "edit caldo" "$OUT"
OUT=$(fh P POST "/api/orders/$OX/assign" "{\"version\":$V,\"user_id\":\"$W1\"}"); [ "$(echo "$OUT" | tail -1)" = "200" ] && ok "assegnazione in fascia calma: nessun blocco" || no "assegna calmo" "$OUT"
# proposta esterna che mette la potatura nel temporale -> vincolo duro; applicare forzando richiede la nota
EX=$(call P POST /api/planning/runs/external "{\"from\":\"2027-04-04T22:00:00Z\",\"to\":\"2027-04-05T22:00:00Z\",\"engine\":\"prova\",\"items\":[{\"order_id\":\"$OM\",\"group_id\":\"$G\",\"start\":\"2027-04-05T06:00:00Z\",\"end\":\"2027-04-05T07:00:00Z\"}]}")
EID=$(echo "$EX" | jget "d['id']")
echo "$EX" | jget "d['summary']['hard']" | grep -q "^1$" && ok "proposta esterna nel temporale: segnata come vincolo duro" || no "esterna hard" "$(echo "$EX" | head -c 300)"
AP=$(call P POST "/api/planning/runs/$EID/apply" "{\"order_ids\":[\"$OM\"],\"force\":true}")
echo "$AP" | jget "d['applied']==0 and 'motivo' in d['errors'][0]['error']" | grep -q True && ok "applicare forzando senza nota: non applicato, chiede il motivo" || no "apply senza nota" "$AP"
AP=$(call P POST "/api/planning/runs/$EID/apply" "{\"order_ids\":[\"$OM\"],\"force\":true,\"force_note\":\"Lavoro urgente concordato col responsabile sicurezza\"}")
echo "$AP" | jget "d['applied']" | grep -q "^1$" && ok "applicare forzando col motivo: applicato" || no "apply con nota" "$AP"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='meteo_sicurezza_forzato' AND detail->>'nota'='Lavoro urgente concordato col responsabile sicurezza'")" = "1" ] && ok "registro attività: forzatura della proposta con la nota" || no "audit apply" "-"
# gestionale: stesso vincolo
KO=$(call A POST /api/integration/keys '{"name":"ERP interventi","scopes":["plan","sites.manage"],"expires_days":30}' | jget "d['key']")
# l'intervento da ERP deve avere la sede: si usa il codice esterno della sede
curl -s -o /dev/null -H "Authorization: Bearer $KO" -H 'content-type: application/json' -X PUT "$BASE/api/integration/sites/S-MI-$R" -d '{"name":"Sempione ERP","lat":45.472,"lon":9.177}'
EO2(){ curl -s -o /dev/null -w "%{http_code}" -H "Authorization: Bearer $KO" -H 'content-type: application/json' "$@" -X PUT "$BASE/api/integration/orders/ERP-O-$R" \
  -d "{\"title\":\"Potatura da ERP\",\"site_ref\":\"S-MI-$R\",\"activity_type\":\"Potatura con piattaforma\",\"scheduled_start\":\"2027-04-05T06:00:00Z\",\"scheduled_end\":\"2027-04-05T07:00:00Z\"}"; }
C=$(EO2 -H 'x-force: 1'); [ "$C" = "409" ] && ok "gestionale: forzare senza nota non basta (409)" || no "erp forza" "$C"
C=$(EO2 -H 'x-force: 1' -H "x-force-note: $NOTE"); [ "$C" = "200" ] && ok "gestionale: forzare con la nota (x-force-note) passa e resta nel registro" || no "erp forza nota" "$C"
EOID=$(q "SELECT id FROM app.work_orders WHERE tenant_id='$TID' AND external_ref='ERP-O-$R'")
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='meteo_sicurezza_forzato' AND detail->>'intervento'='$EOID'")" = "1" ] && ok "gestionale: la forzatura porta l'id dell'intervento creato" || no "id forzatura erp" "-"
C=$(curl -s -o /dev/null -w "%{http_code}" -H "Authorization: Bearer $KO" -H 'content-type: application/json' -X PUT "$BASE/api/integration/orders/ERP-O-$R" \
  -d "{\"title\":\"Potatura da ERP (istruzioni aggiornate)\",\"site_ref\":\"S-MI-$R\",\"activity_type\":\"Potatura con piattaforma\",\"scheduled_start\":\"2027-04-05T06:00:00Z\",\"scheduled_end\":\"2027-04-05T07:00:00Z\",\"instructions\":\"Portare imbracature\"}")
[ "$C" = "200" ] && ok "gestionale: aggiornare titolo e istruzioni senza cambiare orario non richiede di forzare (avviso)" || no "erp aggiornamento descrittivo" "$C"

# =====================================================================================
echo "== PL-18: chiavi di integrazione =="
C=$(code A POST /api/integration/keys '{"name":"Senza scadenza","scopes":["orders.view_all"]}'); [ "$C" = "400" ] && ok "chiave senza scadenza: 400" || no "senza scadenza" "$C"
C=$(code A POST /api/integration/keys '{"name":"Mai","scopes":["orders.view_all"],"expires_days":0}'); [ "$C" = "400" ] && ok "«0 = mai» non è più ammesso" || no "zero" "$C"
C=$(code A POST /api/integration/keys '{"name":"Troppo lunga","scopes":["orders.view_all"],"expires_days":400}'); [ "$C" = "400" ] && ok "oltre il massimo dei Parametri (365): 400" || no "massimo" "$C"
setp integrazione.chiave_durata_max_giorni 90
C=$(code A POST /api/integration/keys '{"name":"Cento giorni","scopes":["orders.view_all"],"expires_days":100}'); [ "$C" = "400" ] && ok "massimo abbassato a 90 in Parametri: 100 giorni rifiutati" || no "massimo parametri" "$C"
C=$(code A POST /api/integration/keys '{"name":"IP strano","scopes":["orders.view_all"],"expires_days":30,"allowed_ips":["pippo"]}'); [ "$C" = "400" ] && ok "IP ammesso non valido: 400" || no "ip non valido" "$C"
KJ=$(call A POST /api/integration/keys '{"name":"ERP sede","scopes":["orders.view_all"],"expires_days":60,"allowed_ips":["10.9.9.9"]}')
KI=$(echo "$KJ" | jget "d['id']"); KEY=$(echo "$KJ" | jget "d['key']")
CH(){ curl -s -o /dev/null -w "%{http_code}" -H "Authorization: Bearer $KEY" "$BASE/api/integration/changes?since=2026-01-01T00:00:00Z"; }
C=$(CH); [ "$C" = "401" ] && ok "chiave usata da un indirizzo non ammesso: rifiutata (401)" || no "ip negato" "$C"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='api_key_ip_denied' AND detail->>'id'='$KI'")" = "1" ] && ok "registro attività: tentativo da indirizzo non ammesso" || no "audit ip" "-"
CH >/dev/null; [ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='api_key_ip_denied' AND detail->>'id'='$KI'")" = "1" ] && ok "tentativi ripetuti: una sola voce ogni 10 minuti" || no "throttle audit" "-"
C=$(code A PUT "/api/integration/keys/$KI" '{"allowed_ips":["127.0.0.1","::1"]}'); [ "$C" = "200" ] && ok "IP ammessi aggiornati (localhost)" || no "put ips" "$C"
C=$(CH); [ "$C" = "200" ] && ok "dall'indirizzo ammesso la chiave funziona" || no "ip ammesso" "$C"
call A PUT "/api/integration/keys/$KI" '{"allowed_ips":["203.0.113.0/24"]}' >/dev/null
C=$(CH); [ "$C" = "401" ] && ok "rete ammessa diversa (203.0.113.0/24): rifiutata subito, anche già usata" || no "rete" "$C"
NULLX=$(docker exec -i ywdb psql -U postgres -d youworkforce -tAc "UPDATE app.api_keys SET expires_at=NULL WHERE id='$KI'" 2>&1)
echo "$NULLX" | grep -q "api_keys_expiry_required" && ok "nel DB una chiave attiva senza scadenza è impossibile (vincolo)" || no "vincolo DB" "$NULLX"
[ "$(q "SELECT count(*) FROM app.api_keys WHERE expires_at IS NULL AND revoked_at IS NULL")" = "0" ] && ok "nessuna chiave attiva senza scadenza in tutto il sistema (migrazione 0188)" || no "chiavi perpetue" "-"
KR=$(call A POST /api/integration/keys '{"name":"Agente in scadenza","scopes":["orders.view_all"],"expires_days":10}' | jget "d['id']")
call A GET /api/integration/keys | jget "([k['status'] for k in d['keys'] if k['id']=='$KR'][0], d['reminder_days'], d['max_days'])" | grep -q "('da_rinnovare', 30, 90)" && ok "chiave che scade tra 10 giorni (preavviso 30): «da rinnovare»" || no "stato da rinnovare" "$(call A GET /api/integration/keys | head -c 300)"
call A GET /api/home-tasks | grep -q "Chiavi di integrazione da rinnovare" && ok "cose da fare dell'amministratore: chiavi da rinnovare" || no "home tasks" "-"
for i in $(seq 1 75); do [ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='api_key_rotation_reminder' AND detail->>'id'='$KR'")" = "1" ] && break; sleep 1; done
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='api_key_rotation_reminder' AND detail->>'id'='$KR'")" = "1" ] && ok "promemoria di rotazione nel registro attività (una volta)" || no "promemoria" "-"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='api_key_rotation_reminder' AND detail->>'id'='$KI'")" = "0" ] && ok "la chiave a 60 giorni non ha promemoria" || no "promemoria sbagliato" "-"

echo "field-po: $PASS passed, $FAIL failed"
[ "$FAIL" = "0" ]
