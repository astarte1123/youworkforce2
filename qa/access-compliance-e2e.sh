#!/usr/bin/env bash
# Lotto D4 (decisioni PO del 30/11/2026: accesso e compliance). Effetto reale di ogni decisione:
#  - AC-21/UI-12 MFA tramite Autentika: con Autentika attivo chi amministra (tenant_admin o *.manage)
#                non amministra con la password; con la password resta SOLO la gestione degli allarmi
#                salva-vita (mai chiusi fuori); chi amministra senza gestire allarmi è rifiutato; con
#                Autentika amministra; vie d'emergenza: impersonazione del superadmin e Autentika spento
#  - AC-22      il blocco per utenza non ferma mai la password giusta (rallenta solo quelle sbagliate);
#                il blocco per indirizzo resta
#  - AC-06      catena di impronte del registro attività su autore/dettaglio pseudonimizzati: integra,
#                l'anonimizzazione GDPR non la rompe, una modifica o una riga tolta sì; verifica superadmin
#  - AC-23      registro di un'azienda eliminata: resta per il periodo dei Parametri, poi cancellato
#  - AI-07      cambio di fornitore o server AI = processi con dati personali spenti fino a nuova conferma
#                con il nome del fornitore
#  - AI-12      fornitore AI solo https; http solo loopback o rete interna dichiarata; link-local e
#                metadati del cloud sempre bloccati; nessun reindirizzamento seguito
# Tenant usa-e-getta (eliminati e, a fine prova, cancellati anche dal registro). Finto fornitore AI e
# finto Autentika locali: nessuna connessione esterna, nessun dato reale. Orologio reale: il tempo di
# conservazione si simula spostando indietro la data di eliminazione dell'azienda.
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
MPORT="${MPORT:-9094}"
M="http://127.0.0.1:18097"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sql(){ MSYS_NO_PATHCONV=1 docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" 2>&1 | head -1 | tr -d '\r'; }
J=$(mktemp -d)
# ---- finto fornitore AI (OpenAI-compatibile): registra le richieste; /redir rimanda altrove ----
cat > "$J/mock.py" <<'PY'
import http.server, json, sys
LOG = sys.argv[2]
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_POST(self):
        raw=self.rfile.read(int(self.headers.get('content-length',0))).decode('utf-8','ignore')
        with open(LOG,'a',encoding='utf-8') as f: f.write(self.path+'\n')
        if self.path.startswith('/redir'):
            self.send_response(307); self.send_header('location','http://127.0.0.1:%s/target/v1/chat/completions' % sys.argv[1]); self.send_header('content-length','0'); self.end_headers(); return
        b=json.dumps({"choices":[{"message":{"role":"assistant","content":"ok"}}]}).encode()
        self.send_response(200); self.send_header('content-type','application/json'); self.send_header('content-length',str(len(b))); self.end_headers(); self.wfile.write(b)
http.server.HTTPServer(('127.0.0.1',int(sys.argv[1])),H).serve_forever()
PY
: > "$J/req.log"
python -I "$J/mock.py" "$MPORT" "$J/req.log" & MOCK=$!
OIDC_PID=""
if ! curl -s -o /dev/null --max-time 2 "$M/.well-known/jwks.json"; then
  python -I qa/oidc_mock.py 18097 & OIDC_PID=$!
  for i in $(seq 1 30); do curl -s -o /dev/null --max-time 1 "$M/.well-known/jwks.json" && break; sleep 0.3; done
fi
sleep 1
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d '{"email":"admin@loneworker.eu","password":"admin"}'
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
SAC(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="acc$R"; SLUG2="acd$R"
TID=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG\",\"name\":\"Acc $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"assistant\"]}" | py "d.get('id','')")
TID2=""
cleanup(){ kill $MOCK 2>/dev/null; [ -n "$OIDC_PID" ] && kill $OIDC_PID 2>/dev/null
  SA DELETE "/api/superadmin/tenants/$TID" "{\"slug\":\"$SLUG\"}" >/dev/null
  [ -n "$TID2" ] && SA DELETE "/api/superadmin/tenants/$TID2" "{\"slug\":\"$SLUG2\"}" >/dev/null
  # le prove hanno manomesso apposta la catena di questa azienda: il suo registro si cancella subito
  # (data di eliminazione spostata oltre il periodo di conservazione), come farebbe il giro automatico
  sql "UPDATE app.audit_chain SET tenant_deleted_at=now()-interval '4000 days' WHERE chain IN ('$TID','${TID2:-x}')" >/dev/null
  SA POST /api/superadmin/audit-retention/deleted-tenants >/dev/null
  sql "DELETE FROM app.login_throttle WHERE key LIKE '%$SLUG%'" >/dev/null
  rm -rf "$J"; }
trap cleanup EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
# accesso: $1 jar, $2 email, $3 password, $4 indirizzo (X-Forwarded-For, dal loopback è fidato), $5 client
login(){ curl -s -o "$J/$1.body" -w "%{http_code}" -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" \
  -H "x-forwarded-for: ${4:-192.0.2.10}" -d "{\"email\":\"$2\",\"password\":\"$3\"${5:+,\"client\":\"$5\"}}"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
login A "a@$SLUG.test" DirectPass9 >/dev/null
mk(){ call A POST /api/users "{\"email\":\"$1\",\"role\":\"$2\",\"password\":\"WorkPass9x\"${3:+,\"phone\":\"$3\"}}" | py "d.get('id','')"; }
W=$(mk "w@$SLUG.test" lavoratore); O=$(mk "op@$SLUG.test" operatore); P=$(mk "plan@$SLUG.test" pianificatore)
X=$(mk "mario.rossi@$SLUG.test" lavoratore "+393331234567"); Y=$(mk "anna.mario.rossi@$SLUG.test" lavoratore)
[ -n "$W" ] && [ -n "$O" ] && [ -n "$P" ] && [ -n "$X" ] && [ -n "$Y" ] || no "utenti di prova" "$W $O $P $X $Y"

echo "== AC-22: il blocco per utenza non ferma la password giusta =="
for i in $(seq 1 21); do login Z "w@$SLUG.test" sbagliata$i "203.0.113.$i" >/dev/null; done
[ "$(sql "SELECT blocked_until > now() FROM app.login_throttle WHERE key='acct|$SLUG|w@$SLUG.test'")" = "t" ] \
  && ok "21 tentativi sbagliati da 21 indirizzi diversi: utenza del lavoratore bloccata" || no "blocco utenza" "-"
T0=$(date +%s); C=$(login Z "w@$SLUG.test" ancorasbagliata "203.0.113.99"); T1=$(date +%s)
[ "$C" = "429" ] && [ "$(py "d.get('scope')" < "$J/Z.body")" = "account" ] && ok "password sbagliata durante il blocco: respinta (429, blocco sull'utenza)" || no "sbagliata in blocco" "$C $(cat $J/Z.body)"
[ $((T1-T0)) -ge 2 ] && ok "password sbagliata durante il blocco: risposta rallentata ($((T1-T0)) s)" || no "rallentamento" "$((T1-T0))"
C=$(login W "w@$SLUG.test" WorkPass9x "203.0.113.100" app); [ "$C" = "200" ] && ok "password GIUSTA durante il blocco sull'utenza: il lavoratore entra" || no "password giusta" "$C $(cat $J/W.body)"
C=$(code W POST /api/sos "{\"client_key\":\"acc-$R-sos\"}"); [ "$C" = "200" ] && ok "appena entrato il lavoratore manda l'SOS" || no "sos" "$C"
ISOS=$(sql "SELECT id FROM app.incidents WHERE tenant_id='$TID' AND etype='sos' ORDER BY opened_at DESC LIMIT 1")
[ -n "$ISOS" ] && ok "SOS registrato come allarme" || no "allarme sos" "-"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='login_ok' AND detail::text LIKE '%password giusta durante il blocco%'")" = "1" ] \
  && ok "registro: accesso riuscito durante il blocco annotato" || no "audit blocco" "-"
for i in 1 2 3 4 5 6; do login Z "op@$SLUG.test" sbagliata "198.51.100.7" >/dev/null; done
C=$(login Z "op@$SLUG.test" WorkPass9x "198.51.100.7"); [ "$C" = "429" ] && [ "$(py "d.get('scope')" < "$J/Z.body")" = "ip" ] \
  && ok "blocco per indirizzo invariato: dallo stesso indirizzo anche la password giusta aspetta" || no "blocco ip" "$C $(cat $J/Z.body)"

echo "== AC-06: catena di impronte del registro attività =="
V=$(SA GET "/api/superadmin/audit-chain/verify?chain=$TID")
echo "$V" | py "d['ok'] and d['chains'][0]['rows']>5 and d['chains'][0]['altered_rows']==0" | grep -q True && ok "catena dell'azienda integra (verifica superadmin)" || no "verifica" "$V"
C=$(code A GET "/api/superadmin/audit-chain/verify"); [ "$C" = "401" ] || [ "$C" = "403" ] && ok "verifica solo per il superadmin" || no "verifica permesso" "$C"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND (chain_seq IS NULL OR row_hash IS NULL)")" = "0" ] && ok "ogni riga nuova entra nella catena (sequenza e impronta)" || no "righe fuori catena" "-"
FP=$(sql "SELECT detail_fp FROM app.audit_log WHERE tenant_id='$TID' AND action='create_user' AND detail::text LIKE '%mario.rossi@%' AND detail::text NOT LIKE '%anna.%' LIMIT 1")
echo "$FP" | grep -q "fp:" && ! echo "$FP" | grep -q "mario.rossi@" && ok "impronta calcolata sull'email pseudonimizzata (mai in chiaro)" || no "pseudonimo" "$FP"
C=$(code A POST "/api/gdpr/anonymize/$X"); [ "$C" = "200" ] && ok "GDPR: persona anonimizzata" || no "anonimizza" "$C"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND detail::text LIKE '%mario.rossi@$SLUG.test%' AND detail::text NOT LIKE '%anna.mario%'")" = "0" ] && ok "email in chiaro tolta dal registro" || no "email rimasta" "-"
V=$(SA GET "/api/superadmin/audit-chain/verify?chain=$TID")
echo "$V" | py "d['ok'] and d['chains'][0]['anonymized_rows']>=1 and d['chains'][0]['altered_rows']==0" | grep -q True && ok "dopo l'anonimizzazione la catena resta integra (righe anonimizzate contate a parte)" || no "catena dopo gdpr" "$V"
E=$(MSYS_NO_PATHCONV=1 docker exec -i ywdb psql -U postgres -d youworkforce -c "UPDATE app.audit_log SET detail='{}' WHERE tenant_id='$TID' AND action='create_user'" 2>&1)
echo "$E" | grep -q "YW_AUDIT_APPEND_ONLY" && ok "modifica diretta del registro rifiutata (sola aggiunta)" || no "append-only" "$E"
E=$(MSYS_NO_PATHCONV=1 docker exec -i ywdb psql -U postgres -d youworkforce -c "BEGIN; SET LOCAL app.audit_maintenance='on'; UPDATE app.audit_log SET row_hash='x' WHERE tenant_id='$TID' AND action='create_user'; COMMIT;" 2>&1)
echo "$E" | grep -q "YW_AUDIT_CHAIN" && ok "le impronte della catena non si riscrivono nemmeno in manutenzione" || no "catena protetta" "$E"
RID=$(sql "SELECT id FROM app.audit_log WHERE tenant_id='$TID' AND action='create_user' AND detail::text LIKE '%op@$SLUG.test%' LIMIT 1")
OLD=$(sql "SELECT actor FROM app.audit_log WHERE id='$RID'")
sql "BEGIN; SET LOCAL app.audit_maintenance='on'; UPDATE app.audit_log SET actor='qualcun-altro@$SLUG.test' WHERE id='$RID'; COMMIT;" >/dev/null
V=$(SA GET "/api/superadmin/audit-chain/verify?chain=$TID")
echo "$V" | py "(not d['ok']) and d['chains'][0]['altered_rows']==1" | grep -q True && ok "autore cambiato a mano: la verifica lo segnala" || no "manomissione autore" "$V"
sql "BEGIN; SET LOCAL app.audit_maintenance='on'; UPDATE app.audit_log SET actor='$OLD' WHERE id='$RID'; COMMIT;" >/dev/null
SA GET "/api/superadmin/audit-chain/verify?chain=$TID" | py "d['ok']" | grep -q True && ok "autore rimesso com'era: catena di nuovo integra" || no "ripristino" "-"
SEQ=$(sql "SELECT chain_seq FROM app.audit_log WHERE id='$RID'")
sql "BEGIN; SET LOCAL app.audit_maintenance='on'; DELETE FROM app.audit_log WHERE id='$RID'; COMMIT;" >/dev/null
V=$(SA GET "/api/superadmin/audit-chain/verify?chain=$TID")
echo "$V" | py "(not d['ok']) and d['chains'][0]['broken_at_seq']==$SEQ" | grep -q True && ok "riga tolta a mano dal mezzo: catena rotta in quel punto (riga n. $SEQ)" || no "riga tolta" "$V"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id IS NULL AND action='audit_chain_verify' AND at > now()-interval '5 minutes'")" -ge 1 ] && ok "ogni verifica registrata nel registro della piattaforma" || no "audit verifica" "-"

