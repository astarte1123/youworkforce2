#!/usr/bin/env bash
# Audit 30/11/2026, lotto sicurezza IT (2):
#  ES-03  ingresso SMS/voce senza token Twilio: rifiutato se non arriva dalla macchina stessa; l'opt-out
#         accetta solo numeri E.164 (un'email non finisce in opt-out)
#  AC-02  chi ha solo «gestire gli utenti» non entra da solo in un gruppo con ruolo da amministratore
#  AC-03  le azioni del superadmin che impersona finiscono nel registro col suo nome
#  AC-05  accessi riusciti, falliti e bloccati nel registro, con IP
#  PL-01  la chiave di integrazione non eredita il ruolo del creatore (diario: solo con il permesso)
# Tenant usa-e-getta sul core reale (con YW_ESC_SINK_URL configurato = installazione di prova).
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | head -1 | tr -d '\r'; }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
S(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' "$@"; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="sh$R"
TID=$(S -X POST "$BASE/api/superadmin/tenants" -d "{\"slug\":\"$SLUG\",\"name\":\"Sec $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"workforce\"]}" | py "d.get('id','')")
trap 'docker exec -i ywdb psql -U postgres -d youworkforce -qc "DELETE FROM app.contact_optout WHERE value LIKE '"'"'%$SLUG%'"'"'" >/dev/null; S -o /dev/null -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
login A "a@$SLUG.test" DirectPass9

echo "== ES-03: ingresso SMS/voce senza firma =="
C=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$BASE/api/ingress/twilio/sms" -H 'x-forwarded-for: 203.0.113.9' --data-urlencode "From=+390000000999" --data-urlencode "Body=CHIUDI")
[ "$C" = "403" ] && ok "richiesta non firmata da internet: rifiutata (403)" || no "da internet" "$C"
C=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$BASE/api/ingress/twilio/sms" --data-urlencode "From=capoturno@$SLUG.test" --data-urlencode "Body=STOP")
[ "$(q "SELECT count(*) FROM app.contact_optout WHERE value='capoturno@$SLUG.test'")" = "0" ] && ok "STOP con un'email come mittente: nessun opt-out (solo numeri E.164)" || no "opt-out email" "$C"

echo "== AC-02: entrare da soli in un gruppo con ruolo da amministratore =="
D=$(call A POST /api/users "{\"email\":\"del@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"DelPass99x\"}" | py "d['id']")
RU=$(call A POST /api/custom-roles '{"name":"Gestore utenti","capabilities":["users.manage"]}' | py "d['id']")
call A POST "/api/custom-roles/$RU/users" "{\"user_id\":\"$D\"}" >/dev/null
RA=$(call A POST /api/custom-roles '{"name":"Quasi admin","capabilities":["admin"]}' | py "d['id']")
G=$(call A POST /api/user-groups '{"name":"Amministrazione"}' | py "d['id']")
call A POST "/api/custom-roles/$RA/groups" "{\"group_id\":\"$G\"}" >/dev/null
login D "del@$SLUG.test" DelPass99x
C=$(code D POST "/api/user-groups/$G/members" "{\"user_id\":\"$D\"}")
[ "$C" = "403" ] && [ "$(q "SELECT count(*) FROM app.user_group_members WHERE group_id='$G' AND user_id='$D'")" = "0" ] \
  && ok "il delegato non si aggiunge al gruppo con ruolo da amministratore (403)" || no "scalata" "$C"
C=$(code D DELETE "/api/custom-roles/$RA/groups/$G"); [ "$C" = "403" ] && ok "il delegato non toglie un ruolo con permessi che non ha" || no "unassign" "$C"
C=$(code A POST "/api/user-groups/$G/members" "{\"user_id\":\"$D\"}"); [ "$C" = "200" ] && ok "l'amministratore può aggiungerlo" || no "admin aggiunge" "$C"

echo "== AC-03: impersonazione nel registro =="
S -o /dev/null -c "$J/imp" -X POST "$BASE/api/superadmin/tenants/$TID/impersonate"
call imp POST /api/sites '{"name":"Sede creata in impersonazione"}' >/dev/null
ACT=$(q "SELECT actor FROM app.audit_log WHERE tenant_id='$TID' AND action='create_site' ORDER BY at DESC LIMIT 1")
echo "$ACT" | grep -q "^superadmin:$SA_EMAIL come a@$SLUG.test$" && ok "azione in impersonazione registrata come «superadmin:… come …»" || no "impersonazione" "$ACT"

echo "== AC-05: accessi nel registro =="
login X "a@$SLUG.test" sbagliata
login X "nessuno@$SLUG.test" sbagliata
login A "a@$SLUG.test" DirectPass9
N=$(q "SELECT string_agg(action||':'||COALESCE(detail->>'motivo','-'),',' ORDER BY at) FROM app.audit_log WHERE tenant_id='$TID' AND action LIKE 'login_%' AND at > now()-interval '2 minutes'")
echo "$N" | grep -q "login_fallito:password errata" && echo "$N" | grep -q "login_fallito:utente inesistente" && echo "$N" | grep -q "login_ok" \
  && ok "accesso riuscito e falliti (con motivo) registrati" || no "login audit" "$N"
[ -n "$(q "SELECT detail->>'ip' FROM app.audit_log WHERE tenant_id='$TID' AND action='login_ok' ORDER BY at DESC LIMIT 1")" ] && ok "con indirizzo IP" || no "ip" "-"
for i in 1 2 3 4 5 6; do login Y "w$R@$SLUG.test" sbagliata; done
[ "$(q "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='login_bloccato'")" -ge 1 ] && ok "accesso bloccato per troppi tentativi registrato" || no "bloccato" "-"
docker exec -i ywdb psql -U postgres -d youworkforce -qc "DELETE FROM app.login_throttle WHERE key LIKE '%$SLUG%'" >/dev/null

echo "== PL-01: la chiave non eredita il ruolo =="
W=$(call A POST /api/users "{\"email\":\"w@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"WorkPass9x\"}" | py "d['id']")
login W "w@$SLUG.test" WorkPass9x
call W POST /api/diary '{"body":"nota privata del lavoratore"}' >/dev/null
KEY=$(call A POST /api/integration/keys '{"name":"solo pianificazione","scopes":["plan"],"expires_days":30}' | py "d['key']")
DL=$(curl -s -H "authorization: Bearer $KEY" -H "x-tenant-slug: $SLUG" "$BASE/api/diary")
echo "$DL" | grep -q "nota privata del lavoratore" && no "chiave vede il diario di tutti" "$DL" || ok "chiave con «pianificare»: non vede il diario degli altri (prima ereditava l'amministratore)"
call A GET /api/diary | grep -q "nota privata del lavoratore" && ok "l'amministratore lo vede" || no "admin diario" "-"

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
