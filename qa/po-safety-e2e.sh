#!/usr/bin/env bash
# Decisioni PO del 30/11/2026 (audit 30/11), effetti reali:
#  SL-13  notifica push del «Stai bene?»: iscrizione, anti-SSRF, invio cifrato (aes128gcm + VAPID) a un
#         finto servizio push locale che decifra; preavviso di immobilità vero -> push «stai_bene»
#  SL-04  nuova pressione SOS dopo la presa in carico = NUOVO allarme (con escalation); pressioni entro la
#         finestra unite; regole dei sensori sempre unite
#  ES-06  «CHIUDI» via SMS su un salva-vita = presa in carico (autore, outbox, evento live); su un
#         allarme non salva-vita chiude con esito «chiuso via SMS da …»
#  ES-13  tasto 9: doppia conferma, solo chiamate (gli SMS restano), avviso all'amministratore
#  ES-11  «Chiedi riverifica» non toglie lo STOP e non tocca altre aziende; la persona lo annulla col codice
#  SL-11/ES-12  azienda sospesa: SOS/ingest/check-in/escalation salva-vita attivi, resto bloccato
# Tenant usa-e-getta (eliminati in uscita). Consegne al sink di prova; numeri fittizi +3900…; il servizio
# push è un ricevitore locale su 127.0.0.1 (nessuna notifica reale).
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | head -1 | tr -d '[:space:]'; }
sqlx(){ docker exec -i ywdb psql -U postgres -d youworkforce -v ON_ERROR_STOP=1 -tAc "$1"; }
jget(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)" 2>/dev/null; }
HERE="$(cd "$(dirname "$0")" && pwd)"
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' "$@"; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="po$R"; SLUG2="pob$R"
mk(){ SA -X POST "$BASE/api/superadmin/tenants" -d "{\"slug\":\"$1\",\"name\":\"PO $1\",\"admin_email\":\"a@$1.test\",\"admin_password\":\"DirectPass9\",\"plan\":\"sicurezza\"}" | jget "d.get('id','')"; }
TID=$(mk "$SLUG"); TID2=$(mk "$SLUG2")
PUSHPORT=18111; PUSHLOG="$J/push.jsonl"; PUSHPID=""; SSEPID=""
cleanup(){
  [ -n "$PUSHPID" ] && kill "$PUSHPID" 2>/dev/null; [ -n "$SSEPID" ] && kill "$SSEPID" 2>/dev/null
  for t in "$TID:$SLUG" "$TID2:$SLUG2"; do
    SA -o /dev/null -X POST "$BASE/api/superadmin/tenants/${t%%:*}/status" -d '{"status":"attivo"}'
    SA -o /dev/null -X DELETE "$BASE/api/superadmin/tenants/${t%%:*}" -d "{\"slug\":\"${t##*:}\"}"; done
  docker exec -i ywdb psql -U postgres -d youworkforce -qc "DELETE FROM app.contact_optout WHERE value LIKE '+3900077%'; DELETE FROM app.contact_optout_voice WHERE value LIKE '+3900077%'" >/dev/null
  rm -rf "$J"; }
