#!/usr/bin/env bash
# Audit 30/11/2026 (IO-20, IO-21):
#  - la soglia di un blueprint vale per il dispositivo attivato, non per tutti i sensori dell'azienda
#  - campioni ripetuti sopra soglia dello stesso sensore = UN allarme (gli altri in cronologia)
# Tenant usa-e-getta (IoT + Lone Worker: la soglia apre anche l'allarme di sicurezza).
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | head -1 | tr -d '[:space:]'; }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="it$R"
TID=$(curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$SLUG\",\"name\":\"IoT $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"iot\",\"loneworker\"]}" | py "d.get('id','')")
trap 'curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
curl -s -o /dev/null -c "$J/A" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"a@$SLUG.test\",\"password\":\"DirectPass9\"}"
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/A" | tail -1)
  curl -s -b "$J/A" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
act(){ call POST /api/iot/activate "{\"blueprint\":\"$1\",\"external_id\":\"$2\",\"label\":\"$3\"}"; }
C=$(act cold-chain "CELLA-$R" "Cella frigo"); DC=$(echo "$C" | py "d['device_id']"); TC=$(echo "$C" | py "d['token']")
B=$(act air-quality "ARIA-$R" "Aria ufficio"); DB=$(echo "$B" | py "d['device_id']"); TB=$(echo "$B" | py "d['token']")
tele(){ curl -s -X POST "$BASE/api/ingress/telemetry?token=$1" -H 'content-type: application/json' -d "{\"values\":$2}"; }

echo "== IO-20: soglia del blueprint solo sul suo dispositivo =="
[ "$(q "SELECT scope_kind||':'||scope_ref FROM app.sensor_rules WHERE tenant_id='$TID' AND metric='temperature'")" = "device:$DC" ] \
  && ok "soglia «temperatura ≥ 8» creata per la cella frigo, non per tutta l'azienda" || no "ambito" "$(q "SELECT scope_kind FROM app.sensor_rules WHERE tenant_id='$TID' AND metric='temperature'")"
tele "$TB" '{"temperature":24,"co2":500}' >/dev/null
[ "$(q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID'")" = "0" ] && ok "24 °C in ufficio: nessun allarme (prima scattava la soglia della cella frigo)" || no "falso allarme" "$(q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID'")"

echo "== IO-21: campioni ripetuti = un allarme =="
for t in 10 11 12; do tele "$TC" "{\"temperature\":$t}" >/dev/null; done
[ "$(q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND etype='sensore_critico'")" = "1" ] \
  && ok "tre campioni sopra soglia: un solo allarme (prima tre, ciascuno con escalation)" || no "duplicati" "$(q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID'")"
[ "$(q "SELECT count(*) FROM app.incident_timeline t JOIN app.incidents i ON i.id=t.incident_id WHERE i.tenant_id='$TID' AND t.kind='dedup_suppressed'")" = "2" ] \
  && ok "gli altri due in cronologia come segnalazioni ripetute" || no "cronologia" "-"

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
