#!/usr/bin/env bash
# IOT nativo — motore regole sensori parametrico (da YouWorkforce).
#  regola metrica+operatore+soglia -> etype; sfora -> incidente (catena allarmi); ok -> solo telemetria.
#  vale per l'ingest telemetria nativo (/ingress/telemetry) e IoT generico (/events, eleva l'etype).
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
sql(){ docker exec ywdb psql -U postgres -d youworkforce -tAc "$1"; }
TIDQ="(SELECT id FROM app.tenants WHERE slug='acme')"
cnt(){ sql "SELECT count(*) FROM app.incidents WHERE tenant_id=$TIDQ AND etype='sensore_critico'"; }

AD=$(mktemp); curl -s -o /dev/null -c "$AD" -X POST "$BASE/api/login" -H 'content-type: application/json' -H 'x-tenant-slug: acme' -d '{"email":"admin@acme.loneworker.eu","password":"demo"}'
AC=$(awk '$6=="yw_csrf"{print $7}' "$AD" | tail -1)
api(){ curl -s -b "$AD" -H 'x-tenant-slug: acme' -H "x-csrf-token: $AC" "$@"; }
TOK=$(sql "SELECT token FROM app.ingest_tokens WHERE tenant_id=$TIDQ AND source='iot' LIMIT 1")

# crea una regola di test univoca (metrica e2e_co)
RID=$(api -H 'content-type: application/json' -X POST "$BASE/api/sensor-rules" -d '{"metric":"e2e_co","op":">=","threshold":35,"etype":"sensore_critico","label":"E2E CO"}' | python -c 'import sys,json;print(json.load(sys.stdin).get("id",""))')
[ -n "$RID" ] && ok "regola creata (e2e_co >= 35 -> sensore_critico)" || no "regola non creata" "-"
# modifica regola (soglia 35 -> 50, etichetta) e verifica via GET
api -H 'content-type: application/json' -X POST "$BASE/api/sensor-rules/$RID" -d '{"metric":"e2e_co","op":">=","threshold":30,"etype":"sensore_critico","label":"E2E CO rev"}' >/dev/null
UPD=$(api "$BASE/api/sensor-rules" | python -c 'import sys,json;r=next((x for x in json.load(sys.stdin) if x["id"]=="'$RID'"),{});print(r.get("threshold"),r.get("label"))')
[ "$UPD" = "30.0 E2E CO rev" ] && ok "regola modificata (soglia 30, etichetta)" || no "update regola fallito" "$UPD"
# operatore senza soglia -> 400
api -H 'content-type: application/json' -X POST "$BASE/api/sensor-rules" -d '{"metric":"x","op":">=","etype":"sensore_critico"}' | grep -qi "soglia" && ok "operatore numerico senza soglia respinto" || no "validazione soglia assente" "-"
# etype non ammesso -> 400
api -H 'content-type: application/json' -X POST "$BASE/api/sensor-rules" -d '{"metric":"x","op":"is_true","etype":"pippo"}' | grep -qi "etype" && ok "etype non ammesso respinto" || no "validazione etype assente" "-"

