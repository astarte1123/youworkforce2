#!/usr/bin/env bash
# Lotto 2 AI «Centrale» (P1-1 + P1-3, 01/12/2026). Con un FINTO fornitore OpenAI-compatibile locale che
# registra ogni richiesta (nessuna chiamata a fornitori reali, nessun dato reale fuori):
#  - contesto arricchito di un allarme: etichette, ora locale dell'azienda, niente email, niente coordinate,
#    lavoratore per nome, dispositivo con batteria, posizione in parole, reperibili per nome, passo della
#    catena di avviso, allarmi precedenti (senza quelli sanitari con un fornitore esterno)
#  - «Suggerimento di smistamento» a richiesta: passi numerati con fonti che puntano a id veri del DB;
#    riferimenti inventati scartati; risposta vuota, troncata o senza elenco = errore in parole
#  - «Aggiungi come nota»: nota scritta dalla persona con il marchio dell'AI e il fornitore
#  - l'AI non cambia mai stato degli allarmi, catena di avviso né reperibilità (prima/dopo)
#  - art. 9: con fornitore esterno smistamento e bozza delle consegne spenti con il motivo, sintesi di un uomo
#    a terra rifiutata, nulla al fornitore; con server interno consentiti
#  - passaggio di consegne: conteggi uguali al DB, sedi di chi chiede, bozza dell'AI con riferimenti agli
#    allarmi, salvataggio e lettura del record (sedi, altra azienda, RLS)
#  - fornitore lento: elenco, cronologia e presa in carico rispondono subito mentre l'AI sta lavorando
#  - revisione: marchio dell'AI solo con l'impronta registrata (falso, di un'altra persona, non dichiarato,
#    modificato); più di 50 allarmi aperti: il SOS nuovo e tutti i salva-vita in elenco, fatti dell'AI e
#    consegne salvate; sedi applicate prima del limite e conteggi veri; STOP secondo la definizione del
#    codice; periodo che finisce adesso; smistamento su un allarme di un'altra azienda (404); consegne salvate
#    senza email né nomi, export GDPR solo delle voci della persona, anonimizzazione
# Due aziende usa-e-getta (eliminate alla fine). Nessuna modifica ad acme.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
MPORT="${MPORT:-9093}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" 2>&1 | head -1 | tr -d '\r'; }
J=$(mktemp -d)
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
        if mode=='empty': return self.msg("", "stop")
        if mode=='trunc': return self.msg("1. Chiama il lavora", "length")
        if mode=='nolist': return self.msg("Non saprei cosa suggerire.", "stop")
        user=' '.join((m.get('content') or '') for m in json.loads(raw)['messages'])
        refs=re.findall(r'"rif":"([A-Z][0-9]+)"', user)
        if 'SMISTAMENTO' in user:
            has=lambda r: r in refs
            lines=["1. Chiama il lavoratore Mario Bianchi [P1]",
                   "2. Se non risponde chiama la reperibile Rita Rossi [R1]"+(" [G1]" if has('G1') else ""),
                   "3. Controlla la batteria del badge, al 15% [D1] [T99]",
                   "4. Rileggi l'ultima voce della cronologia [T1]"]
            return self.msg("\n".join(lines), "stop")
        if 'BOZZA di passaggio' in user:
            a=[r for r in refs if r.startswith('A')]
            return self.msg("Allarmi aperti: "+" ".join("[%s]"%r for r in a[:3])+". Reperibile adesso: Rita Rossi.", "stop")
        return self.msg("Sintesi di prova.", "stop")
    def msg(self,c,fin):
        b=json.dumps({"choices":[{"message":{"role":"assistant","content":c},"finish_reason":fin}]}).encode()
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
# testo dei messaggi dell'ultima richiesta (JSON decodificato)
lastu(){ last | python -c "import sys,json;print(' '.join(m.get('content') or '' for m in json.load(sys.stdin)['messages']))"; }
# fatti (JSON) mandati nell'ultima richiesta: l'oggetto nel messaggio dell'utente
lastj(){ last | python -c "import sys,json;u=json.load(sys.stdin)['messages'][-1]['content'];print(u[u.index('{'):])"; }
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
# attesa dei pulsanti AI: il caso «fornitore lento» (risposta in 14 s) la vuole sopra i 14 s; la si fissa
# qui e si ripristina il valore di prima, invece di dipendere da cosa hanno lasciato altre suite
PKEYS="ai.attesa_pulsante_s"
SA GET /api/superadmin/params | python -c "
import sys,json
d={p['key']:p for p in json.load(sys.stdin)['params']}
for k in '$PKEYS'.split(): p=d.get(k); print(k, json.dumps(p['value'] if p and p.get('custom') else None))" > "$J/params.before"
pset(){ SA POST /api/superadmin/params "{\"key\":\"$1\",\"value\":$2}" >/dev/null; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="aic$R"; SLUG2="aicb$R"
TID=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG\",\"name\":\"Ai centrale $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"gps\",\"assistant\"]}" | py "d.get('id','')")
TID2=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG2\",\"name\":\"Ai centrale B $R\",\"admin_email\":\"a@$SLUG2.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"assistant\"]}" | py "d.get('id','')")
cleanup(){ kill $MOCK 2>/dev/null
  while read -r k v; do [ -n "$k" ] && pset "$k" "$v"; done < "$J/params.before"
  [ -n "${OPT:-}" ] && docker exec -i ywdb psql -U postgres -d youworkforce -tAc "DELETE FROM app.contact_optout WHERE value='$OPT'" >/dev/null 2>&1
  for x in "$TID:$SLUG" "$TID2:$SLUG2"; do t=${x%%:*}; s=${x#*:}; [ -n "$t" ] && curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$t" -d "{\"slug\":\"$s\"}"; done
  rm -rf "$J"; }
trap cleanup EXIT; trap 'exit 1' INT TERM
[ -n "$TID" ] && [ -n "$TID2" ] || { echo "FAIL crea tenant"; exit 1; }
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"api_key\":\"sk-mock\",\"chat_path\":\"/v1/chat/completions\"}" >/dev/null
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: ${4:-$SLUG}" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
# tempo (secondi) e codice di una richiesta
timed(){ curl -s -o /dev/null -w "%{http_code} %{time_total}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
login A "a@$SLUG.test" DirectPass9
call A POST /api/settings/params '{"key":"ai.richieste_utente_minuto","value":120}' >/dev/null
call A POST /api/ai/features '{"feature":"incident_summary","enabled":true,"privacy_ack":true}' >/dev/null
mk(){ call A POST /api/users "{\"email\":\"$1\",\"role\":\"$2\",\"password\":\"WorkPass9x\"}" | py "d.get('id','')"; }
W=$(mk "mario.bianchi@$SLUG.test" lavoratore); G=$(mk "giulia_verdi@$SLUG.test" lavoratore); RP=$(mk "rita.rossi@$SLUG.test" reperibile)
OP=$(mk "op@$SLUG.test" operatore); OP2=$(mk "op2@$SLUG.test" operatore)
sql "UPDATE app.users SET full_name='Mario Bianchi' WHERE id='$W'" >/dev/null
sql "UPDATE app.users SET full_name='Giulia Verdi' WHERE id='$G'" >/dev/null
sql "UPDATE app.users SET full_name='Rita Rossi', phone='+393330000$((R % 1000))', phone_opt_out_at=now() WHERE id='$RP'" >/dev/null
sql "UPDATE app.users SET full_name='Ugo Operatore' WHERE id='$OP'" >/dev/null
login O "op@$SLUG.test" WorkPass9x; login O2 "op2@$SLUG.test" WorkPass9x; login L "mario.bianchi@$SLUG.test" WorkPass9x
SN=$(call A POST /api/sites '{"name":"Magazzino Nord"}' | py "d['id']"); SS=$(call A POST /api/sites '{"name":"Deposito Sud"}' | py "d['id']")
call A POST "/api/users/$OP/sites" "{\"site_ids\":[\"$SN\"]}" >/dev/null
call A POST "/api/users/$OP2/sites" "{\"site_ids\":[\"$SS\"]}" >/dev/null
call A POST "/api/users/$G/sites" "{\"site_ids\":[\"$SN\"]}" >/dev/null
sql "UPDATE app.tenants SET timezone='Asia/Tokyo' WHERE id='$TID'" >/dev/null
# catena di avviso in manutenzione: il motore non tocca gli allarmi non salva-vita (prima/dopo stabile)
sql "INSERT INTO app.tenant_oncall_cfg(tenant_id,maintenance_until) VALUES('$TID',now()+interval '1 day') ON CONFLICT (tenant_id) DO UPDATE SET maintenance_until=EXCLUDED.maintenance_until" >/dev/null
GR=$(sql "INSERT INTO app.alarm_groups(tenant_id,name,playbook) VALUES('$TID','Squadra Nord','Se il lavoratore non risponde entro 5 minuti chiamare il 112.') RETURNING id")
sql "INSERT INTO app.alarm_group_members(tenant_id,group_id,user_id,position) VALUES('$TID','$GR','$RP',1)" >/dev/null
sql "INSERT INTO app.alarm_routing(tenant_id,etype,group_id) VALUES('$TID','geofence_uscita','$GR')" >/dev/null
# numeri in STOP secondo la definizione del codice (persone nei gruppi di allarme): Rita (telefono in STOP),
# OP2 in un secondo gruppo con un recapito in app.contact_optout; Giulia ha il telefono in STOP ma non è in
# nessun gruppo (non conta)
GR2=$(sql "INSERT INTO app.alarm_groups(tenant_id,name) VALUES('$TID','Zona Sud') RETURNING id")
sql "INSERT INTO app.alarm_group_members(tenant_id,group_id,user_id,position) VALUES('$TID','$GR2','$OP2',1)" >/dev/null
OPT="+3988$R"
sql "INSERT INTO app.user_contact_methods(tenant_id,user_id,kind,value,label) VALUES('$TID','$OP2','sms','$OPT','lavoro')" >/dev/null
sql "INSERT INTO app.contact_optout(value,kind,reason) VALUES('$OPT','sms','prova e2e') ON CONFLICT (value) DO NOTHING" >/dev/null
sql "UPDATE app.users SET phone='+3977$R', phone_opt_out_at=now() WHERE id='$G'" >/dev/null
sql "INSERT INTO app.shifts(tenant_id,user_id,state) VALUES('$TID','$G','in_corso')" >/dev/null
DV=$(sql "INSERT INTO app.devices(tenant_id,external_id,source,label,assigned_user,site_id,last_battery,last_seen_at) VALUES('$TID','bdg-$R','gps','Badge 12','$W','$SN',15,now()-interval '10 minutes') RETURNING id")
EV=$(sql "INSERT INTO app.events(tenant_id,source,source_event,idem_key,etype,origin_ts,correlation,device_id,site_id,lat,lon,accuracy_m) VALUES('$TID','gps','g-$R','g-$R','geofence_uscita','2026-11-30 10:00:00+00','aic-g-$R','$DV','$SN',45.46427,9.18951,8) RETURNING id")
# allarme principale: uscita dall'area sicura (non salva-vita, instradato al gruppo), aperto il 30/11 alle 10:00 UTC
I1=$(sql "INSERT INTO app.incidents(tenant_id,event_id,site_id,etype,state,priority,correlation,opened_at,worker_user_id) VALUES('$TID','$EV','$SN','geofence_uscita','aperto',2,'aic-g-$R','2026-11-30 10:00:00+00','$W') RETURNING id")
sql "INSERT INTO app.esc_alert_state(tenant_id,incident_id,step,step_fired_at,status) VALUES('$TID','$I1',1,'2026-11-30 10:05:00+00','unack')" >/dev/null
sql "INSERT INTO app.incident_timeline(tenant_id,incident_id,kind,detail,at) VALUES('$TID','$I1','notify_requested','{}','2026-11-30 10:00:01+00')" >/dev/null
sql "INSERT INTO app.incident_timeline(tenant_id,incident_id,kind,detail,at) VALUES('$TID','$I1','nota','{\"body\":\"chiamato op@$SLUG.test, nessuna risposta\",\"by\":\"op@$SLUG.test\"}','2026-11-30 10:03:00+00')" >/dev/null
# allarmi precedenti di Mario: un SOS (5 giorni fa) e un uomo a terra (2 giorni fa, art. 9)
sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at,closed_at,outcome,worker_user_id) VALUES('$TID','$SN','sos','chiuso',3,'aic-p1-$R',now()-interval '5 days',now()-interval '5 days','falso allarme','$W')" >/dev/null
sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at,closed_at,outcome,worker_user_id) VALUES('$TID','$SN','man_down','chiuso',3,'aic-p2-$R',now()-interval '2 days',now()-interval '2 days','caduta lieve','$W')" >/dev/null
IM=$(sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at,worker_user_id) VALUES('$TID','$SN','man_down','aperto',3,'aic-m-$R',now()-interval '20 minutes','$W') RETURNING id")
# e un «Sensore critico» nato dal battito (1 giorno fa): art. 9 dalla correlazione, regola applicata nel database
sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at,closed_at,worker_user_id) VALUES('$TID','$SN','sensore_critico','chiuso',2,'iot-$DV-heart_rate-sensore_critico',now()-interval '1 day',now()-interval '1 day','$W')" >/dev/null
I3=$(sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at) VALUES('$TID','$SN','geofence_uscita','aperto',2,'aic-3-$R',now()-interval '1 hour') RETURNING id")
ISS=$(sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at) VALUES('$TID','$SS','geofence_uscita','aperto',2,'aic-s-$R',now()-interval '3 hours') RETURNING id")

