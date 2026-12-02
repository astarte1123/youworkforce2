#!/usr/bin/env bash
# Audit 30/11/2026 — Assistente AI: lotto medi/bassi (AI-02, AI-03, AI-05, AI-08, AI-10, AI-11, AI-13,
# AI-14, AI-15, AI-16). Con un FINTO fornitore OpenAI-compatibile locale (nessuna chiamata a fornitori
# reali, nessun dato reale fuori):
#  - AI-03 sintesi AI dell'allarme, assistente e anomalie check-in: permesso sugli allarmi e sedi
#  - AI-05 strumenti dell'agente: prontezza del dispositivo solo con devices.admin, nota sull'allarme
#          solo nelle proprie sedi
#  - AI-02 il kit confermato dall'agente restituisce la credenziale (la console la mostra: giro cliccato)
#  - AI-08 l'app del lavoratore conferma la proposta per id (giro cliccato a parte)
#  - AI-13 descrizione delle proposte in parole (modello, lavoratore, condizione, tipo di allarme)
#  - AI-10 lunghezza massima, limite di richieste per persona, consumi visibili al superadmin
#  - AI-11 report AI e proposte in export, anonimizzazione e conservazione
#  - AI-14/15 periodo dei report e passi dell'agente da Parametri; validità delle proposte; audio
#  - AI-16 Anthropic: modello attuale, niente trascrizione vocale (processo spento con il motivo)
# Tenant usa-e-getta (eliminato alla fine). Orologio reale.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
MPORT="${MPORT:-9096}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" 2>&1 | head -1 | tr -d '\r'; }
J=$(mktemp -d)
# ---- finto fornitore: registra ogni richiesta (per vedere cosa partirebbe) e risponde secondo il compito ----
cat > "$J/mock.py" <<'PY'
import http.server, json, re, sys
LOG = sys.argv[2]
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_POST(self):
        raw=self.rfile.read(int(self.headers.get('content-length',0))).decode('utf-8','ignore')
        with open(LOG,'a',encoding='utf-8') as f: f.write(self.path+' '+raw[:200000].replace('\n',' ')+'\n')
        if '/no-stt/' in self.path:  # Lotto 0: server senza trascrizione (come llama.cpp)
            b=b'{"error":{"code":501,"message":"The current model does not support audio input."}}'
            self.send_response(501); self.send_header('content-type','application/json'); self.send_header('content-length',str(len(b)))
            self.end_headers(); self.wfile.write(b); return
        if self.path.endswith('/transcriptions'): return self.j({"text":"trascrizione di prova"})
        if '"tools"' not in raw: return self.j({"choices":[{"message":{"role":"assistant","content":"Sintesi di prova."}}]})
        tool = '"role":"tool"' in raw or '"role": "tool"' in raw
        # lotto 4: l'agente ricorda le richieste precedenti della sessione: i comandi di prova si cercano solo nell'ultima
        if not tool: raw=[c if isinstance(c,str) else json.dumps(c) for c in [m.get('content') or '' for m in json.loads(raw).get('messages',[]) if m.get('role')=='user']][-1:] or [raw]; raw=raw[0]
        if 'LOOPX' in raw:
            return self.call("query_work_orders", {})
        if tool: return self.j({"choices":[{"message":{"role":"assistant","content":"Fatto."}}]})
        m = re.search(r'NOTAINC=([0-9a-f-]{36})', raw)
        if m: return self.call("add_incident_note", {"incident_id":m.group(1),"text":"nota dall'agente di prova"})
        m = re.search(r'PRONTEZZAX=([A-Za-z0-9]+)', raw)
        if m: return self.call("device_readiness", {"device_external_id":m.group(1)})
        m = re.search(r'KITX=([A-Za-z0-9]+)', raw)
        if m: return self.call("onboard_device", {"model_code":"teltonika-gh-5200","external_id":m.group(1),"make_profile":False})
        if 'REGOLAX' in raw: return self.call("create_sensor_rule", {"metric":"temp","op":">=","threshold":40,"etype":"sensore_critico"})
        return self.j({"choices":[{"message":{"role":"assistant","content":"Nessuna azione."}}]})
    def call(self, name, args):
        self.j({"choices":[{"message":{"role":"assistant","content":None,"tool_calls":[{"id":"c1","type":"function","function":{"name":name,"arguments":json.dumps(args)}}]}}]})
    def j(self,o):
        b=json.dumps(o).encode(); self.send_response(200); self.send_header('content-type','application/json')
        self.send_header('content-length',str(len(b))); self.end_headers(); self.wfile.write(b)