# device nativo per l'ingest telemetria (external_id=e2e); idempotente
api -H 'content-type: application/json' -X POST "$BASE/api/devices" -d '{"external_id":"e2e","source":"iot","label":"E2E IoT"}' >/dev/null 2>&1 || true
# Ripetibilità (02/12/2026): le regole dei sensori uniscono le segnalazioni ripetute a un allarme ancora
# APERTO con la stessa chiave (dispositivo+metrica+regola, IO-21). Un allarme lasciato aperto da
# un'esecuzione precedente faceva fallire il conteggio «+1». Si chiudono prima e dopo, via API della Centrale.
openE2E(){ sql "SELECT id FROM app.incidents WHERE tenant_id=$TIDQ AND etype='sensore_critico' AND state<>'chiuso' AND correlation LIKE 'iot-%-e2e_co-sensore_critico'"; }
closeE2E(){ for I in $(openE2E); do api -H 'content-type: application/json' -X POST "$BASE/api/incidents/$I/close" -d '{"outcome":"chiuso dal test sensor-rules (pulizia)"}' >/dev/null; done; }
closeE2E
[ -z "$(openE2E)" ] && ok "pulizia: nessun allarme di prova e2e_co ancora aperto" || no "pulizia iniziale fallita" "$(openE2E | tr '\n' ' ')"
# IoT nativo: sfora -> incidente (ingress telemetria nativo, source 'iot')
B=$(cnt)
curl -s -X POST "$BASE/api/ingress/telemetry?token=$TOK&id=e2e" -H 'content-type: application/json' -d '{"values":{"e2e_co":40}}' >/dev/null
sleep 1; A=$(cnt)
[ "$A" -eq "$((B+1))" ] && ok "IoT: e2e_co=40 -> incidente sensore_critico" || no "telemetria sopra soglia non ha aperto incidente" "$B->$A"
# un secondo sforamento mentre l'allarme è aperto si UNISCE (nessun allarme nuovo, voce in cronologia)
B=$(cnt)
curl -s -X POST "$BASE/api/ingress/telemetry?token=$TOK&id=e2e" -H 'content-type: application/json' -d '{"values":{"e2e_co":42}}' >/dev/null
sleep 1; A=$(cnt); OPEN=$(openE2E | head -1)
DED=$([ -n "$OPEN" ] && sql "SELECT count(*) FROM app.incident_timeline WHERE tenant_id=$TIDQ AND incident_id='$OPEN' AND kind='dedup_suppressed'" || echo 0)
[ "$A" -eq "$B" ] && [ "${DED:-0}" -ge 1 ] && ok "IoT: secondo sforamento unito all'allarme aperto" || no "secondo sforamento non unito" "$B->$A, unite=$DED"
# IoT nativo: sotto soglia -> solo telemetria time-series, nessun incidente
B=$(cnt)
curl -s -X POST "$BASE/api/ingress/telemetry?token=$TOK&id=e2e" -H 'content-type: application/json' -d '{"values":{"e2e_co":5}}' >/dev/null
sleep 1; A=$(cnt)
[ "$A" -eq "$B" ] && ok "IoT: e2e_co=5 -> nessun incidente" || no "sotto soglia ha aperto incidente" "$B->$A"
# la lettura sotto soglia e' comunque persistita come telemetria time-series
TELE=$(sql "SELECT count(*) FROM app.device_telemetry WHERE tenant_id=$TIDQ AND key='e2e_co' AND num=5")
[ "${TELE:-0}" -ge 1 ] && ok "lettura sotto soglia persistita in device_telemetry" || no "telemetria non persistita" "$TELE"

# IoT generico: etype telemetria ma payload sfora -> elevato
IDEM="e2e-iot-$RANDOM"
curl -s -X POST "$BASE/api/events" -H "x-ingest-token: $TOK" -H 'content-type: application/json' -d "{\"source_event\":\"$IDEM\",\"etype\":\"telemetria\",\"payload\":{\"e2e_co\":99}}" >/dev/null
sleep 1
[ "$(sql "SELECT etype FROM app.events WHERE source_event='$IDEM'")" = "sensore_critico" ] && ok "IoT generico: payload sfora -> etype elevato a sensore_critico" || no "IoT generico non elevato" "-"

# cleanup: allarmi di prova chiusi (l'esecuzione successiva riparte da zero) e regola di test eliminata.
# Anche quello del passo «IoT generico» (chiave casuale): prima restava aperto a ogni esecuzione.
GEN=$(sql "SELECT i.id FROM app.incidents i JOIN app.events e ON e.id=i.event_id WHERE e.tenant_id=$TIDQ AND e.source_event='$IDEM' AND i.state<>'chiuso'")
for I in $GEN; do api -H 'content-type: application/json' -X POST "$BASE/api/incidents/$I/close" -d '{"outcome":"chiuso dal test sensor-rules (pulizia)"}' >/dev/null; done
[ -z "$(sql "SELECT i.id FROM app.incidents i JOIN app.events e ON e.id=i.event_id WHERE e.tenant_id=$TIDQ AND e.source_event='$IDEM' AND i.state<>'chiuso'")" ] && ok "fine: allarme del passo IoT generico chiuso" || no "allarme IoT generico rimasto aperto" "$IDEM"
closeE2E
[ -z "$(openE2E)" ] && ok "fine: allarme di prova chiuso" || no "allarme di prova rimasto aperto" "$(openE2E | tr '\n' ' ')"
api -X DELETE "$BASE/api/sensor-rules/$RID" >/dev/null
[ "$(sql "SELECT count(*) FROM app.sensor_rules WHERE id='$RID'")" = "0" ] && ok "regola eliminata" || no "delete regola fallito" "-"

echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ]
