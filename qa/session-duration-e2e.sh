#!/usr/bin/env bash
# Fase P (29/11/2026): durata dell'accesso impostabile dall'azienda (Parametri, mig 0175).
#  - console: durata fissa dal login (accesso.console_ore, predefinito 12)
#  - app del lavoratore (login con client=app): si rinnova mentre l'app è in uso, scade dopo
#    accesso.app_giorni di non utilizzo; mai per chi ha permessi di amministrazione
# Prima: 12 ore fisse per tutti, l'app tornava all'accesso a metà turno e l'SOS non partiva.
# Azienda di prova: acme. Lascia i parametri come li ha trovati.
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  (${2:-})"; FAIL=$((FAIL+1)); }
jv(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)" 2>/dev/null; }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1"; }
one(){ sql "$1" | head -1 | tr -d '[:space:]'; }
TMP=$(mktemp -d)
login(){ # email jar client -> header file in $TMP/<jar>.h
  curl -s -D "$TMP/$2.h" -c "$TMP/$2" -X POST "$BASE/api/login" -H 'content-type: application/json' -H 'x-tenant-slug: acme' \
    -d "{\"email\":\"$1\",\"password\":\"demo\"${3:+,\"client\":\"$3\"}}" | jv 'd.get("csrf","")'; }
# AC-07: nel DB c'è l'impronta SHA-256 del token, non il token
tok(){ awk '$6=="yw_session"{print $7}' "$TMP/$1" | tail -1 | python -c "import hashlib,sys;print(hashlib.sha256(sys.stdin.read().strip().encode()).hexdigest())"; }
row(){ one "SELECT client||'|'||ttl_s FROM app.sessions WHERE token='$(tok "$1")'"; }
me(){ curl -s -o /dev/null -w '%{http_code}' -b "$TMP/$1" -H 'x-tenant-slug: acme' "$BASE/api/me"; }
TID=$(one "SELECT id FROM app.tenants WHERE slug='acme'")
PREV=$(sql "SELECT key||'='||value FROM app.tenant_settings WHERE tenant_id='$TID' AND key LIKE 'accesso.%'")
sql "DELETE FROM app.tenant_settings WHERE tenant_id='$TID' AND key LIKE 'accesso.%'" >/dev/null

CA=$(login admin@acme.loneworker.eu admin)
setp(){ curl -s -b "$TMP/admin" -H 'x-tenant-slug: acme' -H "x-csrf-token: $CA" -H 'content-type: application/json' \
  -X POST "$BASE/api/settings/params" -d "{\"key\":\"$1\",\"value\":$2}"; }
R=$(curl -s -b "$TMP/admin" -H 'x-tenant-slug: acme' "$BASE/api/settings/params")
echo "$R" | jv '{p["key"]:p["value"] for p in d["params"]}' | grep -q "'accesso.console_ore': 12.*'accesso.app_giorni': 30\|'accesso.app_giorni': 30.*'accesso.console_ore': 12" \
  && ok "Parametri: durata console 12 ore e app 30 giorni (predefiniti)" || no "parametri accesso" "$R"

login mario@acme.loneworker.eu mapp app >/dev/null
[ "$(row mapp)" = "app|2592000" ] && ok "lavoratore dall'app: accesso di tipo app, 30 giorni" || no "sessione app" "$(row mapp)"
grep -qi "set-cookie: yw_session=.*Max-Age=" "$TMP/mapp.h" && ok "app: il cookie sopravvive alla chiusura del telefono" || no "cookie persistente" "-"
login mario@acme.loneworker.eu mcon >/dev/null
[ "$(row mcon)" = "console|43200" ] && ok "stesso lavoratore dalla console: 12 ore" || no "sessione console" "$(row mcon)"
grep -qi "set-cookie: yw_session=.*Max-Age=" "$TMP/mcon.h" && no "console con cookie persistente" "-" || ok "console: cookie di sessione (si chiude col browser)"
login admin@acme.loneworker.eu aapp app >/dev/null
[ "$(row aapp)" = "console|43200" ] && ok "amministratore dall'app: niente accesso lungo, durata della console" || no "admin app" "$(row aapp)"

E=$(setp accesso.console_ore 30)
echo "$E" | grep -q "tra 1 e 24 ore" && ok "console 30 ore rifiutata con i limiti in parole" || no "validazione" "$E"
setp accesso.console_ore 2 >/dev/null; setp accesso.app_giorni 7 >/dev/null
login mario@acme.loneworker.eu mapp2 app >/dev/null; login mario@acme.loneworker.eu mcon2 >/dev/null
[ "$(row mapp2)" = "app|604800" ] && [ "$(row mcon2)" = "console|7200" ] \
  && ok "effetto: nuovi accessi a 7 giorni (app) e 2 ore (console)" || no "effetto parametri" "$(row mapp2) $(row mcon2)"

# rinnovo: app vicina alla scadenza + uso -> torna a 7 giorni; console no
sql "UPDATE app.sessions SET expires_at=now()+interval '1 hour' WHERE token IN ('$(tok mapp2)','$(tok mcon2)')" >/dev/null
[ "$(me mapp2)" = "200" ] && [ "$(me mcon2)" = "200" ] || no "chiamata /me" "-"
H=$(one "SELECT round(extract(epoch FROM expires_at-now())/3600) FROM app.sessions WHERE token='$(tok mapp2)'")
[ "${H:-0}" -ge 167 ] 2>/dev/null && ok "app in uso: l'accesso si rinnova (scade fra ${H} ore)" || no "rinnovo app" "$H"
H=$(one "SELECT round(extract(epoch FROM expires_at-now())/60) FROM app.sessions WHERE token='$(tok mcon2)'")
[ "${H:-999}" -le 61 ] 2>/dev/null && ok "console: nessun rinnovo, la scadenza resta quella fissata" || no "console rinnovata" "$H min"
# scaduta resta scaduta
sql "UPDATE app.sessions SET expires_at=now()-interval '1 minute' WHERE token='$(tok mapp)'" >/dev/null
[ "$(me mapp)" = "401" ] && ok "accesso app già scaduto: non si riattiva" || no "scaduta riattivata" "$(me mapp)"

# pulizia
for j in mapp mcon aapp mapp2 mcon2; do sql "DELETE FROM app.sessions WHERE token='$(tok $j)'" >/dev/null; done
sql "DELETE FROM app.tenant_settings WHERE tenant_id='$TID' AND key LIKE 'accesso.%'" >/dev/null
for kv in $PREV; do k=${kv%%=*}; v=${kv#*=}; sql "INSERT INTO app.tenant_settings(tenant_id,key,value) VALUES('$TID','$k','$v')" >/dev/null; done
rm -rf "$TMP"
echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ]