echo "== AC-21 / UI-12: MFA tramite Autentika =="
login W2 "w@$SLUG.test" WorkPass9x "192.0.2.20" app >/dev/null
CFG(){ echo "{\"issuer\":\"$M\",\"client_id\":\"ywf-test\",\"client_secret\":\"s3cret\",\"redirect_uri\":\"$BASE/api/auth/oidc/callback\",\"resource\":\"ywf\",\"enabled\":$1,\"jit\":false,\"role_map\":{\"admin\":\"tenant_admin\",\"member\":\"lavoratore\"}}"; }
C=$(code A GET /api/users); [ "$C" = "200" ] && ok "senza Autentika l'amministratore amministra con la password" || no "admin prima" "$C"
SA POST "/api/superadmin/tenants/$TID/autentika" "$(CFG true)" | py "d['ok']" | grep -q True && ok "Autentika attivato per l'azienda" || no "config autentika" "-"
curl -s "$BASE/api/auth/providers?tenant=$SLUG" | py "d['autentika'] and d['admin_password']==False" | grep -q True && ok "pagina di accesso: amministratori indirizzati ad Autentika" || no "providers" "-"
B=$(call A GET /api/users); C=$(code A GET /api/users)
[ "$C" = "403" ] && echo "$B" | py "d.get('autentika_required')" | grep -q True && ok "sessione con password aperta prima: amministrazione bloccata («entra con Autentika»)" || no "sessione vecchia" "$C $B"
C=$(login A2 "a@$SLUG.test" DirectPass9); [ "$C" = "200" ] && py "d['admin_via_autentika']" < "$J/A2.body" | grep -q True && ok "amministratore con la password: entra, ma solo per gli allarmi" || no "login admin" "$C $(cat $J/A2.body)"
ME=$(call A2 GET /api/me)
echo "$ME" | py "d['password_limited'] and 'admin' not in d['caps'] and not any(c.endswith('.manage') for c in d['caps']) and 'incidents.handle' in d['caps']" | grep -q True \
  && ok "/me: accesso limitato (banner), nessun permesso di amministrazione, gestione allarmi sì" || no "me limitato" "$ME"
