#!/usr/bin/env bash
# ESCALATION ISOLATA (03/12/2026): un canale di consegna lento NON deve fermare i controlli che aprono
# gli allarmi salva-vita, né la consegna degli allarmi delle altre aziende.
# Prima la consegna girava dentro il ciclo del worker: con il relay email a 7 s per invio, i check-in
# scaduti, l'immobilità e il silenzio dei dispositivi di TUTTE le aziende aspettavano minuti.
#  - azienda A «lenta»: 4 SOS, consegna email verso un relay che risponde dopo 7 s
#  - azienda B: check-in scaduto -> allarme entro pochi secondi; SOS -> primo invio entro pochi secondi
#  - Sistema: voce «Ciclo di consegna degli allarmi ai reperibili» presente e verde
# Richiede TEST_CLOCK=1 (sposta l'orologio di 2 minuti) e YW_SEED_DEMO=1 (superadmin di QA).
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/lib/sa.sh"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" 2>/dev/null | head -1 | tr -d '\r'; }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
now_ms(){ python -c 'import time;print(int(time.time()*1000))'; }
J=$(mktemp -d); PORT=18097; R=$(python -c 'import random;print(random.randint(100000,999999))')

# relay email finto e LENTO: risponde 200 dopo 7 s, conta le richieste
cat > "$J/slow.py" <<'EOF'
import http.server,sys,time,threading
n=0; lock=threading.Lock()
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        global n
        self.rfile.read(int(self.headers.get("content-length",0)))
        with lock:
            n+=1; open(sys.argv[2],"w").write(str(n))
        time.sleep(7); self.send_response(200); self.end_headers(); self.wfile.write(b"ok")
    def log_message(self,*a): pass
http.server.ThreadingHTTPServer(("127.0.0.1",int(sys.argv[1])),H).serve_forever()
EOF
echo 0 > "$J/hits"
python "$(cygpath -w "$J/slow.py" 2>/dev/null || echo "$J/slow.py")" $PORT "$(cygpath -w "$J/hits" 2>/dev/null || echo "$J/hits")" >/dev/null 2>&1 & SLOW=$!
hits(){ cat "$J/hits" 2>/dev/null || echo 0; }

curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
HAD_RELAY=$(q "SELECT count(*) FROM app.delivery_channels WHERE key='YW_ESC_SMTP_RELAY_URL'")
mk_tenant(){ SA POST /api/superadmin/tenants "{\"slug\":\"$1\",\"name\":\"Prova escalation $1\",\"admin_email\":\"a@$1.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\"]}" | py "d.get('id','')"; }
SA_=esa$R; SB_=esb$R
TA=$(mk_tenant "$SA_"); TB=$(mk_tenant "$SB_")
cleanup(){
  kill $SLOW 2>/dev/null
  [ "$HAD_RELAY" = "0" ] && SA POST /api/superadmin/channels '{"key":"YW_ESC_SMTP_RELAY_URL","value":null}' >/dev/null
  [ -n "$TA" ] && SA DELETE "/api/superadmin/tenants/$TA" "{\"slug\":\"$SA_\"}" >/dev/null
  [ -n "$TB" ] && SA DELETE "/api/superadmin/tenants/$TB" "{\"slug\":\"$SB_\"}" >/dev/null
  rm -rf "$J"; }
trap cleanup EXIT INT TERM
[ -n "$TA" ] && [ -n "$TB" ] && ok "due aziende di prova create" || { no "aziende" "A=$TA B=$TB"; echo "escalation-isolation: $PASS passed, $FAIL failed"; exit 1; }
if [ "$HAD_RELAY" != "0" ]; then no "relay email già impostato dal superadmin: la prova non lo sovrascrive" "-"; echo "escalation-isolation: $PASS passed, $FAIL failed"; exit 1; fi
SA POST /api/superadmin/channels "{\"key\":\"YW_ESC_SMTP_RELAY_URL\",\"value\":\"http://127.0.0.1:$PORT/\"}" >/dev/null

