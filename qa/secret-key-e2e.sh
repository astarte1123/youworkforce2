#!/usr/bin/env bash
# Chiave dei segreti gestita dal superadmin (decisione PO 25/11/2026, mig 0146).
#  - la chiave è nel DB solo sigillata (server + passphrase di recupero), stato visibile al superadmin
#  - passphrase di recupero: impostazione, cambio con la passphrase attuale (errata -> 403)
#  - i segreti (chiave AI) sono cifrati con la chiave attiva (enc:v3:<n>)
#  - rotazione: nuova chiave, segreti ricifrati, vecchia chiave disattivata (eliminata dalla pulizia)
#  - azzeramento (chiave persa) solo quando la chiave è bloccata
#  - sblocco con la passphrase (errata -> 403)
#  - inventario unico delle colonne cifrate (bug 01/12/2026): dopo rotazione E pulizia della chiave
#    vecchia restano leggibili la chiave VAPID (notifica di prova al finto servizio push locale, stessa
#    chiave pubblica), il segreto del client Autentika (verifica sul finto Autentika locale) e l'id_token
#    della sessione (logout verso Autentika con id_token_hint)
# ATTENZIONE: imposta sul DB di sviluppo la passphrase di recupero di test YW_E2E_RECOVERY
# (default «e2e-passphrase-di-recupero»). Non usare su un DB di produzione.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"; P="${YW_E2E_RECOVERY:-e2e-passphrase-di-recupero}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | head -1 | tr -d '[:space:]'; }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
sa(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
sac(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="sk$R"
TID=$(sa POST /api/superadmin/tenants "{\"slug\":\"$SLUG\",\"name\":\"Sk $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"assistant\"]}" | py "d.get('id','')")
# seconda azienda usa-e-getta (piano sicurezza: «Stai bene?» con notifica push) + finti servizi locali
SLUG2="skp$R"; PUSHPORT=18112; M="http://127.0.0.1:18097"; PUSHPID=""; MOCKPID=""
TID2=$(sa POST /api/superadmin/tenants "{\"slug\":\"$SLUG2\",\"name\":\"Skp $R\",\"admin_email\":\"a@$SLUG2.test\",\"admin_password\":\"DirectPass9\",\"plan\":\"sicurezza\"}" | py "d.get('id','')")
cleanup(){ sac DELETE "/api/superadmin/tenants/$TID" "{\"slug\":\"$SLUG\"}" >/dev/null; sac DELETE "/api/superadmin/tenants/$TID2" "{\"slug\":\"$SLUG2\"}" >/dev/null
  [ -n "$PUSHPID" ] && kill "$PUSHPID" 2>/dev/null; [ -n "$MOCKPID" ] && kill "$MOCKPID" 2>/dev/null; rm -rf "$J"; }
trap cleanup EXIT
[ -n "$TID" ] && [ -n "$TID2" ] || { echo "FAIL crea tenant"; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
node "$HERE/push-sink.js" $PUSHPORT "$J/sub.json" "$J/push.jsonl" & PUSHPID=$!
if ! curl -s -o /dev/null --max-time 2 "$M/.well-known/jwks.json"; then
  python -I "$HERE/oidc_mock.py" 18097 & MOCKPID=$!
fi
for i in $(seq 1 30); do [ -s "$J/sub.json" ] && curl -s -o /dev/null --max-time 1 "$M/.well-known/jwks.json" && break; sleep 0.3; done
# richiesta con la sessione (cookie) $1 sull'azienda 2: metodo, percorso, corpo
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG2" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
loc(){ curl -s -o /dev/null -D - "$@" | tr -d '\r' | awk 'tolower($1)=="location:"{print $2}'; }
# login con Autentika nel «browser» $1: avvio -> finto Autentika -> ritorno a YW
flow(){ local jar="$J/$1"; rm -f "$jar"; local a b
  a=$(loc -c "$jar" "$BASE/api/auth/oidc/start?tenant=$SLUG2&return_to=/app.html"); b=$(loc "$a"); loc -b "$jar" -c "$jar" "$b"; }
# notifica di prova: consegnata, firma VAPID valida, decifrata dal finto telefono
pushtest(){ local n0; n0=$(cat "$J/push.jsonl" 2>/dev/null | wc -l)
  call W POST /api/push/test '{}' | py "d['delivered']" | grep -q '^1$' || return 1
  for i in $(seq 1 20); do [ "$(cat "$J/push.jsonl" | wc -l)" -gt "$n0" ] && break; sleep 0.3; done
  tail -1 "$J/push.jsonl" | py "d['vapid_error'] is None and d.get('error') is None and d['payload']=='{\"k\":\"prova\"}'" | grep -q True; }
INV="webpush_vapid:private_enc:id=1 auth_providers:client_secret:tenant_id='$TID2' sessions:auth_id_token:tenant_id='$TID2'"

S=$(sa GET /api/superadmin/secrets)
echo "$S" | py "d['state']=='attiva' and d['key_id'] is not None" | grep -q True && ok "chiave attiva e sigillata dal server ($(echo "$S" | py "d['seal_method']"))" || no "stato" "$S"
[ "$(q "SELECT count(*) FROM app.secret_keys WHERE active AND sealed_server IS NOT NULL")" = "1" ] && ok "nel DB solo la chiave sigillata" || no "db" "-"
if [ "$(echo "$S" | py "d['recovery_set']")" = "False" ]; then
  C=$(sac POST /api/superadmin/secrets/recovery '{"passphrase":"corta"}'); [ "$C" = "400" ] && ok "passphrase troppo corta: 400" || no "corta" "$C"
  C=$(sac POST /api/superadmin/secrets/recovery "{\"passphrase\":\"$P\"}"); [ "$C" = "200" ] && ok "passphrase di recupero impostata" || no "imposta" "$C"
fi
C=$(sac POST /api/superadmin/secrets/recovery "{\"passphrase\":\"$P\",\"current\":\"sbagliata-sbagliata\"}"); [ "$C" = "403" ] && ok "cambio con passphrase attuale errata: 403" || no "cambio errato" "$C"
C=$(sac POST /api/superadmin/secrets/recovery "{\"passphrase\":\"$P\",\"current\":\"$P\"}"); [ "$C" = "200" ] && ok "cambio con la passphrase attuale: 200" || no "cambio" "$C"

K0=$(sa GET /api/superadmin/secrets | py "d['key_id']")
sa POST "/api/superadmin/tenants/$TID/ai" '{"base_url":"http://localhost:9099/","api_key":"sk-e2e-segreto","model":"youworker-1"}' >/dev/null
V=$(q "SELECT api_key FROM app.ai_connections WHERE tenant_id='$TID'")
case "$V" in enc:v3:$K0:*) ok "chiave AI cifrata con la chiave attiva (enc:v3:$K0)";; *) no "cifratura" "$V";; esac
echo "$V" | grep -q "sk-e2e-segreto" && no "chiaro" "-" || ok "il segreto non compare in chiaro"

echo "== inventario unico: VAPID, segreto Autentika, id_token prima della rotazione =="
curl -s -o /dev/null -c "$J/A2" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG2" -d "{\"email\":\"a@$SLUG2.test\",\"password\":\"DirectPass9\"}"
call A2 POST /api/users "{\"email\":\"w@$SLUG2.test\",\"role\":\"lavoratore\",\"password\":\"WorkPass9\"}" >/dev/null
curl -s -o /dev/null -c "$J/W" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG2" -d "{\"email\":\"w@$SLUG2.test\",\"password\":\"WorkPass9\",\"client\":\"app\"}"
PK0=$(call W GET /api/push/vapid | py "d['public_key']")
C=$(call W POST /api/push/subscribe "$(cat "$J/sub.json")" | py "d.get('ok')"); [ "$C" = "True" ] && ok "app del lavoratore iscritta alle notifiche (finto servizio push locale)" || no "subscribe" "$C"
pushtest && ok "notifica di prova consegnata e firmata (VAPID) prima della rotazione" || no "push prima" "$(tail -1 "$J/push.jsonl")"
sa POST "/api/superadmin/tenants/$TID2/autentika" "{\"issuer\":\"$M\",\"client_id\":\"ywf-test\",\"client_secret\":\"s3cret\",\"redirect_uri\":\"$BASE/api/auth/oidc/callback\",\"enabled\":true,\"jit\":true,\"role_map\":{\"member\":\"lavoratore\"}}" >/dev/null
curl -s -o /dev/null -X POST "$M/_mock/mode" -H 'content-type: application/json' -d '{"mode":"ok"}'
curl -s -o /dev/null -X POST "$M/_mock/user" -H 'content-type: application/json' -d "{\"sub\":\"user_dddddddd-0000-0000-0000-$R$R\",\"email\":\"sso@$SLUG2.test\",\"email_verified\":true,\"roles\":[\"member\"]}"
F=$(flow L); [ "$F" = "/app.html" ] && ok "accesso con Autentika (sessione con id_token cifrato)" || no "login autentika" "$F"
inv(){ for c in $INV; do IFS=: read -r t col w <<< "$c"
  case "$(q "SELECT $col FROM app.$t WHERE $w AND $col IS NOT NULL LIMIT 1")" in enc:v3:$1:*) ok "app.$t.$col $2 ($1)";; *) no "$t.$col $2" "$(q "SELECT left($col,12) FROM app.$t WHERE $w LIMIT 1")";; esac; done; }
inv "$K0" "cifrata con la chiave attiva"
T0=$(q "SELECT floor(extract(epoch FROM now()))::bigint")

C=$(sac POST /api/superadmin/secrets/rotate '{"passphrase":"sbagliata-sbagliata"}'); [ "$C" = "403" ] && ok "rotazione con passphrase errata: 403" || no "rot errata" "$C"
K1=$(sa POST /api/superadmin/secrets/rotate "{\"passphrase\":\"$P\"}" | py "d['key_id']")
[ "$K1" = "$((K0+1))" ] && ok "chiave ruotata ($K0 -> $K1)" || no "rotazione" "$K1"
case "$(q "SELECT api_key FROM app.ai_connections WHERE tenant_id='$TID'")" in enc:v3:$K1:*) ok "segreti ricifrati con la nuova chiave";; *) no "ricifra" "-";; esac
inv "$K1" "ricifrata con la nuova chiave"
# la vecchia chiave resta (disattivata) qualche minuto, per le altre istanze; poi la pulizia la elimina
[ "$(q "SELECT count(*) FROM app.secret_keys WHERE key_id=$K0 AND NOT active")$(q "SELECT count(*) FROM app.secret_keys WHERE active")" = "11" ] && ok "vecchia chiave disattivata, una sola attiva" || no "vecchia" "-"