echo "== Contesto arricchito (Sintesi AI, fornitore esterno) =="
N0=$(nreq); X=$(call A GET "/api/incidents/$I1/ai-summary"); U=$(lastu); FJ=$(lastj)
[ "$(nreq)" -gt "$N0" ] && echo "$X" | py "d['summary']=='Sintesi di prova.' and d['provider_label']=='OpenAI' and d['period']['history_days']==30" | grep -q True \
  && ok "sintesi arricchita: risposta con fornitore e periodo coperto" || no "sintesi" "$(echo "$X" | head -c 300)"
echo "$U" | grep -q '"tipo_allarme":"Uscita da area sicura\|"tipo_allarme":"Uscita' && echo "$U" | grep -q '"stato":"Aperto"' && echo "$U" | grep -q '"priorita":"media"' \
  && ! echo "$U" | grep -q '"geofence_uscita"\|"aperto"\|"nota"' && ok "etichette in parole (tipo, stato, priorità, cronologia), mai codici" || no "etichette" "$(echo "$U" | grep -o '"tipo_allarme":"[^"]*"\|"stato":"[^"]*"\|"priorita":"[^"]*"\|"geofence_uscita"\|"aperto"\|"nota"' | sort | uniq -c | tr '\n' ' ')"
echo "$U" | grep -q "30/11/2026 19:00" && echo "$U" | grep -q "Asia/Tokyo" && ! echo "$U" | grep -q "2026-11-30T10" \
  && ok "orari nell'ora locale dell'azienda (10:00 UTC = 19:00 a Tokyo)" || no "fuso" "$(echo "$U" | grep -o '30/11[^"]*' | head -3)"
