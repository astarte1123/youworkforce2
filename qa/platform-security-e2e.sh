#!/usr/bin/env bash
# Fase P lotto sicurezza della piattaforma: limite dei tentativi di accesso, minimi delle password,
# validità degli inviti, proxy fidati, conservazione dei tentativi dei dispositivi (superadmin →
# Parametri). Prova l'EFFETTO: blocco dopo N tentativi (per indirizzo e per persona da indirizzi
# diversi), minimi applicati a invito / cambio password / password iniziale / superadmin, conteggio in
# caratteri (non byte), password dell'admin di una nuova azienda controllata dal server (difetto:
# «x» accettata), scadenza degli inviti, regole pubbliche per le pagine. I parametri valgono per tutta
# la piattaforma: i valori di partenza sono salvati e ripristinati alla fine.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1"; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' \
  -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
sa(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
sac(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
KEYS="sicurezza.accesso_tentativi_indirizzo sicurezza.accesso_tentativi_utenza sicurezza.accesso_blocco_min sicurezza.password_min sicurezza.password_iniziale_min sicurezza.password_superadmin_min sicurezza.invito_giorni rete.proxy_fidati dispositivi.tentativi_giorni"
# valori personalizzati già presenti: si ripristinano alla fine
sa GET /api/superadmin/params > "$J/orig.json"
SET(){ sa POST /api/superadmin/params "{\"key\":\"$1\",\"value\":$2}" >/dev/null; }
restore(){ python - "$J/orig.json" "$KEYS" <<'EOF' > "$J/restore.txt"
import sys,json
d=json.load(open(sys.argv[1],encoding='utf-8')); keys=sys.argv[2].split()
for p in d['params']:
    if p['key'] in keys: print(p['key'], json.dumps(p['value'] if p['custom'] else None))
EOF
  while read -r k v; do SET "$k" "$v"; done < "$J/restore.txt"; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="ps$R"
TID=$(sa POST /api/superadmin/tenants "{\"slug\":\"$SLUG\",\"name\":\"Sicurezza $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\"}" | py "d.get('id','')")
trap 'restore; q "DELETE FROM app.login_throttle WHERE key LIKE '"'"'%$SLUG%'"'"'" >/dev/null; [ -n "$TID" ] && sa DELETE "/api/superadmin/tenants/$TID" "{\"slug\":\"$SLUG\"}" >/dev/null; rm -rf "$J"' EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
for k in $KEYS; do SET "$k" null; done   # si parte dai predefiniti
login(){ curl -s -o /dev/null -w "%{http_code}" -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" ${4:+-H "x-forwarded-for: $4"} -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
login A "a@$SLUG.test" DirectPass9 >/dev/null

echo "== regole pubbliche e pagina Parametri =="
curl -s "$BASE/api/policy" | py "(d['password_min'],d['password_initial_min'],d['password_superadmin_min'],d['invite_days'])" | grep -q "^(10, 8, 12, 7)$" \
  && ok "regole pubbliche: valori iniziali = quelli prima fissi (10, 8, 12, 7 giorni)" || no "policy" "$(curl -s "$BASE/api/policy")"
sa GET /api/superadmin/params | py "sorted((p['key'],p['value']) for p in d['params'] if p['key'] in ('sicurezza.accesso_tentativi_indirizzo','sicurezza.accesso_blocco_min','dispositivi.tentativi_giorni'))" \
  | grep -q "('dispositivi.tentativi_giorni', 30), ('sicurezza.accesso_blocco_min', 5), ('sicurezza.accesso_tentativi_indirizzo', 5)" \
  && ok "pagina Parametri del superadmin: numeri con il valore in uso" || no "params" "-"
C1=$(sac POST /api/superadmin/params '{"key":"sicurezza.password_superadmin_min","value":8}')
C2=$(sac POST /api/superadmin/params '{"key":"sicurezza.accesso_tentativi_indirizzo","value":2}')
E3=$(sa POST /api/superadmin/params '{"key":"rete.proxy_fidati","value":"10.0.0.5, proxy.local"}')
[ "$C1$C2" = "400400" ] && echo "$E3" | grep -q "non è un indirizzo IP" && ok "fuori limiti: superadmin sotto 12, 2 tentativi, proxy non IP → rifiutati in parole" || no "validazione" "$C1 $C2 $E3"
C=$(code A POST /api/superadmin/params '{"key":"sicurezza.password_min","value":8}')
[ "$C" = "401" ] || [ "$C" = "403" ] && ok "l'admin di un'azienda non cambia le regole della piattaforma ($C)" || no "permesso" "$C"
sa POST /api/superadmin/params '{"key":"rete.proxy_fidati","value":" 10.0.0.5,10.0.0.6 "}' | py "[p['value'] for p in d['params'] if p['key']=='rete.proxy_fidati'][0]" | grep -q "^10.0.0.5, 10.0.0.6$" \
  && ok "proxy fidati salvati e normalizzati" || no "proxy" "-"
SET rete.proxy_fidati null

echo "== password =="
C=$(sac POST /api/superadmin/tenants "{\"slug\":\"px$R\",\"name\":\"Px\",\"admin_email\":\"a@px$R.test\",\"admin_password\":\"x\"}")
[ "$C" = "400" ] && ok "nuova azienda con password admin «x»: rifiutata dal server (prima accettata)" || no "admin x" "$C"
C=$(code A POST /api/users "{\"email\":\"acc@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"\\u00e0\\u00e8\\u00ec\\u00f2\\u00f9\"}")
[ "$C" = "400" ] && ok "password iniziale di 5 lettere accentate (10 byte): rifiutata, si contano i caratteri" || no "byte/caratteri" "$C"
SET sicurezza.password_iniziale_min 12
C1=$(code A POST /api/users "{\"email\":\"u1@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"Undici1234x\"}")
C2=$(code A POST /api/users "{\"email\":\"u2@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"Dodici12345x\"}")
[ "$C1$C2" = "400200" ] && ok "minimo iniziale 12: 11 caratteri no, 12 sì" || no "minimo iniziale" "$C1 $C2"
SET sicurezza.password_min 12
login U "u2@$SLUG.test" Dodici12345x >/dev/null
E=$(call U POST /api/me/password '{"current":"Dodici12345x","new":"Undici1234y"}')
echo "$E" | grep -q "almeno 12 caratteri" && ok "cambio della propria password con minimo 12: 11 caratteri rifiutati, messaggio col numero" || no "cambio password" "$E"
UID3=$(call A POST /api/users "{\"email\":\"inv@$SLUG.test\",\"role\":\"lavoratore\"}" | py "d['id']")
SET sicurezza.invito_giorni 2
INV=$(call A POST "/api/users/$UID3/invite")
TOK=$(echo "$INV" | py "d['invite_path'].split('token=')[1]")
echo "$INV" | py "d['valid_days']" | grep -q "^2$" && [ "$(q "SELECT round(extract(epoch FROM expires_at-now())/86400) FROM app.user_invites WHERE user_id='$UID3' AND used_at IS NULL AND expires_at>now()")" = "2" ] \
  && ok "invito con validità 2 giorni: scadenza nel DB fra 2 giorni (prima 7 fissi)" || no "giorni invito" "$INV"
curl -s "$BASE/api/invite/check?slug=$SLUG&token=$TOK" | py "d['valid'], d['password_min']" | grep -q "^True 12$" && ok "pagina di invito: riceve il minimo in uso (12)" || no "invite check" "-"
C=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$BASE/api/invite/accept" -H 'content-type: application/json' -d "{\"slug\":\"$SLUG\",\"token\":\"$TOK\",\"password\":\"Undici1234x\"}")
C2=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$BASE/api/invite/accept" -H 'content-type: application/json' -d "{\"slug\":\"$SLUG\",\"token\":\"$TOK\",\"password\":\"Dodici12345x\"}")
[ "$C$C2" = "400200" ] && ok "accetta invito: 11 caratteri no, 12 sì" || no "accetta invito" "$C $C2"
curl -s "$BASE/api/policy" | py "d['password_min'], d['invite_days']" | grep -q "^12 2$" && ok "regole pubbliche aggiornate subito (12, 2 giorni)" || no "policy aggiornata" "-"
C=$(sac POST /api/superadmin/admins '{"email":"x@sa.test","password":"Corta123456"}')
[ "$C" = "400" ] && ok "nuovo superadmin con 11 caratteri: rifiutato" || no "superadmin" "$C"
SET sicurezza.password_min null; SET sicurezza.password_iniziale_min null; SET sicurezza.invito_giorni null

echo "== limite dei tentativi di accesso =="
call A POST /api/users "{\"email\":\"t@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"Tentativi123\"}" >/dev/null
SET sicurezza.accesso_tentativi_indirizzo 3; SET sicurezza.accesso_blocco_min 1
for i in 1 2 3; do login T "t@$SLUG.test" sbagliata1 198.51.100.7 >/dev/null; done
C=$(login T "t@$SLUG.test" Tentativi123 198.51.100.7)
RA=$(curl -s -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -H "x-forwarded-for: 198.51.100.7" -d "{\"email\":\"t@$SLUG.test\",\"password\":\"Tentativi123\"}" | py "d.get('retry_after',0)")
[ "$C" = "429" ] && [ "$RA" -le 61 ] && [ "$RA" -ge 1 ] && ok "3 tentativi sbagliati dallo stesso indirizzo: bloccato anche con la password giusta, per ≤ 1 minuto ($RA s; prima 5 tentativi e 5 minuti)" || no "blocco per indirizzo" "$C ra=$RA"
C=$(login T "t@$SLUG.test" Tentativi123 198.51.100.8)
[ "$C" = "200" ] && ok "dallo stesso account ma da un altro indirizzo si entra" || no "altro indirizzo" "$C"
q "DELETE FROM app.login_throttle WHERE key LIKE '%$SLUG%'" >/dev/null
SET sicurezza.accesso_tentativi_indirizzo 10; SET sicurezza.accesso_tentativi_utenza 5
for i in 1 2 3 4 5; do login T "t@$SLUG.test" sbagliata1 "203.0.113.$i" >/dev/null; done
# AC-22 (decisione PO 30/11/2026): il blocco per persona ferma le password sbagliate, mai quella giusta
C=$(login T "t@$SLUG.test" sbagliata2 203.0.113.98)
[ "$C" = "429" ] && ok "5 tentativi sbagliati da 5 indirizzi diversi: la persona è bloccata ovunque per le password sbagliate" || no "blocco per persona" "$C"
C=$(login T "t@$SLUG.test" Tentativi123 203.0.113.99)
[ "$C" = "200" ] && ok "AC-22: con la password giusta la persona entra anche durante il blocco per persona" || no "password giusta in blocco" "$C"
q "DELETE FROM app.login_throttle WHERE key LIKE '%$SLUG%'" >/dev/null
SET sicurezza.accesso_tentativi_indirizzo null; SET sicurezza.accesso_tentativi_utenza null; SET sicurezza.accesso_blocco_min null
for i in 1 2 3; do login T "t@$SLUG.test" sbagliata1 198.51.100.9 >/dev/null; done
C=$(login T "t@$SLUG.test" Tentativi123 198.51.100.9)
[ "$C" = "200" ] && ok "tornati ai valori iniziali: 3 errori non bloccano più (ne servono 5)" || no "ripristino" "$C"

echo "== tentativi dei dispositivi =="
C=$(sac POST /api/superadmin/params '{"key":"dispositivi.tentativi_giorni","value":0}')
[ "$C" = "400" ] && ok "conservazione dei tentativi: 0 giorni rifiutato" || no "tentativi giorni" "$C"

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