for ep in "GET /api/users" "GET /api/settings/params" "POST /api/users"; do set -- $ep
  C=$(code A2 $1 $2 '{"email":"x@x.test","role":"lavoratore","password":"WorkPass9x"}'); [ "$C" = "403" ] && ok "password, $1 $2: bloccato" || no "admin pw $2" "$C"; done
call A2 GET /api/incidents | py "any(i['id']=='$ISOS' for i in d)" | grep -q True && ok "con la password la Centrale vede l'SOS (allarmi mai chiusi fuori)" || no "centrale" "-"
C=$(code A2 POST "/api/incidents/$ISOS/ack"); [ "$C" = "200" ] && ok "con la password l'amministratore prende in carico l'SOS" || no "ack" "$C"
C=$(login O2 "op@$SLUG.test" WorkPass9x "192.0.2.30"); [ "$C" = "200" ] && ok "operatore di Centrale (ha un permesso *.manage): entra con la password" || no "login operatore" "$C"
C=$(code O2 GET /api/devices); [ "$C" = "403" ] && ok "operatore con la password: niente gestione dispositivi (*.manage)" || no "operatore manage" "$C"
C=$(code O2 POST "/api/incidents/$ISOS/close" '{"outcome":"prova conclusa"}'); [ "$C" = "200" ] && ok "operatore con la password: chiude l'allarme con l'esito" || no "close" "$C"
C=$(login P2 "plan@$SLUG.test" WorkPass9x "192.0.2.40"); [ "$C" = "403" ] && py "d.get('autentika_required')" < "$J/P2.body" | grep -q True \
  && ok "chi amministra senza gestire allarmi (pianificatore, sites.manage): password rifiutata" || no "pianificatore" "$C $(cat $J/P2.body)"