! grep -q "@$SLUG.test" "$J/req.log" && echo "$U" | grep -q "Ugo Operatore" && echo "$U" | grep -q '"nome":"Mario Bianchi"' \
  && ok "niente email al fornitore: lavoratore e autore della nota per nome" || no "email" "$(grep -o "[a-z._]*@$SLUG.test" "$J/req.log" | head -3)"
! grep -q "45\.46\|9\.189\|45,46" "$J/req.log" && echo "$U" | grep -q "precisione di circa 8 metri" \
  && ok "posizione in parole (esterno, precisione), mai le coordinate" || no "coordinate" "$(echo "$U" | grep -o '"posizione":"[^"]*"')"
echo "$U" | grep -q '"batteria":"15%"' && echo "$U" | grep -q '"nome":"Badge 12"' && echo "$U" | grep -q "ultimo_contatto_da" \
  && ok "dispositivo con batteria e ultimo contatto" || no "dispositivo" "$(echo "$U" | grep -o '"dispositivo":{[^}]*}')"
echo "$U" | grep -q "in corso, passo 2" && echo "$U" | grep -q '"gruppo":"Squadra Nord"' && echo "$U" | grep -q "chiamare il 112" \
  && ok "catena di avviso (passo 2, gruppo) e indicazioni del gruppo" || no "catena" "$(echo "$U" | grep -o '"catena_di_avviso":{[^}]*}')"
echo "$FJ" | py "d['reperibili_adesso'][0]=={'rif':'R1','nome':'Rita Rossi','gruppo':'Squadra Nord'} and d['colleghi_in_servizio_nella_sede']==[{'rif':'P2','nome':'Giulia Verdi'}]" | grep -q True \
  && ok "reperibili adesso e colleghi in servizio nella sede, per nome" || no "reperibili" "$(echo "$U" | grep -o '"reperibili_adesso":[^]]*]')"
echo "$FJ" | py "d['allarmi_precedenti']['periodo']=='ultimi 30 giorni' and d['allarmi_precedenti']['quanti']==1 and d['allarmi_precedenti']['per_tipo'][0]['tipo_allarme']=='SOS / richiesta soccorso' and 'art. 9' in d['allarmi_precedenti']['avvertenza']" | grep -q True && ! echo "$U" | grep -q "Uomo a terra\|caduta lieve" \
  && ok "allarmi precedenti (30 giorni): l'uomo a terra escluso con fornitore esterno (art. 9)" || no "precedenti" "$(echo "$U" | grep -o '"allarmi_precedenti":{.*' | head -c 300)"

echo "== Art. 9 con fornitore esterno =="
FE=$(call A GET /api/ai/features)
echo "$FE" | py "'handover_summary' in d['features'] and 'handover_summary' in d['personal'] and 'art. 9' in d['unsupported'].get('handover_summary','') and 'art. 9' in d['unsupported'].get('dispatch_hint','')" | grep -q True \
  && ok "smistamento e bozza delle consegne dichiarati, spenti con il motivo art. 9" || no "features" "$(echo "$FE" | head -c 300)"
[ "$(code A POST /api/ai/features '{"feature":"dispatch_hint","enabled":true,"privacy_ack":true}')" = "400" ] && [ "$(code A POST /api/ai/features '{"feature":"handover_summary","enabled":true,"privacy_ack":true}')" = "400" ] \
  && ok "con fornitore esterno non si accendono (400)" || no "accensione esterna" "-"
N0=$(nreq); C=$(code A POST "/api/incidents/$I1/ai-triage"); X=$(call A POST "/api/incidents/$I1/ai-triage")
[ "$C" = "403" ] && echo "$X" | grep -q "art. 9" && [ "$(nreq)" = "$N0" ] && ok "smistamento rifiutato con il motivo, nulla al fornitore" || no "triage esterno" "$C $X"
N0=$(nreq); C=$(code A GET "/api/incidents/$IM/ai-summary"); X=$(call A GET "/api/incidents/$IM/ai-summary")
[ "$C" = "403" ] && echo "$X" | grep -q "Uomo a terra" && [ "$(nreq)" = "$N0" ] && ok "sintesi di un uomo a terra rifiutata, nulla al fornitore" || no "art9 sintesi" "$C"
N0=$(nreq); C=$(code A POST /api/centrale/handover/ai '{"hours":8}')
[ "$C" = "403" ] && [ "$(nreq)" = "$N0" ] && ok "bozza delle consegne rifiutata con fornitore esterno, nulla al fornitore" || no "art9 consegne" "$C"
[ "$(code A GET '/api/centrale/handover?hours=8')" = "200" ] && ok "i conteggi delle consegne restano disponibili senza AI" || no "consegne senza AI" "-"

echo "== Server AI interno: smistamento a richiesta, fonti vere =="
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"chat_path\":\"/v1/chat/completions\",\"onprem\":true}" >/dev/null
for f in incident_summary dispatch_hint handover_summary; do call A POST /api/ai/features "{\"feature\":\"$f\",\"enabled\":true,\"privacy_ack\":true}" >/dev/null; done
FE=$(call A GET /api/ai/features)
echo "$FE" | py "d['features']['dispatch_hint'] is True and d['features']['handover_summary'] is True" | grep -q True && ok "in sede: smistamento e bozza accesi dall'amministratore" || no "accensione in sede" "$(echo "$FE" | py "d['features']")"
snap(){ sql "SELECT md5(coalesce((SELECT string_agg(id||state||version||coalesce(assigned_user::text,'')||coalesce(outcome,'')||coalesce(closed_at::text,''),',' ORDER BY id) FROM app.incidents WHERE tenant_id='$TID'),'')
  || coalesce((SELECT string_agg(incident_id||status||step||step_fired_at::text||repeat_count,',' ORDER BY incident_id) FROM app.esc_alert_state WHERE tenant_id='$TID' AND incident_id IN ('$I1','$I3','$ISS')),'')
  || coalesce((SELECT string_agg(group_id||user_id||position,',' ORDER BY group_id,user_id) FROM app.alarm_group_members WHERE tenant_id='$TID'),'')
  || coalesce((SELECT string_agg(etype||group_id,',' ORDER BY etype) FROM app.alarm_routing WHERE tenant_id='$TID'),'')
  || (SELECT count(*)::text FROM app.esc_overrides WHERE tenant_id='$TID')
  || (SELECT count(*)::text FROM app.incident_timeline WHERE tenant_id='$TID' AND kind IN ('human_ack','transition','assegnazione','esc_ack_inbound')))"; }
BEFORE=$(snap)
X=$(call O POST "/api/incidents/$I1/ai-triage"); U=$(lastu)
echo "$X" | py "len(d['steps'])==4 and d['steps'][0]['refs']==['P1'] and d['dropped_refs']==1 and d['provider_label']=='server interno 127.0.0.1' and d['period']['history_days']==30" | grep -q True \
  && ok "smistamento: 4 passi numerati, riferimento inventato [T99] scartato" || no "triage" "$(echo "$X" | head -c 400)"
echo "$U" | grep -q "SUGGERIMENTO DI SMISTAMENTO" && echo "$U" | grep -q '"rif":"T1"' && echo "$U" | grep -q '"rif":"G1"' && ! grep -q "@$SLUG.test" "$J/req.log" \
  && ok "al fornitore i dati con i riferimenti, niente email" || no "triage richiesta" "$(echo "$U" | head -c 300)"
echo "$X" > "$J/triage.json"
CHK=$(python - "$J/triage.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1],encoding='utf-8')); src={s['ref']:s for s in d['sources']}
cited=[r for st in d['steps'] for r in st['refs']]
print(' '.join(f"{r}:{src[r]['kind']}:{src[r]['id']}" for r in cited if r in src) + (' MANCA' if any(r not in src for r in cited) else ''))
PY
)
real=1; for c in $CHK; do r=${c%%:*}; rest=${c#*:}; k=${rest%%:*}; id=${rest#*:}
  case $k in timeline) t=incident_timeline;; device) t=devices;; person|oncall) t=users;; group) t=alarm_groups;; incident) t=incidents;; *) t=x;; esac
  [ "$(sql "SELECT count(*) FROM app.$t WHERE id='$id' AND tenant_id='$TID'")" = "1" ] || { real=0; echo "  fonte $r non trovata nel DB ($k $id)"; }; done
