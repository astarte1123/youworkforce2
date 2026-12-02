#!/usr/bin/env bash
# Lotto 5 AI «Campo» (02/12/2026). Con un FINTO fornitore OpenAI-compatibile locale che registra ogni richiesta
# (nessuna chiamata a fornitori reali, nessun dato reale fuori):
#  - P1-4 «Intervento da testo o email»: permessi (pianificatore), processo acceso dall'amministratore, cliente/sede/tipo
#    abbinati dal CODICE (trovato, probabile, ambiguo con alternative, nessuno; email del testo = cliente; id scritti
#    dall'AI ignorati), sedi di chi pianifica, email e telefoni mai al fornitore, art. 9 con fornitore esterno (testo
#    sulla salute non parte) e in sede, nulla scritto senza la persona, provenienza del testo dell'AI alla creazione,
#    risposta vuota/troncata/illeggibile = errore, fornitore lento = tempo massimo rispettato, aziende isolate
#  - agente `create_work_order`: cliente, sede e tipo abbinati dal codice, nome ambiguo o sede non propria = nessuna proposta
#  - nota di lavoro strutturata dell'operaio: art. 9 (solo server interno), proposte senza scritture, conferma una per
#    una (diario, ore, mancato infortunio con il marchio dell'AI), un mancato infortunio NON è un allarme, intervento
#    altrui rifiutato, riferimenti inventati ignorati; elenco «Mancati infortuni» con permessi e sedi; export GDPR
#  - brief dell'intervento per l'operaio: regola della scheda, niente indicazioni d'accesso né telefoni, mancati
#    infortuni esclusi con un fornitore esterno
#  - prima/dopo: allarmi, cronologia, catene e reperibilità mai toccati
#  - revisione del lotto 5: id dell'AI di un cliente vero ignorato; recapiti che disambiguano il nome (nome e email
#    discordi = ambiguo), referente al massimo «da verificare»; dettatura con l'AI per l'intervento da testo e per la
#    nota strutturata rifiutata con un fornitore esterno; parole sulla salute dentro nomi registrati non contano, varianti
#    («si è fatto molto male») sì; sedi del modulo; GET /api/diary con le sedi; rifiuto 4xx della nota non è «offline»
#    (e la logica dell'app con node); agente add_diary_entry con la regola della scheda; ore sommate dal server (due
#    salvataggi insieme); giorno del diario nel fuso dell'azienda
# Due aziende usa-e-getta (eliminate alla fine, anche se interrotta). Nessuna modifica ad acme. Parametri ripristinati.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
MPORT="${MPORT:-9097}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" 2>&1 | head -1 | tr -d '\r'; }
J=$(mktemp -d)
cat > "$J/mock.py" <<'PY'
import http.server, socketserver, json, sys, time
PORT, LOG, MODE, REPLY = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
class S(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_POST(self):
        raw=self.rfile.read(int(self.headers.get('content-length',0))).decode('utf-8','ignore')
        with open(LOG,'a',encoding='utf-8') as f: f.write(raw.replace('\n',' ')+'\n')
        mode=open(MODE,encoding='utf-8').read().strip(); reply=open(REPLY,encoding='utf-8').read()
        body=json.loads(raw); msgs=body['messages']
        if mode=='empty': return self.msg({"role":"assistant","content":""},"stop")
        if mode=='trunc': return self.msg({"role":"assistant","content":"{\"titolo\":\"Pota"},"length")
        if mode=='slow': time.sleep(16); return self.msg({"role":"assistant","content":reply},"stop")
        if 'tools' in body:
            if msgs[-1].get('role')=='tool': return self.msg({"role":"assistant","content":"Fatto."},"stop")
            c=json.loads(reply)
            return self.msg({"role":"assistant","content":None,"tool_calls":[{"id":"c1","type":"function","function":{"name":c['call'],"arguments":json.dumps(c['args'])}}]},"tool_calls")
        return self.msg({"role":"assistant","content":reply},"stop")
    def msg(self,m,fin):
        b=json.dumps({"choices":[{"message":m,"finish_reason":fin}]}).encode()
        try:
            self.send_response(200); self.send_header('content-type','application/json'); self.send_header('content-length',str(len(b)))
            self.end_headers(); self.wfile.write(b)
        except Exception: pass
S(('127.0.0.1',PORT),H).serve_forever()
PY
: > "$J/req.log"; echo normal > "$J/mode"; echo '{}' > "$J/reply"
python "$J/mock.py" "$MPORT" "$J/req.log" "$J/mode" "$J/reply" & MOCK=$!; sleep 1
mode(){ echo "$1" > "$J/mode"; }
reply(){ printf '%s' "$1" > "$J/reply"; }
nreq(){ wc -l < "$J/req.log" | tr -d ' '; }
last(){ tail -1 "$J/req.log"; }
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
PKEYS="ai.attesa_pulsante_s"
SA GET /api/superadmin/params | python -c "
import sys,json
d={p['key']:p for p in json.load(sys.stdin)['params']}
for k in '$PKEYS'.split(): p=d.get(k); print(k, json.dumps(p['value'] if p and p.get('custom') else None))" > "$J/params.before"
pset(){ SA POST /api/superadmin/params "{\"key\":\"$1\",\"value\":$2}" >/dev/null; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="aic$R"; SLUG2="aicb$R"
MODS='"loneworker","assistant","interventi","workforce","consuntivi"'
TID=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG\",\"name\":\"Ai campo $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[$MODS]}" | py "d.get('id','')")
TID2=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG2\",\"name\":\"Ai campo B $R\",\"admin_email\":\"a@$SLUG2.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"assistant\",\"interventi\",\"workforce\"]}" | py "d.get('id','')")
cleanup(){ kill $MOCK 2>/dev/null
  while read -r k v; do [ -n "$k" ] && pset "$k" "$v"; done < "$J/params.before"
  for x in "$TID:$SLUG" "$TID2:$SLUG2"; do t=${x%%:*}; s=${x#*:}; [ -n "$t" ] && curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$t" -d "{\"slug\":\"$s\"}"; done
  rm -rf "$J"; }
trap cleanup EXIT; trap 'exit 1' INT TERM
[ -n "$TID" ] && [ -n "$TID2" ] || { echo "FAIL crea tenant"; exit 1; }
conn(){ SA POST "/api/superadmin/tenants/$1/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"api_key\":\"sk-mock\",\"chat_path\":\"/v1/chat/completions\",\"onprem\":$2}" >/dev/null; }
conn "$TID" false; conn "$TID2" false
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: ${4:-$SLUG}" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: ${SL:-$SLUG}" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ curl -s -o "$J/body" -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: ${SL:-$SLUG}" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
body(){ cat "$J/body"; }
login A "a@$SLUG.test" DirectPass9
call A POST /api/settings/params '{"key":"ai.richieste_utente_minuto","value":120}' >/dev/null
mk(){ call A POST /api/users "{\"email\":\"$1\",\"role\":\"$2\",\"password\":\"WorkPass9x\"}" | py "d.get('id','')"; }
W=$(mk "mario.bianchi@$SLUG.test" lavoratore); W2=$(mk "giulia.verdi@$SLUG.test" lavoratore)
P=$(mk "pia@$SLUG.test" pianificatore); O=$(mk "ugo@$SLUG.test" operatore)
sql "UPDATE app.users SET full_name='Mario Bianchi' WHERE id='$W'" >/dev/null; sql "UPDATE app.users SET full_name='Giulia Verdi' WHERE id='$W2'" >/dev/null
sql "UPDATE app.users SET full_name='Pia Planner' WHERE id='$P'" >/dev/null; sql "UPDATE app.users SET full_name='Ugo Operatore' WHERE id='$O'" >/dev/null
login W "mario.bianchi@$SLUG.test" WorkPass9x; login W2 "giulia.verdi@$SLUG.test" WorkPass9x; login P "pia@$SLUG.test" WorkPass9x; login O "ugo@$SLUG.test" WorkPass9x
SN=$(call A POST /api/sites '{"name":"Magazzino Nord"}' | py "d['id']"); SS=$(call A POST /api/sites '{"name":"Deposito Sud"}' | py "d['id']")
sql "UPDATE app.sites SET address='Via Roma 12, Milano', access_notes='codice cancello 4321' WHERE id='$SN'" >/dev/null
sql "UPDATE app.sites SET address='Viale Europa 3, Pavia' WHERE id='$SS'" >/dev/null
call A POST "/api/users/$P/sites" "{\"site_ids\":[\"$SN\"]}" >/dev/null
call A POST "/api/users/$O/sites" "{\"site_ids\":[\"$SN\"]}" >/dev/null
# niente escalation durante la prova
sql "INSERT INTO app.tenant_oncall_cfg(tenant_id,maintenance_until) VALUES('$TID',now()+interval '1 day') ON CONFLICT (tenant_id) DO UPDATE SET maintenance_until=EXCLUDED.maintenance_until" >/dev/null
# anagrafiche: clienti (uno con email, uno con telefono e un referente), tipi di attività
CLR=$(sql "INSERT INTO app.clients(tenant_id,name,email) VALUES('$TID','Condominio Le Rose','amministrazione@lerose$R.test') RETURNING id")
CLA=$(sql "INSERT INTO app.clients(tenant_id,name) VALUES('$TID','Condominio Aurora') RETURNING id")
CRS=$(sql "INSERT INTO app.clients(tenant_id,name) VALUES('$TID','Rossi Srl') RETURNING id")
CRI=$(sql "INSERT INTO app.clients(tenant_id,name) VALUES('$TID','Rossi Impianti Srl') RETURNING id")
CBI=$(sql "INSERT INTO app.clients(tenant_id,name,phone) VALUES('$TID','Bianchi Spa','02 7654321') RETURNING id")
sql "INSERT INTO app.client_contacts(tenant_id,client_id,name,phone) VALUES('$TID','$CLR','Carla Neri','333 9988776')" >/dev/null
ATP=$(sql "INSERT INTO app.activity_types(tenant_id,name) VALUES('$TID','Potatura') RETURNING id")
ATS=$(sql "INSERT INTO app.activity_types(tenant_id,name) VALUES('$TID','Sfalcio prati') RETURNING id")
# interventi: uno di Mario a Nord (con telefono nelle istruzioni), uno di Mario a Sud
OW=$(sql "INSERT INTO app.work_orders(tenant_id,title,site_id,client_id,activity_type_id,state,assigned_user,instructions,checklist) VALUES('$TID','Potatura tigli cortile','$SN','$CLR','$ATP','in_corso','$W','Citofonare alla portineria, chiamare 333-1234567','[{\"label\":\"Delimitare l area\",\"done\":false}]') RETURNING id")
OS=$(sql "INSERT INTO app.work_orders(tenant_id,title,site_id,state,assigned_user) VALUES('$TID','Sfalcio aiuole Sud','$SS','assegnato','$W') RETURNING id")
# azienda B: un cliente con lo stesso nome (non deve mai comparire ad A, né i dati di A a B)
CLB=$(sql "INSERT INTO app.clients(tenant_id,name) VALUES('$TID2','Cliente SEGRETO-B-$R') RETURNING id")
for x in "$CLR" "$CLA" "$CRS" "$CRI" "$CBI" "$ATP" "$ATS" "$OW" "$OS" "$CLB" "$SN" "$SS"; do
  python -c "import uuid,sys;uuid.UUID(sys.argv[1])" "$x" 2>/dev/null || { echo "FAIL  preparazione dei dati di prova non riuscita ($x)"; exit 1; }
done
TOMORROW=$(sql "SELECT to_char((now() AT TIME ZONE 'Europe/Rome')::date + 1,'YYYY-MM-DD')")
fp(){ sql "SELECT md5((SELECT count(*) FROM app.incidents WHERE tenant_id='$TID')::text||(SELECT count(*) FROM app.incident_timeline WHERE tenant_id='$TID')::text
  ||(SELECT count(*) FROM app.events WHERE tenant_id='$TID')::text||(SELECT count(*) FROM app.alarm_group_members WHERE tenant_id='$TID')::text
  ||(SELECT count(*) FROM app.oncall WHERE tenant_id='$TID')::text||(SELECT count(*) FROM app.esc_alert_state WHERE tenant_id='$TID')::text)"; }
FP0=$(fp)
NOW(){ sql "SELECT count(*) FROM app.work_orders WHERE tenant_id='$TID'"; }
NDI(){ sql "SELECT count(*) FROM app.diary_entries WHERE tenant_id='$TID'"; }
USAGE(){ sql "SELECT count(*) FROM app.ai_usage WHERE tenant_id='$TID'"; }

echo "== Processi dichiarati e accesi dall'amministratore =="
X=$(call A GET /api/ai/features)
python - "$X" <<'PYC' && ok "pagina AI: «Intervento da testo o email» e «Nota di lavoro strutturata» dichiarati con dati personali, spenti di base; nota strutturata non attivabile con fornitore esterno (art. 9)" || no "dichiarazione dei processi" "$(echo "$X" | head -c 400)"
import sys,json; d=json.loads(sys.argv[1])
for f in ('order_from_text','field_note'): assert f in d['features'] and d['features'][f] is False and f in d['personal'], f
assert 'art. 9' in d['unsupported']['field_note'] and 'order_from_text' not in d['unsupported']
PYC
[ "$(code A POST /api/ai/features '{"feature":"field_note","enabled":true,"privacy_ack":true}')" = "400" ] && ok "nota strutturata non si accende con un fornitore esterno (400 con il motivo)" || no "field_note acceso con fornitore esterno" "$(body)"
N0=$(nreq)
[ "$(code A POST /api/orders/ai-draft '{"text":"potatura domani"}')" = "403" ] && grep -q "non attiva" "$J/body" && [ "$(nreq)" = "$N0" ] && ok "processo spento: 403 in parole, nulla al fornitore" || no "processo spento" "$(body)"
for f in order_from_text interventi_assist agent; do call A POST /api/ai/features "{\"feature\":\"$f\",\"enabled\":true,\"privacy_ack\":true}" >/dev/null; done

echo "== P1-4: intervento da testo o email =="
TXT="Buongiorno, sono Carla Neri del Condominio Le Rose (amministrazione@lerose$R.test, cell. 333-9988776). Vi chiedo la potatura dei tigli nel cortile di via Roma 12, possibilmente domani mattina. Grazie"
JTXT=$(python -c "import json,sys;print(json.dumps({'text':sys.argv[1]}))" "$TXT")
[ "$(code W POST /api/orders/ai-draft "$JTXT")" = "403" ] && [ "$(nreq)" = "$N0" ] && ok "lavoratore: 403 (stesso permesso di «Nuovo intervento»), nulla al fornitore" || no "permesso P1-4" "$(body)"
reply "{\"titolo\":\"Potatura tigli cortile\",\"descrizione\":\"Potatura dei tigli nel cortile.\",\"cliente\":\"Condominio Le Rose\",\"sede\":\"Magazzino Nord\",\"indirizzo\":\"via Roma 12\",\"tipo_attivita\":\"potature\",\"priorita\":\"alta\",\"data_desiderata\":\"$TOMORROW\",\"ora_desiderata\":\"09:30\",\"referente\":\"Carla Neri\",\"cliente_id\":\"$CLB\"}"
NW0=$(NOW); ND0=$(NDI)
X=$(call A POST /api/orders/ai-draft "$JTXT"); L=$(last)
python - "$X" "$CLR" "$SN" "$ATP" "$TOMORROW" <<'PYC' && ok "proposta: cliente trovato per email, sede trovata, tipo «potature» = Potatura (probabile), priorità alta, data e ora, recapiti letti dal sistema" || no "proposta P1-4" "$(echo "$X" | head -c 600)"
import sys,json; d=json.loads(sys.argv[1]); p=d['proposal']
assert p['client']['id']==sys.argv[2] and p['client']['status']=='trovato' and 'email' in p['client']['reason'], p['client']
assert p['site']['id']==sys.argv[3] and p['site']['status'] in ('trovato','probabile'), p['site']
assert p['activity_type']['id']==sys.argv[4] and p['activity_type']['status']=='probabile', p['activity_type']
assert p['priority']==3 and p['desired_date']==sys.argv[5] and p['desired_time']=='09:30'
assert any('333-9988776' in x for x in p['contact']['phones']) and p['contact']['emails'][0].startswith('amministrazione@')
assert 'Referente: Carla Neri' in p['instructions'] and 'Data desiderata dal cliente' in p['instructions']
assert d['provider_label']=='OpenAI' and d['draft_id']
PYC
DRAFT=$(echo "$X" | py "d['draft_id']"); PTITLE=$(echo "$X" | py "d['proposal']['title']"); PINSTR=$(echo "$X" | py "json.dumps(d['proposal']['instructions'])")
echo "$X" | python -c "import sys,json;d=json.load(sys.stdin);sys.exit(0 if d['proposal']['client']['id']!=sys.argv[1] else 1)" "$CLB" && ok "id scritto dall'AI (cliente di un'altra azienda) ignorato: l'abbinamento è del codice" || no "id dell'AI usato" "-"
# revisione del lotto 5: il controllo di sopra passava sempre (un id di un'altra azienda non si abbina comunque); qui
# l'id è di un cliente VERO della stessa azienda e il nome manca: deve restare «non indicato»
reply "{\"titolo\":\"Lavoro\",\"cliente\":null,\"cliente_id\":\"$CLA\",\"client_id\":\"$CLA\",\"sede_id\":\"$SS\"}"
X=$(call A POST /api/orders/ai-draft '{"text":"richiesta di prova senza recapiti"}')
python - "$X" <<'PYC' && ok "id scritto dall'AI di un cliente vero della stessa azienda, nome assente: ignorato (cliente e sede «non indicato»)" || no "id dell'AI della stessa azienda usato" "$(echo "$X" | head -c 300)"
import sys,json; p=json.loads(sys.argv[1])['proposal']
assert p['client']['status']=='non_indicato' and p['client']['id'] is None and not p['client']['alternatives'], p['client']
assert p['site']['id'] is None, p['site']
PYC
python - "$L" "$R" <<'PYC' && ok "al fornitore: testo senza email né telefono, con i tipi di attività dell'azienda; nulla dell'altra azienda" || no "dati al fornitore P1-4" "$(echo "$L" | head -c 400)"
import sys; l=sys.argv[1]
assert 'lerose' not in l and '333-9988776' not in l and '9988776' not in l, 'recapito'
assert 'Potatura' in l and 'Sfalcio prati' in l and 'SEGRETO-B' not in l
PYC
[ "$(NOW)" = "$NW0" ] && [ "$(NDI)" = "$ND0" ] && ok "nessun intervento né nota creati dalla proposta (la crea la persona)" || no "scrittura senza conferma" "$(NOW)"
[ "$(sql "SELECT count(*) FROM app.ai_drafts WHERE tenant_id='$TID' AND kind='intervento' AND id='$DRAFT'")" = "1" ] && ok "impronta della proposta in app.ai_drafts (tipo intervento, mai il testo)" || no "impronta" "-"
pv(){ reply "{\"titolo\":\"Lavoro\",\"cliente\":\"$1\",\"sede\":\"$2\",\"tipo_attivita\":null}"; call "$3" POST /api/orders/ai-draft '{"text":"richiesta di prova senza recapiti"}'; }
X=$(pv "Condominio" "" A)
python - "$X" "$CLR" "$CLA" <<'PYC' && ok "nome ambiguo («Condominio»): nessuna scelta, alternative Le Rose e Aurora" || no "ambiguo" "$(echo "$X" | head -c 300)"
import sys,json; c=json.loads(sys.argv[1])['proposal']['client']
assert c['status']=='ambiguo' and c['id'] is None and {a['id'] for a in c['alternatives']}=={sys.argv[2],sys.argv[3]}, c
PYC
X=$(pv "Rossi" "" A)
python - "$X" "$CRS" "$CRI" <<'PYC' && ok "«Rossi» = Rossi Srl (stesso nome), con Rossi Impianti tra le alternative" || no "rossi" "$(echo "$X" | head -c 300)"
import sys,json; c=json.loads(sys.argv[1])['proposal']['client']
assert c['status']=='trovato' and c['id']==sys.argv[2] and sys.argv[3] in [a['id'] for a in c['alternatives']], c
PYC
X=$(pv "Ditta Inesistente Spa" "Capannone Ovest" A)
python - "$X" <<'PYC' && ok "cliente e sede inesistenti: campi vuoti da scegliere (nessuno)" || no "nessuno" "$(echo "$X" | head -c 300)"
import sys,json; p=json.loads(sys.argv[1])['proposal']
assert p['client']['status']=='nessuno' and p['client']['id'] is None and p['site']['status']=='nessuno' and p['site']['id'] is None, p
PYC
X=$(pv "" "Deposito Sud" P)
python - "$X" <<'PYC' && ok "pianificatrice di Nord: «Deposito Sud» non è tra le sue sedi (nessuno)" || no "sede altrui proposta" "$(echo "$X" | head -c 300)"
import sys,json; s=json.loads(sys.argv[1])['proposal']['site']; assert s['status']=='nessuno' and s['id'] is None, s
PYC
X=$(pv "" "Deposito Sud" A)
echo "$X" | python -c "import sys,json;s=json.load(sys.stdin)['proposal']['site'];sys.exit(0 if s['id']==sys.argv[1] else 1)" "$SS" && ok "amministratore: «Deposito Sud» trovato" || no "sede admin" "$(echo "$X" | head -c 300)"
# revisione del lotto 5: i recapiti disambiguano il nome, non lo sostituiscono; il referente (scritto dall'AI) vale meno
pt(){ reply "$1"; local j; j=$(python -c "import json,sys;print(json.dumps({'text':sys.argv[1]}))" "$2"); call A POST /api/orders/ai-draft "$j"; }
X=$(pt '{"titolo":"Lavoro","cliente":"Condominio Aurora"}' "Scrive amministrazione@lerose$R.test: lavoro per il Condominio Aurora")
python - "$X" "$CLR" "$CLA" <<'PYC' && ok "nome (Condominio Aurora) ed email del testo (Le Rose) discordi: «ambiguo» con tutti e due, nessuna scelta" || no "nome e recapito discordi" "$(echo "$X" | head -c 300)"
import sys,json; c=json.loads(sys.argv[1])['proposal']['client']
assert c['status']=='ambiguo' and c['id'] is None and {sys.argv[2],sys.argv[3]} <= {a['id'] for a in c['alternatives']}, c
PYC
X=$(pt '{"titolo":"Lavoro","cliente":"Condominio Aurora","referente":"Carla Neri"}' "richiesta di prova senza recapiti")
python - "$X" "$CLA" "$CLR" <<'PYC' && ok "nome esatto (Aurora) e referente di un altro cliente (Le Rose): «da verificare», Le Rose tra le alternative" || no "referente contro nome" "$(echo "$X" | head -c 300)"
import sys,json; c=json.loads(sys.argv[1])['proposal']['client']
assert c['status']=='probabile' and c['id']==sys.argv[2] and sys.argv[3] in [a['id'] for a in c['alternatives']], c
PYC
X=$(pt '{"titolo":"Lavoro","cliente":null,"referente":"Carla Neri"}' "richiesta di prova senza recapiti")
python - "$X" "$CLR" <<'PYC' && ok "solo il referente per nome (scritto dall'AI): al massimo «da verificare», mai «trovato»" || no "referente trovato" "$(echo "$X" | head -c 300)"
import sys,json; c=json.loads(sys.argv[1])['proposal']['client']; assert c['status']=='probabile' and c['id']==sys.argv[2], c
PYC
[ "$(code P POST /api/orders "{\"title\":\"Fuori sede\",\"site_id\":\"$SS\"}")" = "403" ] && ok "creazione: sede che la pianificatrice non gestisce = 403 (prima non era controllata)" || no "sede altrui alla creazione" "$(body)"
[ "$(code P POST /api/orders "{\"title\":\"Nella sua sede\",\"site_id\":\"$SN\"}")" = "200" ] && ok "creazione nella propria sede: 200" || no "creazione propria sede" "$(body)"
X=$(call P GET "/api/sites?mine=1"); Y=$(call A GET "/api/sites?mine=1"); Z=$(call P GET /api/sites)
python - "$X" "$Y" "$Z" "$SN" "$SS" <<'PYC' && ok "modulo «Nuovo intervento» (?mine=1): la pianificatrice di Nord vede solo Nord, l'amministratore tutte; senza ?mine l'elenco di sempre" || no "sedi del modulo" "$(echo "$X" | head -c 300)"
import sys,json; p,a,z=[[s['id'] for s in json.loads(x)] for x in sys.argv[1:4]]
assert p==[sys.argv[4]] and sys.argv[4] in a and sys.argv[5] in a and sys.argv[5] in z, (p,a,z)
PYC
# creazione dalla proposta: provenienza del testo dell'AI
X=$(call A POST /api/orders "{\"title\":\"$PTITLE\",\"instructions\":$PINSTR,\"client_id\":\"$CLR\",\"site_id\":\"$SN\",\"activity_type_id\":\"$ATP\",\"priority\":3,\"ai_draft_id\":\"$DRAFT\"}")
OA=$(echo "$X" | py "d.get('id','')")
[ "$(sql "SELECT ai_provider||'|'||ai_edited||'|'||client_id||'|'||site_id FROM app.work_orders WHERE id='$OA'")" = "OpenAI|false|$CLR|$SN" ] && ok "intervento creato dalla persona: fornitore OpenAI, testo non cambiato, cliente e sede scelti" || no "provenienza" "$X"
X=$(call A POST /api/orders "{\"title\":\"$PTITLE\",\"instructions\":\"Testo riscritto dalla persona\",\"ai_draft_id\":\"$DRAFT\"}"); OB=$(echo "$X" | py "d.get('id','')")
[ "$(sql "SELECT ai_provider||'|'||ai_edited FROM app.work_orders WHERE id='$OB'")" = "OpenAI|true" ] && ok "testo cambiato dalla persona: marcato «modificato»" || no "modificato" "$X"
X=$(call A POST /api/orders "{\"title\":\"$PTITLE\",\"instructions\":$PINSTR}"); OC=$(echo "$X" | py "d.get('id','')")
[ "$(sql "SELECT ai_provider FROM app.work_orders WHERE id='$OC'")" = "OpenAI" ] && ok "testo dell'AI salvato senza dichiararlo: resta marcato" || no "non dichiarato" "$X"
[ "$(code P POST /api/orders "{\"title\":\"x\",\"ai_draft_id\":\"$DRAFT\"}")" = "400" ] && ok "proposta di un'altra persona: 400" || no "bozza altrui" "$(body)"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action IN ('ai_order_draft','order_from_ai')")" -ge 4 ] && ok "registro attività: proposta e creazione da proposta" || no "registro" "-"

echo "== Art. 9, errori e tempi =="
JH=$(python -c "import json;print(json.dumps({'text':'Il nostro giardiniere si è infortunato ieri: serve rifare la recinzione'}))")
N1=$(nreq); U1=$(USAGE)
[ "$(code A POST /api/orders/ai-draft "$JH")" = "403" ] && grep -q "art. 9" "$J/body" && [ "$(nreq)" = "$N1" ] && [ "$(USAGE)" = "$U1" ] && ok "fornitore esterno + testo sulla salute: 403 art. 9, nulla al fornitore, nessun consumo" || no "art. 9 P1-4" "$(body)"
# revisione del lotto 5: varianti che prima passavano; parole dentro nomi registrati che prima bloccavano
JV=$(python -c "import json;print(json.dumps({'text':'Il collega si è fatto molto male ieri, va rifatta la recinzione'}))")
[ "$(code A POST /api/orders/ai-draft "$JV")" = "403" ] && grep -q "fatto molto male" "$J/body" && grep -q "anagrafiche" "$J/body" && [ "$(nreq)" = "$N1" ] && ok "variante «si è fatto molto male»: 403 con la parola e come evitarlo, nulla al fornitore" || no "variante salute" "$(body)"
CSM=$(sql "INSERT INTO app.clients(tenant_id,name) VALUES('$TID','Studio Medico Bianchi') RETURNING id")
sql "UPDATE app.sites SET address='Via dell''Ospedale 5, Pavia' WHERE id='$SS'" >/dev/null
reply '{"titolo":"Siepe","cliente":"Studio Medico Bianchi"}'
JM=$(python -c "import json;print(json.dumps({'text':'Potatura della siepe dello Studio Medico Bianchi in via dell\'Ospedale 5, grazie'}))")
[ "$(code A POST /api/orders/ai-draft "$JM")" = "200" ] && grep -q "Studio Medico Bianchi" <<<"$(last)" && ok "nomi registrati con «medico» e «ospedale» (cliente e indirizzo della sede): non contano, il testo parte" || no "falso positivo anagrafiche" "$(body)"
JO=$(python -c "import json;print(json.dumps({'text':'Dopo la caduta lo hanno portato in ospedale: potatura da finire'}))")
N1=$(nreq); [ "$(code A POST /api/orders/ai-draft "$JO")" = "403" ] && [ "$(nreq)" = "$N1" ] && ok "«ospedale» fuori da un nome registrato: blocco come prima" || no "ospedale libero" "$(body)"
sql "UPDATE app.sites SET address='Viale Europa 3, Pavia' WHERE id='$SS'" >/dev/null
# dettatura con l'AI (audio al fornitore prima di ogni filtro): con un fornitore esterno rifiutata per l'intervento da
# testo e per la nota strutturata; il «Diario vocale» di sempre resta con la regola di prima
tcode(){ curl -s -o "$J/body" -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: audio/webm' --data-binary 'AUDIO-DI-PROVA' -X POST "$BASE/api/diary/transcribe$2"; }
N1=$(nreq); U1=$(USAGE)
[ "$(tcode A '?context=intervento')" = "403" ] && grep -q "server AI interno" "$J/body" && grep -q "audio" "$J/body" && [ "$(nreq)" = "$N1" ] && [ "$(USAGE)" = "$U1" ] && ok "dettatura con l'AI per «Intervento da testo o email», fornitore esterno: 403 con il motivo, nessun audio al fornitore, nessun consumo" || no "dettatura intervento esterna" "$(body)"
[ "$(tcode W '?context=nota_campo')" = "403" ] && grep -q "art. 9" "$J/body" && [ "$(nreq)" = "$N1" ] && ok "dettatura con l'AI per nota strutturata o mancato infortunio, fornitore esterno: 403 art. 9" || no "dettatura nota esterna" "$(body)"
[ "$(tcode A '?context=altro')" = "400" ] && ok "dettatura con un contesto sconosciuto: 400 (mai trattata come diario)" || no "contesto sconosciuto" "$(body)"
[ "$(tcode W '?context=intervento')" = "403" ] && grep -q "pianifica" "$J/body" && ok "lavoratore: dettatura per l'intervento da testo rifiutata (solo chi pianifica)" || no "dettatura intervento lavoratore" "$(body)"
C=$(tcode W ''); ! grep -q "server AI interno" "$J/body" && ok "«Diario vocale» di sempre (nessun contesto): nessun rifiuto art. 9 (risposta $C con la regola di prima)" || no "diario vocale rotto" "$(body)"
conn "$TID" true; reply '{"titolo":"Recinzione","cliente":null}'
[ "$(code A POST /api/orders/ai-draft "$JH")" = "200" ] && grep -q "infortunato" <<<"$(last)" && ok "server interno: lo stesso testo parte (consentito)" || no "art. 9 in sede" "$(body)"
C=$(tcode A '?context=intervento'); ! grep -q "server AI interno" "$J/body" && ok "server interno: la dettatura per l'intervento da testo non ha il rifiuto art. 9 (risposta $C)" || no "dettatura in sede" "$(body)"
conn "$TID" false
mode empty; [ "$(code A POST /api/orders/ai-draft '{"text":"potatura siepe"}')" = "502" ] && grep -q "vuota" "$J/body" && ok "risposta vuota: 502 in parole" || no "vuota" "$(body)"
mode trunc; [ "$(code A POST /api/orders/ai-draft '{"text":"potatura siepe"}')" = "502" ] && grep -q "interrotta" "$J/body" && ok "risposta troncata: 502 in parole" || no "troncata" "$(body)"
mode normal; reply "Certo, ecco cosa farei: potare la siepe."
[ "$(code A POST /api/orders/ai-draft '{"text":"potatura siepe"}')" = "502" ] && grep -q "leggibile" "$J/body" && ok "risposta senza campi: 502 «proposta non leggibile»" || no "non json" "$(body)"
reply '{"descrizione":"senza titolo"}'
[ "$(code A POST /api/orders/ai-draft '{"text":"potatura siepe"}')" = "502" ] && grep -q "titolo" "$J/body" && ok "proposta senza titolo: 502" || no "senza titolo" "$(body)"
pset ai.attesa_pulsante_s 10; mode slow; reply '{"titolo":"Lento"}'
T0=$(date +%s); C=$(code A POST /api/orders/ai-draft '{"text":"potatura siepe"}'); T1=$(date +%s); mode normal; pset ai.attesa_pulsante_s null
[ "$C" = "502" ] && [ $((T1-T0)) -le 14 ] && grep -q "10 secondi" "$J/body" && ok "fornitore lento: risposta in $((T1-T0)) s con il tempo massimo di 10 s in parole" || no "fornitore lento" "$C $((T1-T0))s $(body)"

echo "== Agente: create_work_order con cliente, sede e tipo dal codice =="
NP0=$(sql "SELECT count(*) FROM app.ai_agent_pending WHERE tenant_id='$TID'")
reply "{\"call\":\"create_work_order\",\"args\":{\"title\":\"Sfalcio prato\",\"client\":\"condominio le rose\",\"site\":\"magazzino nord\",\"activity_type\":\"sfalcio\",\"site_id\":\"$SS\",\"priority\":2}}"
X=$(call A POST /api/ai/agent '{"goal":"crea un intervento di sfalcio per il condominio le rose"}')
python - "$X" <<'PYC' && ok "agente: proposta in parole con i nomi dell'anagrafica, nessun id del modello" || no "proposta agente" "$(echo "$X" | head -c 500)"
import sys,json; d=json.loads(sys.argv[1]); p=d['pending'][0]
assert p['args']['client']=='Condominio Le Rose' and p['args']['site']=='Magazzino Nord' and p['args']['activity_type']=='Sfalcio prati' and 'site_id' not in p['args'], p
assert 'cliente: Condominio Le Rose' in p['summary'] and 'sede: Magazzino Nord' in p['summary'], p['summary']
PYC
PID=$(echo "$X" | py "d['pending'][0]['id']")
X=$(call A POST /api/ai/agent/confirm "{\"pending_id\":\"$PID\"}"); OG=$(echo "$X" | py "d['result']['order_id']")
[ "$(sql "SELECT client_id||'|'||site_id||'|'||activity_type_id||'|'||state FROM app.work_orders WHERE id='$OG'")" = "$CLR|$SN|$ATS|bozza" ] && ok "conferma: bozza con cliente, sede (Nord, non l'id Sud del modello) e tipo" || no "agente conferma" "$X"
reply '{"call":"create_work_order","args":{"title":"Lavoro","client":"Condominio"}}'
NP1=$(sql "SELECT count(*) FROM app.ai_agent_pending WHERE tenant_id='$TID'")
X=$(call A POST /api/ai/agent '{"goal":"crea un intervento per il condominio"}')
[ "$(sql "SELECT count(*) FROM app.ai_agent_pending WHERE tenant_id='$TID'")" = "$NP1" ] && grep -q "non è univoco" <<<"$(last)" && ok "nome ambiguo: nessuna proposta, al modello l'errore con le alternative" || no "agente ambiguo" "$(echo "$X" | head -c 300)"
reply '{"call":"create_work_order","args":{"title":"Lavoro","site":"Deposito Sud"}}'
X=$(call P POST /api/ai/agent '{"goal":"crea un intervento al deposito sud"}')
[ "$(sql "SELECT count(*) FROM app.ai_agent_pending WHERE tenant_id='$TID'")" = "$NP1" ] && ok "pianificatrice di Nord: sede Sud non trovata, nessuna proposta" || no "agente sede altrui" "$(echo "$X" | head -c 300)"

echo "== Nota di lavoro strutturata (app dell'operaio) =="
NOTE="Oggi ho potato 3 tigli in due ore e mezza. Il cestello ha oscillato vicino ai cavi, chiamare il capo al 333-1112223."
JN=$(python -c "import json,sys;print(json.dumps({'text':sys.argv[1]}))" "$NOTE")
N2=$(nreq)
[ "$(code W POST /api/my/field-note "$JN")" = "403" ] && grep -q "art. 9" "$J/body" && [ "$(nreq)" = "$N2" ] && ok "fornitore esterno: 403 con il motivo art. 9, nulla al fornitore" || no "art. 9 nota" "$(body)"
conn "$TID" true
[ "$(code W POST /api/my/field-note "$JN")" = "403" ] && grep -q "non attiva" "$J/body" && ok "in sede ma processo spento: 403" || no "nota spenta" "$(body)"
call A POST /api/ai/features '{"feature":"field_note","enabled":true,"privacy_ack":true}' >/dev/null
reply '{"diario":"Potati 3 tigli nel cortile.","minuti":150,"intervento":"I1","mancato_infortunio":"Il cestello ha oscillato vicino ai cavi elettrici."}'
ND1=$(NDI); WM0=$(sql "SELECT coalesce(work_minutes,0) FROM app.work_orders WHERE id='$OW'")
X=$(call W POST /api/my/field-note "$JN"); L=$(last)
python - "$X" "$OW" <<'PYC' && ok "proposte separate: diario, 150 minuti sull'intervento I1, mancato infortunio, con il fornitore" || no "proposte nota" "$(echo "$X" | head -c 500)"
import sys,json; d=json.loads(sys.argv[1]); p=d['proposals']
assert p['diario']['text']=='Potati 3 tigli nel cortile.' and p['diario']['from_ai'] and p['diario']['draft_id']
assert p['ore']['minutes']==150 and p['ore']['order_id']==sys.argv[2], p['ore']
assert p['mancato_infortunio']['text'].startswith('Il cestello') and p['mancato_infortunio']['draft_id']
assert d['provider_label'].startswith('server interno')
PYC
python - "$L" <<'PYC' && ok "al fornitore: nota senza telefono, interventi come I1/I2 (mai id)" || no "dati al fornitore nota" "$(echo "$L" | head -c 300)"
import sys,re; l=sys.argv[1]
assert '333-1112223' not in l and '1112223' not in l and 'I1' in l
assert not re.search(r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}', l.split('Interventi aperti')[1]), 'id'
PYC
[ "$(NDI)" = "$ND1" ] && [ "$(sql "SELECT coalesce(work_minutes,0) FROM app.work_orders WHERE id='$OW'")" = "$WM0" ] && ok "nessuna scrittura dalle proposte (diario e ore invariati)" || no "scrittura senza conferma nota" "-"
DD=$(echo "$X" | py "d['proposals']['diario']['draft_id']"); DN=$(echo "$X" | py "d['proposals']['mancato_infortunio']['draft_id']")
call W POST /api/diary "{\"body\":\"Potati 3 tigli nel cortile.\",\"work_order_id\":\"$OW\",\"kind\":\"nota\",\"ai_draft_id\":\"$DD\",\"idem_key\":\"d1-$R\"}" >/dev/null
[ "$(sql "SELECT kind||'|'||ai_provider||'|'||ai_edited FROM app.diary_entries WHERE tenant_id='$TID' AND idem_key='d1-$R'")" = "nota|server interno 127.0.0.1|false" ] && ok "conferma della voce di diario: marchio dell'AI, testo non cambiato" || no "diario confermato" "-"
I0=$(sql "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID'"); E0=$(sql "SELECT count(*) FROM app.events WHERE tenant_id='$TID'")
call W POST /api/diary "{\"body\":\"Il cestello ha oscillato vicino ai cavi elettrici del cortile.\",\"work_order_id\":\"$OW\",\"kind\":\"mancato_infortunio\",\"ai_draft_id\":\"$DN\",\"idem_key\":\"n1-$R\"}" >/dev/null
[ "$(sql "SELECT kind||'|'||ai_edited FROM app.diary_entries WHERE tenant_id='$TID' AND idem_key='n1-$R'")" = "mancato_infortunio|true" ] && ok "conferma del mancato infortunio corretto dall'operaio: marcato «modificato»" || no "mancato infortunio" "-"
[ "$(sql "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID'")" = "$I0" ] && [ "$(sql "SELECT count(*) FROM app.events WHERE tenant_id='$TID'")" = "$E0" ] && ok "un mancato infortunio NON è un allarme: nessun allarme né segnalazione creati" || no "mancato infortunio diventato allarme" "-"
[ "$(code W POST /api/diary "{\"body\":\"x\",\"kind\":\"mancato_infortunio\",\"ai_draft_id\":\"$DD\",\"idem_key\":\"n2-$R\"}")" = "400" ] && ok "impronta di un'altra sezione (diario usata per il mancato infortunio): 400" || no "sezione sbagliata" "$(body)"
[ "$(code W POST /api/orders/$OW/report '{"work_minutes":150}')" = "200" ] && [ "$(sql "SELECT work_minutes FROM app.work_orders WHERE id='$OW'")" = "150" ] && ok "conferma delle ore: 150 minuti sull'intervento (API del rapporto di sempre)" || no "ore" "$(body)"
[ "$(code W2 POST /api/my/field-note "{\"text\":\"nota\",\"work_order_id\":\"$OW\"}")" = "403" ] && ok "intervento di un altro operaio: 403" || no "intervento altrui nota" "$(body)"
[ "$(code W2 POST /api/diary "{\"body\":\"nota\",\"work_order_id\":\"$OW\",\"idem_key\":\"w2-$R\"}")" = "403" ] && ok "diario collegato a un intervento non visibile: 403 (prima accettato)" || no "diario intervento altrui" "$(body)"
# revisione del lotto 5: il rifiuto è un 4xx con il motivo in parole (l'app non lo tratta da «senza rete»); la stessa
# nota senza intervento si salva (ripiego dell'app, una volta sola)
C=$(code W2 POST /api/diary "{\"body\":\"Mancato infortunio da riprovare $R\",\"kind\":\"mancato_infortunio\",\"work_order_id\":\"$OW\",\"idem_key\":\"w2r-$R\"}")
grep -q "non autorizzato" "$J/body" && [ "$C" = "403" ] && [ "$(code W2 POST /api/diary "{\"body\":\"Mancato infortunio da riprovare $R\",\"kind\":\"mancato_infortunio\",\"idem_key\":\"w2r-$R-s\"}")" = "200" ] \
  && [ "$(sql "SELECT count(*) FROM app.diary_entries WHERE tenant_id='$TID' AND idem_key='w2r-$R-s' AND work_order_id IS NULL AND kind='mancato_infortunio'")" = "1" ] \
  && ok "intervento non visibile: 403 in parole, la stessa segnalazione senza intervento si salva (mancato infortunio non perso)" || no "ripiego senza intervento" "$C $(body)"
if command -v node >/dev/null 2>&1; then
  node "$(dirname "$0")/lib/worker-notes-check.js" "$(dirname "$0")/../console/static/worker/index.html" >/dev/null 2>"$J/node.err" \
    && ok "app dell'operaio: 403 sull'intervento = una riprova senza intervento; 400/403 = «non salvata» con il motivo (mai in coda per sempre); rete, 5xx e sessione scaduta = in coda" \
    || no "consegna delle note nell'app" "$(cat "$J/node.err")"
fi
# agente add_diary_entry: stessa regola della scheda di POST /api/diary
reply "{\"call\":\"add_diary_entry\",\"args\":{\"body\":\"Nota agente $R\",\"work_order_id\":\"$OW\"}}"
call W2 POST /api/ai/agent '{"goal":"scrivi una nota sull intervento"}' >/dev/null
[ "$(sql "SELECT count(*) FROM app.diary_entries WHERE tenant_id='$TID' AND body='Nota agente $R'")" = "0" ] && ok "agente (add_diary_entry) su un intervento non visibile all'operaio: nessuna nota scritta" || no "agente intervento altrui" "-"
call W POST /api/ai/agent '{"goal":"scrivi una nota sull intervento"}' >/dev/null
[ "$(sql "SELECT count(*) FROM app.diary_entries d JOIN app.tenants t ON t.id=d.tenant_id WHERE d.tenant_id='$TID' AND d.body='Nota agente $R' AND d.work_order_id='$OW' AND d.diary_date=(d.created_at AT TIME ZONE COALESCE(t.timezone,'Europe/Rome'))::date")" = "1" ] && ok "agente sull'intervento assegnato: nota scritta, giorno nel fuso dell'azienda" || no "agente intervento proprio" "-"
# ore dalla nota: minuti da aggiungere sommati dal database (prima il totale calcolato nell'app sovrascriveva)
WM1=$(sql "SELECT coalesce(work_minutes,0) FROM app.work_orders WHERE id='$OW'")
call W POST "/api/orders/$OW/report" '{"add_work_minutes":30}' > "$J/h1" & H1=$!
call A POST "/api/orders/$OW/report" '{"add_work_minutes":20}' > "$J/h2" & H2=$!
wait $H1 $H2
[ "$(sql "SELECT work_minutes FROM app.work_orders WHERE id='$OW'")" = "$((WM1+50))" ] && grep -q '"work_minutes"' "$J/h1" && ok "ore di due persone salvate insieme (30 + 20 minuti): si sommano, nessun minuto perso" || no "ore sovrascritte" "$(cat "$J/h1") $(cat "$J/h2")"
[ "$(code W POST /api/orders/$OW/report '{"add_work_minutes":30,"work_minutes":10}')" = "400" ] && ok "totale e minuti da aggiungere insieme: 400" || no "ore ambigue" "$(body)"
[ "$(code W POST /api/orders/$OW/report '{"add_work_minutes":2000}')" = "400" ] && ok "minuti da aggiungere oltre 16 ore: 400" || no "ore non plausibili" "$(body)"
# giorno del diario dall'orologio di dominio nel fuso dell'azienda (prima CURRENT_DATE del database): due fusi a 25 ore
# di distanza danno sempre due giorni diversi
TZ0=$(sql "SELECT coalesce(timezone,'') FROM app.tenants WHERE id='$TID'")
sql "UPDATE app.tenants SET timezone='Pacific/Kiritimati' WHERE id='$TID'" >/dev/null
call W POST /api/diary "{\"body\":\"Nota fuso est $R\",\"idem_key\":\"tz1-$R\"}" >/dev/null
sql "UPDATE app.tenants SET timezone='Pacific/Pago_Pago' WHERE id='$TID'" >/dev/null
call W POST /api/diary "{\"body\":\"Nota fuso ovest $R\",\"idem_key\":\"tz2-$R\"}" >/dev/null
sql "UPDATE app.tenants SET timezone=NULLIF('$TZ0','') WHERE id='$TID'" >/dev/null
dd(){ sql "SELECT diary_date::text||'|'||(created_at AT TIME ZONE '$2')::date::text FROM app.diary_entries WHERE tenant_id='$TID' AND idem_key='$1'"; }
E1=$(dd "tz1-$R" Pacific/Kiritimati); E2=$(dd "tz2-$R" Pacific/Pago_Pago)
[ -n "$E1" ] && [ "${E1%%|*}" = "${E1##*|}" ] && [ "${E2%%|*}" = "${E2##*|}" ] && [ "${E1%%|*}" != "${E2%%|*}" ] && ok "giorno del diario = giorno dell'orologio di dominio nel fuso dell'azienda ($E1 / $E2)" || no "giorno del diario" "$E1 / $E2"
[ "$(code W POST /api/diary "{\"body\":\"x\",\"kind\":\"allarme\",\"idem_key\":\"k-$R\"}")" = "400" ] && ok "tipo di nota sconosciuto: 400" || no "kind" "$(body)"
reply '{"diario":null,"minuti":45,"intervento":"I9","mancato_infortunio":null}'
X=$(call W POST /api/my/field-note '{"text":"tre quarti d ora di lavoro"}')
python - "$X" <<'PYC' && ok "riferimento inventato (I9): ore senza intervento (lo sceglie l'operaio); senza diario dell'AI resta la nota com'è" || no "riferimento inventato" "$(echo "$X" | head -c 400)"
import sys,json; p=json.loads(sys.argv[1])['proposals']
assert p['ore']['order_id'] is None and p['ore']['minutes']==45 and p['diario']['from_ai'] is False and p['diario']['text']=='tre quarti d ora di lavoro' and p['mancato_infortunio'] is None, p
PYC
reply '{"diario":"x","minuti":5000}'
X=$(call W POST /api/my/field-note '{"text":"lavoro lunghissimo"}')
echo "$X" | python -c "import sys,json;d=json.load(sys.stdin);sys.exit(0 if d['proposals']['ore'] is None and d['notes'] else 1)" && ok "ore non plausibili: non proposte, con la nota in parole" || no "ore non plausibili" "$(echo "$X" | head -c 300)"
mode empty; [ "$(code W POST /api/my/field-note '{"text":"nota"}')" = "502" ] && ok "risposta vuota: 502" || no "vuota nota" "$(body)"
mode normal; reply "Va bene."; [ "$(code W POST /api/my/field-note '{"text":"nota"}')" = "502" ] && grep -q "leggibili" "$J/body" && ok "risposta senza campi: 502 in parole" || no "non json nota" "$(body)"

echo "== Mancati infortuni in console =="
call W POST /api/diary "{\"body\":\"Tombino aperto vicino all'ingresso\",\"work_order_id\":\"$OS\",\"kind\":\"mancato_infortunio\",\"idem_key\":\"n3-$R\"}" >/dev/null
call W POST /api/diary "{\"body\":\"Scala appoggiata male nel deposito\",\"kind\":\"mancato_infortunio\",\"idem_key\":\"n4-$R\"}" >/dev/null
X=$(call A GET /api/near-misses); Y=$(call O GET /api/near-misses)
python - "$X" "$Y" <<'PYC' && ok "amministratore: 4 mancati infortuni; operatore di Nord: Nord e i due senza intervento, mai Sud" || no "elenco mancati infortuni" "$(echo "$Y" | head -c 400)"
import sys,json; a=json.loads(sys.argv[1])['items']; o=json.loads(sys.argv[2])['items']
assert len(a)==4, len(a)  # revisione: anche la segnalazione salvata senza intervento
b={x['body'] for x in o}
assert len(o)==3 and 'Tombino aperto vicino all\'ingresso' not in b and 'Scala appoggiata male nel deposito' in b, b
n=[x for x in a if x['ai_provider']][0]; assert n['author']=='Mario Bianchi' and n['order_title']=='Potatura tigli cortile' and n['site']=='Magazzino Nord' and n['ai_edited'] is True
PYC
[ "$(code W GET /api/near-misses)" = "403" ] && ok "lavoratore: 403 (serve vedere gli allarmi o tutti gli interventi)" || no "lavoratore legge" "$(body)"
X=$(call A GET /api/diary); Y=$(call O GET /api/diary)
python - "$X" "$Y" <<'PYC' && ok "diario di tutti (GET /api/diary): l'operatore di Nord vede Nord e le voci senza intervento, mai quelle di Sud; l'amministratore tutte" || no "diario oltre le sedi" "$(echo "$Y" | head -c 400)"
import sys,json; a={x['body'] for x in json.loads(sys.argv[1])}; o={x['body'] for x in json.loads(sys.argv[2])}
t="Tombino aperto vicino all'ingresso"
assert t in a and t not in o, o
assert 'Scala appoggiata male nel deposito' in o and 'Potati 3 tigli nel cortile.' in o, o
PYC
SL=$SLUG2 login B "a@$SLUG2.test" DirectPass9 "$SLUG2"
[ "$(SL=$SLUG2 call B GET /api/near-misses | py "len(d['items'])")" = "0" ] && ok "altra azienda: nessun mancato infortunio di A" || no "isolamento mancati infortuni" "-"
X=$(call A GET "/api/gdpr/export/$W")
echo "$X" | grep -q "mancato infortunio (segnalazione di pericolo)" && ok "export GDPR dell'operaio: voci con il tipo e la provenienza dell'AI" || no "export GDPR" "$(echo "$X" | head -c 200)"

echo "== Brief dell'intervento per l'operaio =="
reply "Obiettivo: potare i tigli. Passi: delimitare l'area."
X=$(call W GET "/api/orders/$OW/ai-assist"); L=$(last)
python - "$X" "$L" <<'PYC' && ok "operaio assegnato: brief in sede con cliente, tipo e checklist; mai codice del cancello né telefono; mancato infortunio incluso (server interno)" || no "brief operaio" "$(echo "$X" | head -c 300) | $(echo "$L" | head -c 300)"
import sys,json; d=json.loads(sys.argv[1]); l=sys.argv[2]
assert d['brief'].startswith('Obiettivo') and d['note'] is None
assert 'Condominio Le Rose' in l and 'Potatura' in l and 'Delimitare' in l and 'cestello' in l
assert '4321' not in l and '333-1234567' not in l and '1234567' not in l
PYC
conn "$TID" false
X=$(call W GET "/api/orders/$OW/ai-assist"); L=$(last)
python - "$X" "$L" <<'PYC' && ok "fornitore esterno: mancati infortuni non mandati, con la nota in parole" || no "brief esterno" "$(echo "$X" | head -c 300)"
import sys,json; d=json.loads(sys.argv[1]); l=sys.argv[2]
assert 'cestello' not in l and 'Potati 3 tigli' in l and d['note'] and 'mancato infortunio' in d['note']
PYC
[ "$(code W2 GET "/api/orders/$OW/ai-assist")" = "403" ] && ok "operaio non assegnato: 403 (regola della scheda)" || no "brief altrui" "$(body)"
SL=$SLUG2 call B POST /api/ai/features '{"feature":"interventi_assist","enabled":true,"privacy_ack":true}' >/dev/null
C=$(SL=$SLUG2 code B GET "/api/orders/$OW/ai-assist"); [ "$C" = "404" ] || [ "$C" = "403" ] && ok "altra azienda: intervento di A non leggibile ($C)" || no "brief altra azienda" "$C"
mode empty; [ "$(code W GET "/api/orders/$OW/ai-assist")" = "502" ] && ok "brief con risposta vuota: 502" || no "brief vuoto" "$(body)"; mode normal

echo "== Altra azienda =="
SL=$SLUG2 call B POST /api/settings/params '{"key":"ai.richieste_utente_minuto","value":120}' >/dev/null
SL=$SLUG2 call B POST /api/ai/features '{"feature":"order_from_text","enabled":true,"privacy_ack":true}' >/dev/null
reply '{"titolo":"Prova","cliente":"Condominio Le Rose","sede":"Magazzino Nord"}'
X=$(SL=$SLUG2 call B POST /api/orders/ai-draft '{"text":"richiesta per il condominio le rose"}'); L=$(last)
python - "$X" "$L" <<'PYC' && ok "azienda B: nessun cliente né sede di A abbinati, al fornitore nessun tipo di attività di A" || no "isolamento P1-4" "$(echo "$X" | head -c 300)"
import sys,json; p=json.loads(sys.argv[1])['proposal']; l=sys.argv[2]
assert p['client']['id'] is None and p['site']['id'] is None and 'Potatura' not in l
PYC
[ "$(SL=$SLUG2 code B POST /api/orders "{\"title\":\"x\",\"ai_draft_id\":\"$DRAFT\"}")" = "400" ] && ok "azienda B: proposta di A non utilizzabile (400)" || no "bozza di A in B" "$(body)"

echo "== Salva-vita =="
[ "$(fp)" = "$FP0" ] && ok "allarmi, cronologia, segnalazioni, catene e reperibilità invariati" || no "prima/dopo" "$(fp) != $FP0"

echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ]
