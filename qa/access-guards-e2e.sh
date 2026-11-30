#!/usr/bin/env bash
# Audit 30/11/2026 — Piattaforma, accesso e compliance ACN: lotto medi/bassi (AC-04..AC-24).
#  - AC-04 disattivare / cambiare password a un superadmin chiude anche le sue impersonazioni;
#          l'impersonazione non dura oltre la sessione superadmin e il ritorno non rinnova le 12 ore
#  - AC-06 anonimizzazione: sostituzione esatta (non tocca «anna.mario@» anonimizzando «mario@»);
#          registro attività in sola aggiunta (UPDATE/DELETE rifiutati)
#  - AC-07 nel DB solo l'impronta del token di sessione; il valore letto dal DB non apre sessioni
#  - AC-08 intestazioni di sicurezza del core (e della console se CONSOLE è indicato)
#  - AC-09 cookie Secure su un dominio vero o in HTTPS, non su localhost; MFA superadmin chiesta a
#          chi arriva da un indirizzo non locale anche in sviluppo
#  - AC-10 librerie da CDN con integrity (SRI); SheetJS servita dalla console
#  - AC-11 reset password da amministratore / invito accettato: sessioni chiuse, reset nel registro
#  - AC-12 la propria password non si cambia da «modifica utente», né in impersonazione
#  - AC-13 «Disattiva accesso»: niente sessioni, login, chiavi; storico intatto; riattivazione
#  - AC-14 ritorno OIDC solo nel browser che ha avviato l'accesso
#  - AC-15 password dell'invito senza spazi tolti; invito monouso anche in parallelo
#  - AC-16 email senza differenza tra maiuscole e minuscole
#  - AC-17 stessi tempi per email inesistente; superadmin con MFA: «inserisci il codice» anche con password errata
#  - AC-18 errore interno: messaggio comprensibile con codice, niente testo di Postgres
#  - AC-19 export GDPR con posizioni GPS, ore, prenotazioni, piani e azioni registrate
#  - AC-20 creazione/eliminazione tenant, licenze e logo con il superadmin che ha agito
#  - AC-24 lo stesso codice MFA non vale due volte
# Tenant e superadmin usa-e-getta (eliminati alla fine). Orologio reale.
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" 2>&1 | head -1 | tr -d '\r'; }
sha(){ python -c "import hashlib,sys;print(hashlib.sha256(sys.argv[1].encode()).hexdigest())" "$1"; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d '{"email":"admin@loneworker.eu","password":"admin"}'
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
SAC(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="ac$R"; SLUG2="ad$R"
SAEM="sa$R@e2e.test"; SAPW="Password-e2e-$R"
TID=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG\",\"name\":\"Ac $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"interventi\",\"consuntivi\"]}" | py "d.get('id','')")
cleanup(){
  curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"
  docker exec -i ywdb psql -U postgres -d youworkforce -qc "DELETE FROM app.sessions WHERE email='$SAEM' OR impersonator='$SAEM'; DELETE FROM app.superadmins WHERE email='$SAEM'" >/dev/null 2>&1
  rm -rf "$J"; }
trap cleanup EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -w "%{http_code}" -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
tok(){ awk '$6=="yw_session"{print $7}' "$J/$1" | tail -1; }
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
me(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" "$BASE/api/me"; }
login A "a@$SLUG.test" DirectPass9 >/dev/null
AID=$(call A GET /api/me | py "d['user_id']")
mk(){ call A POST /api/users "{\"email\":\"$1\",\"role\":\"$2\",\"password\":\"WorkPass9\"}" | py "d.get('id','')"; }

echo "== AC-07 token di sessione solo come impronta =="
T=$(tok A)
[ "$(sql "SELECT count(*) FROM app.sessions WHERE token='$T'")" = "0" ] && [ "$(sql "SELECT count(*) FROM app.sessions WHERE token='$(sha "$T")'")" = "1" ] \
  && ok "nel DB c'è l'impronta SHA-256 del token, non il token" || no "token in chiaro" "-"
DBT=$(sql "SELECT token FROM app.sessions WHERE token='$(sha "$T")'")
C=$(curl -s -o /dev/null -w "%{http_code}" -H "x-tenant-slug: $SLUG" -H "cookie: yw_session=$DBT" "$BASE/api/me"); [ "$C" = "401" ] && ok "il valore letto dal DB (o da un backup) non apre la sessione: 401" || no "hijack da DB" "$C"

echo "== AC-16 email senza maiuscole/minuscole =="
UC=$(mk "Test.Case@$SLUG.test" lavoratore)
[ "$(sql "SELECT email FROM app.users WHERE id='$UC'")" = "test.case@$SLUG.test" ] && ok "email salvata in minuscolo" || no "minuscolo" "$(sql "SELECT email FROM app.users WHERE id='$UC'")"
C=$(login UC "TEST.case@$SLUG.test" WorkPass9); [ "$C" = "200" ] && ok "accesso con maiuscole diverse: 200" || no "login case" "$C"
C=$(code A POST /api/users "{\"email\":\"test.CASE@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"WorkPass9\"}"); [ "$C" = "409" ] && ok "stessa email con maiuscole diverse: già presente (409)" || no "doppione" "$C"

echo "== AC-17 tempi del login uguali con email inesistente =="
tm(){ curl -s -o /dev/null -w "%{time_total}" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -H "x-forwarded-for: 198.51.100.$1" -d "{\"email\":\"$2\",\"password\":\"Sbagliata-$R\"}"; }
E=0; N=0; for i in 1 2 3; do E=$(python -c "print($E+$(tm 1$i "test.case@$SLUG.test"))"); N=$(python -c "print($N+$(tm 2$i "nessuno$i@$SLUG.test"))"); done
python -c "import sys;e,n=$E,$N;sys.exit(0 if n>=0.5*e else 1)" && ok "email inesistente: tempo simile a una esistente (Argon2 fittizio) ($N s vs $E s)" || no "timing" "$N vs $E"
sql "DELETE FROM app.login_throttle WHERE key LIKE '%$SLUG%'" >/dev/null

echo "== AC-11 reset da amministratore e invito chiudono le sessioni =="
W=$(mk "w@$SLUG.test" lavoratore); login W "w@$SLUG.test" WorkPass9 >/dev/null
[ "$(me W)" = "200" ] || no "precondizione W" "-"
C=$(code A POST "/api/users/$W" '{"password":"NuovaPass123"}'); [ "$C" = "200" ] || no "reset" "$C"
[ "$(me W)" = "401" ] && ok "password reimpostata dall'amministratore: la vecchia sessione esce (401)" || no "sessione dopo reset" "$(me W)"
[ "$(sql "SELECT detail->>'password_reset' FROM app.audit_log WHERE tenant_id='$TID' AND action='update_user' AND detail->>'id'='$W' ORDER BY at DESC LIMIT 1")" = "true" ] \
  && ok "nel registro: password reimpostata (senza il valore)" || no "audit reset" "-"
sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND detail::text LIKE '%NuovaPass123%'" | grep -qx 0 && ok "la password non compare mai nel registro" || no "password nel registro" "-"
W2=$(mk "w2@$SLUG.test" lavoratore); login W2 "w2@$SLUG.test" WorkPass9 >/dev/null
INV=$(call A POST "/api/users/$W2/invite" | py "d['invite_path'].split('token=')[1]")
acc(){ curl -s -o /dev/null -w "%{http_code}" -X POST "$BASE/api/invite/accept" -H 'content-type: application/json' -d "{\"slug\":\"$SLUG\",\"token\":\"$1\",\"password\":\"$2\"}"; }

echo "== AC-15 password dell'invito com'è digitata, invito monouso anche in parallelo =="
C=$(acc "$INV" " Password1234"); [ "$C" = "400" ] && ok "password con uno spazio all'inizio: rifiutata con messaggio chiaro (400)" || no "spazi" "$C"
(acc "$INV" "Password1234x" > "$J/p1") & (acc "$INV" "Password1234y" > "$J/p2") & wait
P="$(cat "$J/p1") $(cat "$J/p2")"; case "$P" in "200 409"|"409 200") ok "due attivazioni simultanee dello stesso invito: una sola riesce ($P)";; *) no "race invito" "$P";; esac
[ "$(me W2)" = "401" ] && ok "invito accettato: le sessioni aperte prima si chiudono (AC-11)" || no "sessione dopo invito" "$(me W2)"
PW=$( [ "$(cat "$J/p1")" = "200" ] && echo Password1234x || echo Password1234y )
C=$(login W2 "w2@$SLUG.test" "$PW"); [ "$C" = "200" ] && ok "accesso con la password scelta nell'invito" || no "login invito" "$C"