echo "$CHK" | grep -q "P1:person:$W" && echo "$CHK" | grep -q "R1:oncall:$RP" && echo "$CHK" | grep -q "D1:device:$DV" && echo "$CHK" | grep -q "G1:group:$GR" && echo "$CHK" | grep -q "T1:timeline:" && ! echo "$CHK" | grep -q MANCA && [ $real = 1 ] \
  && ok "ogni fonte citata punta a un id vero (lavoratore, reperibile, dispositivo, gruppo, voce di cronologia)" || no "fonti" "$CHK"
TL1=$(call O GET "/api/incidents/$I1/timeline" | py "d[0]['id']")
echo "$CHK" | grep -q "T1:timeline:$TL1" && ok "la cronologia della scheda ha gli stessi id delle fonti (clic sulla voce)" || no "id cronologia" "$TL1"
C=$(code A POST "/api/incidents/$IM/ai-triage"); [ "$C" = "200" ] && ok "in sede: smistamento anche per un uomo a terra" || no "art9 in sede" "$C"
call A GET "/api/incidents/$IM/ai-summary" | py "bool(d['summary'])" | grep -q True && ok "in sede: sintesi dell'uomo a terra" || no "sintesi art9 in sede" "-"
X=$(call A GET "/api/incidents/$I1/ai-summary"); FJ=$(lastj)
echo "$FJ" | py "d['allarmi_precedenti']['quanti']==4 and any(x['tipo_allarme'].startswith('Uomo a terra') and x['quanti']==2 for x in d['allarmi_precedenti']['per_tipo']) and any(x['tipo_allarme']=='Sensore critico' for x in d['allarmi_precedenti']['per_tipo'])" | grep -q True && ok "in sede: gli allarmi precedenti comprendono l'uomo a terra e il sensore sul battito" || no "precedenti in sede" "$(echo "$U" | grep -o '"allarmi_precedenti":{.*' | head -c 200)"
call A POST /api/centrale/handover/ai '{"hours":8}' >/dev/null
AFTER=$(snap)
[ -n "$BEFORE" ] && [ "$BEFORE" = "$AFTER" ] && ok "l'AI non cambia allarmi, catena di avviso, reperibilità né prese in carico (prima = dopo)" || no "stato invariato" "$BEFORE != $AFTER"
sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action IN ('incident_ack','incident_close','ack_incident','close_incident','assign_incident','set_oncall')" | grep -qx 0 \
  && ok "nessuna azione su allarmi o reperibilità nel registro" || no "registro" "-"

echo "== Permessi e sedi dello smistamento =="
[ "$(code L POST "/api/incidents/$I1/ai-triage")" = "403" ] && ok "un lavoratore non chiede lo smistamento (403)" || no "lavoratore triage" "-"
[ "$(code O2 POST "/api/incidents/$I1/ai-triage")" = "403" ] && ok "operatore di un'altra sede: 403" || no "sede triage" "-"

echo "== «Aggiungi come nota» =="
# il testo della nota lo compone il core (note_text) e ne registra l'impronta (draft_id)
NT=$(py "json.dumps(d['note_text'])" < "$J/triage.json"); DR=$(py "d['draft_id']" < "$J/triage.json")
[ "$(sql "SELECT count(*) FROM app.ai_drafts WHERE id='$DR' AND tenant_id='$TID' AND user_id='$OP' AND kind='smistamento' AND incident_id='$I1'")" = "1" ] \
  && py "d['note_text'].startswith('1. Chiama il lavoratore Mario Bianchi (fonti: Mario Bianchi)')" < "$J/triage.json" | grep -q True \
  && ok "impronta del suggerimento registrata (persona, allarme) e testo della nota composto dal core con le fonti" || no "bozza smistamento" "$DR $(head -c 200 "$J/triage.json")"
C=$(code O POST "/api/incidents/$I1/note" "{\"body\":$NT,\"ai\":\"smistamento\",\"ai_draft\":\"$DR\"}")
NOTE=$(sql "SELECT detail::text FROM app.incident_timeline WHERE tenant_id='$TID' AND incident_id='$I1' AND kind='nota' AND detail ? 'ai' ORDER BY at DESC LIMIT 1")
[ "$C" = "200" ] && echo "$NOTE" | py "d['by']=='op@$SLUG.test' and d['ai']['kind']=='smistamento' and d['ai']['provider']=='server interno 127.0.0.1' and d['ai']['edited'] is False and d['body'].startswith('[Suggerimento di smistamento · testo generato dall') and 'Mario Bianchi' in d['body']" | grep -q True \
  && ok "nota scritta dall'operatore, marcata come testo dell'AI con il fornitore" || no "nota AI" "$C $NOTE"
[ "$(code O POST "/api/incidents/$I1/note" '{"body":"x","ai":"chiudi"}')" = "400" ] && ok "tipo di testo AI sconosciuto: 400" || no "nota tipo" "-"
# provenienza: senza impronta valida niente marchio dell'AI
X=$(call O POST "/api/incidents/$I1/note" '{"body":"Testo inventato spacciato per AI","ai":"smistamento"}')
C2=$(code O POST "/api/incidents/$I1/note" '{"body":"Testo inventato spacciato per AI","ai":"smistamento","ai_draft":"00000000-0000-0000-0000-000000000000"}')
C3=$(code A POST "/api/incidents/$I1/note" "{\"body\":$NT,\"ai\":\"smistamento\",\"ai_draft\":\"$DR\"}")
echo "$X" | grep -q "senza il suo riferimento" && [ "$C2" = "400" ] && [ "$C3" = "400" ] \
  && ok "marchio dell'AI falso rifiutato: senza riferimento, riferimento inventato, riferimento di un'altra persona (400)" || no "marchio falso" "$X $C2 $C3"
