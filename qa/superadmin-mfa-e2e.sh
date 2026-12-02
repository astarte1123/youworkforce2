#!/usr/bin/env bash
# SA-12 (decisione PO 25/11/2026): account superadmin gestiti dalla UI con verifica in due passaggi.
#  - creazione di un superadmin (password >= 12), attivazione TOTP, accesso con codice
#  - senza codice / codice errato / stesso codice riusato -> rifiuto
#  - disattivazione (non di sé stessi), azzeramento MFA, cambio password, audit
#  - bug 02/12/2026: la chiave in attesa resta la stessa (stessa sessione, sessione nuova, dopo la
#    scadenza della sessione di attivazione) finché non si attiva; una nuova solo con {"nuova":true};
#    dopo l'attivazione servono password + codice e la richiesta della chiave non cambia il segreto attivo
#  - superadmin dei test (qa/lib/sa.sh) solo in sviluppo; nessun test usa l'account superadmin vero
# Solo account usa-e-getta (sa*@e2e.test). Il codice si calcola con l'orologio REALE (AC-24).
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | head -1 | tr -d '[:space:]'; }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
J=$(mktemp -d)
R=$(python -c 'import random;print(random.randint(100000,999999))'); EM="sa$R@e2e.test"; EM2="sa${R}b@e2e.test"; PW="Password-e2e-$R"
trap 'docker exec -i ywdb psql -U postgres -d youworkforce -qc "DELETE FROM app.sessions WHERE email IN ('"'"'$EM'"'"','"'"'$EM2'"'"'); DELETE FROM app.superadmins WHERE email IN ('"'"'$EM'"'"','"'"'$EM2'"'"')" >/dev/null; rm -rf "$J"' EXIT
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
sa(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' "$@"; }
sac(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' "$@"; }
login(){ curl -s -c "$J/n" -w "\n%{http_code}" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$1"; }
NC(){ awk '$6=="yw_csrf"{print $7}' "$J/n" | tail -1; }
na(){ curl -s -b "$J/n" -H "x-csrf-token: $(NC)" -H 'content-type: application/json' "$@"; }
# AC-24: il codice si verifica con l'orologio REALE del server (mai il TEST_CLOCK)
srvnow(){ python -c "import datetime;print(datetime.datetime.now(datetime.timezone.utc).isoformat())"; }
totp(){ python - "$1" "$2" "${3:-0}" <<'PY'
import sys,hmac,hashlib,base64,struct,datetime
sec,now,off=sys.argv[1],sys.argv[2],int(sys.argv[3])
t=datetime.datetime.fromisoformat(now.replace('Z','+00:00')[:26]+'+00:00').timestamp()
k=base64.b32decode(sec+'='*(-len(sec)%8)); step=int(t//30)+off
h=hmac.new(k,struct.pack('>Q',step),hashlib.sha1).digest(); o=h[19]&15
print('%06d'%((struct.unpack('>I',h[o:o+4])[0]&0x7fffffff)%1000000))
PY
}

C=$(sac -X POST "$BASE/api/superadmin/admins" -d "{\"email\":\"$EM\",\"password\":\"corta\"}"); [ "$C" = "400" ] && ok "password sotto i 12 caratteri rifiutata" || no "pw corta" "$C"
NID=$(sa -X POST "$BASE/api/superadmin/admins" -d "{\"email\":\"$EM\",\"password\":\"$PW\"}" | py "d['id']")
[ -n "$NID" ] && ok "nuovo superadmin creato" || no "crea" "-"
C=$(sac -X POST "$BASE/api/superadmin/admins" -d "{\"email\":\"$EM\",\"password\":\"$PW\"}"); [ "$C" = "409" ] && ok "email doppia: 409" || no "dup" "$C"

OUT=$(login "{\"email\":\"$EM\",\"password\":\"$PW\"}"); [ "$(echo "$OUT" | tail -1)" = "200" ] && ok "primo accesso con la password" || no "login" "$OUT"
SEC=$(na -X POST "$BASE/api/superadmin/mfa/setup" | py "d['secret']")
[ ${#SEC} -ge 32 ] && ok "segreto TOTP generato (chiave da inserire nell'app)" || no "setup" "$SEC"
case "$(q "SELECT totp_pending FROM app.superadmins WHERE email='$EM'")" in enc:v3:*) ok "segreto in attesa cifrato nel DB";; *) no "cifratura" "-";; esac
C=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/n" -H "x-csrf-token: $(NC)" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/mfa/enable" -d '{"code":"000000"}')
[ "$C" = "400" ] && ok "codice di attivazione errato rifiutato" || no "enable bad" "$C"
NOW=$(srvnow); CODE=$(totp "$SEC" "$NOW")
na -X POST "$BASE/api/superadmin/mfa/enable" -d "{\"code\":\"$CODE\"}" | grep -q '"ok":true' && ok "verifica in due passaggi attivata" || no "enable" "-"

OUT=$(login "{\"email\":\"$EM\",\"password\":\"$PW\"}")
[ "$(echo "$OUT" | tail -1)" = "401" ] && echo "$OUT" | grep -q mfa_required && ok "senza codice: 401 con richiesta del codice" || no "no otp" "$OUT"
OUT=$(login "{\"email\":\"$EM\",\"password\":\"$PW\",\"otp\":\"123456\"}"); [ "$(echo "$OUT" | tail -1)" = "401" ] && ok "codice errato: 401" || no "bad otp" "$OUT"
OUT=$(login "{\"email\":\"$EM\",\"password\":\"$PW\",\"otp\":\"$CODE\"}"); [ "$(echo "$OUT" | tail -1)" = "401" ] && ok "lo stesso codice non vale due volte (anti-replay)" || no "replay" "$OUT"
NEXT=$(totp "$SEC" "$NOW" 1)
OUT=$(login "{\"email\":\"$EM\",\"password\":\"$PW\",\"otp\":\"$NEXT\"}"); [ "$(echo "$OUT" | tail -1)" = "200" ] && ok "password + codice valido: accesso" || no "otp ok" "$OUT"
na "$BASE/api/me" | py "d['is_super']" | grep -q True && ok "sessione completa del piano di controllo" || no "sessione" "-"

sa "$BASE/api/superadmin/admins" | py "[a['mfa'] for a in d['admins'] if a['email']=='$EM'][0]" | grep -q True && ok "elenco account: MFA attiva" || no "elenco" "-"
MYID=$(sa "$BASE/api/superadmin/admins" | py "d['me']")
C=$(sac -X POST "$BASE/api/superadmin/admins/$MYID" -d '{"disabled":true}'); [ "$C" = "400" ] && ok "non ci si può disattivare da soli" || no "self disable" "$C"
sa -X POST "$BASE/api/superadmin/admins/$NID" -d '{"disabled":true}' >/dev/null
C=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/n" "$BASE/api/superadmin/tenants"); [ "$C" = "401" ] && ok "account disattivato: le sue sessioni non valgono più" || no "sessione dopo disattivazione" "$C"
OUT=$(login "{\"email\":\"$EM\",\"password\":\"$PW\",\"otp\":\"$(totp "$SEC" "$NOW" 2)\"}"); [ "$(echo "$OUT" | tail -1)" = "403" ] && ok "account disattivato: accesso rifiutato" || no "login disattivato" "$OUT"
sa -X POST "$BASE/api/superadmin/admins/$NID" -d '{"disabled":false,"reset_mfa":true}' >/dev/null
[ "$(q "SELECT totp_secret IS NULL FROM app.superadmins WHERE email='$EM'")" = "t" ] && ok "MFA azzerata da un altro superadmin (es. telefono perso)" || no "reset" "-"
C=$(sac -X POST "$BASE/api/superadmin/password" -d '{"current":"sbagliata-sbagliata","new":"Nuova-password-123"}'); [ "$C" = "403" ] && ok "cambio della propria password con quella attuale errata: 403" || no "own pw" "$C"
N=$(q "SELECT count(*) FROM app.audit_log WHERE actor LIKE 'superadmin:%' AND detail->>'account'='$EM' AND action IN ('superadmin_create','superadmin_mfa_enabled','superadmin_disable','superadmin_mfa_reset')")
[ "$N" = "4" ] && ok "creazione, attivazione MFA, disattivazione e azzeramento nel registro attività" || no "audit" "$N"

echo "== bug 02/12/2026: chiave in attesa stabile (accesso da un indirizzo non locale: MFA obbligatoria) =="
IP=203.0.113.$((R%200+20))
sa -X POST "$BASE/api/superadmin/admins" -d "{\"email\":\"$EM2\",\"password\":\"$PW\"}" >/dev/null
rlogin(){ curl -s -c "$J/$1" -w "\n%{http_code}" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -H "x-forwarded-for: $IP" -d "$2"; }
jc(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
ja(){ local j=$1; shift; curl -s -b "$J/$j" -c "$J/$j" -H "x-csrf-token: $(jc "$j")" -H 'content-type: application/json' "$@"; }
setup(){ ja "$1" -X POST "$BASE/api/superadmin/mfa/setup" ${2:+-d "$2"} | py "d.get('secret','')"; }
pend(){ q "SELECT md5(coalesce(totp_pending,'')) FROM app.superadmins WHERE email='$EM2'"; }
keygen(){ q "SELECT count(*) FROM app.audit_log WHERE action='superadmin_mfa_key_generated' AND detail->>'account'='$EM2'"; }
OUT=$(rlogin m1 "{\"email\":\"$EM2\",\"password\":\"$PW\"}"); echo "$OUT" | head -1 | py "d['role']" | grep -qx superadmin_setup \
  && ok "da fuori, senza MFA attiva: sessione solo di attivazione" || no "sessione attivazione" "$OUT"
K1=$(setup m1); P1=$(pend)
[ ${#K1} -ge 32 ] && [ "$(keygen)" = "1" ] && ok "prima apertura: chiave generata (una voce «chiave generata» nel registro)" || no "prima chiave" "${#K1} $(keygen)"
K=$(setup m1); [ "$K" = "$K1" ] && [ "$(pend)" = "$P1" ] && ok "riapertura nella stessa sessione: stessa chiave, nel DB non cambia nulla" || no "stessa sessione" "-"
K=$(setup m1 '{}'); [ "$K" = "$K1" ] && ok "corpo vuoto {}: stessa chiave" || no "corpo vuoto" "-"
OUT=$(rlogin m2 "{\"email\":\"$EM2\",\"password\":\"$PW\"}"); K=$(setup m2)
[ "$K" = "$K1" ] && [ "$(keygen)" = "1" ] && ok "nuova sessione di attivazione: stessa chiave, nessuna chiave nuova nel registro" || no "nuova sessione" "$K vs $K1"
C=$(ja m2 -o /dev/null -w "%{http_code}" -X POST "$BASE/api/superadmin/mfa/setup" -d '{"nuova":')
[ "$C" = "400" ] && [ "$(pend)" = "$P1" ] && ok "richiesta malformata: 400, chiave intatta" || no "malformata" "$C"
K2=$(setup m2 '{"nuova":true}')
[ ${#K2} -ge 32 ] && [ "$K2" != "$K1" ] && ok "«Genera una nuova chiave» ({\"nuova\":true}): chiave diversa" || no "nuova chiave" "-"
[ "$(keygen)" = "2" ] && [ "$(q "SELECT detail->>'motivo' FROM app.audit_log WHERE action='superadmin_mfa_key_generated' AND detail->>'account'='$EM2' ORDER BY at DESC LIMIT 1")" = "nuovachiaverichiesta" ] \
  && ok "nel registro: seconda chiave generata su richiesta" || no "audit nuova" "$(keygen)"
K=$(setup m1); [ "$K" = "$K2" ] && ok "anche l'altra scheda ora riceve la chiave nuova (una sola chiave in attesa)" || no "dopo nuova" "-"
C=$(ja m1 -o /dev/null -w "%{http_code}" -X POST "$BASE/api/superadmin/mfa/enable" -d "{\"code\":\"$(totp "$K1" "$(srvnow)")\"}")
[ "$C" = "400" ] && ok "il codice della chiave vecchia non attiva" || no "vecchia chiave attiva" "$C"
# la sessione di attivazione «scade» prima di premere Attiva: si rientra con la password, la chiave è la stessa
docker exec -i ywdb psql -U postgres -d youworkforce -qc "DELETE FROM app.sessions WHERE email='$EM2'" >/dev/null
C=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/m1" "$BASE/api/superadmin/mfa"); [ "$C" = "401" ] && ok "sessione di attivazione scaduta: 401" || no "scaduta" "$C"
OUT=$(rlogin m3 "{\"email\":\"$EM2\",\"password\":\"$PW\"}"); K=$(setup m3)
[ "$K" = "$K2" ] && [ "$(keygen)" = "2" ] && ok "dopo la scadenza, nuovo accesso: stessa chiave già aggiunta nell'app" || no "dopo scadenza" "$K"
NOW2=$(srvnow)
OUT=$(ja m3 -X POST "$BASE/api/superadmin/mfa/enable" -d "{\"code\":\"$(totp "$K2" "$NOW2")\"}")
echo "$OUT" | grep -q '"ok":true' && ok "codice dalla chiave rimasta uguale: verifica in due passaggi attivata" || no "enable dopo scadenza" "$OUT"
ja m3 "$BASE/api/me" | py "d['is_super']" | grep -q True && ok "la sessione di attivazione diventa completa" || no "sessione completa" "-"
[ "$(q "SELECT (totp_pending IS NULL AND totp_secret LIKE 'enc:v3:%')::text FROM app.superadmins WHERE email='$EM2'")" = "true" ] \
  && ok "segreto attivo cifrato, nessuna chiave in attesa" || no "stato DB" "-"
OUT=$(rlogin m4 "{\"email\":\"$EM2\",\"password\":\"$PW\"}"); [ "$(echo "$OUT" | tail -1)" = "401" ] && echo "$OUT" | grep -q mfa_required \
  && ok "accessi successivi: con la sola password chiede il codice" || no "solo password" "$OUT"
SH=$(q "SELECT md5(totp_secret) FROM app.superadmins WHERE email='$EM2'")
K3=$(setup m3); [ ${#K3} -ge 32 ] && [ "$K3" != "$K2" ] && [ "$(q "SELECT md5(totp_secret) FROM app.superadmins WHERE email='$EM2'")" = "$SH" ] \
  && ok "dopo l'attivazione la richiesta di una chiave non cambia il segreto attivo" || no "segreto attivo cambiato" "-"
OUT=$(rlogin m5 "{\"email\":\"$EM2\",\"password\":\"$PW\",\"otp\":\"$(totp "$K3" "$NOW2" 1)\"}"); [ "$(echo "$OUT" | tail -1)" = "401" ] \
  && ok "il codice di una chiave non attivata non fa entrare" || no "chiave non attivata" "$OUT"
OUT=$(rlogin m6 "{\"email\":\"$EM2\",\"password\":\"$PW\",\"otp\":\"$(totp "$K2" "$NOW2" 1)\"}"); [ "$(echo "$OUT" | tail -1)" = "200" ] \
  && echo "$OUT" | head -1 | py "d['role']" | grep -qx superadmin && ok "password + codice della chiave attiva: accesso completo" || no "accesso con codice" "$OUT"

echo "== superadmin dei test (qa/lib/sa.sh) =="
[ "$SA_EMAIL" = "qa-superadmin@loneworker.local" ] && ok "le suite entrano con il superadmin dei test ($SA_EMAIL)" || no "SA_EMAIL" "$SA_EMAIL"
[ "$(q "SELECT (NOT disabled AND totp_secret IS NULL)::text FROM app.superadmins WHERE email='$SA_EMAIL'")" = "true" ] \
  && ok "in sviluppo (YW_SEED_DEMO=1) il superadmin dei test esiste, attivo e senza MFA" || no "account QA" "-"
grep -q 'seed_demo.then_some((QA_SUPERADMIN_EMAIL, QA_SUPERADMIN_PASS))' "$(dirname "$0")/../core/src/main.rs" \
  && grep -q 'qa_superadmin_seed(false), None' "$(dirname "$0")/../core/src/main.rs" \
  && ok "nel codice esiste solo con YW_SEED_DEMO=1 (altrimenti disattivato; test di unità superadmin_dei_test_solo_in_sviluppo)" || no "seed QA" "-"
bash "$(dirname "$0")/real-superadmin-check.sh" | grep -q "^PASS" && ok "nessun test usa il superadmin vero (real-superadmin-check)" || no "gate" "-"
echo "superadmin-mfa: $PASS passed, $FAIL failed"
[ "$FAIL" = "0" ]