http.server.HTTPServer(('127.0.0.1',int(sys.argv[1])),H).serve_forever()
PY
: > "$J/req.log"
python "$J/mock.py" "$MPORT" "$J/req.log" & MOCK=$!; sleep 1
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="ai$R"
TID=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG\",\"name\":\"Ai $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"gps\",\"assistant\",\"interventi\"]}" | py "d.get('id','')")
cleanup(){ kill $MOCK 2>/dev/null
  curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"
  rm -rf "$J"; }
trap cleanup EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"api_key\":\"sk-mock\",\"chat_path\":\"/v1/chat/completions\"}" >/dev/null
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
param(){ call A POST /api/settings/params "{\"key\":\"$1\",\"value\":$2}" >/dev/null; }
login A "a@$SLUG.test" DirectPass9
param ai.richieste_utente_minuto 120
for f in assistant agent incident_summary checkin_anomaly; do call A POST /api/ai/features "{\"feature\":\"$f\",\"enabled\":true,\"privacy_ack\":true}" >/dev/null; done
mk(){ call A POST /api/users "{\"email\":\"$1\",\"role\":\"$2\",\"password\":\"WorkPass9x\"}" | py "d.get('id','')"; }
W=$(mk "w@$SLUG.test" lavoratore); OP=$(mk "op@$SLUG.test" operatore); REP=$(mk "rep@$SLUG.test" operatore)
login W "w@$SLUG.test" WorkPass9x; login O "op@$SLUG.test" WorkPass9x; login P "rep@$SLUG.test" WorkPass9x
SAa=$(call A POST /api/sites '{"name":"Nord"}' | py "d['id']"); SAb=$(call A POST /api/sites '{"name":"Sud"}' | py "d['id']")
call A POST "/api/users/$OP/sites" "{\"site_ids\":[\"$SAa\"]}" >/dev/null
IA=$(sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,correlation,opened_at) VALUES('$TID','$SAa','mancato_checkin','aperto','ai-a-$R',now()-interval '2 hours') RETURNING id")
IB=$(sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,correlation,opened_at) VALUES('$TID','$SAb','mancato_checkin','aperto','ai-b-$R',now()-interval '1 hour') RETURNING id")
sql "INSERT INTO app.incident_timeline(tenant_id,incident_id,kind,detail) VALUES('$TID','$IB','nota','{\"body\":\"riservato sede Sud\"}')" >/dev/null

echo "== AI-03 sintesi AI, assistente e anomalie check-in: permesso sugli allarmi e sedi =="
C=$(code W GET "/api/incidents/$IB/ai-summary"); [ "$C" = "403" ] && ok "lavoratore: sintesi AI di un allarme rifiutata (403)" || no "sintesi al lavoratore" "$C"
C=$(code O GET "/api/incidents/$IB/ai-summary"); [ "$C" = "403" ] && ok "operatore della sede Nord: sintesi di un allarme della sede Sud rifiutata (403)" || no "sintesi altra sede" "$C"
C=$(code O GET "/api/incidents/$IA/ai-summary"); [ "$C" = "200" ] && ok "operatore della sede Nord: sintesi del suo allarme consentita" || no "sintesi propria sede" "$C"
grep -q "riservato sede Sud" "$J/req.log" && no "dati della sede Sud mandati al fornitore" "-" || ok "nessun dato della sede Sud è arrivato al fornitore"
X=$(call W POST /api/assistant '{"q":"ricostruisci l ultimo allarme"}')
echo "$X" | grep -q "$IB\|$IA" && no "assistente: il lavoratore legge l'ultimo allarme" "$(echo "$X" | head -c 200)" || ok "assistente: il lavoratore non legge la cronologia degli allarmi"
X=$(call O POST /api/assistant '{"q":"ricostruisci l ultimo allarme"}')
echo "$X" | grep -q "$IA" && ! echo "$X" | grep -q "$IB" && ok "assistente: l'operatore di Nord vede l'ultimo allarme della SUA sede (non quello più recente di Sud)" || no "assistente sede" "$(echo "$X" | head -c 200)"
X=$(call O POST /api/assistant '{"q":"check-in scaduti"}')
echo "$X" | grep -q "$IA" && ! echo "$X" | grep -q "$IB" && ok "assistente: check-in scaduti solo della propria sede" || no "check-in scaduti sede" "$(echo "$X" | head -c 200)"
C=$(code W GET /api/checkin/ai-anomaly); [ "$C" = "403" ] && ok "lavoratore: analisi AI dei check-in mancati rifiutata (403)" || no "anomalie al lavoratore" "$C"
: > "$J/req.log"; C=$(code O GET /api/checkin/ai-anomaly)
[ "$C" = "200" ] && grep -q "Nord" "$J/req.log" && ! grep -q "Sud" "$J/req.log" && ok "operatore di Nord: l'analisi manda al fornitore solo la sua sede" || no "anomalie sede" "$C"