C=$(code O POST "/api/incidents/$I1/note" "{\"body\":$NT}")
NOTE=$(sql "SELECT detail::text FROM app.incident_timeline WHERE tenant_id='$TID' AND incident_id='$I1' AND kind='nota' ORDER BY at DESC LIMIT 1")
[ "$C" = "200" ] && echo "$NOTE" | py "d.get('ai',{}).get('kind')=='smistamento' and d['body'].startswith('[Suggerimento di smistamento')" | grep -q True \
  && ok "un testo dell'AI salvato come nota «umana» resta marcato come testo dell'AI" || no "testo AI non dichiarato" "$NOTE"
NT2=$(py "json.dumps(d['note_text'] + ' Aggiunto a mano: richiamare alle 10.')" < "$J/triage.json")
C=$(code O POST "/api/incidents/$I1/note" "{\"body\":$NT2,\"ai\":\"smistamento\",\"ai_draft\":\"$DR\"}")
NOTE=$(sql "SELECT detail::text FROM app.incident_timeline WHERE tenant_id='$TID' AND incident_id='$I1' AND kind='nota' ORDER BY at DESC LIMIT 1")
[ "$C" = "200" ] && echo "$NOTE" | py "d['ai']['edited'] is True and 'modificato da chi firma la nota' in d['body']" | grep -q True \
  && ok "testo dell'AI modificato prima di salvarlo: marcato «modificato da chi firma la nota»" || no "testo modificato" "$NOTE"
C=$(code O POST "/api/incidents/$I1/note" '{"body":"Chiamato il collega, tutto a posto"}')
NOTE=$(sql "SELECT detail::text FROM app.incident_timeline WHERE tenant_id='$TID' AND incident_id='$I1' AND kind='nota' ORDER BY at DESC LIMIT 1")
[ "$C" = "200" ] && echo "$NOTE" | py "'ai' not in d and d['body']=='Chiamato il collega, tutto a posto'" | grep -q True && ok "una nota scritta dalla persona resta senza marchio" || no "nota umana" "$NOTE"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='incident_note_ai'")" = "3" ] && ok "registro attività: note con testo dell'AI" || no "audit nota" "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='incident_note_ai'")"
[ "$(code L POST "/api/incidents/$I1/note" '{"body":"x","ai":"sintesi"}')" = "403" ] && ok "un lavoratore non aggiunge note (403)" || no "nota lavoratore" "-"
# smistamento su un allarme di un'altra azienda: 404, nulla al fornitore
IB=$(sql "INSERT INTO app.incidents(tenant_id,etype,state,priority,correlation) VALUES('$TID2','sos','aperto',3,'aicb-$R') RETURNING id")
N0=$(nreq); CA=$(code A POST "/api/incidents/$IB/ai-triage"); CO=$(code O POST "/api/incidents/$IB/ai-triage"); CS=$(code A GET "/api/incidents/$IB/ai-summary")
[ "$CA" = "404" ] && [ "$CO" = "404" ] && [ "$CS" = "404" ] && [ "$(nreq)" = "$N0" ] && ok "smistamento e sintesi su un allarme di un'altra azienda: 404, nulla al fornitore" || no "altra azienda triage" "$CA $CO $CS"

echo "== Risposte vuote, troncate, senza elenco =="
mode empty; X=$(call O POST "/api/incidents/$I1/ai-triage"); C=$(code O POST "/api/incidents/$I1/ai-triage")
[ "$C" = "502" ] && echo "$X" | grep -q "risposta vuota" && ok "risposta vuota = errore in parole" || no "vuota" "$C $X"
mode trunc; X=$(call O POST "/api/incidents/$I1/ai-triage"); echo "$X" | grep -q "interrotta a metà" && ok "risposta troncata = errore in parole" || no "troncata" "$X"
mode nolist; X=$(call O POST "/api/incidents/$I1/ai-triage"); echo "$X" | grep -q "non ha scritto un elenco" && ok "nessun elenco di passi = errore in parole" || no "senza elenco" "$X"
mode empty; X=$(call A POST /api/centrale/handover/ai '{"hours":8}'); echo "$X" | grep -q "risposta vuota" && ok "bozza delle consegne vuota = errore in parole" || no "bozza vuota" "$X"
mode normal

echo "== Fornitore lento: la Centrale non aspetta l'AI =="
pset ai.attesa_pulsante_s 60; mode slow
( curl -s -o "$J/slow.json" -w "%{http_code}" -b "$J/O" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf O)" -H 'content-type: application/json' -X POST "$BASE/api/incidents/$I1/ai-triage" > "$J/slow.code" ) &
SLOW=$!; sleep 2
L1=$(timed O GET /api/incidents); L2=$(timed O GET "/api/incidents/$I1/timeline"); L3=$(timed O POST "/api/incidents/$I3/ack")
echo "  elenco $L1 · cronologia $L2 · presa in carico $L3"
fast(){ python -c "import sys;c,t=sys.argv[1].split();print(c=='200' and float(t)<3)" "$1"; }
[ "$(fast "$L1")" = True ] && [ "$(fast "$L2")" = True ] && [ "$(fast "$L3")" = True ] && kill -0 $SLOW 2>/dev/null \
  && ok "durante la chiamata all'AI elenco, cronologia e presa in carico rispondono subito (<3 s)" || no "lento" "$L1 / $L2 / $L3"
wait $SLOW; [ "$(cat "$J/slow.code")" = "200" ] && ok "poi il suggerimento arriva (fornitore lento, entro il tempo dei pulsanti)" || no "lento esito" "$(cat "$J/slow.code") $(head -c 300 "$J/slow.json")"
[ "$(sql "SELECT state FROM app.incidents WHERE id='$I3'")" = "preso_in_carico" ] && ok "presa in carico registrata mentre l'AI lavorava" || no "ack" "-"
mode normal

echo "== Passaggio di consegne: conteggi dal DB =="
I4=$(sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at,closed_at,outcome) VALUES('$TID','$SN','geofence_uscita','chiuso',2,'aic-4-$R',now()-interval '2 hours',now()-interval '1 hour','rientrato in area') RETURNING id")
sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at,closed_at,outcome) VALUES('$TID','$SN','geofence_uscita','chiuso',2,'aic-5-$R',now()-interval '30 hours',now()-interval '20 hours','vecchio')" >/dev/null
sql "INSERT INTO app.esc_alert_state(tenant_id,incident_id,step,status) VALUES('$TID','$ISS',2,'exhausted')" >/dev/null
sql "INSERT INTO app.incident_timeline(tenant_id,incident_id,kind,detail) VALUES('$TID','$I1','esc_delivery_failed','{\"channel\":\"sms\"}')" >/dev/null
sql "INSERT INTO app.checkins(tenant_id,user_id,site_id,due_at,state) VALUES('$TID','$W','$SN',now()-interval '2 hours','scaduto'),('$TID','$W','$SN',now()-interval '30 hours','scaduto')" >/dev/null
sql "INSERT INTO app.esc_handoff_notes(tenant_id,group_id,author,body) VALUES('$TID','$GR','op@$SLUG.test','Badge di Mario da sostituire')" >/dev/null
HO=$(call A GET '/api/centrale/handover?hours=8')
DB=$(sql "SELECT json_build_object('open',(SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND state='aperto'),
  'in_charge',(SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND state NOT IN ('aperto','chiuso')),
  'closed',(SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND state='chiuso' AND closed_at >= now()-interval '8 hours'),
  'checkins_missed',(SELECT count(*) FROM app.checkins WHERE tenant_id='$TID' AND state='scaduto' AND due_at >= now()-interval '8 hours'),
  'chains_exhausted',(SELECT count(*) FROM app.esc_alert_state e JOIN app.incidents i ON i.id=e.incident_id WHERE e.tenant_id='$TID' AND e.status='exhausted' AND (i.state<>'chiuso' OR i.opened_at >= now()-interval '8 hours')),
  'deliveries_failed',(SELECT count(DISTINCT incident_id) FROM app.incident_timeline WHERE tenant_id='$TID' AND kind='esc_delivery_failed' AND at >= now()-interval '8 hours'),
  'stop_numbers',(SELECT count(*) FROM app.users u WHERE u.tenant_id='$TID' AND u.disabled_at IS NULL
      AND EXISTS (SELECT 1 FROM app.alarm_group_members m JOIN app.alarm_groups g ON g.id=m.group_id AND g.tenant_id='$TID' WHERE m.user_id=u.id)
      AND (u.phone_opt_out_at IS NOT NULL OR u.phone IN (SELECT value FROM app.contact_optout)
           OR EXISTS (SELECT 1 FROM app.user_contact_methods cm WHERE cm.user_id=u.id AND cm.tenant_id=u.tenant_id AND cm.value IN (SELECT value FROM app.contact_optout)))))::text")
