#!/usr/bin/env bash
# Fase P (29/11/2026), lotto allarmi: la priorità dell'incidente per TIPO di allarme si sceglie dalla
# pagina «Trigger di sicurezza» e ha EFFETTO sugli incidenti aperti da un dispositivo reale (ingest
# JSON) e dal timer del check-in. Pavimento: un salva-vita non scende mai sotto «media», né da UI né
# con un valore scritto a mano nel DB. Prima di questo lotto uomo a terra / immobilità / check-in
# mancato / perdita di contatto partivano fissi a «media», sotto l'SOS.
# Azienda di prova: acme. Lascia la configurazione come l'ha trovata.
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  (${2:-})"; FAIL=$((FAIL+1)); }
jv(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)" 2>/dev/null; }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1"; }
one(){ sql "$1" | head -1 | tr -d '[:space:]'; }
TMP=$(mktemp -d)
login(){ curl -s -c "$TMP/$2" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: acme" \
  -d "{\"email\":\"$1\",\"password\":\"demo\"}" | jv 'd.get("csrf","")'; }
call(){ curl -s -b "$TMP/$1" -H "x-tenant-slug: acme" -H "x-csrf-token: $2" -H 'content-type: application/json' "${@:3}"; }

TID=$(one "SELECT id FROM app.tenants WHERE slug='acme'")
PREV_CFG=$(sql "SELECT config FROM app.tenant_module_config WHERE tenant_id='$TID' AND module_code='loneworker' AND tool_code='sos_escalation'" | head -1)
CA=$(login admin@acme.loneworker.eu admin)

T=$(call admin "$CA" "$BASE/api/safety/triggers")
echo "$T" | jv '[x["etype"] for x in d["triggers"]]' | grep -q perdita_contatto \
  && ok "la pagina elenca anche «Perdita di contatto»" || no "perdita_contatto assente" "$T"
echo "$T" | jv '{x["etype"]:(x["priority"],x["priority_editable"]) for x in d["triggers"]}["man_down"]' | grep -q "(3, True)" \
  && ok "uomo a terra: predefinito «alta», modificabile" || no "default man_down" "$T"

base(){ echo "{\"sos_as\":\"sos\",\"stopped_as_immobilita\":false,\"sos_priority\":\"alta\",\"sos_repeat_seconds\":0,\"checkin_default_minutes\":30,\"checkin_max_minutes\":120,\"priorities\":$1}"; }
E=$(call admin "$CA" -X POST "$BASE/api/safety/triggers" -d "$(base '{"man_down":"bassa"}')")
echo "$E" | grep -q "salva-vita" && ok "«bassa» su uomo a terra rifiutata con spiegazione" || no "pavimento da UI" "$E"
E=$(call admin "$CA" -X POST "$BASE/api/safety/triggers" -d "$(base '{"jamming":"alta"}')")
echo "$E" | grep -q "non si imposta da qui" && ok "tipo non salva-vita rifiutato in parole" || no "tipo non ammesso" "$E"
CO=$(login operatore@acme.loneworker.eu op)
E=$(call op "$CO" -X POST "$BASE/api/safety/triggers" -d "$(base '{"man_down":"media"}')")
echo "$E" | grep -q '"ok":true' && no "operatore modifica le priorità" "$E" || ok "operatore: niente modifica delle priorità"

# dispositivo reale (ingest JSON con token del dispositivo)
R=$RANDOM$RANDOM; IMEI="36$R"; TOK="e2e-prio-$R"
DID=$(one "INSERT INTO app.devices(tenant_id,external_id,label,source) VALUES('$TID','$IMEI','Prio e2e $R','gps') RETURNING id")
sql "INSERT INTO app.ingest_tokens(token,token_hash,tenant_id,source,device_id) VALUES('$TOK',NULL,'$TID','gps','$DID')" >/dev/null
alarm(){ # alarm -> priorità dell'incidente aperto
  local n=$RANDOM$RANDOM
  curl -s -X POST "$BASE/api/ingress/gps" -H 'content-type: application/json' -H "X-Ingest-Token: $TOK" \
    -d "{\"device\":{\"uniqueId\":\"$IMEI\"},\"event\":{\"id\":$n,\"type\":\"alarm\",\"attributes\":{\"alarm\":\"$1\"}},\"position\":{\"latitude\":45.46,\"longitude\":9.19}}" >/dev/null
  sleep 1
  one "SELECT priority FROM app.incidents WHERE tenant_id='$TID' AND etype='$2' AND event_id IN (SELECT id FROM app.events WHERE device_id='$DID') ORDER BY opened_at DESC LIMIT 1"; }

P=$(alarm fallDown man_down); [ "$P" = "3" ] && ok "uomo a terra dal dispositivo: priorità alta (3) come l'SOS" || no "man_down predefinito" "$P"
P=$(alarm gpsAntennaCut jamming); [ "$P" = "2" ] && ok "disturbo GPS (non salva-vita): media (2)" || no "jamming" "$P"
call admin "$CA" -X POST "$BASE/api/safety/triggers" -d "$(base '{"man_down":"media"}')" | grep -q '"ok":true' \
  && ok "uomo a terra impostato a «media»" || no "salvataggio media" "-"
P=$(alarm fallDown man_down); [ "$P" = "2" ] && ok "effetto: il nuovo uomo a terra parte a media (2)" || no "effetto media" "$P"
echo "$(call admin "$CA" "$BASE/api/safety/triggers")" | jv '{x["etype"]:x["priority"] for x in d["triggers"]}["man_down"]' | grep -q 2 \
  && ok "la pagina mostra la scelta salvata" || no "rilettura" "-"
# valore scritto a mano nel DB: il pavimento tiene
sql "UPDATE app.tenant_module_config SET config=jsonb_set(config,'{priorities}','{\"immobilita\":\"bassa\"}') WHERE tenant_id='$TID' AND module_code='loneworker' AND tool_code='sos_escalation'" >/dev/null
P=$(alarm noMovement immobilita); [ "$P" = "2" ] && ok "immobilità «bassa» scritta a mano nel DB: resta media (2)" || no "pavimento DB" "$P"

# check-in mancato (timer del worker): usa la priorità scelta
call admin "$CA" -X POST "$BASE/api/safety/triggers" -d "$(base '{}')" >/dev/null
UIDM=$(one "SELECT id FROM app.users WHERE email='mario@acme.loneworker.eu'")
CK=$(one "INSERT INTO app.checkins(tenant_id,user_id,state,due_at) VALUES('$TID','$UIDM','attivo',now()-interval '1 minute') RETURNING id")
P=""; for i in $(seq 1 30); do P=$(one "SELECT i.priority FROM app.incidents i JOIN app.events e ON e.id=i.event_id WHERE i.tenant_id='$TID' AND e.idem_key='checkin-$CK'"); [ -n "$P" ] && break; sleep 2; done
[ "$P" = "3" ] && ok "check-in mancato: priorità alta (3), prima era fissa a 2" || no "mancato_checkin" "$P"

# pulizia: incidenti di prova chiusi, device e token rimossi, configurazione ripristinata
sql "UPDATE app.incidents SET state='chiuso', closed_at=now() WHERE tenant_id='$TID' AND (event_id IN (SELECT id FROM app.events WHERE device_id='$DID') OR event_id IN (SELECT id FROM app.events WHERE idem_key='checkin-$CK'))" >/dev/null
sql "DELETE FROM app.ingest_tokens WHERE token='$TOK'; DELETE FROM app.devices WHERE id='$DID'" >/dev/null 2>&1
if [ -n "$PREV_CFG" ]; then
  sql "UPDATE app.tenant_module_config SET config='$PREV_CFG'::jsonb WHERE tenant_id='$TID' AND module_code='loneworker' AND tool_code='sos_escalation'" >/dev/null
else
  sql "UPDATE app.tenant_module_config SET config=config-'priorities' WHERE tenant_id='$TID' AND module_code='loneworker' AND tool_code='sos_escalation'" >/dev/null
fi
rm -rf "$TMP"
echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ]