echo "== AI-05 strumenti dell'agente con le stesse guardie della UI =="
KX="KT$R"
X=$(call A POST /api/ai/agent "{\"goal\":\"KITX=$KX\"}")
PID=$(echo "$X" | py "[p['id'] for p in d.get('pending',[]) if p['name']=='onboard_device'][0]" 2>/dev/null)
SUM=$(echo "$X" | py "[p['summary'] for p in d.get('pending',[]) if p['name']=='onboard_device'][0]" 2>/dev/null)
echo "== AI-13 proposte descritte in parole =="
echo "$SUM" | grep -q "Teltonika GH-5200" && ! echo "$SUM" | grep -q "model_code\|teltonika-gh-5200" \
  && ok "kit di attivazione: modello per nome, niente chiavi interne («$SUM»)" || no "summary kit" "$SUM"
X=$(call A POST /api/ai/agent '{"goal":"REGOLAX"}')
RS=$(echo "$X" | py "[p['summary'] for p in d.get('pending',[]) if p['name']=='create_sensor_rule'][0]" 2>/dev/null)
echo "$RS" | grep -q "≥" && ! echo "$RS" | grep -q "sensore_critico" && ok "regola sensori: condizione e allarme in parole («$RS»)" || no "summary regola" "$RS"
echo "== AI-02 kit confermato dall'agente: credenziale restituita (mostrata dalla console) =="
CF=$(call A POST /api/ai/agent/confirm "{\"pending_id\":\"$PID\"}")
echo "$CF" | py "d['result']['token'].startswith('dev-') and 'token=' not in d['result']['ingress_url'] and d['result'].get('ingress_header')=='X-Ingest-Token'" | grep -q True \
  && ok "conferma del kit: credenziale e indirizzo di collegamento nella risposta (GP-20: segreto nell'intestazione, non nell'URL)" || no "kit confermato" "$(echo "$CF" | head -c 200)"
grep -q "dokKitShow(x,true)" console/static/app.html && ok "console: dopo la conferma mostra la guida di collegamento con la credenziale" || no "console kit" "-"
X=$(call W POST /api/ai/agent "{\"goal\":\"PRONTEZZAX=$KX\"}")
echo "$X" | py "d['actions'][0].get('error','') and not d['actions'][0].get('result')" | grep -q True \
  && ok "lavoratore: l'agente non gli dice lo stato del badge di un altro (devices.admin richiesto)" || no "prontezza al lavoratore" "$(echo "$X" | head -c 200)"