C=$(code W2 POST /api/sos "{\"client_key\":\"acc-$R-sos2\"}"); [ "$C" = "200" ] && ok "lavoratore: l'app di sicurezza funziona come prima con la password" || no "sos lavoratore" "$C"
C=$(login W3 "w@$SLUG.test" WorkPass9x "192.0.2.21"); C2=$(code W3 GET /api/me); [ "$C" = "200" ] && [ "$C2" = "200" ] && ok "chi non amministra entra con la password senza limiti" || no "lavoratore login" "$C $C2"
# accesso con Autentika (finto IdP locale): collegato per email verificata, ruolo YW invariato
curl -s -o /dev/null -X POST "$M/_mock/mode" -H 'content-type: application/json' -d '{"mode":"ok"}'
curl -s -o /dev/null -X POST "$M/_mock/user" -H 'content-type: application/json' -d "{\"sub\":\"user_acc$R-0000-0000-0000-000000000001\",\"email\":\"a@$SLUG.test\",\"email_verified\":true,\"roles\":[\"admin\"]}"
loc(){ curl -s -o /dev/null -D - "$@" | tr -d '\r' | awk 'tolower($1)=="location:"{print $2}'; }
rm -f "$J/AU"; L1=$(loc -c "$J/AU" "$BASE/api/auth/oidc/start?tenant=$SLUG&return_to=/app.html"); L2=$(loc "$L1"); L3=$(loc -b "$J/AU" -c "$J/AU" "$L2")
[ "$L3" = "/app.html" ] && ok "amministratore entra con Autentika (verifica in due passaggi dell'IdP)" || no "flusso autentika" "$L1 | $L2 | $L3"
C=$(code AU GET /api/users); [ "$C" = "200" ] && call AU GET /api/me | py "d['password_limited']==False and 'admin' in d['caps']" | grep -q True \
  && ok "con Autentika l'amministratore amministra" || no "admin autentika" "$C"