echo "== AC-12 la propria password non si cambia da «modifica utente» =="
C=$(code A POST "/api/users/$AID" '{"password":"12345678abc"}'); [ "$C" = "403" ] && ok "amministratore sulla propria utenza senza password attuale: 403" || no "self pw" "$C"
[ "$(login X "a@$SLUG.test" DirectPass9)" = "200" ] && ok "la password dell'amministratore è rimasta quella" || no "pw cambiata" "-"

echo "== AC-13 disattivare l'accesso senza cancellare lo storico =="
D=$(mk "d@$SLUG.test" tenant_admin); login D "d@$SLUG.test" WorkPass9 >/dev/null
KEY=$(call D POST /api/integration/keys '{"name":"chiave prova","scopes":["orders.view_all"],"expires_days":30}' | py "d.get('key','')")
C=$(curl -s -o /dev/null -w "%{http_code}" -H "authorization: Bearer $KEY" "$BASE/api/me"); [ "$C" = "200" ] || no "precondizione chiave" "$C"
C=$(code A POST "/api/users/$AID/access" '{"enabled":false}'); [ "$C" = "409" ] && ok "il proprio accesso non si disattiva (409)" || no "self disable" "$C"
call A POST "/api/users/$D/access" '{"enabled":false}' | py "d['enabled']" | grep -q False && ok "accesso disattivato" || no "disattiva" "-"
[ "$(me D)" = "401" ] && ok "la sessione aperta esce subito (401)" || no "sessione disattivato" "$(me D)"
[ "$(login D "d@$SLUG.test" WorkPass9)" = "401" ] && ok "login con la password giusta: rifiutato" || no "login disattivato" "-"
C=$(curl -s -o /dev/null -w "%{http_code}" -H "authorization: Bearer $KEY" "$BASE/api/me"); [ "$C" = "401" ] && ok "le sue chiavi di integrazione non valgono più" || no "chiave" "$C"
[ "$(sql "SELECT count(*) FROM app.users WHERE id='$D' AND disabled_at IS NOT NULL")" = "1" ] && ok "la persona resta (storico intatto), con la data di disattivazione" || no "riga utente" "-"
call A GET /api/users | py "[u['disabled_at'] is not None for u in d if u['id']=='$D'][0]" | grep -q True && ok "l'elenco utenti la mostra disattivata" || no "elenco" "-"
C=$(code A POST "/api/users/$D/invite"); [ "$C" = "409" ] && ok "nessun invito a chi è disattivato" || no "invito disattivato" "$C"
sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='user_access_disabled' AND detail->>'user'='$D'" | grep -qx 1 && ok "disattivazione nel registro attività" || no "audit disattiva" "-"
call A POST "/api/users/$D/access" '{"enabled":true}' >/dev/null
[ "$(login D "d@$SLUG.test" WorkPass9)" = "200" ] && ok "riattivato: entra di nuovo" || no "riattiva" "-"
call A DELETE "/api/users/$UC" >/dev/null

