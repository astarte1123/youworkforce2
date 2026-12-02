#!/usr/bin/env bash
# UX fase 0 (01/12/2026): dopo l'SOS l'app del lavoratore mostra «ricevuto → preso in carico da … → chiuso».
#  - GET /api/worker/sos/:id restituisce lo stato del PROPRIO SOS (aperto, poi preso in carico con nome e ora)
#  - un altro lavoratore dello stesso tenant NON vede l'SOS altrui (404)
#  - un utente di un ALTRO tenant non lo vede (404): isolamento allarmi per tenant
#  - senza nome in anagrafica si mostra il nome ricavato dall'email, mai l'indirizzo grezzo
# Tenant usa-e-getta (eliminati a fine suite).
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' \
  -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="sst$R"; SLUG2="ssx$R"
mk(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$1\",\"name\":\"Sos $1\",\"admin_email\":\"a@$1.test\",\"admin_password\":\"DirectPass9\",\"plan\":\"sicurezza\"}" \
  | python -c "import sys,json;print(json.load(sys.stdin).get('id',''))"; }
TID=$(mk "$SLUG"); TID2=$(mk "$SLUG2")
del(){ curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$1" -d "{\"slug\":\"$2\"}"; }
trap 'del "$TID" "$SLUG"; del "$TID2" "$SLUG2"; rm -rf "$J"' EXIT
[ -n "$TID" ] && [ -n "$TID2" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $2" -d "{\"email\":\"$3\",\"password\":\"$4\"}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $2" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$3" "$BASE$4" ${5:+-d "$5"}; }
code(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -o /dev/null -w '%{http_code}' -b "$J/$1" -H "x-tenant-slug: $2" -H "x-csrf-token: $c" -X GET "$BASE$3"; }
jf(){ python -c "import sys,json;d=json.load(sys.stdin);print(d.get('$1'))"; }
login A "$SLUG" "a@$SLUG.test" DirectPass9
call A "$SLUG" POST /api/users "{\"email\":\"giulia.verdi@$SLUG.test\",\"role\":\"operatore\",\"password\":\"OperPass9\"}" >/dev/null
call A "$SLUG" POST /api/users "{\"email\":\"w@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"WorkPass9\"}" >/dev/null
call A "$SLUG" POST /api/users "{\"email\":\"w2@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"WorkPass9\"}" >/dev/null
login W "$SLUG" "w@$SLUG.test" WorkPass9; login W2 "$SLUG" "w2@$SLUG.test" WorkPass9; login O "$SLUG" "giulia.verdi@$SLUG.test" OperPass9
login X "$SLUG2" "a@$SLUG2.test" DirectPass9

echo "== SOS e stato visto dal lavoratore =="
IID=$(call W "$SLUG" POST /api/sos '{"client_key":"ux-fase0-e2e"}' | jf incident_id)
[ -n "$IID" ] && [ "$IID" != "None" ] && ok "SOS aperto ($IID)" || { no "SOS" "$IID"; exit 1; }
S=$(call W "$SLUG" GET "/api/worker/sos/$IID")
[ "$(echo "$S" | jf taken)" = "False" ] && [ "$(echo "$S" | jf state)" = "aperto" ] && ok "appena inviato: ricevuto, non ancora preso in carico" || no "stato iniziale" "$S"

echo "== isolamento =="
[ "$(code W2 "$SLUG" "/api/worker/sos/$IID")" = "404" ] && ok "un altro lavoratore non vede l'SOS altrui" || no "altro lavoratore" "$(code W2 "$SLUG" "/api/worker/sos/$IID")"
[ "$(code X "$SLUG2" "/api/worker/sos/$IID")" = "404" ] && ok "un altro tenant non vede l'SOS" || no "altro tenant" "$(code X "$SLUG2" "/api/worker/sos/$IID")"

echo "== presa in carico =="
call O "$SLUG" POST "/api/incidents/$IID/ack" >/dev/null
S=$(call W "$SLUG" GET "/api/worker/sos/$IID")
[ "$(echo "$S" | jf taken)" = "True" ] && ok "dopo la presa in carico: taken=true" || no "taken" "$S"
[ "$(echo "$S" | jf ack_by)" = "Giulia Verdi" ] && ok "chi ha preso in carico: «Giulia Verdi» (nome dall'email, non l'indirizzo)" || no "ack_by" "$S"
[ "$(echo "$S" | jf ack_at)" != "None" ] && ok "ora della presa in carico presente" || no "ack_at" "$S"

echo "== chiusura =="
call O "$SLUG" POST "/api/incidents/$IID/close" '{"outcome":"collaudo e2e"}' >/dev/null
S=$(call W "$SLUG" GET "/api/worker/sos/$IID")
[ "$(echo "$S" | jf closed)" = "True" ] && ok "dopo la chiusura: closed=true" || no "closed" "$S"

echo; echo "sos-status: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