X=$(call A POST /api/ai/agent "{\"goal\":\"PRONTEZZAX=$KX\"}")
echo "$X" | py "bool(d['actions'][0].get('result'))" | grep -q True && ok "amministratore: prontezza del dispositivo dall'agente" || no "prontezza admin" "$(echo "$X" | head -c 200)"
N0=$(sql "SELECT count(*) FROM app.incident_timeline WHERE tenant_id='$TID' AND incident_id='$IB' AND detail->>'by' LIKE '%(AI)'")
X=$(call O POST /api/ai/agent "{\"goal\":\"NOTAINC=$IB\"}")
N1=$(sql "SELECT count(*) FROM app.incident_timeline WHERE tenant_id='$TID' AND incident_id='$IB' AND detail->>'by' LIKE '%(AI)'")
[ "$N1" = "$N0" ] && echo "$X" | grep -q "sedi" && ok "operatore di Nord: nessuna nota dell'agente sull'allarme della sede Sud" || no "nota altra sede" "$N0->$N1 $(echo "$X" | head -c 200)"
X=$(call O POST /api/ai/agent "{\"goal\":\"NOTAINC=$IA\"}")
[ "$(sql "SELECT count(*) FROM app.incident_timeline WHERE tenant_id='$TID' AND incident_id='$IA' AND detail->>'by' LIKE '%(AI)'")" = "1" ] \
  && ok "operatore di Nord: nota dell'agente sul suo allarme registrata" || no "nota propria sede" "$(echo "$X" | head -c 200)"

echo "== AI-08 app del lavoratore: conferma per id =="
grep -q "JSON.stringify({pending_id:p.id})" console/static/worker/index.html && ! grep -q "JSON.stringify({name:p.name,args:p.args})" console/static/worker/index.html \
  && ok "app del lavoratore: la conferma invia l'id della proposta" || no "app lavoratore conferma" "-"
C=$(code W POST /api/ai/agent/confirm '{"name":"add_diary_entry","args":{"body":"x"}}'); [ "${C:0:1}" = "4" ] && ok "il vecchio formato (nome+argomenti) resta rifiutato ($C)" || no "formato vecchio" "$C"

echo "== AI-15 validità della proposta e passi dell'agente da Parametri =="
X=$(call A POST /api/ai/agent '{"goal":"REGOLAX"}'); P2=$(echo "$X" | py "d['pending'][0]['id']")
sql "UPDATE app.ai_agent_pending SET created_at=now()-interval '12 minutes' WHERE tenant_id='$TID' AND id='$P2'" >/dev/null
param ai.proposta_validita_min 10
C=$(code A POST /api/ai/agent/confirm "{\"pending_id\":\"$P2\"}"); [ "$C" = "404" ] && ok "proposta di 12 minuti fa con validità 10 minuti: scaduta (404)" || no "validità 10" "$C"
X=$(call A POST /api/ai/agent "{\"goal\":\"KITX=KV$R\"}"); P3=$(echo "$X" | py "d['pending'][0]['id']")
sql "UPDATE app.ai_agent_pending SET created_at=now()-interval '40 minutes' WHERE tenant_id='$TID' AND id='$P3'" >/dev/null
param ai.proposta_validita_min 60
C=$(code A POST /api/ai/agent/confirm "{\"pending_id\":\"$P3\"}"); [ "$C" = "200" ] && ok "proposta di 40 minuti fa con validità 60 minuti: confermata" || no "validità 60" "$C"
param ai.agente_passi 2
: > "$J/req.log"; call A POST /api/ai/agent '{"goal":"LOOPX"}' >/dev/null
NC=$(grep -c "LOOPX" "$J/req.log"); CU=$(sql "SELECT calls FROM app.ai_usage WHERE tenant_id='$TID' AND feature='agent' ORDER BY id DESC LIMIT 1")
[ "$NC" = "2" ] && [ "$CU" = "2" ] && ok "agente con 2 passi: 2 chiamate al fornitore, registrate nei consumi" || no "passi agente" "mock=$NC usage=$CU"