echo "== AC-19 export GDPR completo =="
call W2 POST /api/worker/position '{"lat":45.4642,"lon":9.19,"battery":80}' >/dev/null
EXP=$(call A GET "/api/gdpr/export/$W2")
echo "$EXP" | py "len(d['altri_dati']['posizioni_gps'])>=1 and all(k in d['altri_dati'] for k in ['ore_lavorate','prenotazioni_mezzi','righe_pianificazione','azioni_registrate'])" | grep -q True \
  && ok "posizioni GPS dell'app, ore lavorate, prenotazioni, pianificazione e azioni nel file" || no "export" "$(echo "$EXP" | py "list(d['altri_dati'].keys())")"
MSG=$(call A DELETE "/api/users/$W2"); echo "$MSG" | grep -q "Disattiva accesso" && ok "AC-13: persona con storico (la sua app): il messaggio rimanda a «Disattiva accesso», non più a «cambia ruolo»" || no "messaggio delete" "$MSG"

echo "== AC-06 anonimizzazione esatta e registro in sola aggiunta =="
M=$(mk "mario@$SLUG.test" lavoratore); AN=$(mk "anna.mario@$SLUG.test" lavoratore)
C=$(code A POST "/api/gdpr/anonymize/$M"); [ "$C" = "200" ] || no "anonimizza" "$C"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='create_user' AND detail->>'email'='anna.mario@$SLUG.test'")" = "1" ] \
  && ok "la riga di «anna.mario@…» non è stata toccata" || no "riga di terzi riscritta" "$(sql "SELECT detail FROM app.audit_log WHERE tenant_id='$TID' AND action='create_user' AND detail::text LIKE '%anna%'")"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND detail::text LIKE '%\"mario@$SLUG.test\"%'")" = "0" ] && ok "l'email della persona anonimizzata è sparita dal registro" || no "email rimasta" "-"