[ "$(sql "SELECT count(*) FROM app.sessions WHERE tenant_id='$TID' AND login_method='autentika'")" -ge 1 ] && ok "sessione registrata come nata da Autentika" || no "login_method" "-"
# via d'emergenza 1: impersonazione del superadmin (IdP mal configurato)
curl -s -o /dev/null -b "$J/sa" -c "$J/IMP" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants/$TID/impersonate" -d '{}'
C=$(code IMP GET /api/users); [ "$C" = "200" ] && ok "emergenza: il superadmin impersona l'azienda e amministra (Autentika non serve)" || no "impersonazione" "$C"
# via d'emergenza 2: il superadmin spegne Autentika -> la password torna valida per amministrare
SA POST "/api/superadmin/tenants/$TID/autentika" "$(CFG false)" >/dev/null
C=$(code A2 GET /api/users); [ "$C" = "200" ] && ok "emergenza: Autentika spento dal superadmin, la password torna ad amministrare subito" || no "autentika spento" "$C"
SA POST "/api/superadmin/tenants/$TID/autentika" "$(CFG true)" >/dev/null
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='login_ok' AND detail::text LIKE '%solo gestione degli allarmi%'")" -ge 2 ] && ok "registro: accessi con password limitati annotati" || no "audit limitato" "-"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='login_rifiutato' AND detail::text LIKE '%solo con Autentika%'")" -ge 1 ] && ok "registro: accesso con password rifiutato annotato" || no "audit rifiutato" "-"
SA POST "/api/superadmin/tenants/$TID/autentika" "$(CFG false)" >/dev/null

