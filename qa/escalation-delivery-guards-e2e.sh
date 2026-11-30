#!/usr/bin/env bash
# Audit 30/11/2026, lotto A2: la consegna degli allarmi non si perde in silenzio.
#  ES-01  reperibile senza telefono o in opt-out: la rete di ultima istanza parte SUBITO
#  ES-02  tasto 1 nella chiamata d'allarme (in USCITA: reperibile in «To»): prende davvero in carico;
#         a numero sconosciuto non dice «preso in carico»; tasto 9 mette in opt-out il reperibile
#  ES-05  a sequenza finita un avviso personale ritardato parte lo stesso   (orologio di test)
#  ES-04  una destinazione che non risponde non blocca l'escalation          (YW_ESC_SINK_URL muto)
# Le consegne vanno al sink di prova o in modalità simulata: nessun recapito reale (.test, +3900000…).
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | head -1 | tr -d '[:space:]'; }
sqlx(){ docker exec -i ywdb psql -U postgres -d youworkforce -v ON_ERROR_STOP=1 -tAc "$1"; }
TC=0; [ "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d '{"seconds":0}')" = "200" ] && TC=1
ADV(){ curl -s -o /dev/null -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d "{\"seconds\":$1}"; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d '{"email":"admin@loneworker.eu","password":"admin"}'
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="ed$R"
TID=$(curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$SLUG\",\"name\":\"ED $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"plan\":\"sicurezza\"}" \
  | python -c "import sys,json;print(json.load(sys.stdin).get('id',''))")
trap 'docker exec -i ywdb psql -U postgres -d youworkforce -qc "DELETE FROM app.contact_optout WHERE value LIKE '"'"'+39000000%'"'"'" >/dev/null; curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
curl -s -o /dev/null -c "$J/a" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"a@$SLUG.test\",\"password\":\"DirectPass9\"}"
AC=$(awk '$6=="yw_csrf"{print $7}' "$J/a" | tail -1)
A(){ curl -s -b "$J/a" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $AC" -H 'content-type: application/json' "$@"; }
RUN(){ A -X POST "$BASE/api/escalation/delivery/run" -d '{}' >/dev/null; }
P0=0
uid(){ A -X POST "$BASE/api/users" -d "{\"email\":\"$1@$SLUG.test\",\"role\":\"reperibile\",\"password\":\"RepPass99\"}" | python -c "import sys,json;print(json.load(sys.stdin)['id'])"; }
group(){ local g; g=$(A -X POST "$BASE/api/groups" -d "{\"name\":\"$1\"}" | python -c "import sys,json;print(json.load(sys.stdin)['id'])")
  A -X POST "$BASE/api/groups/$g/members" -d "{\"user_id\":\"$2\",\"position\":1}" >/dev/null; echo "$g"; }
newinc(){ sqlx "INSERT INTO app.incidents(tenant_id,etype,state,priority,correlation,opened_at,forced_group_id) VALUES('$TID','sos','aperto',3,'ed-$R-$1',now(),'$2') RETURNING id" | head -1 | tr -d '[:space:]'; }
reason(){ q "SELECT reason FROM app.esc_fallback_state WHERE incident_id='$1'"; }
A -X PUT "$BASE/api/escalation/fallback" -d '{"mode":"parallelo","contacts":[{"channel":"email","value":"capoturno@'$SLUG'.test"}]}' >/dev/null

if [ -z "${SILENT_SINK:-}" ]; then   # con la destinazione muta ogni invio fallisce: solo ES-04
echo "== ES-01: reperibile irraggiungibile =="
U1=$(uid senzatel); G1=$(group "Senza telefono" "$U1")
I1=$(newinc a "$G1"); RUN
[ "$(reason "$I1")" = "irraggiungibili" ] && ok "reperibile senza telefono: rete di ultima istanza avviata subito" || no "senza telefono" "$(reason "$I1")"
[ "$(q "SELECT count(*) FROM app.incident_timeline WHERE incident_id='$I1' AND kind='esc_nessun_destinatario' AND detail->>'motivo' LIKE '%recapito utilizzabile%'")" = "1" ] \
  && ok "cronologia: «nessun reperibile ha un recapito utilizzabile»" || no "cronologia" "-"
[ "$(q "SELECT count(*) FROM app.esc_delivery_log WHERE incident_id='$I1' AND step=-1")" -ge 1 ] && ok "contatto della rete avvisato" || no "rete avvisata" "-"
U2=$(uid optout); A -X POST "$BASE/api/users/$U2" -d '{"phone":"+390000001'"${R:0:3}"'"}' >/dev/null
G2=$(group "Opt-out" "$U2")
# STOP mandato dalla persona (tasto 9 in una chiamata in uscita: il reperibile è «To»)
curl -s -o /dev/null -X POST "$BASE/api/ingress/twilio/voice" -H 'content-type: application/x-www-form-urlencoded' \
  --data-urlencode "Direction=outbound-api" --data-urlencode "From=+390000000000" --data-urlencode "To=+390000001${R:0:3}" --data-urlencode "Digits=9"
I2=$(newinc b "$G2"); RUN
[ "$(reason "$I2")" = "irraggiungibili" ] && ok "reperibile in opt-out (tasto 9 sul suo numero): rete avviata subito" || no "opt-out" "$(reason "$I2")"
U3=$(uid conTel); A -X POST "$BASE/api/users/$U3" -d '{"phone":"+390000002'"${R:0:3}"'"}' >/dev/null
G3=$(group "Raggiungibile" "$U3")
I3=$(newinc c "$G3"); RUN
[ "$(reason "$I3")" = "" ] && ok "reperibile raggiungibile: nessuna rete di ultima istanza" || no "falso allarme rete" "$(reason "$I3")"

echo "== ES-02: tasto 1 nella chiamata d'allarme =="
P3="+390000002${R:0:3}"
sqlx "INSERT INTO app.esc_delivery_log(tenant_id,incident_id,step,channel,to_value,attempt,state) VALUES('$TID','$I3',0,'voice','$P3',0,'sent')" >/dev/null
voice(){ curl -s -X POST "$BASE/api/ingress/twilio/voice" -H 'content-type: application/x-www-form-urlencoded' \
  --data-urlencode "Direction=outbound-api" --data-urlencode "From=+390000000000" --data-urlencode "To=$1" --data-urlencode "Digits=1"; }
T=$(voice "+390000009999")
echo "$T" | grep -q "Nessun allarme aperto" && ! echo "$T" | grep -q "Preso in carico" && ok "numero senza allarmi: NON dice «preso in carico»" || no "falsa conferma" "$T"
T=$(voice "$P3")
echo "$T" | grep -q "Preso in carico" && [ "$(q "SELECT state FROM app.incidents WHERE id='$I3'")" = "preso_in_carico" ] \
  && ok "tasto 1 del reperibile (To): allarme davvero preso in carico" || no "presa in carico" "$T $(q "SELECT state FROM app.incidents WHERE id='$I3'")"
[ "$(q "SELECT count(*) FROM app.contact_optout WHERE value='+390000000000'")" != "1" ] && ok "il nostro numero (From) non è finito in opt-out" || no "opt-out sbagliato" "-"

echo "== ES-08: fuso dei turni di reperibilità =="
C=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/a" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $AC" -H 'content-type: application/json' -X POST "$BASE/api/groups/$G3/oncall" -d '{"mode":"tutti","tz":"Europa/Milano"}')
[ "$C" = "400" ] && ok "fuso inesistente: rifiutato (prima diventava UTC in silenzio)" || no "tz invalido" "$C"
A -X POST "$BASE/api/groups/$G3/oncall" -d '{"mode":"tutti","tz":"America/New_York"}' >/dev/null
A -X POST "$BASE/api/groups/$G3/oncall" -d '{"mode":"tutti"}' >/dev/null
[ "$(q "SELECT oncall_tz FROM app.alarm_groups WHERE id='$G3'")" = "America/New_York" ] && ok "salvare senza fuso non lo rimette a Europe/Rome" || no "tz sovrascritto" "$(q "SELECT oncall_tz FROM app.alarm_groups WHERE id='$G3'")"

echo "== ES-14: recapiti e codici di verifica =="
C=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/a" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $AC" -H 'content-type: application/json' -X POST "$BASE/api/oncall-contacts/$U3/methods" -d '{"kind":"sms","value":"3331234567"}')
[ "$C" = "400" ] && ok "recapito SMS senza prefisso internazionale: rifiutato" || no "e164" "$C"
CM=$(A -X POST "$BASE/api/oncall-contacts/$U3/methods" -d '{"kind":"sms","value":"+390000007'"${R:0:3}"'"}' | python -c "import sys,json;print(json.load(sys.stdin)['id'])")
A -X POST "$BASE/api/oncall-contacts/methods/$CM/verify" -d '{}' >/dev/null
for i in 1 2 3 4; do A -X POST "$BASE/api/oncall-contacts/methods/$CM/code" -d '{"code":"000000"}' >/dev/null; done
T=$(A -X POST "$BASE/api/oncall-contacts/methods/$CM/code" -d '{"code":"000000"}')
echo "$T" | grep -q "troppi tentativi" && [ "$(q "SELECT verify_code IS NULL FROM app.user_contact_methods WHERE id='$CM'")" = "t" ]   && ok "quinto codice sbagliato: codice annullato (prima tentativi illimitati)" || no "otp" "$T"