O=$(sql "UPDATE app.audit_log SET actor='falso' WHERE tenant_id='$TID'"); echo "$O" | grep -q "YW_AUDIT_APPEND_ONLY" && ok "modifica del registro rifiutata" || no "update audit" "$O"
O=$(sql "DELETE FROM app.audit_log WHERE tenant_id='$TID'"); echo "$O" | grep -q "YW_AUDIT_APPEND_ONLY" && ok "cancellazione dal registro rifiutata" || no "delete audit" "$O"

echo "== AC-18 errore interno comprensibile =="
B=$(call A GET "/api/audit-log?since=non-una-data")
echo "$B" | grep -q "Operazione non riuscita, riprova. Codice: " && ! echo "$B" | grep -qi "timestamp\|postgres\|sqlx\|database" \
  && ok "errore interno: messaggio in italiano con codice, senza testo del database" || no "ise" "$B"

echo "== AC-14 ritorno OIDC legato al browser =="
ST="st$R$R"
sql "INSERT INTO app.oidc_pending(state,tenant_id,code_verifier,nonce,return_to) VALUES('$ST','$TID','v','n','/app.html')" >/dev/null
L=$(curl -s -o /dev/null -D - "$BASE/api/auth/oidc/callback?state=$ST&code=x" | tr -d '\r' | awk 'tolower($1)=="location:"{print $2}')
echo "$L" | grep -q "auth_error=accesso%20non%20avviato" && ok "link di ritorno aperto in un altro browser: rifiutato" || no "login csrf" "$L"
[ "$(sql "SELECT count(*) FROM app.oidc_pending WHERE state='$ST'")" = "1" ] && ok "il tentativo rifiutato non consuma l'accesso in corso" || no "pending consumato" "-"
L=$(curl -s -o /dev/null -D - -H "cookie: yw_oidc=$(sha "$ST")" "$BASE/api/auth/oidc/callback?state=$ST&code=x" | tr -d '\r' | awk 'tolower($1)=="location:"{print $2}')
echo "$L" | grep -q "accesso%20non%20avviato" && no "stesso browser" "$L" || ok "stesso browser (cookie dello state): si prosegue con la verifica"