login(){ curl -s -o /dev/null -c "$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $2" -d "{\"email\":\"$3\",\"password\":\"$4\"}"; }
as(){ local jar=$1 slug=$2; shift 2; curl -s -b "$jar" -H "x-tenant-slug: $slug" -H "x-csrf-token: $(awk '$6=="yw_csrf"{print $7}' "$jar" | tail -1)" -H 'content-type: application/json' "$@"; }
login "$J/aa" "$SA_" "a@$SA_.test" DirectPass9; login "$J/ab" "$SB_" "a@$SB_.test" DirectPass9
for i in 1 2 3 4; do as "$J/aa" "$SA_" -X POST "$BASE/api/users" -d "{\"email\":\"w$i@$SA_.test\",\"role\":\"lavoratore\",\"password\":\"WorkPass9x\"}" >/dev/null; done
as "$J/ab" "$SB_" -X POST "$BASE/api/users" -d "{\"email\":\"w1@$SB_.test\",\"role\":\"lavoratore\",\"password\":\"WorkPass9x\"}" >/dev/null
login "$J/wb" "$SB_" "w1@$SB_.test" WorkPass9x

echo "== A: 4 SOS con il relay email lento (7 s per invio) =="
for i in 1 2 3 4; do login "$J/w$i" "$SA_" "w$i@$SA_.test" WorkPass9x; as "$J/w$i" "$SA_" -X POST "$BASE/api/sos" -d '{"lat":45.46,"lon":9.19}' >/dev/null; done
NA=$(q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TA' AND etype='sos' AND state<>'chiuso'")
[ "$NA" = "4" ] && ok "azienda A: 4 SOS aperti" || no "SOS di A" "$NA"
for i in $(seq 1 20); do [ "$(hits)" -ge 1 ] && break; sleep 0.5; done
[ "$(hits)" -ge 1 ] && ok "la consegna di A è partita verso il relay lento ($(hits) richieste)" || no "relay lento non raggiunto" "$(hits)"

echo "== B: check-in scaduto mentre A consegna =="
CID=$(as "$J/wb" "$SB_" -X POST "$BASE/api/checkins" -d '{"minutes":1}' | py "d.get('id','')")
[ -n "$CID" ] && ok "azienda B: check-in di 1 minuto" || no "check-in" "-"
curl -s -o /dev/null -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d '{"seconds":120}'
T0=$(now_ms); GOT=""
for i in $(seq 1 60); do
  GOT=$(q "SELECT count(*) FROM app.incidents WHERE tenant_id='$TB' AND etype='mancato_checkin'"); [ "$GOT" = "1" ] && break; sleep 0.5; done
DT=$(( $(now_ms) - T0 ))
[ "$GOT" = "1" ] && [ "$DT" -le 12000 ] && ok "check-in scaduto di B: allarme aperto in $((DT/1000)),$(( (DT%1000)/100 )) s mentre A aspetta il relay (limite 12 s)" \
  || no "allarme del check-in di B in ritardo o assente" "allarmi=$GOT dopo ${DT} ms"

echo "== B: SOS consegnato subito, senza aspettare A =="
IB=$(as "$J/wb" "$SB_" -X POST "$BASE/api/sos" -d '{"lat":45.47,"lon":9.20}' | py "d.get('incident_id','')")
T1=$(now_ms); D=0
for i in $(seq 1 40); do
  D=$(q "SELECT count(*) FROM app.esc_delivery_log WHERE tenant_id='$TB' AND incident_id='$IB'"); [ "${D:-0}" -ge 1 ] && break; sleep 0.5; done
DT=$(( $(now_ms) - T1 ))
[ -n "$IB" ] && [ "${D:-0}" -ge 1 ] && [ "$DT" -le 10000 ] && ok "SOS di B: primo invio della catena in $((DT/1000)) s (limite 10 s), A ancora in consegna" \
  || no "SOS di B non consegnato in tempo" "invii=$D dopo ${DT} ms"

echo "== A non resta indietro =="
for i in $(seq 1 30); do [ "$(hits)" -ge 2 ] && break; sleep 1; done
[ "$(hits)" -ge 2 ] && ok "anche A continua a consegnare ($(hits) richieste al relay)" || no "consegna di A ferma" "$(hits)"

echo "== Sistema =="
S=$(SA GET /api/superadmin/system)
echo "$S" | py "[c['severity'] for c in d.get('checks',[]) if c.get('kind')=='esc_loop']" | grep -q "'ok'" \
  && ok "Sistema: «Ciclo di consegna degli allarmi ai reperibili» presente e verde" || no "controllo esc_loop" "$(echo "$S" | head -c 300)"
echo "$S" | py "[c['severity'] for c in d.get('checks',[]) if c.get('kind')=='worker']" | grep -q "'ok'" \
  && ok "Sistema: il worker resta verde mentre il relay è lento" || no "worker non verde" "-"

echo "escalation-isolation: $PASS passed, $FAIL failed"
[ "$FAIL" = "0" ]
