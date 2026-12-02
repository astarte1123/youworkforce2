#!/usr/bin/env bash
# Audit 30/11/2026 (AI-01): l'assistente AI non attiva un dispositivo per un lavoratore o un gruppo
# inesistenti. Con un finto provider OpenAI-compatibile che chiede `onboard_device`:
#  - email del lavoratore inesistente: nessuna proposta, l'AI riceve l'errore
#  - email esistente: proposta creata; confermata, il badge è assegnato con il profilo di protezione
# Tenant usa-e-getta.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | head -1 | tr -d '[:space:]'; }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
J=$(mktemp -d)
cat > "$J/mock.py" <<'PY'
import http.server, json, sys
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_POST(self):
        raw=self.rfile.read(int(self.headers.get('content-length',0))).decode('utf-8','ignore')
        if '"role":"tool"' in raw:
            return self.j({"choices":[{"message":{"role":"assistant","content":"ok"}}]})
        # lotto 4: l'agente ricorda le richieste precedenti della sessione: si guarda solo l'ultima
        last=[m.get('content') or '' for m in json.loads(raw).get('messages',[]) if m.get('role')=='user'][-1:]
        em = 'fantasma@nessuno.test' if 'FANTASMA' in (last[0] if last and isinstance(last[0],str) else raw) else sys.argv[1]
        args={"model_code":"teltonika-gh-5200","external_id":"AI"+str(abs(hash(raw))%10**9),"worker_email":em,"make_profile":True}
        self.j({"choices":[{"message":{"role":"assistant","content":None,"tool_calls":[{"id":"c1","type":"function","function":{"name":"onboard_device","arguments":json.dumps(args)}}]}}]})
    def j(self,o):
        b=json.dumps(o).encode(); self.send_response(200); self.send_header('content-type','application/json')
        self.send_header('content-length',str(len(b))); self.end_headers(); self.wfile.write(b)
http.server.HTTPServer(('127.0.0.1',9098),H).serve_forever()
PY
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
S(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' "$@"; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="ao$R"
python "$J/mock.py" "w@$SLUG.test" & MOCK=$!; sleep 1
TID=$(S -X POST "$BASE/api/superadmin/tenants" -d "{\"slug\":\"$SLUG\",\"name\":\"AI $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"gps\",\"assistant\"]}" | py "d.get('id','')")
trap 'kill $MOCK 2>/dev/null; S -o /dev/null -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
S -X POST "$BASE/api/superadmin/tenants/$TID/ai" -d '{"provider":"openai","base_url":"http://127.0.0.1:9098","api_key":"sk-mock","chat_path":"/v1/chat/completions"}' >/dev/null
curl -s -o /dev/null -c "$J/A" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"a@$SLUG.test\",\"password\":\"DirectPass9\"}"
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/A" | tail -1)
  curl -s -b "$J/A" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
call POST /api/ai/features '{"feature":"agent","enabled":true,"privacy_ack":true}' >/dev/null
W=$(call POST /api/users "{\"email\":\"w@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"WorkPass9x\"}" | py "d['id']")

R1=$(call POST /api/ai/agent '{"goal":"attiva il badge per FANTASMA"}')
echo "$R1" | py "len(d.get('pending',[]))" | grep -q "^0$" && [ "$(q "SELECT count(*) FROM app.ai_agent_pending WHERE tenant_id='$TID'")" = "0" ] \
  && ok "lavoratore inesistente: nessuna proposta di attivazione (l'AI riceve l'errore)" || no "proposta fantasma" "$(echo "$R1" | head -c 300)"
[ "$(q "SELECT count(*) FROM app.devices WHERE tenant_id='$TID' AND source='gps'")" = "0" ] && ok "nessun badge attivato senza lavoratore" || no "badge scoperto" "-"

R2=$(call POST /api/ai/agent '{"goal":"attiva il badge per il lavoratore"}')
PID=$(echo "$R2" | py "[p['id'] for p in d.get('pending',[]) if p['name']=='onboard_device'][0]" 2>/dev/null)
[ -n "$PID" ] && ok "lavoratore esistente: proposta creata, in attesa di conferma" || no "proposta" "$(echo "$R2" | head -c 300)"
CF=$(call POST /api/ai/agent/confirm "{\"pending_id\":\"$PID\"}")
[ "$(q "SELECT count(*) FROM app.devices WHERE tenant_id='$TID' AND source='gps' AND assigned_user='$W'")" = "1" ] && echo "$CF" | py "bool(d['result'].get('profile_id'))" | grep -q True \
  && ok "confermata: badge assegnato al lavoratore con il profilo di protezione" || no "conferma" "$(echo "$CF" | head -c 300)"

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