echo "== pulizia della chiave vecchia: i segreti restano leggibili =="
# la pulizia (ogni minuto) elimina la chiave vecchia 5 minuti dopo la rotazione: per non aspettare si
# retrodata di 6 minuti la nascita della nuova chiave (DB di sviluppo)
docker exec -i ywdb psql -U postgres -d youworkforce -qc "UPDATE app.secret_keys SET created_at=created_at-interval '6 minutes' WHERE key_id=$K1" >/dev/null
for i in $(seq 1 50); do [ "$(q "SELECT count(*) FROM app.secret_keys WHERE key_id=$K0")" = "0" ] && break; sleep 2; done
[ "$(q "SELECT count(*) FROM app.secret_keys WHERE key_id=$K0")" = "0" ] && ok "pulizia: chiave vecchia $K0 eliminata (nessun segreto la usa più)" || no "pulizia" "chiave $K0 ancora presente"
[ "$(call W GET /api/push/vapid | py "d['public_key']")" = "$PK0" ] && ok "VAPID: stessa chiave pubblica (nessuna rigenerazione, i telefoni restano iscritti)" || no "vapid pubblica" "-"
pushtest && ok "VAPID: notifica di prova consegnata e firmata dopo la pulizia (chiave privata leggibile)" || no "push dopo" "$(tail -1 "$J/push.jsonl")"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE action='push_vapid_regenerated' AND at>=to_timestamp($T0)")" = "0" ] && ok "VAPID: nessuna autoriparazione necessaria" || no "vapid rigenerata" "-"
sa POST "/api/superadmin/tenants/$TID2/autentika/verify" | py "[c['ok'] for c in d['checks'] if c['check']=='client'][0]" | grep -q True \
  && ok "Autentika: segreto del client leggibile (accettato dal finto Autentika)" || no "autentika verify" "$(sa POST "/api/superadmin/tenants/$TID2/autentika/verify")"