echo "== AC-08 / AC-09 intestazioni e cookie =="
H=$(curl -s -o /dev/null -D - -H "x-tenant-slug: $SLUG" "$BASE/api/me" | tr -d '\r' | tr 'A-Z' 'a-z')
echo "$H" | grep -q "^x-frame-options: deny" && echo "$H" | grep -q "^x-content-type-options: nosniff" && echo "$H" | grep -q "^content-security-policy: .*frame-ancestors 'none'" && echo "$H" | grep -q "^referrer-policy: no-referrer" \
  && ok "API: X-Frame-Options, nosniff, CSP frame-ancestors, Referrer-Policy" || no "header core" "$H"
ck(){ curl -s -o /dev/null -D - -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" "$@" -d "{\"email\":\"a@$SLUG.test\",\"password\":\"DirectPass9\"}" | tr -d '\r' | grep -i "^set-cookie: yw_session"; }
ck -H "host: $SLUG.yw-cliente.example" | grep -qi "; secure" && ok "accesso da un dominio vero: cookie Secure" || no "secure dominio" "$(ck -H "host: $SLUG.yw-cliente.example")"
ck -H "x-forwarded-proto: https" | grep -qi "; secure" && ok "dietro proxy HTTPS (X-Forwarded-Proto): cookie Secure" || no "secure https" "-"
ck | grep -qi "; secure" && no "localhost" "Secure su http://localhost" || ok "prova in http://localhost: cookie senza Secure (altrimenti il browser lo scarta)"
HS=$(curl -s -o /dev/null -D - -H "x-forwarded-proto: https" "$BASE/health" | tr -d '\r' | tr 'A-Z' 'a-z'); echo "$HS" | grep -q "^strict-transport-security:" && ok "HTTPS: HSTS" || no "hsts" "-"
if [ -n "${CONSOLE:-}" ]; then
  HC=$(curl -s -o /dev/null -D - "$CONSOLE/app.html" | tr -d '\r' | tr 'A-Z' 'a-z')
  echo "$HC" | grep -q "^x-frame-options: deny" && echo "$HC" | grep -q "frame-ancestors 'none'" && echo "$HC" | grep -q "^x-content-type-options: nosniff" \
    && ok "console: pagina non incorniciabile, CSP, nosniff" || no "header console" "$HC"
  curl -s -o /dev/null -D - "$CONSOLE/invite.html" | tr -d '\r' | grep -qi "^referrer-policy: no-referrer" && ok "pagina d'invito: Referrer-Policy no-referrer (il token non esce)" || no "referrer invito" "-"
else echo "SKIP  intestazioni della console (indica CONSOLE=http://localhost:8081 con la console aggiornata)"; fi

echo "== AC-10 catena di fornitura del frontend =="
bash "$(dirname "$0")/sri-check.sh" | grep -q "^PASS" && ok "tutte le librerie da CDN con integrity (SRI) e crossorigin" || no "sri" "-"
grep -q 'src="/vendor/xlsx-0.20.3.full.min.js"' "$(dirname "$0")/../console/static/app.html" && [ -s "$(dirname "$0")/../console/static/vendor/xlsx-0.20.3.full.min.js" ] \
  && ok "SheetJS 0.20.3 servita dalla console (non più 0.18.5 da CDN)" || no "xlsx" "-"

echo "== AC-20 registro delle azioni del superadmin =="
T2=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG2\",\"name\":\"Ad $R\",\"admin_email\":\"a@$SLUG2.test\",\"admin_password\":\"DirectPass9\"}" | py "d.get('id','')")
SA DELETE "/api/superadmin/tenants/$T2" "{\"slug\":\"$SLUG2\"}" >/dev/null
[ "$(sql "SELECT string_agg(actor,'|' ORDER BY action) FROM app.audit_log WHERE tenant_id IS NULL AND action IN ('create_tenant','delete_tenant') AND detail->>'slug'='$SLUG2'")" = "superadmin:admin@loneworker.eu|superadmin:admin@loneworker.eu" ] \
  && ok "creazione ed eliminazione del tenant con il superadmin che ha agito" || no "attore tenant" "-"