echo "== ES-16: togliere un membro non cambia il reperibile =="
GR=$(A -X POST "$BASE/api/groups" -d '{"name":"Rotazione"}' | python -c "import sys,json;print(json.load(sys.stdin)['id'])")
for u in $U1 $U2 $U3; do A -X POST "$BASE/api/groups/$GR/members" -d "{\"user_id\":\"$u\",\"position\":$((++P0))}" >/dev/null; done
sqlx "INSERT INTO app.esc_rotation_state(tenant_id,group_id,position,shift_start,seeded_from) VALUES('$TID','$GR',2,now(),'native')" >/dev/null
A -X DELETE "$BASE/api/groups/$GR/members/$U1" >/dev/null
[ "$(q "SELECT position FROM app.esc_rotation_state WHERE group_id='$GR'")" = "1" ] && ok "tolto il primo: l'indice scende a 1 e il reperibile resta il terzo membro" || no "rotazione" "$(q "SELECT position FROM app.esc_rotation_state WHERE group_id='$GR'")"

if [ "$TC" = "1" ]; then
  echo "== ES-05: avviso personale ritardato dopo la fine della sequenza (orologio di test) =="
  U4=$(uid ritardo); A -X POST "$BASE/api/users/$U4" -d '{"phone":"+390000003'"${R:0:3}"'"}' >/dev/null
  CM=$(sqlx "INSERT INTO app.user_contact_methods(tenant_id,user_id,kind,value) VALUES('$TID','$U4','sms','+390000004${R:0:3}') RETURNING id" | head -1 | tr -d '[:space:]')
  sqlx "INSERT INTO app.user_notif_rules(tenant_id,user_id,cm_id,delay_min) VALUES('$TID','$U4','$CM',10)" >/dev/null
  G4=$(group "Ritardo" "$U4"); I4=$(newinc d "$G4"); RUN
  ADV 300; RUN; ADV 120; RUN
  ST=$(q "SELECT status FROM app.esc_alert_state WHERE incident_id='$I4'")
  ADV 300; RUN
  N=$(q "SELECT count(*) FROM app.esc_delivery_log WHERE incident_id='$I4' AND to_value='+390000004${R:0:3}'")
  [ "$N" = "1" ] && ok "avviso personale a 10 minuti consegnato anche a sequenza finita (stato prima: $ST)" || no "ritardo perso" "n=$N stato=$ST"
else echo "SKIP  ES-05: core senza TEST_CLOCK=1"; fi

fi

if [ -n "${SILENT_SINK:-}" ]; then
  echo "== ES-04: destinazione che non risponde =="
  U5=$(uid lento); A -X POST "$BASE/api/users/$U5" -d '{"phone":"+390000005'"${R:0:3}"'"}' >/dev/null
  G5=$(group "Lento" "$U5"); newinc e "$G5" >/dev/null
  T0=$(date +%s); RUN; T1=$(date +%s)
  [ $((T1-T0)) -le 20 ] && ok "escalation con destinazione muta: finisce in $((T1-T0)) s (timeout di consegna 8 s), non resta bloccata" || no "bloccata" "$((T1-T0)) s"
else echo "SKIP  ES-04: serve SILENT_SINK=1 con YW_ESC_SINK_URL che non risponde"; fi

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
