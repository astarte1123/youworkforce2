#!/usr/bin/env bash
# Audit 30/11/2026 (PL-03): l'elenco delle modifiche per l'ERP non perde nulla. 7 interventi
# modificati nello STESSO istante (come una proposta di pianificazione applicata in una transazione),
# letti a pagine da 2 con il cursore: tutti e 7, ognuno una volta sola.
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
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="ic$R"
TID=$(curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$SLUG\",\"name\":\"Cursor $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"interventi\"]}" | py "d.get('id','')")
trap 'curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT
curl -s -o /dev/null -c "$J/A" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"a@$SLUG.test\",\"password\":\"DirectPass9\"}"
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/A" | tail -1)
  curl -s -b "$J/A" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
for i in 1 2 3 4 5 6 7; do call POST /api/orders "{\"title\":\"Intervento $i\"}" >/dev/null; done
docker exec -i ywdb psql -U postgres -d youworkforce -qc "UPDATE app.work_orders SET updated_at=now() WHERE tenant_id='$TID'" >/dev/null
sleep 6   # PL-04 (audit 30/11/2026): l'elenco arriva fino a qualche secondo fa (ritardo di sicurezza, 5 s)
SINCE=$(python -c "import datetime as d;print((d.datetime.now(d.timezone.utc)-d.timedelta(hours=1)).strftime('%Y-%m-%dT%H:%M:%SZ'))")
P=$(call GET "/api/integration/changes?since=$SINCE&limit=2")
SEEN=$(echo "$P" | py "' '.join(o['id'] for o in d['orders'])"); N=0
while echo "$P" | py "d['more']" | grep -q True && [ $N -lt 10 ]; do
  CUR=$(echo "$P" | py "d['cursor']"); P=$(call GET "/api/integration/changes?cursor=$CUR&limit=2")
  SEEN="$SEEN $(echo "$P" | py "' '.join(o['id'] for o in d['orders'])")"; N=$((N+1)); done
TOT=$(echo $SEEN | tr ' ' '\n' | grep -c .); UNI=$(echo $SEEN | tr ' ' '\n' | grep . | sort -u | wc -l)
[ "$TOT" = "7" ] && [ "$UNI" = "7" ] && ok "7 modifiche nello stesso istante, pagine da 2: lette tutte, una volta sola ($((N+1)) pagine)" || no "cursore" "totale=$TOT distinte=$UNI"
C=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/A" -H "x-tenant-slug: $SLUG" "$BASE/api/integration/changes?cursor=rotto")
[ "$C" = "400" ] && ok "cursore non valido: 400" || no "cursore rotto" "$C"

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