echo "$HO" > "$J/ho.json"
python - "$J/ho.json" "$DB" <<'PY' && ok "conteggi del passaggio di consegne = DB (aperti, in carico, chiusi nel periodo, check-in, catene, avvisi, STOP)" || no "conteggi" "$(echo "$HO" | py "d['counts']") vs $DB"
import json,sys
d=json.load(open(sys.argv[1],encoding='utf-8'))['counts']; db=json.loads(sys.argv[2])
bad={k:(d.get(k),v) for k,v in db.items() if d.get(k)!=v}
print(bad) if bad else None; sys.exit(1 if bad else 0)
PY
echo "$HO" | py "[x['id'] for x in d['open']][0]=='$IM' and d['open'][0]['life_safety'] is True and '$I1' in [x['id'] for x in d['open']] and any(x['id']=='$I3' and x['by']=='Ugo Operatore' for x in d['in_charge']) and any(x['id']=='$I4' and x['outcome']=='rientrato in area' for x in d['closed'])" | grep -q True \
  && ok "aperti con prima i salva-vita, presi in carico con chi li ha, chiusi con l'esito (ogni voce ha l'id dell'allarme)" || no "elenchi" "$(echo "$HO" | head -c 300)"
echo "$HO" | py "d['oncall'][0]['group']=='Squadra Nord' and d['oncall'][0]['now']==['Rita Rossi'] and any(x['name']=='Rita Rossi' and x['phone'] for x in d['stop']) and d['handoff_notes'][0]['body']=='Badge di Mario da sostituire' and d['handoff_notes'][0]['author']=='Ugo Operatore'" | grep -q True \
  && ok "reperibili adesso, numeri in STOP e note di passaggio turno per nome" || no "reperibili consegne" "$(echo "$HO" | py "d['oncall'],d['stop']")"
H2=$(call O2 GET '/api/centrale/handover?hours=8')
echo "$H2" | py "sorted(x['id'] for x in d['open'])==sorted(['$ISS']) and d['counts']['closed']==0 and d['counts']['checkins_missed']==0 and d['counts']['chains_exhausted']==1" | grep -q True \
  && ok "sedi: l'operatore del Deposito Sud vede solo gli allarmi della sua sede" || no "acl consegne" "$(echo "$H2" | py "d['counts'],[x['id'] for x in d['open']]")"
[ "$(code L GET '/api/centrale/handover?hours=8')" = "403" ] && ok "un lavoratore non vede le consegne (403)" || no "lavoratore consegne" "-"
echo "$(call A GET '/api/centrale/handover?hours=500')" | py "d['period']['hours']==72" | grep -q True && ok "periodo limitato a 72 ore" || no "periodo" "-"

echo "== Bozza dell'AI, salvataggio e lettura =="
X=$(call O POST /api/centrale/handover/ai '{"hours":8}'); U=$(lastu)
echo "$X" > "$J/hoai.json"
python - "$J/hoai.json" <<'PY' && ok "bozza dell'AI con riferimenti [A1] che puntano agli allarmi elencati, conteggi del codice accanto" || no "bozza" "$(head -c 300 "$J/hoai.json")"
import json,sys,re
d=json.load(open(sys.argv[1],encoding='utf-8'))
ids={x['id'] for k in ('open','in_charge','closed') for x in d['data'][k]} | {x['incident_id'] for x in d['data']['anomalies']}
refs=re.findall(r'\[(A\d+)\]', d['prose'])
ok=refs and all(d['refs'].get(r) in ids for r in refs) and d['data']['counts']['open']>=1 and d['provider_label']=='server interno 127.0.0.1'
sys.exit(0 if ok else 1)
PY
FJ=$(lastj); echo "$U" | grep -q "BOZZA di passaggio" && echo "$FJ" | py "d['allarmi_aperti'][0]['rif']=='A1' and d['conteggi']['allarmi_aperti']>=1 and d['reperibili'][0]['adesso']==['Rita Rossi']" | grep -q True && ! grep -q "@$SLUG.test" "$J/req.log" \
  && ok "al fornitore gli allarmi con i riferimenti, mai email" || no "bozza richiesta" "$(echo "$U" | head -c 300)"
PF=$(echo "$X" | py "d['data']['period']['from']"); PT=$(echo "$X" | py "d['data']['period']['to']"); PR=$(echo "$X" | py "json.dumps(d['prose'])")
# riferimenti della bozza più uno falso (id di un'altra azienda): il core tiene solo quelli degli allarmi ricalcolati
RF=$(echo "$X" | py "json.dumps(dict(d['refs'], A99='00000000-0000-0000-0000-000000000000'))")
HD=$(echo "$X" | py "d['draft_id']")
S=$(call O POST /api/centrale/handovers "{\"from\":\"$PF\",\"to\":\"$PT\",\"prose\":$PR,\"prose_ai\":true,\"prose_draft\":\"$HD\",\"refs\":$RF,\"notes\":\"Controllare il badge di Mario, scrivere a mario.bianchi@$SLUG.test\"}")
HID=$(echo "$S" | py "d.get('id','')")
ROW=$(sql "SELECT json_build_object('author',author_id,'sites',sites,'prov',prose_ai_provider,'edited',prose_ai_edited,'open',data->'counts'->>'open','notes',notes,'refs',data->'prose_refs')::text FROM app.centrale_handovers WHERE id='$HID' AND tenant_id='$TID'")
OPEN_N=$(sql "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND state='aperto' AND (site_id='$SN' OR site_id IS NULL)")
echo "$ROW" | py "d['author']=='$OP' and d['sites']==['$SN'] and d['prov']=='server interno 127.0.0.1' and d['edited'] is False and d['open']=='$OPEN_N' and d['notes']=='Controllare il badge di Mario, scrivere a Mario Bianchi' and 'A1' in d['refs'] and 'A99' not in d['refs']" | grep -q True \
  && ok "consegne salvate: autore, sedi dell'autore, bozza marcata con il fornitore, conteggi ricalcolati dal core, email tolte dalle note" || no "salvataggio" "$S $ROW"