echo "== AI-12: indirizzo del fornitore AI =="
aiset(){ SAC POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"$1\",\"base_url\":\"$2\",\"api_key\":\"sk-mock\",\"chat_path\":\"/v1/chat/completions\"${3:+,\"onprem\":$3}}"; }
for u in "ftp://127.0.0.1:$MPORT" "http://8.8.8.8" "http://169.254.169.254/latest" "https://[fe80::1]" "http://10.20.30.40:8080/v1" "https://192.168.1.10" "http://u:p@127.0.0.1:$MPORT"; do
  C=$(aiset custom "$u"); [ "$C" = "400" ] && ok "rifiutato: $u" || no "accettato $u" "$C"; done
C=$(aiset custom "http://169.254.169.254" true); [ "$C" = "400" ] && ok "metadati del cloud rifiutati anche dichiarando la rete interna" || no "metadati onprem" "$C"
C=$(aiset custom "http://8.8.8.8" true); [ "$C" = "400" ] && ok "http verso Internet rifiutato anche dichiarando la rete interna" || no "http pubblico onprem" "$C"
B=$(SA POST "/api/superadmin/tenants/$TID/ai" '{"provider":"custom","base_url":"http://10.20.30.40:8080/v1","api_key":"sk-mock","onprem":true}')
echo "$B" | py "d['ok']" | grep -q True && ok "server nella rete interna dichiarato: ammesso" || no "onprem" "$B"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='ai_onprem_declared'")" = "1" ] && ok "dichiarazione registrata nel registro dell'azienda" || no "audit onprem" "-"
SA GET "/api/superadmin/tenants/$TID/ai" | py "d['onprem'] and d['onprem_declared_by'].startswith('superadmin:')" | grep -q True && ok "la dichiarazione mostra chi l'ha fatta" || no "onprem get" "-"
C=$(aiset openai "http://127.0.0.1:$MPORT" false); [ "$C" = "200" ] && ok "http verso la macchina stessa (loopback): ammesso" || no "loopback" "$C"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='ai_onprem_revoked'")" = "1" ] && ok "ritiro della dichiarazione registrato" || no "audit revoca" "-"
C=$(aiset openai "http://localhost:$MPORT" false); [ "$C" = "200" ] && ok "nome che si risolve sulla macchina stessa: ammesso" || no "localhost" "$C"
: > "$J/req.log"; sql "UPDATE app.ai_connections SET base_url='http://169.254.169.254' WHERE tenant_id='$TID'" >/dev/null
V=$(SA POST "/api/superadmin/tenants/$TID/ai/verify"); echo "$V" | py "d['reachable']==False and 'bloccata' in d['verdict']" | grep -q True && ok "indirizzo vietato salvato prima della regola: bloccato prima di ogni chiamata" || no "guardia runtime" "$V"
sql "UPDATE app.ai_connections SET base_url='http://127.0.0.1:$MPORT', chat_path='/redir/v1/chat/completions' WHERE tenant_id='$TID'" >/dev/null
SA POST "/api/superadmin/tenants/$TID/ai/verify" >/dev/null
grep -q "^/redir" "$J/req.log" && ! grep -q "^/target" "$J/req.log" && ok "reindirizzamento del fornitore NON seguito (niente SSRF via redirect)" || no "redirect" "$(cat $J/req.log)"
C=$(aiset openai "http://127.0.0.1:$MPORT"); [ "$C" = "200" ] || no "ripristino connessione" "$C"

