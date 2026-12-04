#!/usr/bin/env bash
# Lotto 1 AI «Fondamenta» (P1-6, 01/12/2026). Con un FINTO fornitore OpenAI-compatibile locale che
# registra ogni richiesta (nessuna chiamata a fornitori reali, nessun dato reale fuori):
#  - etichette leggibili e fuso dell'azienda nel testo mandato al fornitore (mai codici, mai UTC)
#  - istruzione sulla lingua dell'interfaccia (x-yw-lang: en -> risposta in inglese; predefinito italiano)
#  - nome reale del fornitore nelle risposte («OpenAI», «server interno 127.0.0.1»), mai «youworker.ai»
#  - risposta vuota, troncata o solo ragionamento = errore in parole (pulsanti, agente, assistente)
#  - tempi e token per classe letti dai Parametri della piattaforma (pagina con ripiego, pulsante, agente)
#  - funzione `dispatch_hint` dichiarata; art. 9 (uomo a terra) spento con fornitore esterno, ammesso in sede
#  - strumenti IoT dell'agente e «Brief AI» filtrati per sede (seconda sede, utenti ristretti)
#  - nessuna email delle persone nel testo mandato al fornitore (catturato dal server finto), anche nei
#    testi scritti dall'utente e con caratteri come «_»
#  - revisione: art. 9 anche per i dati IoT sulla salute (cruscotto Health Care, allarme da battito, strumenti
#    IoT dell'agente) con fornitore esterno e in sede; tetto complessivo dell'agente con fornitore lento;
#    lavoratore indicato per nome nell'attivazione di un dispositivo; stato degli interventi in parole
# Tenant usa-e-getta (eliminato alla fine); Parametri della piattaforma toccati ripristinati come prima.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
MPORT="${MPORT:-9089}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" 2>&1 | head -1 | tr -d '\r'; }
J=$(mktemp -d)
# ---- finto fornitore: registra ogni richiesta; il comportamento lo decide il file «mode» ----
cat > "$J/mock.py" <<'PY'
import http.server, socketserver, json, re, sys, time
PORT, LOG, MODE = int(sys.argv[1]), sys.argv[2], sys.argv[3]
class S(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_POST(self):
        raw=self.rfile.read(int(self.headers.get('content-length',0))).decode('utf-8','ignore')
        with open(LOG,'a',encoding='utf-8') as f: f.write(raw.replace('\n',' ')+'\n')
        mode=open(MODE,encoding='utf-8').read().strip()
        if mode=='slow': time.sleep(14); mode='normal'
        if mode=='slow40': time.sleep(40); mode='normal'
        if mode=='empty': return self.msg({"role":"assistant","content":""},"stop")
        if mode=='trunc': return self.msg({"role":"assistant","content":"Inizio della sin"},"length")
        if mode=='reason': return self.msg({"role":"assistant","content":"","reasoning_content":"ragiono a lungo"},"length")
        if '"tools"' in raw:
            if '"role":"tool"' in raw or '"role": "tool"' in raw: return self.msg({"role":"assistant","content":"Fatto."},"stop")
            # lotto 4: l'agente ricorda le richieste precedenti della sessione: si guarda solo l'ultima
            raw=[c if isinstance(c,str) else json.dumps(c) for c in [m.get('content') or '' for m in json.loads(raw).get('messages',[]) if m.get('role')=='user']][-1:] or [raw]; raw=raw[0]
            if 'CHECKX' in raw: return self.call("query_checkins",{})
            if 'IOTX' in raw: return self.call("query_iot_alerts",{})
            m=re.search(r'TELX=([A-Za-z0-9-]+)',raw)
            if m: return self.call("iot_device_telemetry",{"device_external_id":m.group(1)})
            m=re.search(r'KITN=([A-Za-z ]+);([A-Za-z0-9]+)',raw)
            if m: return self.call("onboard_device",{"model_code":"teltonika-gh-5200","external_id":m.group(2),"worker_name":m.group(1),"make_profile":False})
            if 'WOX' in raw: return self.call("query_work_orders",{"state":"In corso"})
        return self.msg({"role":"assistant","content":"Sintesi di prova."},"stop")
    def call(self,name,args):
        self.msg({"role":"assistant","content":None,"tool_calls":[{"id":"c1","type":"function","function":{"name":name,"arguments":json.dumps(args)}}]},"tool_calls")
    def msg(self,m,fin):
        b=json.dumps({"choices":[{"message":m,"finish_reason":fin}]}).encode()
        try:
            self.send_response(200); self.send_header('content-type','application/json'); self.send_header('content-length',str(len(b)))
            self.end_headers(); self.wfile.write(b)
        except Exception: pass
S(('127.0.0.1',PORT),H).serve_forever()
PY
: > "$J/req.log"; echo normal > "$J/mode"
python "$J/mock.py" "$MPORT" "$J/req.log" "$J/mode" & MOCK=$!; sleep 1
mode(){ echo "$1" > "$J/mode"; }
nreq(){ wc -l < "$J/req.log" | tr -d ' '; }
last(){ tail -1 "$J/req.log"; }
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
# Parametri della piattaforma toccati: valore di prima (null = predefinito) per il ripristino
PKEYS="ai.attesa_pagina_s ai.token_pagina ai.attesa_pulsante_s ai.token_pulsante ai.attesa_agente_s ai.token_agente ai.attesa_agente_totale_s"
SA GET /api/superadmin/params | python -c "
import sys,json
d={p['key']:p for p in json.load(sys.stdin)['params']}
for k in '$PKEYS'.split(): p=d.get(k); print(k, json.dumps(p['value'] if p and p.get('custom') else None))" > "$J/params.before"
pset(){ SA POST /api/superadmin/params "{\"key\":\"$1\",\"value\":$2}" >/dev/null; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="aif$R"
TID=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG\",\"name\":\"Ai fondamenta $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"gps\",\"assistant\",\"interventi\",\"iot\"]}" | py "d.get('id','')")
cleanup(){ kill $MOCK 2>/dev/null
  while read -r k v; do [ -n "$k" ] && pset "$k" "$v"; done < "$J/params.before"
  curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"
  rm -rf "$J"; }
trap cleanup EXIT; trap 'exit 1' INT TERM   # anche se il giro viene interrotto, i parametri tornano come prima
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"api_key\":\"sk-mock\",\"chat_path\":\"/v1/chat/completions\"}" >/dev/null
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
callh(){ curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -H "$2" -X "$3" "$BASE$4" ${5:+-d "$5"}; }
code(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
login A "a@$SLUG.test" DirectPass9
call A POST /api/settings/params '{"key":"ai.richieste_utente_minuto","value":120}' >/dev/null
for f in assistant agent incident_summary checkin_anomaly interventi_assist; do call A POST /api/ai/features "{\"feature\":\"$f\",\"enabled\":true,\"privacy_ack\":true}" >/dev/null; done
mk(){ call A POST /api/users "{\"email\":\"$1\",\"role\":\"$2\",\"password\":\"WorkPass9x\"}" | py "d.get('id','')"; }
W=$(mk "w@$SLUG.test" lavoratore); G=$(mk "giulia_verdi@$SLUG.test" lavoratore); OP=$(mk "op@$SLUG.test" operatore); PL=$(mk "pl@$SLUG.test" pianificatore)
sql "UPDATE app.users SET full_name='Giulia Verdi' WHERE id='$G'" >/dev/null
sql "UPDATE app.users SET full_name='Ugo Operatore' WHERE id='$OP'" >/dev/null
login O "op@$SLUG.test" WorkPass9x; login P "pl@$SLUG.test" WorkPass9x
SN=$(call A POST /api/sites '{"name":"Nord"}' | py "d['id']"); SS=$(call A POST /api/sites '{"name":"Sud"}' | py "d['id']")
call A POST "/api/users/$OP/sites" "{\"site_ids\":[\"$SN\"]}" >/dev/null
call A POST "/api/users/$PL/sites" "{\"site_ids\":[\"$SN\"]}" >/dev/null
# fuso dell'azienda diverso da quello del server: gli orari mandati al fornitore devono essere in questo
sql "UPDATE app.tenants SET timezone='Asia/Tokyo' WHERE id='$TID'" >/dev/null
IS=$(sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at) VALUES('$TID','$SN','sos','aperto',3,'aif-s-$R','2026-11-30 10:00:00+00') RETURNING id")
sql "INSERT INTO app.incident_timeline(tenant_id,incident_id,kind,detail) VALUES('$TID','$IS','nota','{\"body\":\"chiamato il collega\",\"by\":\"op@$SLUG.test\"}')" >/dev/null
IM=$(sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at) VALUES('$TID','$SN','man_down','aperto',3,'aif-m-$R',now()) RETURNING id")

echo "== Etichette leggibili, fuso dell'azienda, nome reale del fornitore =="
X=$(call A GET "/api/incidents/$IS/ai-summary"); L=$(last)
# testo dei messaggi mandati al fornitore (JSON decodificato: fatti senza le barre di escape)
U=$(echo "$L" | python -c "import sys,json;print(' '.join(m.get('content') or '' for m in json.load(sys.stdin)['messages']))")
echo "$U" | grep -q "SOS / richiesta soccorso" && echo "$U" | grep -q '"stato":"Aperto"' && echo "$U" | grep -q '"priorita":"alta"' && echo "$U" | grep -q '"evento_cronologia":"Nota"' \
  && ! echo "$U" | grep -q '"sos"\|"aperto"\|"nota"\|:3[,}]' && ok "al fornitore tipo, stato, priorità e cronologia in parole (niente codici)" || no "etichette" "$(echo "$U" | tail -c 500)"
echo "$L" | grep -q "30/11/2026 19:00" && echo "$L" | grep -q "Asia/Tokyo" && ! echo "$L" | grep -q "2026-11-30T10:00" \
  && ok "orari nel fuso dell'azienda (10:00 UTC = 19:00 a Tokyo), con il fuso nelle istruzioni" || no "fuso" "$(echo "$L" | grep -o '30/11[^"]*' | head -2)"
echo "$X" | py "d['provider_label']=='OpenAI' and d['provider']=='openai' and 'youworker' not in json.dumps(d)" | grep -q True \
  && ok "risposta con il nome reale del fornitore («OpenAI»), mai «youworker.ai»" || no "nome fornitore" "$(echo "$X" | head -c 200)"
FE=$(call A GET /api/ai/features)
echo "$FE" | py "d['provider_label']=='OpenAI' and d['onprem'] is False" | grep -q True && ok "pagina AI: fornitore «OpenAI», non in sede" || no "features nome" "$(echo "$FE" | head -c 200)"

echo "== Lingua dell'utente =="
echo "$L" | grep -q "LINGUA: rispondi in italiano" && ok "senza scelta: istruzione di rispondere in italiano" || no "lingua it" "-"
callh A "x-yw-lang: en" GET "/api/incidents/$IS/ai-summary" >/dev/null
last | grep -q "LANGUAGE: write the whole answer in English" && ok "interfaccia in inglese (x-yw-lang: en): istruzione di rispondere in inglese" || no "lingua en" "-"
callh A "accept-language: en-GB,en" GET "/api/incidents/$IS/ai-summary" >/dev/null
last | grep -q "LANGUAGE: write" && ok "senza scelta della console vale la lingua del browser" || no "accept-language" "-"

echo "== Risposte vuote o troncate = errore in parole =="
mode empty; X=$(call A GET "/api/incidents/$IS/ai-summary"); C=$(code A GET "/api/incidents/$IS/ai-summary")
[ "$C" = "502" ] && echo "$X" | grep -q "risposta vuota" && ok "risposta vuota: errore 502 «l'AI ha restituito una risposta vuota»" || no "vuota" "$C $X"
mode trunc; X=$(call A GET "/api/incidents/$IS/ai-summary")
echo "$X" | grep -q "interrotta a metà" && ok "risposta troncata (finish_reason length): errore in parole, non un testo a metà" || no "troncata" "$X"
mode reason; X=$(call A GET /api/checkin/ai-anomaly)
echo "$X" | grep -q "per ragionare" && ok "solo ragionamento (reasoning_content): errore che spiega il limite di token" || no "ragionamento" "$X"
mode empty; X=$(call A POST /api/ai/agent '{"goal":"ciao"}')
echo "$X" | grep -q "risposta vuota" && ok "agente: risposta finale vuota = errore, non «Nessuna azione»" || no "agente vuoto" "$X"
X=$(call A POST /api/assistant '{"q":"check-in scaduti"}')
echo "$X" | py "d['provider']=='SIMULATO' and 'vuota' in d.get('nota','') and bool(d['answer'])" | grep -q True \
  && ok "assistente: con risposta vuota resta la risposta calcolata, con il motivo" || no "assistente vuoto" "$(echo "$X" | head -c 300)"
mode normal

echo "== Tempi e token per classe da Parametri della piattaforma =="
pset ai.token_pulsante 1234; pset ai.token_agente 2345; pset ai.token_pagina 777
call A GET "/api/incidents/$IS/ai-summary" >/dev/null; last | grep -q '"max_tokens":1234' && ok "pulsante: max_tokens dal parametro (1234)" || no "token pulsante" "$(last | grep -o '"max_tokens":[0-9]*')"
call A POST /api/ai/agent '{"goal":"riepilogo"}' >/dev/null; last | grep -q '"max_tokens":2345' && ok "agente: max_tokens dal parametro (2345)" || no "token agente" "$(last | grep -o '"max_tokens":[0-9]*')"
OW=$(sql "INSERT INTO app.work_orders(tenant_id,title,site_id,state) VALUES('$TID','Verifica quadro','$SN','bozza') RETURNING id")
X=$(call A GET "/api/orders/$OW/suggest-tech"); last | grep -q '"max_tokens":777' && ok "frase nella pagina: max_tokens dal parametro (777)" || no "token pagina" "$(last | grep -o '"max_tokens":[0-9]*')"
echo "$X" | py "d['provider']=='openai' and d['provider_label']=='OpenAI'" | grep -q True && ok "frase nella pagina: nome reale del fornitore" || no "frase nome" "$(echo "$X" | head -c 200)"
pset ai.attesa_pagina_s 5; pset ai.attesa_pulsante_s 10; pset ai.attesa_agente_s 10
mode slow; T0=$(date +%s); X=$(call A GET "/api/orders/$OW/suggest-tech"); T1=$(date +%s)
[ $((T1-T0)) -lt 12 ] && echo "$X" | py "d['provider']=='deterministico' and '5 secondi' in (d.get('ai_note') or '') and bool(d['summary'])" | grep -q True \
  && ok "frase nella pagina: dopo 5 s (parametro) resta il consiglio calcolato, con il motivo ($((T1-T0)) s; prima fino a 120 s)" || no "attesa pagina" "$((T1-T0))s $(echo "$X" | head -c 300)"
T0=$(date +%s); X=$(call A GET "/api/incidents/$IS/ai-summary"); T1=$(date +%s)
[ $((T1-T0)) -lt 14 ] && echo "$X" | grep -q "entro 10 secondi" && ok "pulsante: errore in parole dopo 10 s (parametro) ($((T1-T0)) s)" || no "attesa pulsante" "$((T1-T0))s $X"
T0=$(date +%s); X=$(call A POST /api/ai/agent '{"goal":"riepilogo"}'); T1=$(date +%s)
[ $((T1-T0)) -lt 14 ] && echo "$X" | grep -q "entro 10 secondi" && ok "agente: attesa di ogni passo dal parametro (10 s)" || no "attesa agente" "$((T1-T0))s $X"
# tetto complessivo: ogni passo 60 s ma l'intera richiesta 30 s; fornitore che risponde dopo 40 s
pset ai.attesa_agente_s 60; pset ai.attesa_agente_totale_s 30; mode slow40
T0=$(date +%s); X=$(call A POST /api/ai/agent '{"goal":"riepilogo"}'); T1=$(date +%s)
[ $((T1-T0)) -lt 36 ] && echo "$X" | grep -q "tempo massimo complessivo (30 secondi)" \
  && ok "agente: con il fornitore lento si ferma al tempo massimo complessivo (30 s, parametro) e lo dice ($((T1-T0)) s)" || no "tetto agente" "$((T1-T0))s $X"
mode normal
while read -r k v; do [ -n "$k" ] && pset "$k" "$v"; done < "$J/params.before"

echo "== dispatch_hint dichiarato; art. 9 solo con server AI interno =="
FE=$(call A GET /api/ai/features)
echo "$FE" | py "'dispatch_hint' in d['features'] and 'dispatch_hint' in d['personal'] and d['features']['dispatch_hint'] is False and 'dispatch_hint' in d['art9']['features']" | grep -q True \
  && ok "funzione «dispatch_hint» dichiarata, con dati personali, spenta di base" || no "dispatch dichiarato" "$(echo "$FE" | head -c 300)"
echo "$FE" | py "'art. 9' in d['unsupported'].get('dispatch_hint','') and 'OpenAI' in d['unsupported']['dispatch_hint'] and 'art. 9' in (d['art9']['incident_summary_note'] or '')" | grep -q True \
  && ok "fornitore esterno: smistamento spento con il motivo (art. 9) e nota sulla sintesi" || no "motivo art9" "$(echo "$FE" | py "d.get('unsupported')")"
C=$(code A POST /api/ai/features '{"feature":"dispatch_hint","enabled":true,"privacy_ack":true}')
[ "$C" = "400" ] && ok "fornitore esterno: lo smistamento non si accende (400)" || no "accensione art9" "$C"
U0=$(sql "SELECT count(*) FROM app.ai_usage WHERE tenant_id='$TID' AND feature='incident_summary'")
N0=$(nreq); X=$(call A GET "/api/incidents/$IM/ai-summary"); C=$(code A GET "/api/incidents/$IM/ai-summary")
U1=$(sql "SELECT count(*) FROM app.ai_usage WHERE tenant_id='$TID' AND feature='incident_summary'")
[ "$C" = "403" ] && echo "$X" | grep -q "art. 9" && echo "$X" | grep -q "Uomo a terra" && [ "$(nreq)" = "$N0" ] \
  && ok "fornitore esterno: sintesi di un «uomo a terra» rifiutata con il motivo, nessun dato al fornitore" || no "art9 sintesi" "$C $X"
echo "== Art. 9 sui dati IoT sulla salute (fornitore esterno) =="
call A POST /api/ai/features '{"feature":"scenario_analysis","enabled":true,"privacy_ack":true}' >/dev/null
SA POST "/api/superadmin/tenants/$TID/scenarios" '{"code":"health_care","with_demo":false,"confirm_real":true}' >/dev/null
call A GET /api/scenarios | py "[s['health_data'] for s in d if s['code']=='health_care']==[True]" | grep -q True \
  && ok "cruscotto Health Care segnato «dati sulla salute» (regola unica)" || no "health_data" "$(call A GET /api/scenarios)"
N0=$(nreq); X=$(call A POST /api/scenarios/health_care/ai-analysis '{"save":false}'); C=$(code A POST /api/scenarios/health_care/ai-analysis '{"save":false}')
[ "$C" = "403" ] && echo "$X" | grep -q "salute" && echo "$X" | grep -q "OpenAI" && [ "$(nreq)" = "$N0" ] \
  && ok "analisi AI del cruscotto Health Care rifiutata con il motivo, nulla al fornitore" || no "art9 scenario" "$C $X"
# sensore indossabile (sede Sud, fuori dalle sedi dell'operatore) con battito e temperatura
DH=$(sql "INSERT INTO app.devices(tenant_id,external_id,source,site_id,label) VALUES('$TID','HR-$R','iot','$SS','Indossabile paziente') RETURNING id")
sql "INSERT INTO app.iot_alerts(tenant_id,device_id,kind,severity,state,metric,last_value,threshold,rule_etype,message) VALUES('$TID','$DH','soglia','critical','aperto','heart_rate',142,120,'sensore_critico','battito alto')" >/dev/null
sql "INSERT INTO app.device_telemetry(tenant_id,device_id,key,num) VALUES('$TID','$DH','heart_rate',142),('$TID','$DH','battery',80)" >/dev/null
EV=$(sql "INSERT INTO app.events(tenant_id,source,source_event,idem_key,etype,origin_ts,correlation,device_id,payload_ref) VALUES('$TID','iot','hr-$R','hr-$R','sensore_critico',now(),'iot-$DH-heart_rate-sensore_critico','$DH','{\"heart_rate\":142}') RETURNING id")
IH=$(sql "INSERT INTO app.incidents(tenant_id,site_id,event_id,etype,state,priority,correlation,opened_at) VALUES('$TID','$SS','$EV','sensore_critico','aperto',2,'iot-$DH-heart_rate-sensore_critico',now()) RETURNING id")
N0=$(nreq); X=$(call A GET "/api/incidents/$IH/ai-summary"); C=$(code A GET "/api/incidents/$IH/ai-summary")
[ "$C" = "403" ] && echo "$X" | grep -q "misura sanitaria" && [ "$(nreq)" = "$N0" ] \
  && ok "allarme «Sensore critico» nato dal battito: sintesi rifiutata (art. 9), nulla al fornitore" || no "art9 battito" "$C $X"
: > "$J/req.log"; X=$(call A POST /api/ai/agent '{"goal":"IOTX"}')
echo "$X" | py "d['actions'][0]['result']['omessi_dati_salute']==1 and 'art. 9' in d['actions'][0]['result']['nota']" | grep -q True \
  && ! grep -q "heart_rate\|142\|Indossabile" "$J/req.log" && ok "query_iot_alerts: alert sul battito omesso con il motivo, nulla al fornitore" || no "iot alert salute" "$(echo "$X" | head -c 300)"
: > "$J/req.log"; X=$(call A POST /api/ai/agent "{\"goal\":\"TELX=HR-$R\"}")
echo "$X" | py "[v['grandezza'] for v in d['actions'][0]['result']['valori']]==['battery'] and 'heart_rate' in d['actions'][0]['result']['nota']" | grep -q True \
  && ! grep -q '142' "$J/req.log" && ok "iot_device_telemetry: battito omesso con il motivo, la batteria resta" || no "telemetria salute" "$(echo "$X" | head -c 300)"
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"chat_path\":\"/v1/chat/completions\",\"onprem\":true}" >/dev/null
FE=$(call A GET /api/ai/features)
echo "$FE" | py "d['provider_label']=='server interno 127.0.0.1' and d['onprem'] is True and 'dispatch_hint' not in d['unsupported']" | grep -q True \
  && ok "server dichiarato in sede: nome «server interno 127.0.0.1», smistamento disponibile" || no "in sede" "$(echo "$FE" | head -c 300)"
C=$(code A POST /api/ai/features '{"feature":"dispatch_hint","enabled":true,"privacy_ack":true}')
[ "$C" = "200" ] && ok "server in sede: smistamento acceso con l'avviso privacy" || no "accensione in sede" "$C"
X=$(call A GET "/api/incidents/$IM/ai-summary")
echo "$X" | py "d['provider_label']=='server interno 127.0.0.1' and bool(d['summary'])" | grep -q True && ok "server in sede: sintesi dell'«uomo a terra» consentita" || no "art9 in sede" "$X"
[ "$U0" = "$U1" ] && ok "il rifiuto art. 9 non consuma richieste AI" || no "consumo art9" "$U0 -> $U1"
: > "$J/req.log"; C=$(code A POST /api/scenarios/health_care/ai-analysis '{"save":false}')
[ "$C" = "200" ] && [ "$(nreq)" -ge 1 ] && ok "server in sede: analisi del cruscotto Health Care consentita" || no "scenario in sede" "$C"
X=$(call A GET "/api/incidents/$IH/ai-summary")
echo "$X" | py "bool(d['summary'])" | grep -q True && ok "server in sede: sintesi dell'allarme da battito consentita" || no "battito in sede" "$X"
: > "$J/req.log"; X=$(call A POST /api/ai/agent '{"goal":"IOTX"}')
grep -q "heart_rate" "$J/req.log" && echo "$X" | py "isinstance(d['actions'][0]['result'],list)" | grep -q True && ok "server in sede: query_iot_alerts include l'alert sul battito" || no "iot salute in sede" "$(echo "$X" | head -c 300)"
X=$(call A POST /api/ai/agent "{\"goal\":\"TELX=HR-$R\"}")
echo "$X" | py "'heart_rate' in [v['grandezza'] for v in d['actions'][0]['result']['valori']]" | grep -q True && ok "server in sede: iot_device_telemetry include il battito" || no "telemetria in sede" "$(echo "$X" | head -c 300)"

echo "== Sedi: strumenti IoT dell'agente e «Brief AI» =="
DN=$(sql "INSERT INTO app.devices(tenant_id,external_id,source,site_id,label) VALUES('$TID','NORD-$R','iot','$SN','Sensore Nord') RETURNING id")
DS=$(sql "INSERT INTO app.devices(tenant_id,external_id,source,site_id,label) VALUES('$TID','SUD-$R','iot','$SS','Sensore Sud') RETURNING id")
DX=$(sql "INSERT INTO app.devices(tenant_id,external_id,source,label) VALUES('$TID','NOSITE-$R','iot','Sensore senza sede') RETURNING id")
for d in "$DN" "$DS" "$DX"; do
  sql "INSERT INTO app.iot_alerts(tenant_id,device_id,kind,severity,state,metric,message) VALUES('$TID','$d','soglia','critical','aperto','temp','temperatura alta')" >/dev/null
  sql "INSERT INTO app.device_telemetry(tenant_id,device_id,key,num) VALUES('$TID','$d','temp',41.5)" >/dev/null
done
: > "$J/req.log"; X=$(call O POST /api/ai/agent '{"goal":"IOTX"}')
echo "$X" | py "len(d['actions'][0]['result'])==2" | grep -q True && grep -q "Sensore Nord" "$J/req.log" && grep -q "Sensore senza sede" "$J/req.log" \
  && ! grep -q "Sensore Sud\|Indossabile" "$J/req.log" \
  && ok "query_iot_alerts: l'operatore di Nord legge gli alert della sua sede e dei sensori senza sede (come la UI), non di Sud" || no "iot alerts sede" "$(echo "$X" | head -c 300)"
X=$(call O POST /api/ai/agent "{\"goal\":\"TELX=NOSITE-$R\"}")
echo "$X" | py "d['actions'][0]['result']['valori'][0]['valore']==41.5" | grep -q True && ok "iot_device_telemetry: sensore senza sede leggibile da chi è ristretto per sede" || no "telemetria senza sede" "$(echo "$X" | head -c 300)"
grep -q "Soglia superata" "$J/req.log" && grep -q 'gravita\\":\\"critica' "$J/req.log" && ok "alert IoT al fornitore in parole (tipo e gravità)" || no "etichette iot" "-"
X=$(call O POST /api/ai/agent "{\"goal\":\"TELX=SUD-$R\"}")
echo "$X" | py "'sede' in d['actions'][0].get('error','')" | grep -q True && ok "iot_device_telemetry: sensore di un'altra sede rifiutato" || no "telemetria altra sede" "$(echo "$X" | head -c 300)"
X=$(call O POST /api/ai/agent "{\"goal\":\"TELX=NORD-$R\"}")
echo "$X" | py "d['actions'][0]['result']['valori'][0]['valore']==41.5" | grep -q True && ok "iot_device_telemetry: sensore della propria sede letto" || no "telemetria propria sede" "$(echo "$X" | head -c 300)"
ON=$(sql "INSERT INTO app.work_orders(tenant_id,title,site_id,state) VALUES('$TID','Ordine Nord','$SN','assegnato') RETURNING id")
OS=$(sql "INSERT INTO app.work_orders(tenant_id,title,site_id,state) VALUES('$TID','Ordine Sud riservato','$SS','assegnato') RETURNING id")
: > "$J/req.log"
C=$(code P GET "/api/orders/$OS/ai-assist"); [ "$C" = "403" ] && ! grep -q "Ordine Sud" "$J/req.log" && ok "Brief AI: pianificatore di Nord rifiutato su un intervento di Sud (403), nulla al fornitore" || no "brief altra sede" "$C"
C=$(code P GET "/api/orders/$ON/ai-assist"); [ "$C" = "200" ] && ok "Brief AI: intervento della propria sede consentito" || no "brief propria sede" "$C"
C=$(code O GET "/api/orders/$ON/ai-assist"); [ "$C" = "403" ] && ok "Brief AI: chi non vede gli interventi nella UI (operatore centrale) non riceve il brief" || no "brief operatore" "$C"

echo "== Nessuna email delle persone al fornitore =="
for u in "$W" "$G"; do sql "INSERT INTO app.checkins(tenant_id,user_id,site_id,due_at,state) VALUES('$TID','$u','$SN',now()+interval '1 hour','attivo')" >/dev/null; done
: > "$J/req.log"; X=$(call A POST /api/ai/agent '{"goal":"CHECKX"}')
grep -q "Giulia Verdi" "$J/req.log" && grep -q "Persona " "$J/req.log" && ok "query_checkins: al fornitore il nome (o «Persona N»), non l'email" || no "nomi checkin" "$(grep -o '"lavoratore":"[^"]*"' "$J/req.log" | head -3)"
echo "$X" | py "all('@' not in c['lavoratore'] for c in d['actions'][0]['result']['checkin'])" | grep -q True && ok "query_checkins: risultato senza email" || no "risultato checkin" "$(echo "$X" | head -c 300)"
call A GET "/api/incidents/$IS/ai-summary" >/dev/null
# testi scritti dall'utente con un'email: domanda all'assistente, report, compito dell'agente, titolo dell'intervento
call A POST /api/assistant "{\"q\":\"check-in scaduti di giulia_verdi@$SLUG.test\"}" >/dev/null
call A POST /api/ai/reports/generate "{\"prompt\":\"report per op@$SLUG.test\",\"kind\":\"incidenti\"}" >/dev/null
call A POST /api/ai/agent "{\"goal\":\"riepilogo per giulia_verdi@$SLUG.test\"}" >/dev/null
OE=$(sql "INSERT INTO app.work_orders(tenant_id,title,site_id,state) VALUES('$TID','Richiamare op@$SLUG.test','$SN','bozza') RETURNING id")
call A GET "/api/orders/$OE/suggest-tech" >/dev/null
grep -q "check-in scaduti di Giulia Verdi" "$J/req.log" && grep -q "Richiamare Ugo Operatore" "$J/req.log" \
  && ok "testi dell'utente (assistente, report, agente, titolo dell'intervento): email sostituite dal nome" || no "email testo utente" "-"
! grep -q "giulia_" "$J/req.log" && ok "email con «_» sostituita per intero (nessun pezzo come «giulia_»)" || no "email con _" "$(grep -o 'giulia_[^ ]*' "$J/req.log" | head -2)"
grep -q "Ugo Operatore" "$J/req.log" && ok "cronologia dell'allarme: chi ha scritto la nota compare per nome" || no "nome in cronologia" "-"
grep -q "@$SLUG" "$J/req.log" && no "email delle persone mandate al fornitore" "$(grep -o "[a-z.]*@$SLUG[a-z.]*" "$J/req.log" | sort -u | head -3)" \
  || ok "in nessuna richiesta catturata compare un'email delle persone dell'azienda"

echo "== Strumenti dell'agente: lavoratore per nome, stato in parole =="
X=$(call A POST /api/ai/agent "{\"goal\":\"KITN=Giulia Verdi;KN$R\"}")
echo "$X" | py "[p['name'] for p in d['pending']]==['onboard_device']" | grep -q True && ok "attivazione dispositivo: lavoratore indicato per nome (il modello non vede le email) e trovato" || no "kit per nome" "$(echo "$X" | head -c 300)"
M1=$(mk "mr1@$SLUG.test" lavoratore); M2=$(mk "mr2@$SLUG.test" lavoratore)
sql "UPDATE app.users SET full_name='Mario Rossi' WHERE id IN ('$M1','$M2')" >/dev/null
: > "$J/req.log"; X=$(call A POST /api/ai/agent "{\"goal\":\"KITN=Mario Rossi;KM$R\"}")
echo "$X" | py "d['pending']==[]" | grep -q True && grep -q "più persone si chiamano" "$J/req.log" && ok "nome non univoco: nessuna proposta, l'agente deve chiedere quale persona" || no "kit ambiguo" "$(echo "$X" | head -c 300)"
sql "INSERT INTO app.work_orders(tenant_id,title,site_id,state) VALUES('$TID','Ordine in corso','$SN','in_corso')" >/dev/null
X=$(call A POST /api/ai/agent '{"goal":"WOX"}')
echo "$X" | py "[o['titolo'] for o in d['actions'][0]['result']]==['Ordine in corso']" | grep -q True && ok "query_work_orders: lo stato in parole («In corso») è riportato al codice" || no "stato in parole" "$(echo "$X" | head -c 300)"

echo "== Console: periodo vero, nome reale, smistamento =="
F=console/static/app.html
! grep -q "14gg" "$F" && grep -q "negli ultimi \${r.days} giorni" "$F" && ok "console: niente «14gg» fisso, il periodo viene dalla risposta" || no "14gg" "-"
! grep -q "youworker.ai…\|✦ youworker.ai\|Connessione youworker.ai" "$F" && grep -q "provider_label" console/static/app.js && ok "console: nome del fornitore dalla risposta, mai «youworker.ai» fisso" || no "nome fisso" "-"
grep -q "function scnAiOff" "$F" && ok "console: «Analisi AI» di un cruscotto con dati sulla salute disattivata con il motivo" || no "scenario ui" "-"
# lotto 2 (01/12/2026): attivo con il nome «Suggerimento di smistamento» (prima «Smistamento degli allarmi (in preparazione)»)
grep -q "dispatch_hint:\['Suggerimento di smistamento','Pulsante" "$F" && ok "console: «Suggerimento di smistamento» descritto con i dati inviati" || no "descrizione dispatch" "-"
grep -q "x-yw-lang" console/static/app.js && ok "console: manda la lingua dell'interfaccia al core" || no "header lingua" "-"

echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ]