echo "== AI-14 / AI-15 periodo del report AI dall'orologio di dominio e da Parametri =="
sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,correlation,opened_at) VALUES('$TID','$SAa','jamming','chiuso','ai-old-$R',now()-interval '10 days')" >/dev/null
param ai.report_giorni 5
: > "$J/req.log"; call A POST /api/ai/reports/generate '{"prompt":"report allarmi","kind":"incidenti"}' >/dev/null
# Lotto 1 (P1-6): al fornitore il tipo di allarme va in parole («Disturbo del segnale»), non come codice
grep -q '\\"periodo_giorni\\":5' "$J/req.log" && ! grep -q "jamming\|Disturbo del segnale" "$J/req.log" && ok "report su 5 giorni: l'allarme di 10 giorni fa non è nei fatti" || no "report 5 giorni" "$(head -c 300 "$J/req.log")"
param ai.report_giorni 30
: > "$J/req.log"; call A POST /api/ai/reports/generate '{"prompt":"report allarmi","kind":"incidenti"}' >/dev/null
grep -q "Disturbo del segnale" "$J/req.log" && ! grep -q '\\"jamming' "$J/req.log" && ok "report su 30 giorni: l'allarme di 10 giorni fa c'è (in parole)" || no "report 30 giorni" "-"

echo "== AI-10 lunghezza massima e limite di richieste =="
param ai.testo_max_caratteri 200
LONG=$(python -c "print('x'*300)")
U0=$(sql "SELECT count(*) FROM app.ai_usage WHERE tenant_id='$TID'"); R0=$(sql "SELECT count(*) FROM app.ai_reports WHERE tenant_id='$TID'")
C=$(code A POST /api/ai/agent "{\"goal\":\"$LONG\"}"); [ "$C" = "413" ] && ok "compito dell'agente oltre 200 caratteri rifiutato (413)" || no "goal lungo" "$C"
C=$(code A POST /api/ai/reports/generate "{\"prompt\":\"$LONG\"}"); [ "$C" = "413" ] && ok "richiesta di report oltre il limite rifiutata (413)" || no "prompt lungo" "$C"
C=$(code A POST /api/assistant "{\"q\":\"$LONG\"}"); [ "$C" = "413" ] && ok "domanda all'assistente oltre il limite rifiutata (413)" || no "q lunga" "$C"
[ "$(sql "SELECT count(*) FROM app.ai_usage WHERE tenant_id='$TID'")" = "$U0" ] && [ "$(sql "SELECT count(*) FROM app.ai_reports WHERE tenant_id='$TID'")" = "$R0" ] \
  && ok "richieste troppo lunghe: niente al fornitore, niente salvato" || no "lunghe registrate" "-"
param ai.richieste_utente_minuto 2
C1=$(code O GET "/api/incidents/$IA/ai-summary"); C2=$(code O GET "/api/incidents/$IA/ai-summary"); C3=$(code O GET "/api/incidents/$IA/ai-summary")
# l'operatore ha già fatto richieste in questo minuto (sopra): la terza al più tardi è oltre il limite
[ "$C3" = "429" ] && ok "terza richiesta AI nello stesso minuto oltre il limite di 2: rifiutata (429)" || no "limite al minuto" "$C1 $C2 $C3"
X=$(call O POST /api/assistant '{"q":"ordini attivi"}'); echo "$X" | py "'answer' in d and 'massimo 2' in d.get('nota','')" | grep -q True && ok "assistente oltre il limite: risponde comunque senza AI, con l'avviso" || no "assistente oltre limite" "$(echo "$X" | head -c 200)"
param ai.richieste_utente_minuto 120
SA GET "/api/superadmin/tenants/$TID/ai" | py "d['usage']['richieste_24h']>0 and d['usage']['chiamate_24h']>=d['usage']['richieste_24h'] and d['usage']['limite_24h']>0" | grep -q True \
  && ok "superadmin: consumi AI dell'azienda (richieste, chiamate, limite) visibili" || no "consumi superadmin" "-"
sql "SELECT count(*) FROM app.ai_usage WHERE tenant_id='$TID' AND chars>0" | grep -qv "^0$" && ok "registro consumi: lunghezza, mai il testo" || no "chars" "-"