N0=$(curl -s "$M/_mock/log" | py "len(d)")
call L POST /api/logout >/dev/null
for i in $(seq 1 10); do [ "$(curl -s "$M/_mock/log" | py "len(d)")" -gt "$N0" ] && break; sleep 0.5; done
curl -s "$M/_mock/log" | py "len(d)>$N0 and d[-1]['id_token_hint'] and d[-1]['client_id']=='ywf-test'" | grep -q True \
  && ok "sessione: id_token leggibile (logout verso Autentika con id_token_hint)" || no "id_token" "$(curl -s "$M/_mock/log")"
# segreto del client svuotato (come dopo un azzeramento con la chiave persa): il login non parte e lo dice
docker exec -i ywdb psql -U postgres -d youworkforce -qc "UPDATE app.auth_providers SET client_secret='' WHERE tenant_id='$TID2'" >/dev/null
F=$(loc "$BASE/api/auth/oidc/start?tenant=$SLUG2&return_to=/app.html"); echo "$F" | grep -q "auth_error=login%20con%20Autentika%20da%20riconfigurare" \
  && ok "Autentika senza segreto: il login non parte, «da riconfigurare: reinserire il segreto del client»" || no "secret vuoto" "$F"
sa POST "/api/superadmin/tenants/$TID2/autentika/verify" | py "[(c['ok'], c['detail']) for c in d['checks'] if c['check']=='client'][0]" | grep -q "False, 'segreto del client mancante" \
  && ok "Autentika senza segreto: la verifica del superadmin dice di reinserirlo" || no "verify vuoto" "$(sa POST "/api/superadmin/tenants/$TID2/autentika/verify")"