SA POST "/api/superadmin/tenants/$TID/admin" '{"mobile_app_licenses":7,"iot_device_licenses":null,"brand_primary":"#112233"}' >/dev/null
[ "$(sql "SELECT (detail->'dopo'->>'mobile_app_licenses')||'|'||coalesce(detail->'prima'->>'mobile_app_licenses','illimitate')||'|'||actor FROM app.audit_log WHERE tenant_id='$TID' AND action='set_tenant_admin' ORDER BY at DESC LIMIT 1")" = "7|illimitate|superadmin:admin@loneworker.eu" ] \
  && ok "licenze e colori: valori prima e dopo nel registro" || no "set_tenant_admin" "$(sql "SELECT detail FROM app.audit_log WHERE tenant_id='$TID' AND action='set_tenant_admin' ORDER BY at DESC LIMIT 1")"
python -c "import base64,sys;sys.stdout.buffer.write(base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='))" > "$J/l.png"
curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: image/png' -X POST "$BASE/api/superadmin/tenants/$TID/logo" --data-binary @"$J/l.png"
SAC DELETE "/api/superadmin/tenants/$TID/logo" >/dev/null
sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='tenant_logo_removed' AND actor='superadmin:admin@loneworker.eu'" | grep -qx 1 && ok "rimozione del logo nel registro" || no "logo audit" "-"