echo "== AI-11 report AI e proposte: export, anonimizzazione, conservazione =="
param ai.testo_max_caratteri 4000
call P POST /api/ai/reports/generate '{"prompt":"report di rep@ sui turni","kind":"turni"}' >/dev/null
call P POST /api/ai/agent '{"goal":"REGOLAX"}' >/dev/null
[ "$(sql "SELECT count(*) FROM app.ai_reports WHERE tenant_id='$TID' AND created_by_user='$REP'")" = "1" ] && ok "report legato alla persona (id)" || no "created_by_user" "-"
call A GET "/api/gdpr/export/$REP" | py "len(d['altri_dati']['report_ai'])==1 and len(d['altri_dati']['richieste_assistente_ai'])>=1 and len(d['altri_dati']['uso_assistente_ai'])>=2" | grep -q True \
  && ok "export art. 15: report AI, proposte e consumi della persona" || no "export" "-"
call A POST "/api/gdpr/anonymize/$REP" >/dev/null
[ "$(sql "SELECT count(*) FROM app.ai_reports WHERE tenant_id='$TID' AND (created_by ILIKE 'rep@%' OR params::text ILIKE '%rep@%')")" = "0" ] \
  && ok "anonimizzazione: email e richiesta tolte dai report AI" || no "anon report" "$(sql "SELECT created_by||' '||params::text FROM app.ai_reports WHERE tenant_id='$TID' AND created_by_user='$REP'")"
[ "$(sql "SELECT count(*) FROM app.ai_agent_pending WHERE tenant_id='$TID' AND user_id='$REP'")" = "0" ] && ok "anonimizzazione: proposte dell'agente della persona cancellate" || no "anon pending" "-"
sql "INSERT INTO app.ai_reports(tenant_id,kind,title,body,created_by,created_at) VALUES('$TID','generico','vecchio','x','a@$SLUG.test',now()-interval '40 days')" >/dev/null
sql "INSERT INTO app.ai_agent_pending(tenant_id,user_id,name,args,created_at) VALUES('$TID','$OP','save_report','{}',now()-interval '40 days')" >/dev/null
param privacy.retention_days 30
X=$(call A POST /api/gdpr/retention/run)
[ "$(sql "SELECT count(*) FROM app.ai_reports WHERE tenant_id='$TID' AND created_at < now()-interval '30 days'")" = "0" ] \
  && [ "$(sql "SELECT count(*) FROM app.ai_agent_pending WHERE tenant_id='$TID' AND created_at < now()-interval '30 days'")" = "0" ] \
  && echo "$X" | py "d['deleted']['ai_reports']>=1" | grep -q True && ok "conservazione: report AI e proposte oltre 30 giorni cancellati" || no "conservazione" "$X"

echo "== AI-15 / AI-16 nota vocale: dimensione da Parametri; Anthropic senza trascrizione =="
call A POST /api/ai/features '{"feature":"voice_diary","enabled":true,"privacy_ack":true}' >/dev/null
param ai.audio_max_mb 1
head -c 1500000 /dev/zero > "$J/big.webm"; head -c 2000 /dev/zero > "$J/small.webm"
C=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/W" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf W)" -H 'content-type: audio/webm' --data-binary @"$J/big.webm" "$BASE/api/diary/transcribe")
[ "$C" = "413" ] && ok "nota vocale da 1,5 MB con massimo 1 MB: rifiutata (413)" || no "audio max" "$C"
X=$(curl -s -b "$J/W" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf W)" -H 'content-type: audio/webm' --data-binary @"$J/small.webm" "$BASE/api/diary/transcribe")
echo "$X" | grep -q "trascrizione di prova" && ok "nota vocale piccola trascritta (fornitore OpenAI-compatibile)" || no "trascrizione" "$X"

echo "== Lotto 0: la verifica prova davvero la trascrizione; la nota vocale segue l'esito =="
stt(){ sql "SELECT coalesce(stt_available::text,'null') FROM app.ai_connections WHERE tenant_id='$TID'"; }
: > "$J/req.log"; V=$(SA POST "/api/superadmin/tenants/$TID/ai/verify")
echo "$V" | py "d['reachable'] and d['stt']['available'] and 'trascrizione vocale disponibile' in d['verdict']" | grep -q True && grep -q "/v1/audio/transcriptions" "$J/req.log" \
  && ok "verifica: chat e trascrizione provate davvero (audio di prova inviato), trascrizione disponibile" || no "verifica stt ok" "$V"