trap cleanup EXIT
[ -n "$TID" ] && [ -n "$TID2" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -w "%{http_code}" -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $2" -d "{\"email\":\"$3\",\"password\":\"$4\"${5:+,\"client\":\"$5\"}}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $2" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$3" "$BASE$4" ${5:+-d "$5"}; }
code(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $2" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$3" "$BASE$4" ${5:+-d "$5"}; }
A(){ call A "$SLUG" "$@"; }
login A "$SLUG" "a@$SLUG.test" DirectPass9 >/dev/null
PH="+3900077${R}"
RID=$(A POST /api/users "{\"email\":\"rep@$SLUG.test\",\"role\":\"reperibile\",\"password\":\"RepPass99\",\"full_name\":\"Rita Reperibile\"}" | jget "d['id']")
A POST "/api/users/$RID" "{\"phone\":\"$PH\",\"full_name\":\"Rita Reperibile\"}" >/dev/null
W=$(A POST /api/users "{\"email\":\"w@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"WorkPass9\"}" | jget "d['id']")
G=$(A POST /api/groups '{"name":"Turno"}' | jget "d['id']")
A POST "/api/groups/$G/members" "{\"user_id\":\"$RID\",\"position\":1}" >/dev/null
A POST /api/oncall-settings "{\"default_group_id\":\"$G\"}" >/dev/null
TOK=$(A POST /api/ingest-tokens '{"source":"gps"}' | jget "d['token']")
ingest(){ curl -s -X POST "$BASE/api/events" -H 'content-type: application/json' -H "x-ingest-token: $TOK" \
  -d "{\"etype\":\"$1\",\"source_event\":\"po-$R-$RANDOM$RANDOM\",\"correlation\":\"$2\"}"; }
nopen(){ q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND correlation='$1'"; }
waitq(){ for i in $(seq 1 ${3:-45}); do [ "$(q "$1")" = "$2" ] && return 0; sleep 1; done; return 1; }
sms(){ curl -s -X POST "$BASE/api/ingress/twilio/sms" -H 'content-type: application/x-www-form-urlencoded' --data-urlencode "From=$1" --data-urlencode "Body=$2"; }
voice(){ curl -s -X POST "$BASE/api/ingress/twilio/voice${3:-}" -H 'content-type: application/x-www-form-urlencoded' \
  --data-urlencode "Direction=outbound-api" --data-urlencode "From=+390000000000" --data-urlencode "To=$1" --data-urlencode "Digits=$2"; }

echo "== SL-13: notifica push del «Stai bene?» =="
node "$HERE/push-sink.js" $PUSHPORT "$J/sub.json" "$PUSHLOG" & PUSHPID=$!
for i in $(seq 1 20); do [ -s "$J/sub.json" ] && break; sleep 0.3; done
login W "$SLUG" "w@$SLUG.test" WorkPass9 app >/dev/null
K=$(call W "$SLUG" GET /api/push/vapid)
echo "$K" | jget "d['enabled'] and len(d['public_key'])==87" | grep -q True && ok "chiave VAPID della piattaforma pronta (P-256, base64url)" || no "vapid" "$K"
[ "$(q "SELECT private_enc LIKE 'enc:v3:%' FROM app.webpush_vapid WHERE id=1")" = "t" ] && ok "chiave privata VAPID cifrata nel DB (enc:v3), mai in chiaro" || no "vapid cifrata" "-"
C=$(code W "$SLUG" POST /api/push/subscribe '{"endpoint":"https://evil.example/fcm.googleapis.com/x","keys":{"p256dh":"BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4","auth":"BTBZMqHH6r4Tts7J_aSIgg"}}')
[ "$C" = "400" ] && ok "anti-SSRF: indirizzo che non è un servizio push rifiutato" || no "ssrf" "$C"
C=$(code W "$SLUG" POST /api/push/subscribe '{"endpoint":"http://169.254.169.254/latest","keys":{"p256dh":"BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4","auth":"BTBZMqHH6r4Tts7J_aSIgg"}}')
[ "$C" = "400" ] && ok "anti-SSRF: indirizzo interno in http rifiutato" || no "ssrf2" "$C"
C=$(code W "$SLUG" POST /api/push/subscribe "$(cat "$J/sub.json")")
[ "$C" = "200" ] && ok "iscrizione dell'app al servizio push (finto, locale)" || no "subscribe" "$C"
T=$(call W "$SLUG" POST /api/push/test '{}')
echo "$T" | jget "d['delivered']" | grep -q 1 && ok "notifica di prova consegnata al servizio push" || no "push test" "$T"
L=$(tail -1 "$PUSHLOG" 2>/dev/null)
echo "$L" | jget "d['enc']=='aes128gcm' and d['vapid_error'] is None and d.get('error') is None and d['payload']=='{\"k\":\"prova\"}' and int(d['ttl'])>0 and d['urgency']=='high' and d['rs']==4096" | grep -q True \
  && ok "POST cifrato aes128gcm con TTL e VAPID (firma ES256 valida), decifrato col segreto del telefono: {\"k\":\"prova\"}" || no "contenuto push" "$L"
# preavviso vero: profilo con immobilità 60 s e preavviso 45 s, nessun turno richiesto
P=$(A POST /api/safety/profiles '{"name":"Isolati"}' | jget "d['id']")
A POST "/api/safety/profiles/$P/members" "{\"user_id\":\"$W\"}" >/dev/null
A PUT "/api/safety/profiles/$P" '{"name":"Isolati","immobility_enabled":true,"immobility_after_s":60,"immobility_prewarn_s":45,"immobility_min_move_m":20,"immobility_shift_only":false}' >/dev/null
call W "$SLUG" POST /api/worker/position '{"lat":45.1,"lon":9.1}' >/dev/null
N0=$(wc -l < "$PUSHLOG")
for i in $(seq 1 40); do sleep 1; [ "$(wc -l < "$PUSHLOG")" -gt "$N0" ] && break; done
L=$(tail -1 "$PUSHLOG")
echo "$L" | jget "__import__('json').loads(d['payload'])['k']=='stai_bene' and d['vapid_error'] is None" | grep -q True \
  && ok "preavviso di immobilità: push «stai_bene» (solo codice e secondi, nessun dato personale)" || no "push preavviso" "$L"
echo "$L" | jget "set(__import__('json').loads(d['payload']).keys())=={'k','s'}" | grep -q True && ok "contenuto minimo: solo {k,s}" || no "payload minimo" "$L"
A POST /api/settings/params '{"key":"sicurezza.push_stai_bene","value":0}' >/dev/null
call W "$SLUG" GET /api/push/vapid | jget "d['enabled']" | grep -q False && ok "parametro azienda spento: push non offerta" || no "param push" "-"
A POST /api/settings/params '{"key":"sicurezza.push_stai_bene","value":1}' >/dev/null
sqlx "UPDATE app.protection_profiles SET immobility_enabled=false WHERE id='$P' AND tenant_id='$TID'" >/dev/null

echo "== SL-04: nuova pressione SOS dopo la presa in carico =="
A POST /api/settings/params '{"key":"sicurezza.sos_unione_s","value":5}' >/dev/null
C1="badge-$R-sos"
ingest sos "$C1" >/dev/null; ingest sos "$C1" >/dev/null
[ "$(nopen "$C1")" = "1" ] && ok "due pressioni ravvicinate: un solo allarme" || no "unione" "$(nopen "$C1")"
I1=$(q "SELECT id FROM app.incidents WHERE tenant_id='$TID' AND correlation='$C1'")
A POST "/api/incidents/$I1/ack" '{}' >/dev/null
ingest sos "$C1" >/dev/null
[ "$(nopen "$C1")" = "1" ] && ok "entro la finestra (5 s) anche dopo la presa in carico: unita" || no "finestra" "$(nopen "$C1")"
sleep 7
ingest sos "$C1" >/dev/null
[ "$(nopen "$C1")" = "2" ] && ok "dopo la presa in carico, fuori finestra: NUOVO allarme SOS" || no "nuovo sos" "$(nopen "$C1")"
I2=$(q "SELECT id FROM app.incidents WHERE tenant_id='$TID' AND correlation='$C1' AND id<>'$I1'")
[ "$(q "SELECT state FROM app.incidents WHERE id='$I2'")" = "aperto" ] && [ "$(q "SELECT count(*) FROM app.incident_timeline WHERE incident_id='$I1' AND kind='nuova_pressione' AND detail->>'nuovo_allarme'='$I2'")" = "1" ] \
  && ok "nuovo allarme aperto, collegato al precedente in cronologia" || no "collegamento" "-"
waitq "SELECT count(*)>0 FROM app.esc_delivery_log WHERE incident_id='$I2' AND to_value='$PH'" t 45 \
  && ok "il nuovo SOS riparte con l'escalation (SMS al reperibile)" || no "escalation nuovo sos" "-"
C2="sensor-$R"
ingest temperatura_critico "$C2" >/dev/null
I3=$(q "SELECT id FROM app.incidents WHERE tenant_id='$TID' AND correlation='$C2'")
A POST "/api/incidents/$I3/ack" '{}' >/dev/null; sleep 6; ingest temperatura_critico "$C2" >/dev/null
[ "$(nopen "$C2")" = "1" ] && ok "regola di un sensore: resta unita all'allarme aperto (IO-21 invariato)" || no "sensore" "$(nopen "$C2")"

echo "== ES-06: «CHIUDI» via SMS =="
curl -sN -b "$J/A" -H "x-tenant-slug: $SLUG" "$BASE/api/stream" > "$J/sse.txt" & SSEPID=$!
sleep 1
M=$(sms "$PH" "CHIUDI ${I2:0:8}")
[ "$(q "SELECT state FROM app.incidents WHERE id='$I2'")" = "preso_in_carico" ] && echo "$M" | grep -q "non chiuso" \
  && ok "SOS + «CHIUDI»: solo presa in carico, la risposta lo dice («non chiuso»)" || no "chiudi sos" "$(q "SELECT state FROM app.incidents WHERE id='$I2'") $M"
[ "$(q "SELECT detail->>'user_id' FROM app.incident_timeline WHERE incident_id='$I2' AND kind='esc_ack_inbound'")" = "$RID" ] \
  && [ "$(q "SELECT assigned_user FROM app.incidents WHERE id='$I2'")" = "$RID" ] && ok "autore registrato (persona dal numero) e assegnato" || no "autore" "-"
[ "$(q "SELECT count(*) FROM app.outbox WHERE tenant_id='$TID' AND kind='ack' AND payload->>'incident_id'='$I2'")" = "1" ] && ok "riga outbox della presa in carico" || no "outbox ack" "-"
sleep 1; grep -q "incident_ack" "$J/sse.txt" && grep -q "$I2" "$J/sse.txt" && ok "evento live in Centrale (incident_ack)" || no "sse" "$(head -c 300 "$J/sse.txt")"
I4=$(sqlx "INSERT INTO app.incidents(tenant_id,etype,state,priority,correlation,opened_at,forced_group_id) VALUES('$TID','device_offline','aperto',2,'po-$R-off',now(),'$G') RETURNING id" | head -1 | tr -d '[:space:]')
sqlx "INSERT INTO app.esc_delivery_log(tenant_id,incident_id,step,channel,to_value,attempt,state) VALUES('$TID','$I4',0,'sms','$PH',0,'sent')" >/dev/null
sms "$PH" "CHIUDI ${I4:0:8}" >/dev/null
[ "$(q "SELECT state FROM app.incidents WHERE id='$I4'")" = "chiuso" ] && q "SELECT outcome FROM app.incidents WHERE id='$I4'" | grep -q "chiusoviaSMSdaRitaReperibile" \
  && ok "allarme non salva-vita: chiuso con esito «chiuso via SMS da Rita Reperibile (SMS)»" || no "chiudi non ls" "$(q "SELECT state||outcome FROM app.incidents WHERE id='$I4'")"
[ "$(q "SELECT count(*) FROM app.outbox WHERE tenant_id='$TID' AND kind='close' AND payload->>'incident_id'='$I4'")" = "1" ] && grep -q "incident_closed" "$J/sse.txt" \
  && ok "riga outbox di chiusura + evento live incident_closed" || no "close outbox/sse" "-"
kill $SSEPID 2>/dev/null; SSEPID=""

echo "== ES-13: tasto 9 nella chiamata =="
T=$(voice "$PH" 9)
echo "$T" | grep -q "premi di nuovo 9" && [ "$(q "SELECT count(*) FROM app.contact_optout_voice WHERE value='$PH'")" = "0" ] \
  && ok "primo 9: nessun effetto, chiede la conferma" || no "primo 9" "$T"
T=$(voice "$PH" 5 "?step=conferma9")
[ "$(q "SELECT count(*) FROM app.contact_optout_voice WHERE value='$PH'")" = "0" ] && ok "conferma mancata: chiamate ancora attive" || no "conferma mancata" "$T"
T=$(voice "$PH" 9 "?step=conferma9")
[ "$(q "SELECT count(*) FROM app.contact_optout_voice WHERE value='$PH'")" = "1" ] && [ "$(q "SELECT count(*) FROM app.contact_optout WHERE value='$PH'")" = "0" ] \
  && ok "9 confermato: solo le CHIAMATE disattivate, gli SMS no" || no "conferma 9" "$T"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='contact_voice_optout' AND detail->>'user_id'='$RID'")" = "1" ] && ok "avviso all'amministratore registrato (registro attività dell'azienda)" || no "audit voce" "-"
I5=$(sqlx "INSERT INTO app.incidents(tenant_id,etype,state,priority,correlation,opened_at,forced_group_id) VALUES('$TID','sos','aperto',3,'po-$R-v',now(),'$G') RETURNING id" | head -1 | tr -d '[:space:]')
A POST /api/escalation/delivery/run '{}' >/dev/null
[ "$(q "SELECT count(*) FROM app.esc_delivery_log WHERE incident_id='$I5' AND channel='sms' AND to_value='$PH'")" = "1" ] && ok "dopo l'opt-out vocale l'SMS d'allarme arriva ancora" || no "sms dopo 9" "-"
A GET /api/oncall-contacts | jget "[m for m in d['members'] if m['user_id']=='$RID'][0]['voice_off']" | grep -q True && ok "Recapiti: «chiamate disattivate dalla persona» visibile all'admin" || no "ui voice_off" "-"
sqlx "UPDATE app.incidents SET state='chiuso',closed_at=now(),outcome='test' WHERE id IN ('$I5') AND tenant_id='$TID'" >/dev/null

echo "== ES-11: STOP annullabile solo dalla persona =="
login B "$SLUG2" "a@$SLUG2.test" DirectPass9 >/dev/null
RB=$(call B "$SLUG2" POST /api/users "{\"email\":\"rep@$SLUG2.test\",\"role\":\"reperibile\",\"password\":\"RepPass99\"}" | jget "d['id']")
call B "$SLUG2" POST "/api/users/$RB" "{\"phone\":\"$PH\"}" >/dev/null
sms "$PH" "STOP" >/dev/null
[ "$(q "SELECT count(*) FROM app.contact_optout WHERE value='$PH'")" = "1" ] && ok "STOP della persona registrato" || no "stop" "-"
T=$(A POST "/api/oncall-contacts/$RID/reverify" '{}')
echo "$T" | jget "d['ok']" | grep -q True && [ "$(q "SELECT count(*) FROM app.contact_optout WHERE value='$PH'")" = "1" ] \
  && ok "«Chiedi riverifica»: richiesta inviata, lo STOP resta" || no "riverifica" "$T"
T=$(A POST "/api/oncall-contacts/$RID/reactivate" '{}')
[ "$(q "SELECT count(*) FROM app.contact_optout WHERE value='$PH'")" = "1" ] && ok "anche il vecchio «Riabilita» non toglie più lo STOP" || no "vecchio riabilita" "$T"
[ "$(q "SELECT optout_reverify_requested_at IS NOT NULL FROM app.users WHERE id='$RID' AND tenant_id='$TID'")" = "t" ] \
  && [ "$(q "SELECT (phone_opt_out_at IS NOT NULL)::text||COALESCE(optout_reverify_requested_at::text,'null') FROM app.users WHERE id='$RB' AND tenant_id='$TID2'")" = "truenull" ] \
  && ok "toccata solo la riga della propria azienda (l'altra azienda resta in opt-out, senza richieste)" || no "altro tenant" "-"
login P "$SLUG" "rep@$SLUG.test" RepPass99 app >/dev/null
call P "$SLUG" GET /api/my/contact-reactivate | jget "d['sms_off'] and d['voice_off']" | grep -q True && ok "app della persona: vede gli avvisi disattivati" || no "stato persona" "-"
T=$(call P "$SLUG" POST /api/my/contact-reactivate '{}')
echo "$T" | jget "d['channel']" | grep -q sms && ok "codice inviato alla persona" || no "codice" "$T"
C=$(code P "$SLUG" POST /api/my/contact-reactivate/confirm '{"code":"000000"}')
[ "$C" = "400" ] && [ "$(q "SELECT count(*) FROM app.contact_optout WHERE value='$PH'")" = "1" ] && ok "codice sbagliato: lo STOP resta" || no "codice errato" "$C"
CODE=$(q "SELECT optout_reactivate_code FROM app.users WHERE id='$RID' AND tenant_id='$TID'")
C=$(code P "$SLUG" POST /api/my/contact-reactivate/confirm "{\"code\":\"$CODE\"}")
[ "$C" = "200" ] && [ "$(q "SELECT count(*) FROM app.contact_optout WHERE value='$PH'")" = "0" ] && [ "$(q "SELECT count(*) FROM app.contact_optout_voice WHERE value='$PH'")" = "0" ] \
  && ok "la persona conferma il codice: avvisi (SMS e chiamate) riattivati" || no "conferma persona" "$C"

echo "== SL-11 / ES-12: azienda sospesa, sicurezza attiva =="
login C "$SLUG" "w@$SLUG.test" WorkPass9 >/dev/null   # sessione console del lavoratore (senza Centrale)
I6=$(sqlx "INSERT INTO app.incidents(tenant_id,etype,state,priority,correlation,opened_at,forced_group_id) VALUES('$TID','man_down','aperto',3,'po-$R-pre',now(),'$G') RETURNING id" | head -1 | tr -d '[:space:]')
IMP=$(SA "$BASE/api/superadmin/tenants/$TID/suspension-impact")
echo "$IMP" | jget "d['life_safety_open']>=1 and 'restano attivi' in d['note']" | grep -q True && ok "superadmin: impatto della sospensione (allarmi salva-vita aperti, sicurezza resta attiva)" || no "impatto" "$IMP"
SA -o /dev/null -X POST "$BASE/api/superadmin/tenants/$TID/status" -d '{"status":"sospeso"}'
[ "$(q "SELECT status FROM app.tenants WHERE id='$TID'")" = "sospeso" ] && ok "azienda sospesa" || no "sospesa" "-"
waitq "SELECT count(*)>0 FROM app.esc_delivery_log WHERE incident_id='$I6' AND to_value='$PH'" t 50 \
  && ok "allarme salva-vita aperto prima della sospensione: escalation continua (SMS)" || no "escalation pre" "-"
C=$(code C "$SLUG" GET /api/me); [ "$C" = "401" ] && ok "sessione console senza Centrale chiusa" || no "sessione console" "$C"
C=$(login X "$SLUG" "w@$SLUG.test" WorkPass9); [ "$C" = "403" ] && ok "login console di chi non gestisce allarmi: bloccato" || no "login console" "$C"
C=$(code A "$SLUG" GET /api/users); B=$(A GET /api/users)
[ "$C" = "403" ] && echo "$B" | jget "d['tenant_suspended']" | grep -q True && ok "console dell'amministratore: funzioni non salva-vita bloccate («azienda sospesa»)" || no "console bloccata" "$C $B"
A GET /api/me | jget "d['tenant_suspended']" | grep -q True && ok "/me segnala la sospensione (banner)" || no "me" "-"
A GET /api/incidents | jget "all(i['etype'] in ('sos','man_down','immobilita','mancato_checkin','perdita_contatto') for i in d) and any(i['id']=='$I6' for i in d)" | grep -q True \
  && ok "Centrale: solo allarmi salva-vita, ancora gestibili" || no "centrale" "-"
C=$(code W "$SLUG" POST /api/sos '{"client_key":"po-'$R'-s"}'); [ "$C" = "200" ] && ok "app del lavoratore: SOS accettato" || no "sos app" "$C"
ISOS=$(q "SELECT id FROM app.incidents WHERE tenant_id='$TID' AND etype='sos' AND worker_user_id='$W' ORDER BY opened_at DESC LIMIT 1")
waitq "SELECT count(*)>0 FROM app.esc_delivery_log WHERE incident_id='$ISOS' AND to_value='$PH'" t 50 && ok "SOS da sospesa: escalation ai reperibili" || no "esc sos sospeso" "-"
T=$(ingest man_down "badge-$R-md"); echo "$T" | jget "d.get('incident_id') is not None" | grep -q True && ok "badge: uomo a terra ricevuto" || no "ingest ls" "$T"
T=$(ingest device_alarm "badge-$R-x"); echo "$T" | jget "d.get('ignored')" | grep -q True && ok "badge: evento non salva-vita ignorato" || no "ingest non ls" "$T"
C=$(code W "$SLUG" POST /api/checkins '{"minutes":30}'); [ "$C" = "200" ] && ok "app: check-in avviato" || no "checkin" "$C"
sqlx "UPDATE app.checkins SET due_at=now()-interval '1 minute' WHERE tenant_id='$TID' AND user_id='$W' AND state='attivo'" >/dev/null
waitq "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND etype='mancato_checkin'" 1 20 && ok "check-in scaduto da sospesa: allarme «check-in mancato»" || no "checkin scaduto" "-"
C=$(code A "$SLUG" POST "/api/incidents/$I6/close" '{"outcome":"soccorso arrivato"}'); [ "$C" = "200" ] && ok "Centrale da sospesa: chiusura con esito" || no "chiusura" "$C"
SA -o /dev/null -X POST "$BASE/api/superadmin/tenants/$TID/status" -d '{"status":"attivo"}'

echo
echo "po-safety: $PASS passed, $FAIL failed"
[ "$FAIL" = "0" ]
