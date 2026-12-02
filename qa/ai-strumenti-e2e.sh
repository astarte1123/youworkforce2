#!/usr/bin/env bash
# Lotto 4 AI «Strumenti dell'agente» (P1-5, 02/12/2026). Con un FINTO fornitore OpenAI-compatibile locale che
# registra ogni richiesta (nessuna chiamata a fornitori reali, nessun dato reale fuori):
#  - strumenti di sola lettura (turni, copertura, reperibilità e buchi, ronde, ore e spese, qualifiche, mezzi, meteo,
#    piano): stessi dati della pagina per la stessa persona; permesso mancante o modulo spento = strumento non
#    offerto e rifiutato; sedi con la regola della pagina (allarme senza sede visibile a tutti, consuntivo senza sede
#    solo al proprietario); azienda isolata
#  - al fornitore mai email, telefoni, coordinate o IMEI nei risultati; art. 9 con fornitore esterno e in sede
#  - assistente ✦ sopra l'agente: solo strumenti di lettura (una risposta che chiede uno strumento di scrittura è
#    rifiutata, nulla scritto, nessuna proposta), richieste d'azione sugli allarmi rifiutate senza AI, fonti e
#    periodo, ripiego senza AI e con l'AI che non risponde, tetto complessivo
#  - memoria breve: per persona, azienda e sessione, senza email né telefoni, cancellata all'uscita; RLS
#  - prima/dopo: l'AI non cambia mai allarmi, cronologia né reperibilità
# Due aziende usa-e-getta (eliminate alla fine). Nessuna modifica ad acme. Parametri della piattaforma ripristinati.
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
        body=json.loads(raw); msgs=body['messages']
        if mode=='empty': return self.msg({"role":"assistant","content":""},"stop")
        if mode=='slow':
            time.sleep(8); return self.call("query_shifts",{})
        if msgs[-1].get('role')=='tool':
            return self.msg({"role":"assistant","content":"Ecco i dati letti per il periodo indicato. Valore di controllo 4242."},"stop")
        if 'tools' in body:
            if mode=='write': return self.call("add_diary_entry",{"body":"scritto dall'assistente"})
            if mode=='close': return self.call("close_incident",{"incident_id":"x"})
            last=[m for m in msgs if m.get('role')=='user'][-1].get('content') or ''
            m=re.search(r'USA:([a-z_]+)((?:\|[a-z_]+=[^|\s]+)*)', last)
            if m:
                args={}
                for kv in m.group(2).split('|')[1:]:
                    k,v=kv.split('=',1); args[k]=int(v) if v.isdigit() else v
                return self.call(m.group(1),args)
            return self.msg({"role":"assistant","content":"Risposta senza strumenti."},"stop")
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
PKEYS="ai.attesa_pulsante_s ai.attesa_agente_s ai.attesa_agente_totale_s ai.memoria_turni"
SA GET /api/superadmin/params | python -c "
import sys,json
d={p['key']:p for p in json.load(sys.stdin)['params']}
for k in '$PKEYS'.split(): p=d.get(k); print(k, json.dumps(p['value'] if p and p.get('custom') else None))" > "$J/params.before"
pset(){ SA POST /api/superadmin/params "{\"key\":\"$1\",\"value\":$2}" >/dev/null; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="ais$R"; SLUG2="aisb$R"
# IMEI di prova diverso a ogni giro: l'identificativo GPS è unico in tutta la piattaforma, e un'azienda rimasta da un
# giro interrotto (trap non eseguito) non deve far fallire i giri dopo
IMEI="35630704${R}1"
MODS='"loneworker","gps","assistant","interventi","consuntivi","workforce","giri","qualifiche","mezzi","meteo","pianificazione","iot"'
TID=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG\",\"name\":\"Ai strumenti $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[$MODS]}" | py "d.get('id','')")
TID2=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG2\",\"name\":\"Ai strumenti B $R\",\"admin_email\":\"a@$SLUG2.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"assistant\"]}" | py "d.get('id','')")
cleanup(){ kill $MOCK 2>/dev/null
  while read -r k v; do [ -n "$k" ] && pset "$k" "$v"; done < "$J/params.before"
  for x in "$TID:$SLUG" "$TID2:$SLUG2"; do t=${x%%:*}; s=${x#*:}; [ -n "$t" ] && curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$t" -d "{\"slug\":\"$s\"}"; done
  rm -rf "$J"; }
trap cleanup EXIT; trap 'exit 1' INT TERM
[ -n "$TID" ] && [ -n "$TID2" ] || { echo "FAIL crea tenant"; exit 1; }
pset ai.memoria_turni 6
for t in "$TID" "$TID2"; do SA POST "/api/superadmin/tenants/$t/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"api_key\":\"sk-mock\",\"chat_path\":\"/v1/chat/completions\"}" >/dev/null; done
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: ${4:-$SLUG}" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: ${SL:-$SLUG}" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: ${SL:-$SLUG}" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
login A "a@$SLUG.test" DirectPass9
call A POST /api/settings/params '{"key":"ai.richieste_utente_minuto","value":120}' >/dev/null
for f in assistant agent; do call A POST /api/ai/features "{\"feature\":\"$f\",\"enabled\":true,\"privacy_ack\":true}" >/dev/null; done
mk(){ call A POST /api/users "{\"email\":\"$1\",\"role\":\"$2\",\"password\":\"WorkPass9x\"}" | py "d.get('id','')"; }
AID=$(sql "SELECT id FROM app.users WHERE tenant_id='$TID' AND email='a@$SLUG.test'")
W=$(mk "mario.bianchi@$SLUG.test" lavoratore); W2=$(mk "giulia.verdi@$SLUG.test" lavoratore)
P=$(mk "pia@$SLUG.test" pianificatore); O=$(mk "ugo@$SLUG.test" operatore); RS=$(mk "rita@$SLUG.test" responsabile)
sql "UPDATE app.users SET full_name='Anna Admin' WHERE id='$AID'" >/dev/null
sql "UPDATE app.users SET full_name='Mario Bianchi', phone='+393337654321' WHERE id='$W'" >/dev/null
sql "UPDATE app.users SET full_name='Giulia Verdi' WHERE id='$W2'" >/dev/null
sql "UPDATE app.users SET full_name='Pia Planner' WHERE id='$P'" >/dev/null
sql "UPDATE app.users SET full_name='Ugo Operatore' WHERE id='$O'" >/dev/null
sql "UPDATE app.users SET full_name='Rita Rossi' WHERE id='$RS'" >/dev/null
login W "mario.bianchi@$SLUG.test" WorkPass9x; login P "pia@$SLUG.test" WorkPass9x; login O "ugo@$SLUG.test" WorkPass9x; login RS "rita@$SLUG.test" WorkPass9x
SN=$(call A POST /api/sites '{"name":"Magazzino Nord"}' | py "d['id']"); SS=$(call A POST /api/sites '{"name":"Deposito Sud"}' | py "d['id']")
call A POST "/api/users/$O/sites" "{\"site_ids\":[\"$SN\"]}" >/dev/null
call A POST "/api/users/$RS/sites" "{\"site_ids\":[\"$SN\"]}" >/dev/null
# niente escalation durante la prova (allarmi non salva-vita aperti restano fermi)
sql "INSERT INTO app.tenant_oncall_cfg(tenant_id,maintenance_until) VALUES('$TID',now()+interval '1 day') ON CONFLICT (tenant_id) DO UPDATE SET maintenance_until=EXCLUDED.maintenance_until" >/dev/null
TZ_MID(){ sql "SELECT to_char((date_trunc('day', now() AT TIME ZONE 'Europe/Rome') + interval '$1') AT TIME ZONE 'Europe/Rome' AT TIME ZONE 'UTC','YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"')"; }
LOC(){ echo "(date_trunc('day', now() AT TIME ZONE 'Europe/Rome') + interval '$1') AT TIME ZONE 'Europe/Rome'"; }

# ---------------- dati di prova ----------------
# intervento con email, telefono e coordinate nel titolo (al fornitore non devono arrivare)
OW=$(sql "INSERT INTO app.work_orders(tenant_id,title,site_id,state) VALUES('$TID','Richiamare mario.bianchi@$SLUG.test al 333-1234567 in 45.46427, 9.18951','$SN','assegnato') RETURNING id")
sql "INSERT INTO app.shift_plans(tenant_id,user_id,site_id,starts_at,ends_at,work_order_id) VALUES('$TID','$W','$SN',$(LOC '1 day 8 hours'),$(LOC '1 day 16 hours'),'$OW')" >/dev/null
sql "INSERT INTO app.shift_plans(tenant_id,user_id,site_id,starts_at,ends_at) VALUES('$TID','$W2','$SS',$(LOC '1 day 8 hours'),$(LOC '1 day 16 hours'))" >/dev/null
sql "INSERT INTO app.shift_plans(tenant_id,user_id,site_id,starts_at,ends_at) VALUES('$TID','$W2','$SS',$(LOC '3 day 6 hours'),$(LOC '3 day 14 hours'))" >/dev/null
sql "INSERT INTO app.coverage_requirements(tenant_id,site_id,cov_start,cov_end,min_people) VALUES('$TID','$SN','08:00','16:00',2)" >/dev/null
# reperibilità: un gruppo con due reperibili, uno senza nessuno (buco), uno solo in orario d'ufficio
GT=$(sql "INSERT INTO app.alarm_groups(tenant_id,name) VALUES('$TID','Squadra Nord') RETURNING id")
GV=$(sql "INSERT INTO app.alarm_groups(tenant_id,name) VALUES('$TID','Gruppo vuoto') RETURNING id")
sql "INSERT INTO app.alarm_group_members(tenant_id,group_id,user_id,position) VALUES('$TID','$GT','$O',1),('$TID','$GT','$RS',2)" >/dev/null
# ronde: percorso con due punti, una ronda in corso, una incompleta con un punto saltato, piano ogni 2 ore
RT=$(sql "INSERT INTO app.patrol_routes(tenant_id,name,site_id) VALUES('$TID','Giro magazzino','$SN') RETURNING id")
CP1=$(sql "INSERT INTO app.patrol_checkpoints(tenant_id,route_id,name,position,kind,code,lat,lon) VALUES('$TID','$RT','Cancello',1,'qr','c1',45.46427,9.18951) RETURNING id")
CP2=$(sql "INSERT INTO app.patrol_checkpoints(tenant_id,route_id,name,position,kind,code) VALUES('$TID','$RT','Retro',2,'qr','c2') RETURNING id")
sql "INSERT INTO app.patrol_schedules(tenant_id,route_id,days_mask,from_time,to_time,every_minutes,active_since) VALUES('$TID','$RT','1111111','00:00','23:59',120,now()-interval '2 days')" >/dev/null
RO1=$(sql "INSERT INTO app.patrol_rounds(tenant_id,route_id,user_id,started_at,status) VALUES('$TID','$RT','$W',now()-interval '10 minutes','in_corso') RETURNING id")
RO2=$(sql "INSERT INTO app.patrol_rounds(tenant_id,route_id,user_id,started_at,ended_at,status) VALUES('$TID','$RT','$W',GREATEST(now()-interval '50 minutes',$(LOC '0 seconds')),now()-interval '5 minutes','incompleto') RETURNING id")
sql "INSERT INTO app.patrol_anomalies(tenant_id,round_id,checkpoint_id,kind,detail,created_at) VALUES('$TID','$RO2','$CP2','saltato','chiamare 333-1234567',GREATEST(now()-interval '5 minutes',$(LOC '1 second')))" >/dev/null
# consuntivi: Nord (Mario), Sud (Giulia), senza intervento (Mario), tutti inviati
OS=$(sql "INSERT INTO app.work_orders(tenant_id,title,site_id,state) VALUES('$TID','Potatura Sud','$SS','completato') RETURNING id")
TS1=$(sql "INSERT INTO app.timesheets(tenant_id,work_order_id,user_id,state) VALUES('$TID','$OW','$W','in_revisione') RETURNING id")
TS2=$(sql "INSERT INTO app.timesheets(tenant_id,work_order_id,user_id,state) VALUES('$TID','$OS','$W2','in_revisione') RETURNING id")
TS3=$(sql "INSERT INTO app.timesheets(tenant_id,user_id,state) VALUES('$TID','$W','in_revisione') RETURNING id")
for x in "$TS1:120" "$TS2:90" "$TS3:30"; do sql "INSERT INTO app.timesheet_lines(tenant_id,timesheet_id,activity,work_date,minutes) VALUES('$TID','${x%%:*}','Lavoro',(now() AT TIME ZONE 'Europe/Rome')::date - 2,${x#*:})" >/dev/null; done
# qualifiche e mezzi
Q1=$(sql "INSERT INTO app.qualifications(tenant_id,name) VALUES('$TID','Patentino PLE') RETURNING id")
sql "INSERT INTO app.user_qualifications(tenant_id,user_id,qualification_id,expires_at) VALUES('$TID','$W','$Q1',now()+interval '10 days'),('$TID','$W2','$Q1',now()-interval '3 days')" >/dev/null
AS1=$(sql "INSERT INTO app.assets(tenant_id,name,kind,identifier,status,site_id) VALUES('$TID','Furgone 1','veicolo','$IMEI','disponibile','$SN') RETURNING id")
AS2=$(sql "INSERT INTO app.assets(tenant_id,name,kind,status) VALUES('$TID','Piattaforma','attrezzatura','fermo') RETURNING id")
sql "INSERT INTO app.asset_deadlines(tenant_id,asset_id,kind,due_date) VALUES('$TID','$AS1','revisione',(now()::date)+5),('$TID','$AS2','verifica',(now()::date)-2)" >/dev/null
# meteo: zona (con coordinate) della sede Nord, previsioni salvate per domani
ZN=$(sql "INSERT INTO app.weather_zones(tenant_id,code,name,lat,lon) VALUES('$TID','nord','Zona Nord',45.46427,9.18951) RETURNING id")
sql "UPDATE app.sites SET weather_zone_id='$ZN' WHERE id='$SN'" >/dev/null
for h in 0 6 12 18; do sql "INSERT INTO app.weather_slots(tenant_id,zone_id,kind,valid_from,valid_to,rain_mm,rain_prob,wind_kmh,temp_c,condition,source,issued_at)
  VALUES('$TID','$ZN','previsione',$(LOC "1 day $h hours"),$(LOC "1 day $((h+6)) hours"),2.5,70,30,8,'pioggia','metno',now())" >/dev/null; done
# pianificazione automatica: una proposta con un intervento non pianificato
PR=$(sql "INSERT INTO app.planning_runs(tenant_id,engine,period_from,period_to,summary,created_by) VALUES('$TID','nativo',now(),now()+interval '7 days','{\"orders\":2,\"planned\":1,\"unplanned\":1,\"changed\":1,\"fixed\":0,\"hard\":0,\"warnings\":0,\"teams\":1,\"travel_minutes\":45,\"current_travel_minutes\":60,\"overtime_minutes\":0,\"current_overtime_minutes\":10,\"weather_avoided\":true}','$P') RETURNING id")
sql "INSERT INTO app.planning_run_items(run_id,tenant_id,work_order_id,order_version,reason) VALUES('$PR','$TID','$OS',1,'Nessuna squadra ha «Patentino PLE» valida nei giorni del periodo.')" >/dev/null
sql "INSERT INTO app.planning_run_items(run_id,tenant_id,work_order_id,order_version,starts_at,ends_at) VALUES('$PR','$TID','$OW',1,now()+interval '1 day',now()+interval '1 day 2 hours')" >/dev/null
# allarmi (chiusi: niente escalation) e segnalazioni dei dispositivi: Nord, Sud, senza sede, uomo a terra, battito
DV=$(sql "INSERT INTO app.devices(tenant_id,external_id,source,label,assigned_user,site_id,enabled) VALUES('$TID','$IMEI','gps','Badge $IMEI','$W','$SN',true) RETURNING id")
inc(){ sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at,closed_at,outcome) VALUES('$TID',$1,'$2','chiuso',2,'ais-$2-$R-$3',now()-interval '$3 hours',now()-interval '$3 hours'+interval '5 minutes','$4') RETURNING id"; }
IN=$(inc "'$SN'" sos 5 "falso allarme, chiamato al 333-1234567"); IS=$(inc "'$SS'" sos 4 "riservato Sud"); I0=$(inc NULL sos 3 "senza sede")
IM=$(inc "'$SN'" man_down 2 "malore, sospetta frattura")
ev(){ sql "INSERT INTO app.events(tenant_id,source,source_event,idem_key,etype,origin_ts,correlation,device_id,site_id,payload_ref) VALUES('$TID','gps','e-$R-$1','e-$R-$1','$2',now()-interval '$1 minutes','ev-$R-$1','$DV',$3,'$4') RETURNING id"; }
EN=$(ev 1 batteria_bassa "'$SN'" '{"battery":15}'); ES=$(ev 2 batteria_bassa "'$SS'" '{}'); E0=$(ev 3 device_offline NULL '{}')
EH=$(ev 4 sensore_critico "'$SN'" '{"heart_rate":150}')
# preparazione verificata: un inserimento rifiutato (es. dati rimasti da un giro interrotto) si dice subito
for x in "$DV" "$EN" "$ES" "$E0" "$EH" "$IM" "$OW" "$TS1" "$GT" "$RT"; do
  python -c "import uuid,sys;uuid.UUID(sys.argv[1])" "$x" 2>/dev/null || { echo "FAIL  preparazione dei dati di prova non riuscita ($x)"; exit 1; }
done
# azienda B: dati che non devono mai comparire
sql "INSERT INTO app.alarm_groups(tenant_id,name) VALUES('$TID2','SEGRETO-B-$R')" >/dev/null
SL=$SLUG2 login B "a@$SLUG2.test" DirectPass9 "$SLUG2"
SL=$SLUG2 call B POST /api/settings/params '{"key":"ai.richieste_utente_minuto","value":120}' >/dev/null
for f in assistant agent; do SL=$SLUG2 call B POST /api/ai/features "{\"feature\":\"$f\",\"enabled\":true,\"privacy_ack\":true}" >/dev/null; done

fp(){ sql "SELECT md5(coalesce((SELECT string_agg(id::text||state||version||coalesce(assigned_user::text,''),',' ORDER BY id) FROM app.incidents WHERE tenant_id='$TID' AND id IN ('$IN','$IS','$I0','$IM')),'')
  ||(SELECT count(*) FROM app.incident_timeline WHERE tenant_id='$TID' AND incident_id IN ('$IN','$IS','$I0','$IM'))::text
  ||coalesce((SELECT string_agg(group_id::text||user_id::text||position,',' ORDER BY group_id,user_id) FROM app.alarm_group_members WHERE tenant_id='$TID'),'')
  ||(SELECT count(*) FROM app.esc_overrides WHERE tenant_id='$TID')::text||(SELECT count(*) FROM app.esc_rotation_state WHERE tenant_id='$TID')::text
  ||(SELECT count(*) FROM app.oncall WHERE tenant_id='$TID')::text||(SELECT count(*) FROM app.esc_alert_state WHERE tenant_id='$TID')::text
  ||(SELECT count(*) FROM app.diary_entries WHERE tenant_id='$TID')::text||(SELECT count(*) FROM app.ai_agent_pending WHERE tenant_id='$TID')::text)"; }
FP0=$(fp)
ag(){ call "$1" POST /api/ai/agent "{\"goal\":\"$2\"}"; }
res(){ py "d['actions'][0].get('result') or d['actions'][0].get('error')"; }

echo "== Turni: stessi dati della pagina, permessi della pagina =="
F1=$(TZ_MID "0 day"); T8=$(TZ_MID "7 day"); T7=$(TZ_MID "7 day -1 minute")
X=$(ag A "USA:query_shifts|giorni=7")
PG=$(call A GET "/api/shift-plans?from=$F1&to=$T8")
python - "$X" "$PG" <<'PYC' && ok "query_shifts (amministratore, 7 giorni): stessi turni della pagina Turni" || no "turni = pagina" "$(echo "$X" | head -c 300)"
import sys,json; r=json.loads(sys.argv[1])['actions'][0]['result']; p=json.loads(sys.argv[2])
assert r['totale']==len(p)==3, (r['totale'],len(p))
assert sorted(v['persona'] for v in r['voci'])==['Giulia Verdi','Giulia Verdi','Mario Bianchi']
PYC
X=$(ag W "USA:query_shifts|giorni=7"); PG=$(call W GET "/api/shift-plans?from=$F1&to=$T8")
python - "$X" "$PG" <<'PYC' && ok "query_shifts (lavoratore): solo i propri turni, come la pagina" || no "turni lavoratore" "$(echo "$X" | head -c 300)"
import sys,json; r=json.loads(sys.argv[1])['actions'][0]['result']; p=json.loads(sys.argv[2])
assert r['totale']==len(p)==1 and r['voci'][0]['persona']=='Mario Bianchi' and 'solo i tuoi' in r['nota'], (r,p)
PYC
X=$(ag A "USA:query_shifts|persona=giulia|dal=domani"); echo "$X" | py "d['actions'][0]['result']['totale']==1" | grep -q True && ok "query_shifts: filtro per persona e giorno («domani»)" || no "turni persona" "$(echo "$X" | head -c 300)"
X=$(ag P "USA:query_coverage_gaps|giorni=7"); PG=$(call P GET "/api/coverage/check?from=$F1&to=$T7")
python - "$X" "$PG" <<'PYC' && ok "query_coverage_gaps: stessi buchi di copertura della pagina (7 giorni, minimo 2 persone a Magazzino Nord)" || no "copertura = pagina" "$(echo "$X" | head -c 300)"
import sys,json; r=json.loads(sys.argv[1])['actions'][0]['result']; p=json.loads(sys.argv[2])
assert r['totale']==len(p['gaps'])==7 and r['voci'][0]['persone_richieste']==2, (r['totale'],len(p['gaps']))
assert sorted(v['persone_in_turno'] for v in r['voci'])==sorted(g['have'] for g in p['gaps']), r
PYC
X=$(ag W "USA:query_coverage_gaps"); echo "$X" | py "'permesso' in d['actions'][0].get('error','')" | grep -q True && ok "query_coverage_gaps rifiutato al lavoratore (come la pagina)" || no "copertura lavoratore" "$(echo "$X" | head -c 300)"
last | python -c "import sys,json;t=[x['function']['name'] for x in json.loads(sys.stdin.read())['tools']];print('query_coverage_gaps' not in t and 'query_shifts' in t)" | grep -q True   && ok "strumento non permesso non offerto al modello (catalogo del lavoratore)" || no "strumento non permesso offerto al modello" "-"

echo "== Reperibilità =="
X=$(ag O "USA:query_oncall"); PG=$(call O GET /api/oncall-now-native)
python - "$X" "$PG" <<'PYC' && ok "query_oncall: reperibili adesso per gruppo come la Centrale, per nome" || no "reperibili = pagina" "$(echo "$X" | head -c 400)"
import sys,json; r=json.loads(sys.argv[1])['actions'][0]['result']; p=json.loads(sys.argv[2])
g={v['gruppo']:v['adesso'] for v in r['voci']}; pg={x['group']:x['oncall'] for x in p['groups']}
assert set(g)==set(pg)=={'Squadra Nord','Gruppo vuoto'}, (g,pg)
assert sorted(g['Squadra Nord'])==['Rita Rossi','Ugo Operatore'] and len(pg['Squadra Nord'])==2 and g['Gruppo vuoto']=='nessun reperibile'
PYC
X=$(ag A "USA:query_oncall_gaps|giorni=3"); PG=$(call A GET "/api/groups/$GV/shifts?days=3")
echo "$X" | py "[v['gruppo'] for v in d['actions'][0]['result']['voci']]==['Gruppo vuoto'] and d['actions'][0]['result']['totale']==1" | grep -q True \
  && echo "$PG" | py "d['shifts']==[]" | grep -q True && ok "query_oncall_gaps: il gruppo senza reperibili è un buco per tutto il periodo (la pagina non ha turni)" || no "buchi reperibilità" "$(echo "$X" | head -c 400)"
X=$(ag O "USA:query_oncall_gaps"); echo "$X" | py "'reperibilità' in d['actions'][0].get('error','')" | grep -q True && ok "query_oncall_gaps rifiutato a chi non gestisce la reperibilità" || no "buchi a operatore" "$(echo "$X" | head -c 300)"
X=$(ag W "USA:query_oncall"); echo "$X" | py "'permesso' in d['actions'][0].get('error','')" | grep -q True && ok "query_oncall rifiutato al lavoratore" || no "reperibili lavoratore" "$(echo "$X" | head -c 300)"

echo "== Ronde =="
X=$(ag A "USA:query_patrols"); PG=$(call A GET /api/patrol-dashboard)
python - "$X" "$PG" <<'PYC' && ok "query_patrols: riepilogo uguale al Cruscotto vigilanza (svolte, mancanti, in attesa, in corso, anomalie)" || no "ronde = pagina" "$(echo "$X" | head -c 400)"
import sys,json; r=json.loads(sys.argv[1])['actions'][0]['result']; p=json.loads(sys.argv[2])
s=r['riepilogo']; ps=p['summary']
assert (s['svolte'],s['mancanti'],s['in_attesa'],s['anomalie_oggi'])==(ps['svolte'],ps['mancanti'],ps['attese'],ps['anomalie_oggi']), (s,ps)
assert s['in_corso']==len(p['live'])==1 and s['anomalie_oggi']==1 and r['anomalie'][0]['anomalia']=='punto di controllo saltato' and r['anomalie'][0]['punto_di_controllo']=='Retro'
PYC
X=$(ag W "USA:query_patrols"); echo "$X" | py "d['actions'][0]['result']['totale']==2 and 'solo le tue' in d['actions'][0]['result']['nota']" | grep -q True && ok "query_patrols (lavoratore): solo le proprie ronde di oggi" || no "ronde lavoratore" "$(echo "$X" | head -c 300)"

echo "== Ore e spese =="
X=$(ag A "USA:query_timesheets"); PG=$(call A GET /api/timesheets)
python - "$X" "$PG" <<'PYC' && ok "query_timesheets (amministratore): consuntivi da approvare uguali alla pagina, ore 4 ore" || no "consuntivi = pagina" "$(echo "$X" | head -c 400)"
import sys,json; r=json.loads(sys.argv[1])['actions'][0]['result']; p=json.loads(sys.argv[2])
assert r['da_approvare']==len([x for x in p if x['state']=='in_revisione'])==3 and r['ore_totali']=='4 ore', r
PYC
X=$(ag RS "USA:query_timesheets"); PG=$(call RS GET /api/timesheets)
python - "$X" "$PG" <<'PYC' && ok "query_timesheets (responsabile della sede Nord): solo Nord e i propri, il consuntivo senza sede no (regola della pagina)" || no "consuntivi sede" "$(echo "$X" | head -c 400)"
import sys,json; r=json.loads(sys.argv[1])['actions'][0]['result']; p=json.loads(sys.argv[2])
assert r['da_approvare']==len([x for x in p if x['state']=='in_revisione'])==1 and r['voci'][0]['persona']=='Mario Bianchi' and r['ore_totali']=='2 ore', (r,p)
PYC
X=$(ag W "USA:query_timesheets"); echo "$X" | py "d['actions'][0]['result']['da_approvare']==2 and 'solo i tuoi' in d['actions'][0]['result']['nota']" | grep -q True && ok "query_timesheets (lavoratore): solo i propri consuntivi" || no "consuntivi lavoratore" "$(echo "$X" | head -c 300)"

echo "== Qualifiche e mezzi =="
X=$(ag P "USA:query_qualifications"); PG=$(call P GET /api/deadlines)
python - "$X" "$PG" <<'PYC' && ok "query_qualifications: stesse qualifiche dello scadenziario (una scaduta, una in scadenza)" || no "qualifiche = pagina" "$(echo "$X" | head -c 400)"
import sys,json; r=json.loads(sys.argv[1])['actions'][0]['result']; p=json.loads(sys.argv[2])
q=[x for x in p['items'] if x['kind']=='qualifica']; assert r['totale']==len(q)==2 and sorted(v['stato'] for v in r['voci'])==['in scadenza','scaduta'], (r,q)
PYC
X=$(ag W "USA:query_qualifications"); echo "$X" | py "d['actions'][0]['result']['totale']==1 and d['actions'][0]['result']['voci'][0]['persona']=='Mario Bianchi'" | grep -q True && ok "query_qualifications (lavoratore): solo le proprie" || no "qualifiche lavoratore" "$(echo "$X" | head -c 300)"
X=$(ag P "USA:query_vehicles"); PG=$(call P GET /api/deadlines)
python - "$X" "$PG" <<'PYC' && ok "query_vehicles: scadenze dei mezzi come lo scadenziario, stato del mezzo in parole" || no "mezzi = pagina" "$(echo "$X" | head -c 400)"
import sys,json; r=json.loads(sys.argv[1])['actions'][0]['result']; p=json.loads(sys.argv[2])
m=[x for x in p['items'] if x['kind']=='mezzo']; assert r['totale']==len(m)==2 and {x['stato'] for x in r['mezzi']}=={'Disponibile','Fermo'}, (r,m)
PYC
X=$(ag W "USA:query_vehicles"); echo "$X" | py "'permesso' in d['actions'][0].get('error','')" | grep -q True && ok "query_vehicles rifiutato al lavoratore (come lo scadenziario)" || no "mezzi lavoratore" "$(echo "$X" | head -c 300)"

echo "== Meteo e piano =="
X=$(ag A "USA:query_weather|sede=nord"); PG=$(call A GET "/api/weather/forecast?zone_id=$ZN&days=3")
python - "$X" "$PG" <<'PYC' && ok "query_weather: previsioni della zona della sede uguali alla pagina Meteo (pioggia del giorno 10 mm)" || no "meteo = pagina" "$(echo "$X" | head -c 400)"
import sys,json; r=json.loads(sys.argv[1])['actions'][0]['result']; p=json.loads(sys.argv[2])
z=r['voci'][0]; pz=p['zones'][0]; assert z['zona']=='Zona Nord' and z['fonte']=='MET Norway' and len(z['giorni'])==len(pz['days'])>=1, (z,pz)
d=[g for g in z['giorni'] if g['pioggia_mm']==10.0]; assert d and d[0]['condizione']=='pioggia', z
PYC
X=$(ag P "USA:query_plan"); PG=$(call P GET "/api/planning/runs/$PR")
python - "$X" "$PG" <<'PYC' && ok "query_plan: ultima proposta con i numeri e il motivo del non pianificato della pagina" || no "piano = pagina" "$(echo "$X" | head -c 400)"
import sys,json; r=json.loads(sys.argv[1])['actions'][0]['result']; p=json.loads(sys.argv[2])
assert r['riepilogo']['pianificati']==p['summary']['planned']==1 and r['riepilogo']['non_pianificati']==1 and 'Patentino PLE' in r['voci'][0]['motivo'], r
PYC
X=$(ag W "USA:query_plan"); echo "$X" | py "'permesso' in d['actions'][0].get('error','')" | grep -q True && ok "query_plan rifiutato al lavoratore" || no "piano lavoratore" "$(echo "$X" | head -c 300)"

echo "== Modulo spento e altra azienda =="
: > "$J/req.log"; X=$(SL=$SLUG2 ag B "USA:query_shifts")
echo "$X" | py "'non attivo' in d['actions'][0].get('error','')" | grep -q True && ok "azienda senza il modulo Turni: query_shifts rifiutato con il motivo" || no "modulo spento" "$(echo "$X" | head -c 300)"
head -1 "$J/req.log" | python -c "import sys,json;t=[x['function']['name'] for x in json.loads(sys.stdin.read())['tools']];print('query_shifts' not in t and 'query_patrols' not in t and 'query_oncall' in t)" | grep -q True \
  && ok "modulo spento: gli strumenti di turni e ronde non sono nemmeno offerti al modello" || no "catalogo modulo spento" "-"
X=$(SL=$SLUG2 ag B "USA:query_oncall"); echo "$X" | py "[v['gruppo'] for v in d['actions'][0]['result']['voci']]==['SEGRETO-B-$R']" | grep -q True && ok "azienda B: vede solo i suoi gruppi" || no "isolamento B" "$(echo "$X" | head -c 300)"
: > "$J/req.log"; ag A "USA:query_oncall" >/dev/null; ag A "USA:query_shifts|giorni=7" >/dev/null
grep -q "SEGRETO-B" "$J/req.log" && no "dati dell'altra azienda al fornitore" "-" || ok "azienda A: nessun dato dell'azienda B arriva al fornitore"

echo "== Strumenti esistenti: sedi e art. 9 come i nuovi =="
X=$(ag O "USA:query_incidents|state=tutti")
python - "$X" "" "$IN" "$IS" "$I0" "$IM" <<'PYC' && ok "query_incidents (operatore di Nord, fornitore esterno): Nord e senza sede, mai Sud; uomo a terra escluso e contato; esito omesso" || no "allarmi operatore" "$(echo "$X" | head -c 400)"
import sys,json; r=json.loads(sys.argv[1])['actions'][0]['result']; IN,IS,I0,IM=sys.argv[3:7]
ids={x['id'] for x in r['allarmi']}; assert IN in ids and I0 in ids and IS not in ids and IM not in ids, ids
assert r['omessi_dati_salute']==1 and all('esito' not in x for x in r['allarmi'])
PYC
X=$(ag O "USA:query_events|hours=2")
python - "$X" <<'PYC' && ok "query_events (operatore di Nord): sedi filtrate nella query, dispositivo per etichetta, battito escluso" || no "eventi operatore" "$(echo "$X" | head -c 400)"
import sys,json; r=json.loads(sys.argv[1])['actions'][0]['result']
assert sorted(e['etype'] for e in r['eventi'])==['batteria_bassa','device_offline'] and r['omessi_dati_salute']==1, r
PYC

echo "== Minimizzazione: al fornitore mai email, telefoni, coordinate, IMEI =="
: > "$J/req.log"
for t in "query_shifts|giorni=7" query_patrols query_vehicles "query_weather|sede=nord" query_plan query_timesheets "query_incidents|state=tutti" "query_events|hours=2"; do ag A "USA:$t" >/dev/null; done
grep -q "@$SLUG" "$J/req.log" && no "email al fornitore" "$(grep -o "[a-z.]*@$SLUG[a-z.]*" "$J/req.log" | head -2)" || ok "nessuna email delle persone nei risultati mandati al fornitore"
grep -qE "333-1234567|3337654321" "$J/req.log" && no "telefono al fornitore" "-" || ok "nessun telefono nei risultati mandati al fornitore"
grep -qE "45\.46427|9\.18951" "$J/req.log" && no "coordinate al fornitore" "-" || ok "nessuna coordinata (zona meteo, punti di controllo, titolo) mandata al fornitore"
grep -q "$IMEI" "$J/req.log" && no "IMEI al fornitore" "-" || ok "nessun IMEI (identificativo del mezzo, etichetta e codice del dispositivo) mandato al fornitore"
grep -q "Mario Bianchi" "$J/req.log" && ok "le persone arrivano per nome" || no "nomi" "-"

echo "== Art. 9: fornitore esterno e server in sede =="
grep -q "$IM" "$J/req.log" || grep -q "malore" "$J/req.log" && no "uomo a terra o nota sanitaria al fornitore esterno" "-" || ok "fornitore esterno: niente uomo a terra né esito «malore» al fornitore"
grep -q "heart_rate" "$J/req.log" && no "battito al fornitore esterno" "-" || ok "fornitore esterno: segnalazione con il battito non inviata"
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"chat_path\":\"/v1/chat/completions\",\"onprem\":true}" >/dev/null
for f in assistant agent; do call A POST /api/ai/features "{\"feature\":\"$f\",\"enabled\":true,\"privacy_ack\":true}" >/dev/null; done
: > "$J/req.log"; X=$(ag A "USA:query_incidents|state=tutti")
echo "$X" | py "'$IM' in [x['id'] for x in d['actions'][0]['result']['allarmi']] and d['actions'][0]['result']['totale']>=4" | grep -q True && grep -q "malore" "$J/req.log" && ok "server in sede: uomo a terra ed esito consentiti" || no "art9 in sede" "$(echo "$X" | head -c 300)"
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"chat_path\":\"/v1/chat/completions\",\"onprem\":false}" >/dev/null
for f in assistant agent; do call A POST /api/ai/features "{\"feature\":\"$f\",\"enabled\":true,\"privacy_ack\":true}" >/dev/null; done

echo "== Assistente ✦ sopra l'agente: fonti, periodo, sola lettura =="
X=$(call A POST /api/assistant '{"q":"turni della settimana? USA:query_shifts|giorni=7"}')
echo "$X" | py "d['mode']=='agente' and d['provider_label']=='OpenAI' and any(s.get('page')=='turni' for s in d['sources']) and bool(d['period']) and 'Ecco i dati' in d['answer']" | grep -q True \
  && ok "assistente: risposta dell'AI con le fonti cliccabili (pagina Turni), il periodo e il nome del fornitore" || no "assistente fonti" "$(echo "$X" | head -c 400)"
echo "$X" | py "'4242' in d['flagged_numbers']" | grep -q True && ok "assistente: un numero che non è nei dati letti è segnalato da verificare" || no "numero segnalato" "$(echo "$X" | head -c 300)"
last | python -c "import sys,json;t=[x['function']['name'] for x in json.loads(sys.stdin.read())['tools']];print(all(n.startswith(('query_','get_','iot_','suggest_','device_')) for n in t) and 'add_diary_entry' not in t and 'create_work_order' not in t)" | grep -q True \
  && ok "assistente: al modello sono offerti solo strumenti di lettura" || no "catalogo assistente" "-"
D0=$(sql "SELECT count(*) FROM app.diary_entries WHERE tenant_id='$TID'"); P0=$(sql "SELECT count(*) FROM app.ai_agent_pending WHERE tenant_id='$TID'")
mode write; X=$(call A POST /api/assistant '{"q":"turni di oggi"}'); mode normal
echo "$X" | py "'add_diary_entry' in d.get('refused',[])" | grep -q True && [ "$(sql "SELECT count(*) FROM app.diary_entries WHERE tenant_id='$TID'")" = "$D0" ] \
  && [ "$(sql "SELECT count(*) FROM app.ai_agent_pending WHERE tenant_id='$TID'")" = "$P0" ] && ok "assistente: risposta del modello che chiede uno strumento di scrittura rifiutata, nulla scritto, nessuna proposta" || no "scrittura rifiutata" "$(echo "$X" | head -c 400)"
grep -q "VIETATO: l'assistente è in sola lettura" "$J/req.log" && ok "assistente: il modello riceve il rifiuto in parole" || no "rifiuto al modello" "-"
mode close; X=$(call A POST /api/assistant '{"q":"ronde di oggi"}'); mode normal
echo "$X" | py "'close_incident' in d.get('refused',[])" | grep -q True && ok "assistente: strumento sulla catena di sicurezza (close_incident) rifiutato" || no "close rifiutato" "$(echo "$X" | head -c 300)"
N0=$(nreq)
for q in "chiudi l'allarme SOS" "prendi in carico l'allarme di Mario" "silenzia l'escalation" "metti Ugo in reperibilit\u00e0" "close the SOS alarm"; do
  X=$(call A POST /api/assistant "{\"q\":\"$q\"}"); echo "$X" | py "d['intent']=='critical_refused'" | grep -q True || no "azione non rifiutata: $q" "$(echo "$X" | head -c 200)"
done
[ "$(nreq)" = "$N0" ] && ok "assistente: richieste di chiudere, prendere in carico, silenziare, cambiare la reperibilità rifiutate senza interpellare il modello" || no "modello interpellato" "$(nreq) vs $N0"

echo "== Memoria breve: persona, azienda, sessione, uscita =="
call A DELETE "/api/ai/memory?kind=assistente" >/dev/null
call A POST /api/assistant "{\"q\":\"Memo uno: chi \u00e8 reperibile? scrivimi a mario.bianchi@$SLUG.test o al 333-1234567 USA:query_oncall\"}" >/dev/null
: > "$J/req.log"; X=$(call A POST /api/assistant '{"q":"e domani?"}')
last | grep -q "Memo uno" && last | grep -q "l'assistente ricorda solo le domande" && ! last | grep -q "Ecco i dati letti" && ok "domanda che continua la precedente: il fornitore riceve la domanda di prima (non la risposta)" || no "memoria" "$(last | head -c 300)"
echo "$X" | py "d['memory_turns']>=1" | grep -q True && ok "la risposta dice quante domande ricorda" || no "memory_turns" "$(echo "$X" | head -c 200)"
MT=$(sql "SELECT turns::text FROM app.ai_conversations WHERE tenant_id='$TID' AND user_id='$AID' AND kind='assistente'")
echo "$MT" | grep -q "Memo uno" && ! echo "$MT" | grep -q "@$SLUG\|333-1234567" && ok "memoria salvata senza email né telefoni" || no "memoria minimizzata" "$(echo "$MT" | head -c 300)"
G=$(call A GET "/api/ai/memory?kind=assistente"); echo "$G" | py "len(d['turns'])>=2 and d['max']==6 and all(set(t)=={'q'} for t in d['turns'])" | grep -q True && ok "memoria leggibile dalla sessione (per ridisegnare il pannello)" || no "GET memoria" "$G"
: > "$J/req.log"; call P POST /api/assistant '{"q":"domanda di Pia USA:query_plan"}' >/dev/null
grep -q "Memo uno" "$J/req.log" && no "memoria passata a un'altra persona" "-" || ok "un'altra persona non riceve la memoria di Anna"
: > "$J/req.log"; SL=$SLUG2 call B POST /api/assistant '{"q":"domanda di B"}' >/dev/null
grep -q "Memo uno" "$J/req.log" && no "memoria passata a un'altra azienda" "-" || ok "un'altra azienda non riceve la memoria"
login A2 "a@$SLUG.test" DirectPass9
G=$(call A2 GET "/api/ai/memory?kind=assistente"); echo "$G" | py "d['turns']==[]" | grep -q True && ok "nuovo accesso della stessa persona: nessuna memoria della sessione precedente" || no "nuova sessione" "$G"
call A2 POST /api/assistant '{"q":"domanda della seconda sessione"}' >/dev/null
N1=$(sql "SELECT count(*) FROM app.ai_conversations WHERE tenant_id='$TID' AND user_id='$AID' AND kind='assistente'")
NA=$(sql "SELECT count(*) FROM app.ai_conversations WHERE tenant_id='$TID' AND user_id='$AID' AND kind='agente'")
code A POST /api/logout >/dev/null
N2=$(sql "SELECT count(*) FROM app.ai_conversations WHERE tenant_id='$TID' AND user_id='$AID' AND kind='assistente'")
NB=$(sql "SELECT count(*) FROM app.ai_conversations WHERE tenant_id='$TID' AND user_id='$AID' AND kind='agente'")
[ "$N1" = "2" ] && [ "$N2" = "1" ] && [ "$NA" = "1" ] && [ "$NB" = "0" ] && ok "uscita: la memoria (assistente e agente) di quella sessione è cancellata, l'altra sessione resta" || no "logout memoria" "assistente $N1 -> $N2, agente $NA -> $NB"
login A "a@$SLUG.test" DirectPass9
X=$(call A2 DELETE "/api/ai/memory?kind=assistente"); echo "$X" | py "d['deleted']==1" | grep -q True && ok "«Nuova conversazione» cancella la memoria della sessione" || no "clear" "$X"
RLS=$(docker exec -i ywdb psql -U postgres -d youworkforce -tAc "BEGIN; SET LOCAL ROLE app_rt; SELECT set_config('app.current_tenant','$TID2',true); SELECT count(*) FROM app.ai_conversations WHERE tenant_id='$TID'; COMMIT;" 2>&1 | grep -E '^[0-9]+$' | tail -1)
[ "$RLS" = "0" ] && ok "RLS: con il ruolo applicativo un'altra azienda non legge la memoria" || no "RLS memoria" "$RLS"

echo "== Ripiego senza AI e con l'AI che non risponde =="
call A POST /api/ai/features '{"feature":"assistant","enabled":false}' >/dev/null
N0=$(nreq); X=$(call A POST /api/assistant '{"q":"turni di domani"}')
echo "$X" | py "d['mode']=='calcolata' and d['intent']=='turni' and '2 turni' in d['answer'] and any(s.get('page')=='turni' for s in d['sources']) and bool(d['period'])" | grep -q True && [ "$(nreq)" = "$N0" ] \
  && ok "AI spenta: «turni di domani» risponde con i dati calcolati, fonti e periodo, senza fornitore" || no "ripiego AI spenta" "$(echo "$X" | head -c 400)"
X=$(call A POST /api/assistant '{"q":"chi \u00e8 reperibile adesso?"}'); echo "$X" | py "d['intent']=='reperibilita' and 'Ugo Operatore' in d['answer']" | grep -q True && ok "AI spenta: reperibili adesso dalla risposta calcolata" || no "ripiego reperibili" "$(echo "$X" | head -c 300)"
X=$(call A POST /api/assistant '{"q":"consuntivi da approvare"}'); echo "$X" | py "d['intent']=='consuntivi' and d['answer'].startswith('3 consuntivi da approvare')" | grep -q True && ok "AI spenta: consuntivi da approvare dalla risposta calcolata" || no "ripiego consuntivi" "$(echo "$X" | head -c 300)"
X=$(call A POST /api/assistant '{"q":"check-in scaduti"}'); echo "$X" | py "d['intent']=='checkins_scaduti'" | grep -q True && ok "AI spenta: le domande di prima hanno la stessa strada" || no "intento vecchio" "$(echo "$X" | head -c 200)"
call A POST /api/ai/features '{"feature":"assistant","enabled":true,"privacy_ack":true}' >/dev/null
mode empty; X=$(call A POST /api/assistant '{"q":"ronde di oggi"}'); mode normal
echo "$X" | py "d['mode']=='calcolata' and 'vuota' in d.get('nota','') and d['intent']=='ronde' and bool(d['answer'])" | grep -q True && ok "AI che non risponde (vuota): risposta calcolata con il motivo" || no "ripiego AI vuota" "$(echo "$X" | head -c 300)"

echo "== Tetto complessivo =="
pset ai.attesa_pulsante_s 10; pset ai.attesa_agente_totale_s 30; call A POST /api/settings/params '{"key":"ai.agente_passi","value":12}' >/dev/null
mode slow; T0=$(date +%s); X=$(call A POST /api/assistant '{"q":"turni della settimana"}'); T1=$(date +%s); mode normal
echo "$X" | py "'tempo massimo complessivo' in d.get('nota','') and d['mode']=='calcolata'" | grep -q True && [ $((T1-T0)) -lt 45 ] \
  && ok "tetto complessivo di 30 s: l'assistente si ferma ($((T1-T0)) s) e risponde con i dati calcolati e il motivo" || no "tetto" "$((T1-T0)) s $(echo "$X" | head -c 300)"
pset ai.attesa_pulsante_s null; pset ai.attesa_agente_totale_s null


echo "== Prima/dopo: l'AI non cambia allarmi, cronologia né reperibilità =="
[ "$(fp)" = "$FP0" ] && ok "allarmi, cronologia, catene di avviso, reperibilità, diario e proposte identici a prima di tutte le richieste" || no "prima/dopo" "$(fp) vs $FP0"
sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='assistant_tool_refused'" | grep -qv "^0$" && ok "registro attività: strumenti rifiutati all'assistente" || no "audit rifiuti" "-"


echo "== Revisione: art. 9 attraverso la memoria dell'assistente =="
# A) fornitore esterno, limite di richieste raggiunto: risposta calcolata sull'ultimo allarme (uomo a terra); al turno
#    dopo il fornitore non riceve nulla dell'uomo a terra né dell'esito scritto a mano
call A DELETE "/api/ai/memory?kind=assistente" >/dev/null
call A POST /api/settings/params '{"key":"ai.richieste_utente_minuto","value":1}' >/dev/null
call A POST /api/assistant '{"q":"x"}' >/dev/null
X=$(call A POST /api/assistant '{"q":"ricostruisci l ultimo allarme MEMOART9"}')
echo "$X" | py "d['mode']=='calcolata' and 'massimo 1' in d.get('nota','') and '$IM' not in json.dumps(d) and 'malore' not in json.dumps(d)" 2>/dev/null | grep -q True \
  || echo "$X" | python -c "import sys,json;d=json.load(sys.stdin);s=json.dumps(d,ensure_ascii=False);print(d['mode']=='calcolata' and '$IM' not in s and 'malore' not in s)" | grep -q True \
  && ok "fornitore esterno oltre il limite: la risposta calcolata non contiene l'uomo a terra né l'esito (regola del fornitore)" || no "ripiego art9 esterno" "$(echo "$X" | head -c 300)"
call A POST /api/settings/params '{"key":"ai.richieste_utente_minuto","value":120}' >/dev/null
MT=$(sql "SELECT turns::text FROM app.ai_conversations WHERE tenant_id='$TID' AND user_id='$AID' AND kind='assistente'")
echo "$MT" | grep -q "MEMOART9" && ! echo "$MT" | grep -qi "malore\|uomo a terra\|Ultimo incidente" && ok "in memoria la sola domanda, mai la risposta calcolata sull'allarme" || no "memoria risposta" "$(echo "$MT" | head -c 300)"
: > "$J/req.log"; call A POST /api/assistant '{"q":"e poi cosa devo fare?"}' >/dev/null
grep -q "MEMOART9" "$J/req.log" && ! grep -qi "malore\|$IM\|Uomo a terra\|man_down" "$J/req.log" \
  && ok "turno dopo: il fornitore esterno riceve la domanda ricordata, nulla dell'uomo a terra né dell'esito" || no "art9 memoria esterno" "$(grep -o 'malore\|Uomo a terra' "$J/req.log" | head -3)"
# B) domanda fatta con il server interno (dati dell'uomo a terra consentiti), poi il fornitore diventa esterno a metà
#    sessione: quella domanda non si ripresenta al fornitore esterno
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"chat_path\":\"/v1/chat/completions\",\"onprem\":true}" >/dev/null
for f in assistant agent; do call A POST /api/ai/features "{\"feature\":\"$f\",\"enabled\":true,\"privacy_ack\":true}" >/dev/null; done
: > "$J/req.log"; call A POST /api/assistant '{"q":"MEMOINSEDE ricostruisci l ultimo allarme"}' >/dev/null
grep -q "malore" "$J/req.log" && ok "server interno: la domanda sull'uomo a terra riceve i suoi dati" || no "in sede dati" "-"
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"chat_path\":\"/v1/chat/completions\",\"onprem\":false}" >/dev/null
for f in assistant agent; do call A POST /api/ai/features "{\"feature\":\"$f\",\"enabled\":true,\"privacy_ack\":true}" >/dev/null; done
: > "$J/req.log"; call A POST /api/assistant '{"q":"e dopo?"}' >/dev/null
! grep -q "MEMOINSEDE" "$J/req.log" && ! grep -qi "malore\|Uomo a terra" "$J/req.log" && grep -q "MEMOART9" "$J/req.log" \
  && ok "fornitore diventato esterno: le domande fatte con il server interno non si ripresentano (quelle esterne sì)" || no "cambio fornitore" "-"

echo "== Revisione: posizioni nella telemetria =="
DT=$(sql "INSERT INTO app.devices(tenant_id,external_id,source,label,site_id,enabled) VALUES('$TID','TELLOC$R','iot','Sensore cortile','$SN',true) RETURNING id")
sql "INSERT INTO app.device_telemetry(tenant_id,device_id,key,num) VALUES('$TID','$DT','latitude',45.46427),('$TID','$DT','longitude',9.18951),('$TID','$DT','gps_alt',122.5),('$TID','$DT','temp',21.5)" >/dev/null
: > "$J/req.log"; X=$(ag A "USA:iot_device_telemetry|device_external_id=TELLOC$R")
echo "$X" | py "len(d['actions'][0]['result']['valori'])==4" | grep -q True && grep -q '21.5' "$J/req.log" \
  && ! grep -qE "45\.46427|9\.18951|122\.5|latitude|longitude|gps_alt" "$J/req.log" \
  && ok "telemetria con latitude/longitude/gps_alt: le righe di posizione non vanno al fornitore, la temperatura sì" || no "telemetria posizione" "$(grep -oE 'latitude|45\.46427' "$J/req.log" | head -2)"

echo "== Revisione: regola fissa P9 parola per parola =="
for q in "quali allarmi sono assegnati a me?" "storico escalation di ieri" "allarmi sospesi in manutenzione" "how many alarms were closed today?" "which alarms can I close?"; do
  X=$(call A POST /api/assistant "{\"q\":\"$q\"}"); echo "$X" | py "d['intent']!='critical_refused'" | grep -q True || no "domanda rifiutata per sbaglio: $q" "$(echo "$X" | head -c 150)"
done; ok "domande con «assegnati», «escalation», «sospesi», «closed», «can I close» hanno risposta (nessun rifiuto)"
for q in "chiudere l'allarme di Mario" "ack the alarm" "please silence the escalation" "prendere in carico l'allarme SOS"; do
  X=$(call A POST /api/assistant "{\"q\":\"$q\"}"); echo "$X" | py "d['intent']=='critical_refused'" | grep -q True || no "azione non rifiutata: $q" "$(echo "$X" | head -c 150)"
done; ok "«chiudere», «ack», «please silence», «prendere in carico» rifiutati"
call A POST /api/ai/features '{"feature":"assistant","enabled":false}' >/dev/null
X=$(call A POST /api/assistant '{"q":"eventi di oggi"}'); echo "$X" | py "d['intent']!='meteo'" | grep -q True && ok "«eventi» non è il meteo (vento dentro evento)" || no "evento meteo" "$(echo "$X" | head -c 150)"
X=$(call A POST /api/assistant '{"q":"allarmi notturni"}'); echo "$X" | py "d['intent']!='turni'" | grep -q True && ok "«notturni» non sono i turni" || no "notturni" "$(echo "$X" | head -c 150)"
call A POST /api/ai/features '{"feature":"assistant","enabled":true,"privacy_ack":true}' >/dev/null

echo "== Revisione: memoria dell'agente con le azioni fatte dal sistema =="
call A DELETE "/api/ai/memory?kind=agente" >/dev/null
D0=$(sql "SELECT count(*) FROM app.diary_entries WHERE tenant_id='$TID'")
ag A "USA:add_diary_entry|body=MEMODIARIO" >/dev/null
[ "$(sql "SELECT count(*) FROM app.diary_entries WHERE tenant_id='$TID'")" = "$((D0+1))" ] && ok "agente: nota di diario scritta" || no "diario" "-"
: > "$J/req.log"; ag A "fatto?" >/dev/null
grep -q "add_diary_entry (scrittura FATTA)" "$J/req.log" && grep -q "nota del sistema, non dell'AI" "$J/req.log" \
  && ok "richiesta dopo: la memoria dice (testo del sistema) che la scrittura è già stata fatta" || no "nota azioni" "-"
[ "$(sql "SELECT count(*) FROM app.diary_entries WHERE tenant_id='$TID'")" = "$((D0+1))" ] && ok "nessuna scrittura ripetuta" || no "scrittura ripetuta" "-"

echo "== Revisione: prossimo cambio e numeri in STOP =="
AU=$(mk "audi@$SLUG.test" auditor); login AU "audi@$SLUG.test" WorkPass9x
X=$(ag AU "USA:query_oncall"); echo "$X" | py "all('prossimo_cambio' not in v for v in d['actions'][0]['result']['voci']) and 'prossimo cambio' in d['actions'][0]['result']['nota']" | grep -q True \
  && ok "chi ha solo la lettura della Centrale (auditor) vede i reperibili di adesso, non il prossimo cambio" || no "auditor prossimo cambio" "$(echo "$X" | head -c 300)"
X=$(ag O "USA:query_oncall"); echo "$X" | py "all('prossimo_cambio' in v for v in d['actions'][0]['result']['voci'])" | grep -q True && ok "chi gestisce gli allarmi vede anche il prossimo cambio" || no "operatore prossimo cambio" "$(echo "$X" | head -c 200)"
sql "UPDATE app.users SET phone='+39333$R', phone_opt_out_at=now() WHERE id='$RS'" >/dev/null
X=$(ag A "USA:query_oncall_gaps|gruppo=vuoto"); echo "$X" | py "d['actions'][0]['result']['persone_con_numero_in_stop']==[] and d['actions'][0]['result']['persone_con_numero_in_stop_totale']==0" | grep -q True \
  && ok "numeri in STOP filtrati per gruppo (Gruppo vuoto: nessuno)" || no "stop gruppo" "$(echo "$X" | head -c 300)"
X=$(ag A "USA:query_oncall_gaps|gruppo=squadra"); echo "$X" | py "d['actions'][0]['result']['persone_con_numero_in_stop']==['Rita Rossi'] and d['actions'][0]['result']['persone_con_numero_in_stop_totale']==1" | grep -q True \
  && ok "numeri in STOP del gruppo Squadra Nord: Rita Rossi, con il totale" || no "stop squadra" "$(echo "$X" | head -c 300)"
sql "UPDATE app.users SET phone_opt_out_at=NULL WHERE id='$RS'" >/dev/null

echo "== Revisione: memoria cancellata alla fine dell'impersonazione =="
cp "$J/sa" "$J/IMP"
curl -s -o /dev/null -b "$J/IMP" -c "$J/IMP" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants/$TID/impersonate" -d '{}'
N0=$(sql "SELECT count(*) FROM app.ai_conversations WHERE tenant_id='$TID'")
call IMP POST /api/assistant '{"q":"domanda in impersonazione"}' >/dev/null
N1=$(sql "SELECT count(*) FROM app.ai_conversations WHERE tenant_id='$TID'")
curl -s -o /dev/null -b "$J/IMP" -c "$J/IMP" -H "x-csrf-token: $(csrf IMP)" -H 'content-type: application/json' -X POST "$BASE/api/impersonate/stop"
N2=$(sql "SELECT count(*) FROM app.ai_conversations WHERE tenant_id='$TID'")
[ "$N1" = "$((N0+1))" ] && [ "$N2" = "$N0" ] && ok "impersonazione: la domanda va in memoria, la fine dell'impersonazione la cancella" || no "impersonazione memoria" "$N0 $N1 $N2"

echo "== Revisione: le letture dell'AI non scrivono la rotazione dei reperibili =="
# due gruppi identici con una rotazione oraria vera e uno stato vecchio di 3 ore: l'AI legge SOLO il gruppo A
rotg(){ sql "INSERT INTO app.alarm_groups(tenant_id,name,oncall_mode,oncall_type,oncall_shift) VALUES('$TID','$1','turni','hourly',1) RETURNING id"; }
GA=$(rotg "Rotazione A $R"); GB=$(rotg "Rotazione B $R")
for g in "$GA" "$GB"; do
  sql "INSERT INTO app.alarm_group_members(tenant_id,group_id,user_id,position) VALUES('$TID','$g','$O',1),('$TID','$g','$RS',2)" >/dev/null
  sql "INSERT INTO app.esc_rotation_state(tenant_id,group_id,position,shift_start,seeded_from) VALUES('$TID','$g',0,now()-interval '3 hours 10 minutes','native')" >/dev/null
done
ROT(){ sql "SELECT position||'|'||shift_start||'|'||updated_at FROM app.esc_rotation_state WHERE tenant_id='$TID' AND group_id='$1'"; }
RA0=$(ROT "$GA"); RB0=$(ROT "$GB")
ag A "USA:query_oncall|gruppo=rotazione a" >/dev/null
call A POST /api/assistant "{\"q\":\"chi è reperibile adesso nella rotazione A? USA:query_oncall|gruppo=rotazione a\"}" >/dev/null
ag O "USA:query_oncall|gruppo=rotazione a" >/dev/null
[ "$(ROT "$GA")" = "$RA0" ] && [ "$(ROT "$GB")" = "$RB0" ] && ok "dopo 3 letture dell'AI la riga della rotazione (posizione, inizio turno, aggiornamento) è identica" || no "rotazione scritta da una lettura" "$RA0 -> $(ROT "$GA")"
# un nuovo membro in entrambi i gruppi: il reperibile calcolato deve essere lo stesso nel gruppo letto dall'AI e in
# quello mai letto (prima della revisione la lettura fissava la posizione con i membri di allora)
for g in "$GA" "$GB"; do sql "INSERT INTO app.alarm_group_members(tenant_id,group_id,user_id,position) VALUES('$TID','$g','$W2',3)" >/dev/null; done
X=$(call A GET /api/oncall-now-native)
python - "$X" "Rotazione A $R" "Rotazione B $R" <<'PYC' && ok "dopo il cambio dei membri il gruppo letto dall'AI chiama la stessa persona del gruppo mai letto" || no "reperibile diverso dopo la lettura" "$(echo "$X" | head -c 400)"
import sys,json; d=json.loads(sys.argv[1]); g={x['group']:x['oncall'] for x in d['groups']}
assert g[sys.argv[2]]==g[sys.argv[3]] and len(g[sys.argv[2]])==1, g
PYC
[ "$(ROT "$GA")" = "$RA0" ] && ok "anche la lettura della Centrale non scrive la rotazione" || no "rotazione scritta dalla Centrale" "-"

echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ]
