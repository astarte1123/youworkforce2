#!/usr/bin/env bash
# App dell'operaio M2 — segnalazioni dal campo (problema / lavoro extra) con foto, foto prima/dopo
# dell'intervento, permessi delle richieste. Spec: docs/superpowers/specs/2026-12-04-app-operaio-m2-design.md
# Tenant usa-e-getta (cancellato alla fine).
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sqlq(){ docker exec -i ywdb psql -U postgres -d youworkforce -qc "$1" >/dev/null; }
sqlv(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | tr -d '[:space:]'; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="fi$R"; SLUG2="fj$R"
mkt(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$1\",\"name\":\"Fi $1\",\"admin_email\":\"a@$1.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"interventi\"]}" | py "d.get('id','')"; }
TID=$(mkt $SLUG); TID2=$(mkt $SLUG2)
trap 'for t in $TID $TID2; do curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$t"; done; rm -rf "$J"' EXIT
[ -n "$TID" ] && [ -n "$TID2" ] || { echo "FAIL crea tenant"; exit 1; }
# login <cookie> <email> <password> [slug]
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: ${4:-$SLUG}" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; echo "${4:-$SLUG}" > "$J/$1.slug"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
# call <chi> <metodo> <percorso> [json]  -> corpo
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: $(cat "$J/$1.slug")" -H "x-csrf-token: $(csrf "$1")" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
# code <chi> <metodo> <percorso> [json]  -> codice HTTP
code(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $(cat "$J/$1.slug")" -H "x-csrf-token: $(csrf "$1")" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
# upload <chi> <percorso con query> <file> -> "codice corpo"
upload(){ curl -s -w " %{http_code}" -b "$J/$1" -H "x-tenant-slug: $(cat "$J/$1.slug")" -H "x-csrf-token: $(csrf "$1")" -H 'content-type: application/octet-stream' -X POST "$BASE$2" --data-binary "@$3"; }

login A "a@$SLUG.test" DirectPass9
mk(){ call A POST /api/users "{\"email\":\"$1@$SLUG.test\",\"role\":\"$2\",\"password\":\"WorkPass9\"}" | py "d['id']"; }
PL=$(mk pl pianificatore); PR=$(mk pr pianificatore); AU=$(mk au auditor)
W1=$(mk w1 lavoratore); W2=$(mk w2 lavoratore); W3=$(mk w3 lavoratore)
sqlq "UPDATE app.users SET full_name='Marco Bianchi' WHERE id='$W1'"
for u in pl pr au w1 w2 w3; do login $u "$u@$SLUG.test" WorkPass9; done
login X "a@$SLUG2.test" DirectPass9 $SLUG2
G1=$(call A POST /api/user-groups '{"name":"Squadra Nord","kind":"squadra"}' | py "d['id']")
for u in $W1 $W2; do call A POST "/api/user-groups/$G1/members" "{\"user_id\":\"$u\"}" >/dev/null; done
S1=$(call A POST /api/sites '{"name":"Condominio Le Querce","lat":45.53,"lon":9.20}' | py "d['id']")
S2=$(call A POST /api/sites '{"name":"Villa Rosa","lat":45.58,"lon":9.27}' | py "d['id']")
sqlq "INSERT INTO app.operator_sites(tenant_id,user_id,site_id) VALUES('$TID','$PR','$S1')"
CL=$(call A POST /api/clients '{"name":"Le Querce srl"}' | py "d['id']")
O(){ call A POST /api/orders "{\"title\":\"$1\",\"site_id\":\"$2\",\"client_id\":\"$CL\"${3:+,$3}}" | py "d['id']"; }
O1=$(O "Potatura siepi" $S1 "\"assigned_group\":\"$G1\"")
O2=$(O "Sfalcio prato" $S2 "\"assigned_group\":\"$G1\"")

echo "== permessi delle richieste =="
[ "$(code w1 GET /api/requests)" = 403 ] && ok "l'operaio non legge l'elenco delle richieste" || no "w1 legge" "$(code w1 GET /api/requests)"
[ "$(code au GET /api/requests)" = 200 ] && ok "chi vede tutti gli interventi (auditor) legge le richieste" || no "auditor" "$(code au GET /api/requests)"
[ "$(code w1 POST /api/requests '{"title":"x"}')" = 403 ] && ok "l'operaio non crea richieste in console" || no "w1 crea" "-"
[ "$(code au POST /api/requests '{"title":"x"}')" = 403 ] && ok "l'auditor non crea richieste" || no "au crea" "-"
[ "$(code pl POST /api/requests '{"title":"Perdita acqua"}')" = 200 ] && ok "il pianificatore crea richieste" || no "pl crea" "-"
RS2=$(sqlv "INSERT INTO app.service_requests(tenant_id,title,site_id) VALUES('$TID','Sede due','$S2') RETURNING id" | head -c 36)
RN=$(sqlv "INSERT INTO app.service_requests(tenant_id,title) VALUES('$TID','Senza sede') RETURNING id" | head -c 36)
call pr GET /api/requests | py "('$RN' in [r['id'] for r in d], '$RS2' in [r['id'] for r in d])" | grep -q "(True, False)" \
  && ok "pianificatore ristretto: richieste senza sede sì, di altre sedi no" || no "ristretto" "$(call pr GET /api/requests | head -c 300)"
call pl GET /api/requests | py "('$RN' in [r['id'] for r in d], '$RS2' in [r['id'] for r in d])" | grep -q "(True, True)" \
  && ok "pianificatore senza restrizioni: tutte" || no "pl tutte" "-"

echo "== risultato: $PASS passati, $FAIL falliti =="
[ "$FAIL" -eq 0 ]