C=$(sac POST /api/superadmin/secrets/reset '{"confirm":"AZZERA"}'); [ "$C" = "409" ] && ok "azzeramento rifiutato con la chiave attiva (409)" || no "reset" "$C"

C=$(sac POST /api/superadmin/secrets/unlock '{"passphrase":"sbagliata-sbagliata"}'); [ "$C" = "403" ] && ok "sblocco con passphrase errata: 403" || no "unlock errato" "$C"
C=$(sac POST /api/superadmin/secrets/unlock "{\"passphrase\":\"$P\"}"); [ "$C" = "200" ] && ok "sblocco con la passphrase: chiave risigillata per questo server" || no "unlock" "$C"
curl -s -o /dev/null -c "$J/A" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"a@$SLUG.test\",\"password\":\"DirectPass9\"}"
C=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/A" -H "x-tenant-slug: $SLUG" "$BASE/api/superadmin/secrets"); [ "$C" = "403" ] || [ "$C" = "401" ] && ok "admin del tenant: nessun accesso ($C)" || no "acl" "$C"
sa GET /api/superadmin/system | py "[c['severity'] for c in d['checks'] if c['kind']=='secrets'][0]" | grep -q ok && ok "pannello di sistema: cifratura ok" || no "check" "-"

echo "secret-key: $PASS passed, $FAIL failed"
[ "$FAIL" = "0" ]