echo "== AC-04 / AC-09 / AC-17 / AC-24 superadmin =="
NID=$(SA POST /api/superadmin/admins "{\"email\":\"$SAEM\",\"password\":\"$SAPW\"}" | py "d.get('id','')")
salogin(){ curl -s -c "$J/$1" -w "\n%{http_code}" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' ${3:+-H "x-forwarded-for: $3"} -d "$2"; }
OUT=$(salogin B "{\"email\":\"$SAEM\",\"password\":\"$SAPW\"}" 203.0.113.9); echo "$OUT" | head -1 | py "d['role']" | grep -q superadmin_setup \
  && ok "AC-09: da un indirizzo non locale l'MFA è obbligatoria anche in sviluppo (sessione solo di attivazione)" || no "mfa remota" "$OUT"
OUT=$(salogin B "{\"email\":\"$SAEM\",\"password\":\"$SAPW\"}"); echo "$OUT" | head -1 | py "d['role']" | grep -q "^superadmin$" || no "login B" "$OUT"
BC=$(csrf B)
IMP(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/B" -c "$J/B" -H "x-csrf-token: $(csrf B)" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants/$TID/impersonate"; }
STOP(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/B" -c "$J/B" -H "x-csrf-token: $(csrf B)" -H 'content-type: application/json' -X POST "$BASE/api/impersonate/stop"; }
PARENT=$(sql "SELECT extract(epoch FROM expires_at)::bigint FROM app.sessions WHERE token='$(sha "$(tok B)")'")
[ "$(IMP)" = "200" ] || no "impersona" "-"
IT=$(sha "$(tok B)")
[ "$(sql "SELECT (expires_at <= restore_expires_at AND extract(epoch FROM restore_expires_at)::bigint=$PARENT)::text FROM app.sessions WHERE token='$IT'")" = "true" ] \
  && ok "AC-04: l'impersonazione non dura oltre la sessione superadmin e ne ricorda la scadenza" || no "scadenza impersonazione" "$(sql "SELECT expires_at, restore_expires_at FROM app.sessions WHERE token='$IT'")"
C=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/B" -H "x-csrf-token: $(csrf B)" -H 'content-type: application/json' -X POST "$BASE/api/users/$AID" -d '{"password":"DaImpersonazione1"}')
[ "$C" = "403" ] && ok "AC-12: in impersonazione non si fissa la password dell'amministratore (403)" || no "pw in impersonazione" "$C"
sql "UPDATE app.sessions SET restore_expires_at=now()+interval '10 minutes', expires_at=now()+interval '10 minutes' WHERE token='$IT'" >/dev/null
[ "$(STOP)" = "200" ] || no "stop" "-"
LEFT=$(sql "SELECT round(extract(epoch FROM expires_at-now())/60) FROM app.sessions WHERE token='$(sha "$(tok B)")'")
[ -n "$LEFT" ] && [ "$LEFT" -le 10 ] && ok "AC-04: tornando al pannello si riprende la scadenza originale ($LEFT min), non altre 12 ore" || no "stop rinnova" "$LEFT"
[ "$(IMP)" = "200" ] || no "impersona 2" "-"
SAC POST "/api/superadmin/admins/$NID" '{"disabled":true}' >/dev/null
C=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/B" -H "x-tenant-slug: $SLUG" "$BASE/api/users"); [ "$C" = "401" ] && ok "AC-04: superadmin disattivato: la sua impersonazione in corso non vale più (401)" || no "impersonazione dopo disattivazione" "$C"
SAC POST "/api/superadmin/admins/$NID" '{"disabled":false}' >/dev/null
salogin B "{\"email\":\"$SAEM\",\"password\":\"$SAPW\"}" >/dev/null; [ "$(IMP)" = "200" ] || no "impersona 3" "-"
SAC POST "/api/superadmin/admins/$NID" "{\"password\":\"$SAPW-nuova\"}" >/dev/null
C=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/B" -H "x-tenant-slug: $SLUG" "$BASE/api/users"); [ "$C" = "401" ] && ok "AC-04: password del superadmin cambiata da un altro: impersonazione chiusa" || no "impersonazione dopo reset" "$C"
SAPW="$SAPW-nuova"
# MFA sul superadmin usa-e-getta (mai sull'account reale)
totp(){ python - "$1" "${2:-0}" <<'PY'
import sys,hmac,hashlib,base64,struct,time
sec,off=sys.argv[1],int(sys.argv[2]); k=base64.b32decode(sec+'='*(-len(sec)%8)); step=int(time.time()//30)+off
h=hmac.new(k,struct.pack('>Q',step),hashlib.sha1).digest(); o=h[19]&15
print('%06d'%((struct.unpack('>I',h[o:o+4])[0]&0x7fffffff)%1000000))
PY
}
salogin B "{\"email\":\"$SAEM\",\"password\":\"$SAPW\"}" >/dev/null
SEC=$(curl -s -b "$J/B" -H "x-csrf-token: $(csrf B)" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/mfa/setup" | py "d['secret']")
curl -s -b "$J/B" -H "x-csrf-token: $(csrf B)" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/mfa/enable" -d "{\"code\":\"$(totp "$SEC")\"}" | grep -q '"ok":true' || no "attiva mfa" "-"
OUT=$(salogin X "{\"email\":\"$SAEM\",\"password\":\"sbagliata-sbagliata\"}"); echo "$OUT" | head -1 | grep -q '"mfa_required":true' \
  && ok "AC-17: password errata senza codice: stessa risposta («inserisci il codice») della password giusta" || no "oracolo password" "$OUT"
sql "DELETE FROM app.login_throttle WHERE key LIKE '%$SAEM%'" >/dev/null
CODE=$(totp "$SEC" 1)
OUT=$(salogin X "{\"email\":\"$SAEM\",\"password\":\"$SAPW\",\"otp\":\"$CODE\"}"); [ "$(echo "$OUT" | tail -1)" = "200" ] && ok "password + codice: accesso" || no "login mfa" "$OUT"
OUT=$(salogin Y "{\"email\":\"$SAEM\",\"password\":\"$SAPW\",\"otp\":\"$CODE\"}"); [ "$(echo "$OUT" | tail -1)" = "401" ] && ok "AC-24: lo stesso codice una seconda volta: rifiutato" || no "replay" "$OUT"
OUT=$(salogin Y "{\"email\":\"$(echo "$SAEM" | tr 'a-z' 'A-Z')\",\"password\":\"$SAPW\"}"); echo "$OUT" | head -1 | grep -q mfa_required && ok "AC-16: email del superadmin con maiuscole riconosciuta" || no "case superadmin" "$OUT"
sql "DELETE FROM app.login_throttle WHERE key LIKE '%$(echo "$SAEM" | tr 'A-Z' 'a-z')%'" >/dev/null

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