echo "== AI-07: cambio di fornitore = processi con dati personali spenti =="
F=$(call A GET /api/ai/features)
echo "$F" | py "d['provider_label']=='OpenAI' and d['host']=='127.0.0.1:$MPORT'" | grep -q True && ok "l'avviso nomina fornitore e server (OpenAI, 127.0.0.1)" || no "features provider" "$F"
C=$(code A POST /api/ai/features "{\"feature\":\"agent\",\"enabled\":true,\"privacy_ack\":true,\"ack_provider\":\"deepseek\",\"ack_host\":\"api.deepseek.com\"}")
[ "$C" = "409" ] && ok "conferma data leggendo un altro fornitore: rifiutata (rileggi l'avviso)" || no "ack sbagliato" "$C"
C=$(code A POST /api/ai/features "{\"feature\":\"agent\",\"enabled\":true,\"privacy_ack\":true,\"ack_provider\":\"openai\",\"ack_host\":\"127.0.0.1:$MPORT\"}"); [ "$C" = "200" ] && ok "agente AI (dati personali) acceso confermando l'avviso con OpenAI" || no "ack" "$C"
code A POST /api/ai/features '{"feature":"sensor_suggest","enabled":true}' >/dev/null
: > "$J/req.log"; C=$(code A POST /api/ai/agent '{"goal":"riepilogo di prova"}'); grep -q "chat/completions" "$J/req.log" && ok "agente acceso: la richiesta arriva al fornitore" || no "agente on" "$C"
C=$(aiset openai "http://127.0.0.1:$MPORT"); call A GET /api/ai/features | py "d['features']['agent']" | grep -q True && ok "stesso fornitore e server salvati di nuovo: il processo resta acceso" || no "stesso fornitore" "-"
B=$(SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"deepseek\",\"base_url\":\"http://localhost:$MPORT\",\"api_key\":\"sk-mock\",\"chat_path\":\"/v1/chat/completions\"}")
echo "$B" | py "'agent' in d['personal_features_off']" | grep -q True && ok "superadmin cambia fornitore: la risposta dice quali processi sono stati spenti" || no "cambio fornitore" "$B"
F=$(call A GET /api/ai/features)
echo "$F" | py "d['features']['agent']==False and d['features']['sensor_suggest']==True and any(r['feature']=='agent' and r['previous_provider']=='OpenAI' for r in d['reconfirm']) and d['provider_label']=='DeepSeek'" | grep -q True \
  && ok "agente spento, processi senza dati personali accesi, avviso «fornitore cambiato» con il nuovo nome" || no "features dopo cambio" "$F"