SNAP=$(sql "SELECT data::text FROM app.centrale_handovers WHERE id='$HID' AND tenant_id='$TID'")
echo "$SNAP" | py "'@' not in json.dumps(d) and 'Mario Bianchi' not in json.dumps(d) and all('worker' not in x and 'worker_id' in x for x in d['open'])" | grep -q True \
  && ok "fotografia salvata senza email né nomi: solo gli id delle persone (i nomi si ricavano alla lettura)" || no "fotografia" "$(echo "$SNAP" | head -c 300)"
[ "$(code O POST /api/centrale/handovers '{"from":"2026-01-01T00:00:00Z","to":"2026-01-10T00:00:00Z"}')" = "400" ] && ok "periodo non valido: 400" || no "periodo salvataggio" "-"
OLDF=$(python -c "import datetime as t;n=t.datetime.now(t.timezone.utc);print((n-t.timedelta(hours=9)).isoformat())"); OLDT=$(python -c "import datetime as t;n=t.datetime.now(t.timezone.utc);print((n-t.timedelta(hours=1)).isoformat())")
[ "$(code O POST /api/centrale/handovers "{\"from\":\"$OLDF\",\"to\":\"$OLDT\"}")" = "400" ] && ok "periodo che non finisce adesso (un'ora fa): 400, gli elenchi sono quelli di adesso" || no "periodo vecchio" "-"
C1=$(code O POST /api/centrale/handovers "{\"from\":\"$PF\",\"to\":\"$PT\",\"prose\":\"Bozza inventata\",\"prose_ai\":true}")
C2=$(code O POST /api/centrale/handovers "{\"from\":\"$PF\",\"to\":\"$PT\",\"prose\":\"Bozza inventata\",\"prose_ai\":true,\"prose_draft\":\"$DR\"}")
[ "$C1" = "400" ] && [ "$C2" = "400" ] && ok "bozza dichiarata dell'AI senza riferimento valido (o con quello di un'altra cosa): 400" || no "bozza falsa" "$C1 $C2"
S2=$(call O POST /api/centrale/handovers "{\"from\":\"$PF\",\"to\":\"$PT\",\"prose\":$PR,\"prose_ai\":false}")
echo "$S2" | py "d['prose_ai_provider']=='server interno 127.0.0.1' and d['prose_ai_edited'] is False" | grep -q True \
  && ok "bozza dell'AI salvata come scritta a mano: resta marcata come testo dell'AI" || no "bozza non dichiarata" "$(echo "$S2" | head -c 200)"
S3=$(call O POST /api/centrale/handovers "{\"from\":\"$PF\",\"to\":\"$PT\",\"prose\":$(echo "$X" | py "json.dumps(d['prose']+' Aggiunta a mano.')"),\"prose_ai\":true,\"prose_draft\":\"$HD\"}")
echo "$S3" | py "d['prose_ai_provider']=='server interno 127.0.0.1' and d['prose_ai_edited'] is True" | grep -q True \
  && ok "bozza dell'AI modificata: marcata come modificata da chi salva" || no "bozza modificata" "$(echo "$S3" | head -c 200)"
S4=$(call O POST /api/centrale/handovers "{\"from\":\"$PF\",\"to\":\"$PT\",\"prose\":\"Turno tranquillo, nulla da segnalare.\"}")
echo "$S4" | py "d['prose_ai_provider'] is None" | grep -q True && ok "testo scritto dalla persona: nessun marchio dell'AI" || no "testo umano" "$(echo "$S4" | head -c 200)"
sql "DELETE FROM app.centrale_handovers WHERE tenant_id='$TID' AND id<>'$HID'" >/dev/null
call A GET /api/centrale/handovers | py "any(x['id']=='$HID' and x['prose_ai_provider']=='server interno 127.0.0.1' for x in d)" | grep -q True && ok "il turno dopo (amministratore) legge le consegne nell'elenco" || no "elenco" "-"
call A GET "/api/centrale/handovers/$HID" | py "d['notes']=='Controllare il badge di Mario, scrivere a Mario Bianchi' and d['data']['counts']['open']>=1 and d['data']['open'][0]['worker']=='Mario Bianchi'" | grep -q True && ok "lettura del record completo" || no "lettura" "-"
call O2 GET /api/centrale/handovers | py "all(x['id']!='$HID' for x in d)" | grep -q True && [ "$(code O2 GET "/api/centrale/handovers/$HID")" = "404" ] \
  && ok "sedi: chi è ristretto al Deposito Sud non legge le consegne del Magazzino Nord" || no "acl lettura" "-"
login B "a@$SLUG2.test" DirectPass9 "$SLUG2"
CB=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/B" -H "x-tenant-slug: $SLUG2" "$BASE/api/centrale/handovers/$HID")
LB=$(curl -s -b "$J/B" -H "x-tenant-slug: $SLUG2" "$BASE/api/centrale/handovers")
[ "$CB" = "404" ] && [ "$LB" = "[]" ] && ok "altra azienda: le consegne non si vedono (404, elenco vuoto)" || no "altra azienda" "$CB $LB"
RLS=$(docker exec -i ywdb psql -U postgres -d youworkforce -tA <<SQL 2>&1 | tr -d '\r' | tr '\n' ' '
BEGIN; SET LOCAL ROLE app_rt; SELECT set_config('app.current_tenant','$TID2',true);
SELECT count(*) FROM app.centrale_handovers WHERE id='$HID';
SELECT set_config('app.current_tenant','$TID',true);
SELECT count(*) FROM app.centrale_handovers WHERE id='$HID'; ROLLBACK;
SQL
)
echo "$RLS" | grep -q "$TID2 0 $TID 1" && ok "RLS: col ruolo applicativo l'altra azienda vede 0 righe, la propria 1" || no "RLS" "$RLS"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='centrale_handover_saved'")" = "4" ] && ok "registro attività: consegne salvate (4 salvataggi)" || no "audit consegne" "-"

echo "== Molti allarmi aperti: i salva-vita ci sono sempre =="
# 55 allarmi vecchi di bassa priorità ancora aperti e un SOS appena arrivato
sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at)
     SELECT '$TID','$SN','batteria_bassa','aperto',1,'aic-old-$R-'||g,now()-interval '3 days'+(g||' minutes')::interval FROM generate_series(1,55) g" >/dev/null
SOS=$(sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at,worker_user_id) VALUES('$TID','$SN','sos','aperto',3,'aic-sos-$R',now(),'$W') RETURNING id")
HO=$(call A GET '/api/centrale/handover?hours=8'); echo "$HO" > "$J/ho2.json"
NOPEN=$(sql "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND state='aperto'"); NLS=$(sql "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND state='aperto' AND etype IN ('sos','man_down','immobilita','mancato_checkin','perdita_contatto')")
python - "$J/ho2.json" "$SOS" "$NOPEN" "$NLS" <<'PY' && ok "più di 50 allarmi aperti: il SOS nuovo c'è, ci sono tutti i salva-vita più i 50 altri più gravi e recenti, totale vero" || no "elenco accorciato" "$(python -c "import json;d=json.load(open('$J/ho2.json',encoding='utf-8'));print(d['counts']['open'],len(d['open']),[x['etype'] for x in d['open']][:5])")"
import json,sys
d=json.load(open(sys.argv[1],encoding='utf-8')); sos,n,nls=sys.argv[2],int(sys.argv[3]),int(sys.argv[4])
ids=[x['id'] for x in d['open']]; ls=[x for x in d['open'] if x['life_safety']]
rest=[x for x in d['open'] if not x['life_safety']]
ok = sos in ids and d['counts']['open']==n and len(ls)==nls and len(rest)==50 and ids.index(sos) < nls \
     and all(x['life_safety'] for x in d['open'][:nls]) and [x['priority'] for x in rest]==sorted([x['priority'] for x in rest], reverse=True)