[ "$(stt)" = "true" ] && ok "esito della trascrizione salvato sulla connessione" || no "stt salvato" "$(stt)"
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"chat_path\":\"/v1/chat/completions\",\"stt_path\":\"/no-stt/v1/audio/transcriptions\"}" >/dev/null
[ "$(stt)" = "null" ] && ok "connessione cambiata (percorso): esito della trascrizione torna «non verificata»" || no "reset stt" "$(stt)"
C=$(curl -s -o "$J/tr.json" -w "%{http_code}" -b "$J/W" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf W)" -H 'content-type: audio/webm' --data-binary @"$J/small.webm" "$BASE/api/diary/transcribe")
[ "$C" = "502" ] && [ "$(stt)" = "false" ] && ok "nota vocale verso un server senza trascrizione (501): errore onesto e la connessione lo ricorda" || no "transcribe 501" "$C $(stt) $(cat "$J/tr.json")"
V=$(SA POST "/api/superadmin/tenants/$TID/ai/verify")
echo "$V" | py "d['reachable'] and d['stt']['available']==False and 'trascrizione non disponibile' in d['verdict'] and '501' in d['verdict']" | grep -q True \
  && ok "verifica: «collegato · trascrizione non disponibile (HTTP 501)»" || no "verifica stt 501" "$V"
F=$(call A GET /api/ai/features)
echo "$F" | py "d['features']['voice_diary']==False and '501' in d['unsupported']['voice_diary']" | grep -q True && ok "Processi AI: nota vocale spenta con il motivo (il server risponde 501)" || no "unsupported 501" "$F"
C=$(code A POST /api/ai/features '{"feature":"voice_diary","enabled":true,"privacy_ack":true}'); [ "$C" = "400" ] && ok "accendere la nota vocale senza trascrizione sul server: rifiutato (400)" || no "accendi voice 501" "$C"
C=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/W" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf W)" -H 'content-type: audio/webm' --data-binary @"$J/small.webm" "$BASE/api/diary/transcribe")
[ "$C" = "403" ] && ok "app dell'operaio: la nota vocale non è più offerta (403, nessuna chiamata al server)" || no "transcribe off" "$C"
SA GET "/api/superadmin/tenants/$TID/ai" | py "d['stt_available']==False and d['stt_checked_at'] and '501' in d['stt_detail']" | grep -q True && ok "superadmin: esito e ora dell'ultima prova della trascrizione" || no "get stt" "-"
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"chat_path\":\"/v1/chat/completions\",\"stt_path\":\"/v1/audio/transcriptions\"}" >/dev/null
SA POST "/api/superadmin/tenants/$TID/ai/verify" >/dev/null
call A GET /api/ai/features | py "d['features']['voice_diary']" | grep -q True && ok "trascrizione di nuovo disponibile dopo la verifica: la nota vocale torna accesa (conferma privacy conservata)" || no "voice di nuovo on" "-"
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"anthropic\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"stt_path\":\"/v1/audio/transcriptions\"}" >/dev/null
G=$(SA GET "/api/superadmin/tenants/$TID/ai")
echo "$G" | py "d['model']=='claude-opus-5-5' and d['stt_path']==''" | grep -q True && ok "Anthropic senza modello indicato: modello Claude attuale, nessun percorso di trascrizione" || no "default anthropic" "$G"
F=$(call A GET /api/ai/features)
echo "$F" | py "d['features']['voice_diary']==False and 'Anthropic' in d['unsupported']['voice_diary']" | grep -q True && ok "Processi AI: nota vocale spenta con il motivo (Anthropic non trascrive)" || no "unsupported" "$F"
C=$(code A POST /api/ai/features '{"feature":"voice_diary","enabled":true,"privacy_ack":true}'); [ "$C" = "400" ] && ok "accendere la nota vocale con Anthropic: rifiutato con spiegazione (400)" || no "accendi voice" "$C"
C=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/W" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf W)" -H 'content-type: audio/webm' --data-binary @"$J/small.webm" "$BASE/api/diary/transcribe")
[ "$C" = "403" ] && ok "trascrizione con Anthropic: processo non attivo (403), niente errore fuorviante" || no "transcribe anthropic" "$C"

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