: > "$J/req.log"; C=$(code A POST /api/ai/agent '{"goal":"riepilogo di prova"}'); [ "$C" != "200" ] && ! grep -q "chat/completions" "$J/req.log" && ok "effetto reale: nessun dato personale parte verso il nuovo fornitore ($C)" || no "agente dopo cambio" "$C $(cat $J/req.log)"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='ai_personal_off_provider_change'")" = "1" ] && ok "cambio registrato nel registro dell'azienda" || no "audit cambio" "-"
C=$(code A POST /api/ai/features "{\"feature\":\"agent\",\"enabled\":true,\"privacy_ack\":true,\"ack_provider\":\"deepseek\",\"ack_host\":\"localhost:$MPORT\"}"); [ "$C" = "200" ] && ok "l'amministratore riconferma l'avviso con DeepSeek" || no "riconferma" "$C"
: > "$J/req.log"; code A POST /api/ai/agent '{"goal":"riepilogo di prova"}' >/dev/null; grep -q "chat/completions" "$J/req.log" && ok "dopo la riconferma l'agente torna a funzionare" || no "agente riacceso" "-"
call A GET /api/ai/features | py "len(d['reconfirm'])==0" | grep -q True && ok "avviso «fornitore cambiato» sparito" || no "reconfirm vuoto" "-"

echo "== AC-23: registro di un'azienda eliminata =="
SA GET /api/superadmin/params | python -c "import sys,json;d=json.load(sys.stdin);a=d if isinstance(d,list) else d.get('params',d.get('items',[]));print(any(p.get('key')=='privacy.registro_azienda_eliminata_giorni' for p in a))" | grep -q True \
  && ok "periodo di conservazione nei Parametri della piattaforma" || no "parametro" "-"
TID2=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG2\",\"name\":\"Acd $R\",\"admin_email\":\"b@$SLUG2.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\"]}" | py "d.get('id','')")
curl -s -o /dev/null -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG2" -d "{\"email\":\"b@$SLUG2.test\",\"password\":\"DirectPass9\"}"
N2=$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID2'")
B=$(SA DELETE "/api/superadmin/tenants/$TID2" "{\"slug\":\"$SLUG2\"}")
echo "$B" | py "d['ok'] and d['audit_kept_days']==365" | grep -q True && ok "azienda eliminata: registro conservato 365 giorni (predefinito)" || no "delete" "$B"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID2'")" = "$N2" ] && [ "$N2" -ge 1 ] && ok "subito dopo l'eliminazione le $N2 righe del registro restano (prova)" || no "righe restano" "$N2"
B=$(SA POST /api/superadmin/audit-retention/deleted-tenants); echo "$B" | py "not any(p['tenant_id']=='$TID2' for p in d['purged'])" | grep -q True && ok "dentro il periodo il giro di conservazione non le tocca" || no "purge presto" "$B"
sql "UPDATE app.audit_chain SET tenant_deleted_at=now()-interval '366 days' WHERE chain='$TID2'" >/dev/null   # simula un anno passato
B=$(SA POST /api/superadmin/audit-retention/deleted-tenants); echo "$B" | py "any(p['tenant_id']=='$TID2' and p['rows']==$N2 for p in d['purged'])" | grep -q True && ok "oltre il periodo: registro dell'azienda eliminata cancellato" || no "purge" "$B"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID2'")" = "0" ] && ok "nessuna riga (nessuna email) dell'azienda eliminata resta" || no "righe rimaste" "-"
SA GET "/api/superadmin/audit-chain/verify?chain=$TID2" | py "d['ok'] and d['chains'][0]['rows']==0 and d['chains'][0]['purged_at'] is not None" | grep -q True && ok "della catena resta solo l'impronta finale (verifica ok)" || no "catena purgata" "-"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id IS NULL AND action='audit_deleted_tenant_purged' AND detail->>'tenant_id'='$TID2'")" = "1" ] && ok "cancellazione registrata nel registro della piattaforma" || no "audit purge" "-"
TID2=""

echo "== risultato: $PASS passati, $FAIL falliti =="
[ "$FAIL" -eq 0 ]