sys.exit(0 if ok else 1)
PY
X=$(call A POST /api/centrale/handover/ai '{"hours":8}'); FJ=$(lastj)
SREF=$(echo "$X" | py "[k for k,v in d['refs'].items() if v=='$SOS'][0]")
echo "$FJ" | py "any(x['rif']=='$SREF' and x['salva_vita']=='sì' for x in d['allarmi_aperti']) and d['conteggi']['allarmi_aperti']==$NOPEN and any('nell\'elenco' in p for p in d['elenchi_accorciati'])" | grep -q True \
  && ok "bozza dell'AI: il SOS nuovo è nei fatti mandati, con il totale vero e l'avviso di elenco accorciato" || no "fatti accorciati" "$(echo "$FJ" | head -c 300)"
PF=$(echo "$X" | py "d['data']['period']['from']"); PT=$(echo "$X" | py "d['data']['period']['to']")
S=$(call A POST /api/centrale/handovers "{\"from\":\"$PF\",\"to\":\"$PT\"}"); HID2=$(echo "$S" | py "d['id']")
[ "$(sql "SELECT count(*) FROM app.centrale_handovers h, jsonb_array_elements(h.data->'open') x WHERE h.id='$HID2' AND h.tenant_id='$TID' AND x->>'id'='$SOS'")" = "1" ] \
  && [ "$(sql "SELECT count(*) FROM app.centrale_handovers h, jsonb_array_elements(h.data->'open') x WHERE h.id='$HID2' AND h.tenant_id='$TID' AND (x->>'life_safety')::boolean")" = "$NLS" ] \
  && ok "consegne salvate: il SOS e tutti i salva-vita aperti sono nella fotografia" || no "salvate accorciate" "$HID2"

echo "== Sedi applicate prima del limite =="
# 60 check-in scaduti più recenti nel Deposito Sud e 1 nel Magazzino Nord: chi vede solo il Nord deve trovare il suo
sql "INSERT INTO app.checkins(tenant_id,user_id,site_id,due_at,state) SELECT '$TID','$W','$SS',now()-interval '10 minutes'+(g||' seconds')::interval,'scaduto' FROM generate_series(1,60) g" >/dev/null
CN=$(sql "INSERT INTO app.checkins(tenant_id,user_id,site_id,due_at,state) VALUES('$TID','$W','$SN',now()-interval '3 hours','scaduto') RETURNING id")
HN=$(call O GET '/api/centrale/handover?hours=8')
DBN=$(sql "SELECT count(*) FROM app.checkins WHERE tenant_id='$TID' AND state='scaduto' AND due_at >= now()-interval '8 hours' AND (site_id='$SN' OR site_id IS NULL)")
echo "$HN" | py "d['counts']['checkins_missed']==$DBN and '$CN' in [x['id'] for x in d['checkins']]" | grep -q True \
  && ok "check-in: sedi filtrate prima del limite, il check-in del Nord c'è e il conteggio è quello vero ($DBN)" || no "acl prima del limite" "$(echo "$HN" | py "d['counts']['checkins_missed'],len(d['checkins'])") vs $DBN"
HA=$(call A GET '/api/centrale/handover?hours=8')
DBA=$(sql "SELECT count(*) FROM app.checkins WHERE tenant_id='$TID' AND state='scaduto' AND due_at >= now()-interval '8 hours'")
echo "$HA" | py "d['counts']['checkins_missed']==$DBA and len(d['checkins'])==50" | grep -q True && ok "check-in oltre 50: elenco di 50, conteggio vero ($DBA)" || no "conteggio check-in" "$(echo "$HA" | py "d['counts']['checkins_missed'],len(d['checkins'])")"

echo "== GDPR: consegne salvate =="
EXR=$(call A GET "/api/gdpr/export/$RP")
echo "$EXR" | py "(c:=d['altri_dati']['consegne_centrale']) is not None and any(v['voce']=='numero in STOP' for x in c for v in x['voci_che_la_riguardano']) and all(not x['scritte_dalla_persona'] for x in c) and 'Mario' not in json.dumps(c) and 'Controllare' not in json.dumps(c)" | grep -q True \
  && ok "export GDPR: alla reperibile solo le voci che la riguardano (numero in STOP), niente dati dei colleghi" || no "export" "$(echo "$EXR" | py "d['altri_dati'].get('consegne_centrale')" | head -c 300)"
EXO=$(call A GET "/api/gdpr/export/$OP")
echo "$EXO" | py "(c:=d['altri_dati']['consegne_centrale']) is not None and any(x['scritte_dalla_persona'] and 'Controllare il badge' in (x['note_per_il_turno_dopo'] or '') for x in c) and 'testi_ai_chiesti' in d['altri_dati']" | grep -q True \
  && ok "export GDPR: all'autore le sue consegne con le sue note, e le impronte dei testi dell'AI che ha chiesto" || no "export autore" "$(echo "$EXO" | py "d['altri_dati'].get('consegne_centrale')" | head -c 300)"
# dopo l'anonimizzazione di Mario le consegne già salvate non lo nominano più
sql "UPDATE app.incidents SET assigned_user=NULL WHERE tenant_id='$TID' AND assigned_user='$W'" >/dev/null
CAN=$(code A POST "/api/gdpr/anonymize/$W")
RD=$(call A GET "/api/centrale/handovers/$HID")
[ "$CAN" = "200" ] && echo "$RD" | py "'Mario Bianchi' not in json.dumps(d) and 'persona anonimizzata' in json.dumps(d['data'])" | grep -q True \
  && [ "$(sql "SELECT count(*) FROM app.centrale_handovers WHERE tenant_id='$TID' AND (coalesce(notes,'')||coalesce(prose,'')||data::text) LIKE '%Mario Bianchi%'")" = "0" ] \
  && ok "anonimizzazione: nelle consegne salvate il lavoratore diventa «persona anonimizzata», il nome sparisce anche dalle note" || no "anonimizzazione" "$CAN $(echo "$RD" | head -c 300)"

echo "== Console =="
F=console/static/app.html
grep -q "dispatch_hint:\['Suggerimento di smistamento'" "$F" && ! grep -q "in preparazione" "$F" && grep -q "handover_summary:\['" "$F" \
  && ok "pagina AI: smistamento attivo (non più «in preparazione»), bozza delle consegne dichiarata" || no "console AI" "-"
grep -q "function aiTriage" "$F" && grep -q "function hoOpen" "$F" && grep -q "/ai-triage" "$F" && grep -q "/centrale/handovers" "$F" \
  && ok "console: smistamento nella scheda dell'allarme e passaggio di consegne in Centrale" || no "console funzioni" "-"

echo; echo "ai-centrale-e2e: $PASS passati, $FAIL falliti"
[ "$FAIL" = 0 ]
