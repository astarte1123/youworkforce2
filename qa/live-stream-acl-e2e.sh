#!/usr/bin/env bash
# Audit 30/11/2026 (SL-08, AC-01, UI-03, UI-02): chi riceve il flusso live /api/stream.
#  - il lavoratore: 403 (prima riceveva le posizioni GPS di tutti i colleghi)
#  - il reperibile (gestisce gli allarmi): riceve gli allarmi, NON le posizioni
#  - l'operatore ristretto a una sede: riceve gli allarmi della sua sede e quelli senza sede (SL-6),
#    non quelli delle altre sedi
#  - l'amministratore: riceve tutto, posizioni comprese; ogni 15 s un keep-alive
# Tenant usa-e-getta sul core reale.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="lv$R"
TID=$(curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$SLUG\",\"name\":\"Live $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"gps\"]}" | py "d.get('id','')")
trap 'kill $(jobs -p) 2>/dev/null; curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"${4:+,\"client\":\"$4\"}}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
login A "a@$SLUG.test" DirectPass9
mk(){ call A POST /api/users "{\"email\":\"$1@$SLUG.test\",\"role\":\"$2\",\"password\":\"Pass$R!x\"}" | py "d['id']"; }
W=$(mk w lavoratore); RP=$(mk rep reperibile); OP=$(mk op operatore)
SA=$(call A POST /api/sites '{"name":"Sede A"}' | py "d['id']"); SB=$(call A POST /api/sites '{"name":"Sede B"}' | py "d['id']")
call A POST "/api/users/$OP/sites" "{\"site_ids\":[\"$SA\"]}" >/dev/null
login W "w@$SLUG.test" "Pass$R!x" app; login RP "rep@$SLUG.test" "Pass$R!x"; login OP "op@$SLUG.test" "Pass$R!x"
TOK=$(call A POST /api/ingest-tokens '{"source":"gps"}' | py "d['token']")

C=$(curl -s -o /dev/null -w "%{http_code}" --max-time 3 -b "$J/W" -H "x-tenant-slug: $SLUG" "$BASE/api/stream")
[ "$C" = "403" ] && ok "lavoratore: flusso live negato (403)" || no "lavoratore" "$C"

# ascolto in parallelo per amministratore, reperibile, operatore di Sede A
for who in A RP OP; do curl -s -N --max-time 22 -b "$J/$who" -H "x-tenant-slug: $SLUG" "$BASE/api/stream" > "$J/s_$who.txt" & done
sleep 2
call W POST /api/worker/position '{"lat":45.46,"lon":9.19,"accuracy":5}' >/dev/null
ev(){ curl -s -o /dev/null -X POST "$BASE/api/events" -H 'content-type: application/json' -H "x-ingest-token: $TOK" -d "$1"; }
ev "{\"etype\":\"sos\",\"source_event\":\"a-$R\",\"idem_key\":\"a-$R\",\"correlation\":\"lvA-$R\",\"site_name\":\"Sede A\"}"
ev "{\"etype\":\"sos\",\"source_event\":\"b-$R\",\"idem_key\":\"b-$R\",\"correlation\":\"lvB-$R\",\"site_name\":\"Sede B\"}"
ev "{\"etype\":\"sos\",\"source_event\":\"n-$R\",\"idem_key\":\"n-$R\",\"correlation\":\"lvN-$R\"}"
wait
has(){ grep -c "$2" "$J/s_$1.txt"; }
[ "$(has A device_position)" -ge 1 ] && [ "$(has A lvA-$R)" -ge 1 ] && [ "$(has A lvB-$R)" -ge 1 ] && ok "amministratore: posizioni e tutti gli allarmi" || no "admin" "$(cat "$J/s_A.txt" | head -c 300)"
[ "$(has RP device_position)" = "0" ] && [ "$(has RP lvA-$R)" -ge 1 ] && ok "reperibile: riceve gli allarmi, non le posizioni dei colleghi" || no "reperibile" "$(head -c 300 "$J/s_RP.txt")"
[ "$(has OP lvA-$R)" -ge 1 ] && [ "$(has OP lvN-$R)" -ge 1 ] && [ "$(has OP lvB-$R)" = "0" ] && ok "operatore di Sede A: allarmi di Sede A e senza sede, non di Sede B" || no "operatore sede" "$(grep -o 'lv[ABN]-[0-9]*' "$J/s_OP.txt" | tr '\n' ' ')"
grep -q "^:" "$J/s_A.txt" && ok "keep-alive presente sul flusso" || no "keep-alive" "-"

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
