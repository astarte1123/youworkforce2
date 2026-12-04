#!/usr/bin/env bash
# Lotto 3 AI «Documenti» (P1-2 + report per ambito, 01/12/2026). Con un FINTO fornitore OpenAI-compatibile locale
# che registra ogni richiesta (nessuna chiamata a fornitori reali, nessun dato reale fuori):
#  - rapporto post-incidente: fatti calcolati dal codice uguali al DB (orari, durate, chi ha preso in carico e
#    chiuso, passi della catena di avviso, persone per nome, cronologia), sezioni «DA COMPILARE», fonti
#    verificate e riferimenti inventati tolti, numeri non nei fatti segnalati
#  - salvataggio solo da una persona, con chi firma; versioni senza sovrascrittura (409 con versione vecchia,
#    il ruolo applicativo non può modificare); marchio dell'AI solo con l'impronta (falso, di un'altra persona,
#    non dichiarato, modificato)
#  - art. 9: uomo a terra e allarme da battito con fornitore esterno spenti con il motivo, nulla al fornitore;
#    in sede consentiti
#  - sedi, permessi, stato dell'allarme, altra azienda (404, nulla al fornitore), RLS
#  - report per ambito: ogni ambito seleziona i suoi dati, cifre dal codice uguali al DB, numeri inventati del
#    commento segnalati, permesso dell'ambito, modulo spento rifiutato, art. 9 nei report
#  - al fornitore mai email, telefoni (anche «333-1234567», «(02) 1234567», «+39 333-…») o coordinate; date e orari
#    restano; con un fornitore esterno nessun testo libero (note, esito); risposta vuota/troncata/senza sezioni = errore;
#  - revisione: impronta dei fatti (409 se cambiano tra bozza e firma), versione e impronta obbligatorie, marchio
#    per sezione e portato avanti nelle versioni, firma fotografata, gara tra due firme, completed_at degli
#    interventi, export GDPR di chi è citato, giro in console vero (Chrome senza finestra, se disponibile);
#    l'AI non cambia mai lo stato degli allarmi
# Due aziende usa-e-getta (eliminate alla fine). Nessuna modifica ad acme.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
MPORT="${MPORT:-9094}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" 2>&1 | head -1 | tr -d '\r'; }
J=$(mktemp -d)
cat > "$J/mock.py" <<'PY'
import http.server, socketserver, json, re, sys
PORT, LOG, MODE = int(sys.argv[1]), sys.argv[2], sys.argv[3]
class S(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_POST(self):
        raw=self.rfile.read(int(self.headers.get('content-length',0))).decode('utf-8','ignore')
        with open(LOG,'a',encoding='utf-8') as f: f.write(raw.replace('\n',' ')+'\n')
        mode=open(MODE,encoding='utf-8').read().strip()
        if mode=='empty': return self.msg("", "stop")
        if mode=='trunc': return self.msg("## COSA_E_SUCCESSO\nIl lavora", "length")
        msgs=json.loads(raw)['messages']
        user=' '.join((m.get('content') or '') for m in msgs)
        if 'RAPPORTO POST-INCIDENTE' in user:
            if mode=='nosec': return self.msg("Non ho abbastanza dati per scrivere il rapporto.", "stop")
            refs=re.findall(r'"rif":"([A-Z][0-9]+)"', user)
            T=[r for r in refs if r.startswith('T')]; P=[r for r in refs if r.startswith('P')]
            lines=["## COSA_E_SUCCESSO", "Il lavoratore ha chiesto aiuto con l'SOS [%s] [%s]" % (T[0], P[0]),
                   "La reperibile è stata avvisata alle 23:59, presa in carico dopo 4 minuti [%s] [T99]" % (T[1] if len(T)>1 else T[0]),
                   "## ESITO", "Chiuso come falso allarme [%s]" % T[-1],
                   "## FATTORI_CONTRIBUTIVI", "DA COMPILARE"]
            return self.msg("\n".join(lines), "stop")
        if 'COMMENTO di un report' in user:
            u=msgs[-1]['content']; k='Dati calcolati dal sistema:\n'
            f=json.loads(u[u.index(k)+len(k):]); v=f['cifre'][0]['valore']
            return self.msg("Nel periodo la prima cifra vale %s. Numero inventato: 987654." % v, "stop")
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
lastu(){ last | python -c "import sys,json;print(' '.join(m.get('content') or '' for m in json.load(sys.stdin)['messages']))"; }
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SACSRF=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SACSRF" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="aid$R"; SLUG2="aidb$R"
TID=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG\",\"name\":\"Ai documenti $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"gps\",\"assistant\",\"giri\",\"interventi\",\"consuntivi\",\"iot\"]}" | py "d.get('id','')")
TID2=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG2\",\"name\":\"Ai documenti B $R\",\"admin_email\":\"a@$SLUG2.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"assistant\"]}" | py "d.get('id','')")
cleanup(){ kill $MOCK 2>/dev/null
  for x in "$TID:$SLUG" "$TID2:$SLUG2"; do t=${x%%:*}; s=${x#*:}; [ -n "$t" ] && curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SACSRF" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$t" -d "{\"slug\":\"$s\"}"; done
  rm -rf "$J"; }
trap cleanup EXIT
[ -n "$TID" ] && [ -n "$TID2" ] || { echo "FAIL crea tenant"; exit 1; }
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"api_key\":\"sk-mock\",\"chat_path\":\"/v1/chat/completions\"}" >/dev/null
SA POST "/api/superadmin/tenants/$TID2/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"api_key\":\"sk-mock\",\"chat_path\":\"/v1/chat/completions\"}" >/dev/null
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: ${4:-$SLUG}" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
login A "a@$SLUG.test" DirectPass9
call A POST /api/settings/params '{"key":"ai.richieste_utente_minuto","value":120}' >/dev/null
for f in incident_report agent; do call A POST /api/ai/features "{\"feature\":\"$f\",\"enabled\":true,\"privacy_ack\":true}" >/dev/null; done
mk(){ call A POST /api/users "{\"email\":\"$1\",\"role\":\"$2\",\"password\":\"WorkPass9x\"}" | py "d.get('id','')"; }
AID=$(sql "SELECT id FROM app.users WHERE tenant_id='$TID' AND email='a@$SLUG.test'")
W=$(mk "mario.bianchi@$SLUG.test" lavoratore); RP=$(mk "rita.rossi@$SLUG.test" reperibile)
OP=$(mk "op@$SLUG.test" operatore); OP2=$(mk "op2@$SLUG.test" operatore)
sql "UPDATE app.users SET full_name='Anna Admin' WHERE id='$AID'" >/dev/null
sql "UPDATE app.users SET full_name='Mario Bianchi', phone='+393337654321' WHERE id='$W'" >/dev/null
RPH="+39333$R"
sql "UPDATE app.users SET full_name='Rita Rossi', phone='$RPH' WHERE id='$RP'" >/dev/null
sql "UPDATE app.users SET full_name='Ugo Operatore' WHERE id='$OP'" >/dev/null
login O "op@$SLUG.test" WorkPass9x; login O2 "op2@$SLUG.test" WorkPass9x; login L "mario.bianchi@$SLUG.test" WorkPass9x
SN=$(call A POST /api/sites '{"name":"Magazzino Nord"}' | py "d['id']"); SS=$(call A POST /api/sites '{"name":"Deposito Sud"}' | py "d['id']")
call A POST "/api/users/$OP/sites" "{\"site_ids\":[\"$SN\"]}" >/dev/null
call A POST "/api/users/$OP2/sites" "{\"site_ids\":[\"$SS\"]}" >/dev/null
sql "INSERT INTO app.tenant_oncall_cfg(tenant_id,maintenance_until) VALUES('$TID',now()+interval '1 day') ON CONFLICT (tenant_id) DO UPDATE SET maintenance_until=EXCLUDED.maintenance_until" >/dev/null
DV=$(sql "INSERT INTO app.devices(tenant_id,external_id,source,label,assigned_user,site_id,last_battery,last_seen_at,enabled) VALUES('$TID','bdg-$R','gps','Badge 12','$W','$SN',15,now()-interval '10 minutes',true) RETURNING id")
EV=$(sql "INSERT INTO app.events(tenant_id,source,source_event,idem_key,etype,origin_ts,correlation,device_id,site_id,lat,lon,accuracy_m) VALUES('$TID','gps','g-$R','g-$R','sos',now()-interval '26 hours','aid-s-$R','$DV','$SN',45.46427,9.18951,8) RETURNING id")
# allarme principale: SOS di Mario al Magazzino Nord, avvisi in 2 passi, preso in carico e chiuso da Rita
I1=$(sql "INSERT INTO app.incidents(tenant_id,event_id,site_id,etype,state,priority,correlation,opened_at,closed_at,outcome,worker_user_id) VALUES('$TID','$EV','$SN','sos','chiuso',3,'aid-s-$R',now()-interval '26 hours',now()-interval '26 hours'+interval '20 minutes','falso allarme: richiamato al 3331234567, era a 45.46427, 9.18951','$W') RETURNING id")
sql "INSERT INTO app.esc_alert_state(tenant_id,incident_id,step,step_fired_at,status) VALUES('$TID','$I1',1,now()-interval '26 hours'+interval '6 minutes','closed')" >/dev/null
tl(){ sql "INSERT INTO app.incident_timeline(tenant_id,incident_id,kind,detail,at) VALUES('$TID','$1','$2','$3',now()-interval '26 hours'+interval '$4')" >/dev/null; }
tl "$I1" notify_requested '{"etype":"sos"}' '1 second'
tl "$I1" esc_delivery '{"step":0,"channel":"sms"}' '1 minute'
tl "$I1" esc_delivery '{"step":1,"channel":"voice"}' '6 minutes'
tl "$I1" human_ack "{\"by\":\"rita.rossi@$SLUG.test\"}" '8 minutes'
tl "$I1" nota "{\"body\":\"chiamato op@$SLUG.test, risponde al +39 333 1234567, posizione 45.46427, 9.18951\",\"by\":\"op@$SLUG.test\"}" '10 minutes'
tl "$I1" transition "{\"to\":\"chiuso\",\"outcome\":\"falso allarme\",\"by\":\"rita.rossi@$SLUG.test\"}" '20 minutes'
sql "INSERT INTO app.esc_delivery_log(tenant_id,incident_id,step,channel,to_value,state,at) VALUES('$TID','$I1',0,'sms','$RPH','sent',now()-interval '26 hours'+interval '1 minute')" >/dev/null
# art. 9: uomo a terra chiuso; «Sensore critico» nato dal battito chiuso; aperto (stato non valido); SOS al Deposito Sud
IM=$(sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at,closed_at,outcome,worker_user_id) VALUES('$TID','$SN','man_down','chiuso',3,'aid-m-$R',now()-interval '20 hours',now()-interval '19 hours','caduta lieve','$W') RETURNING id")
IH=$(sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at,closed_at,worker_user_id) VALUES('$TID','$SN','sensore_critico','chiuso',2,'iot-$DV-heart_rate-sensore_critico',now()-interval '10 hours',now()-interval '9 hours','$W') RETURNING id")
tl "$IM" notify_requested '{"etype":"man_down"}' '6 hours'
PHN="richiamato al 333-1234567, poi +39 333-7654321, centralino (02) 1234567, cellulare 333/1234567, fisso 345.1234567, estero +39 (0)2 1234 5678; visita del 30/11/2026 20:33"
tl "$IM" nota "{\"body\":\"Nota di prova: $PHN\",\"by\":\"op@$SLUG.test\"}" '6 hours 5 minutes'
tl "$IH" notify_requested '{}' '16 hours'
IO=$(sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at) VALUES('$TID','$SN','geofence_uscita','aperto',2,'aid-o-$R',now()-interval '1 hour') RETURNING id")
ISS=$(sql "INSERT INTO app.incidents(tenant_id,site_id,etype,state,priority,correlation,opened_at) VALUES('$TID','$SS','sos','preso_in_carico',3,'aid-ss-$R',now()-interval '3 hours') RETURNING id")
IB=$(sql "INSERT INTO app.incidents(tenant_id,etype,state,priority,correlation,opened_at,closed_at) VALUES('$TID2','sos','chiuso',3,'aid-b-$R',now()-interval '5 hours',now()-interval '4 hours') RETURNING id")

snap(){ sql "SELECT md5(coalesce((SELECT string_agg(id||state||version||coalesce(assigned_user::text,'')||coalesce(outcome,'')||coalesce(closed_at::text,''),',' ORDER BY id) FROM app.incidents WHERE tenant_id IN ('$TID','$TID2')),'')
  || coalesce((SELECT string_agg(incident_id||status||step||coalesce(step_fired_at::text,'')||repeat_count,',' ORDER BY incident_id) FROM app.esc_alert_state WHERE tenant_id='$TID'),'')
  || (SELECT count(*)::text FROM app.incident_timeline WHERE tenant_id IN ('$TID','$TID2'))
  || (SELECT count(*)::text FROM app.esc_delivery_log WHERE tenant_id='$TID'))"; }
BEFORE=$(snap)

echo "== Rapporto post-incidente: fatti calcolati dal codice =="
F=$(call A GET "/api/incidents/$I1/report")
echo "$F" > "$J/facts.json"
python - "$J/facts.json" "$(sql "SELECT floor(extract(epoch from opened_at))::bigint||' '||floor(extract(epoch from closed_at))::bigint FROM app.incidents WHERE id='$I1' AND tenant_id='$TID'")" \
  "$(sql "SELECT floor(extract(epoch from min(at)))::bigint FROM app.incident_timeline WHERE tenant_id='$TID' AND incident_id='$I1' AND kind='human_ack'")" \
  "$(sql "SELECT floor(extract(epoch from min(at)))::bigint FROM app.incident_timeline WHERE tenant_id='$TID' AND incident_id='$I1' AND kind='esc_delivery'")" \
  "$(sql "SELECT string_agg(id::text,',' ORDER BY at,id) FROM app.incident_timeline WHERE tenant_id='$TID' AND incident_id='$I1'")" > "$J/fchk" <<'PYX'
import sys, json, datetime
d=json.load(open(sys.argv[1],encoding='utf-8')); f=d['facts']; o=f['orari']
op,cl=map(int,sys.argv[2].split()); ack=int(sys.argv[3]); first=int(sys.argv[4]); tl=sys.argv[5].split(',')
ep=lambda s: int(datetime.datetime.fromisoformat(s).timestamp())
src={s['ref']:s for s in d['sources']}
checks={
 'aperto':ep(o['aperto_il'])==op, 'chiuso':ep(o['chiuso_il'])==cl, 'presa':ep(o['preso_in_carico_il'])==ack, 'primo':ep(o['primo_avviso_il'])==first,
 'da':o['preso_in_carico_da']=='Rita Rossi' and o['chiuso_da']=='Rita Rossi',
 'durate':f['durate']['dall_apertura_alla_presa_in_carico']=='8 minuti' and f['durate']['dal_primo_avviso_alla_presa_in_carico']=='7 minuti' and f['durate']['dall_apertura_alla_chiusura']=='20 minuti',
 'catena':f['catena_di_avviso']['avvisi_inviati']==2 and f['catena_di_avviso']['passi_avvisati']==2 and f['catena_di_avviso']['rete_di_ultima_istanza']=='no',
 'cron':[src[x['rif']]['id'] for x in f['cronologia']]==tl,
 'persone':{p['nome']:p['ruolo_nell_allarme'] for p in f['persone_coinvolte']}=={'Mario Bianchi':'lavoratore','Rita Rossi':'ha preso in carico, ha chiuso, avvisato dalla catena di avviso','Ugo Operatore':'ha scritto una nota'},
 'noemail':'@' not in json.dumps(f),
 'stato':d['can_report'] is True and d['latest_version']==0 and d['ai']['on'] is True,
}
print(' '.join(k for k,v in checks.items() if not v) or 'OK')
PYX
[ "$(cat "$J/fchk")" = "OK" ] && ok "fatti uguali al DB: aperto, primo avviso, presa in carico e chiusura (orari e da chi), durate, catena (2 passi, 2 avvisi), cronologia con gli id veri, persone per nome" || no "fatti" "$(cat "$J/fchk") $(echo "$F" | head -c 300)"
echo "$F" | py "'[telefono nascosto]' in json.dumps(d) and '1234567' not in json.dumps(d) and '45.46' not in json.dumps(d) and '9.189' not in json.dumps(d)" | grep -q True \
  && ok "esito e note senza telefoni né coordinate (anche nei dati della pagina)" || no "minimizzazione fatti" "$(echo "$F" | py "d['facts']['esito']")"
X=$(call A GET "/api/incidents/$IO/report"); echo "$X" | py "d['can_report'] is False and 'preso in carico' in d['state_note']" | grep -q True && ok "allarme ancora aperto: rapporto non disponibile, con il motivo" || no "stato aperto" "$X"

echo "== Bozza dell'AI: sezioni, fonti, DA COMPILARE (fornitore esterno, SOS non art. 9) =="
N0=$(nreq); D0=$(sql "SELECT count(*) FROM app.ai_drafts WHERE tenant_id='$TID' AND kind='rapporto'")
X=$(call A POST "/api/incidents/$I1/report/ai"); echo "$X" > "$J/ai.json"; U=$(lastu)
[ "$(nreq)" = "$((N0+1))" ] && echo "$X" | py "d['provider_label']=='OpenAI' and [s['key'] for s in d['sections']]==['accaduto','esito','fattori','azioni']" | grep -q True \
  && ok "bozza: una richiesta, quattro sezioni nell'ordine, fornitore in chiaro" || no "bozza" "$(echo "$X" | head -c 300)"
echo "$X" | py "(lambda s: s[0]['lines'][0]['refs']==['T1','P1'] and s[0]['lines'][1]['refs']==['T2'] and d['dropped_refs']==1 and s[0]['dropped_refs']==1)(d['sections'])" | grep -q True \
  && ok "fonti verificate sui riferimenti veri; [T99] inventato tolto e contato" || no "fonti" "$(echo "$X" | py "d['sections'][0]")"
echo "$X" | py "(lambda s: s[2]['todo'] and s[2]['text']=='DA COMPILARE' and s[3]['todo'] and s[3]['text']=='DA COMPILARE' and not s[1]['todo'] and s[2]['draft_id'] is None)(d['sections'])" | grep -q True \
  && ok "sezioni senza dati «DA COMPILARE» (scritta dall'AI o mancante), senza impronta" || no "da compilare" "$(echo "$X" | py "[(s['key'],s['todo'],s['text']) for s in d['sections']]")"
echo "$X" | py "'23:59' in d['sections'][0]['numbers_to_check'] and '4' in d['sections'][0]['numbers_to_check'] and d['sections'][1]['numbers_to_check']==[]" | grep -q True \
  && ok "numeri non presenti nei fatti segnalati da verificare (23:59, «dopo 4 minuti» inventato)" || no "numeri" "$(echo "$X" | py "[s['numbers_to_check'] for s in d['sections']]")"
echo "$X" | py "d['free_text'] is False" | grep -q True && echo "$U" | grep -q "testo libero non inviato al fornitore AI esterno" && echo "$U" | grep -q "note, esito e testi liberi della cronologia NON sono nei dati" \
  && ! echo "$U" | grep -qi "risponde al\|richiamato\|falso allarme\|pressione" \
  && ok "fornitore esterno: nota ed esito NON inviati (solo dati strutturati), con l'avvertenza al modello" || no "testi liberi esterni" "$(echo "$U" | grep -o '"dettaglio":"[^"]*"' | head -5)"
[ "$(sql "SELECT count(*) FROM app.ai_drafts WHERE tenant_id='$TID' AND kind='rapporto' AND incident_id='$I1'")" = "$((D0+2))" ] && ok "impronte delle 2 sezioni dell'AI registrate (mai il testo)" || no "impronte" "$(sql "SELECT count(*) FROM app.ai_drafts WHERE tenant_id='$TID'")"
echo "$U" | grep -q '"nome":"Rita Rossi"' && echo "$U" | grep -q '"tipo_allarme":"SOS' && ! echo "$U" | grep -q '"sos"\|"chiuso"' \
  && ok "al fornitore nomi ed etichette in parole (mai codici)" || no "etichette" "$(echo "$U" | grep -o '"tipo_allarme":"[^"]*"')"
! grep -q "@$SLUG" "$J/req.log" && ! grep -q "1234567\|7654321\|$R\"" "$J/req.log" && ! grep -q "45\.46\|9\.189" "$J/req.log" \
  && ok "al fornitore niente email, telefoni (della nota, dell'esito, delle persone) né coordinate" || no "minimizzazione" "$(grep -o "[a-z.]*@$SLUG[a-z.]*\|333[0-9 ]*\|45\.46[0-9]*" "$J/req.log" | sort -u | head -5)"

echo "== Firma e salvataggio, versioni, marchio dell'AI =="
FSHA=$(echo "$X" | py "d['facts_sha']")
[ "$(call A GET "/api/incidents/$I1/report" | py "d['facts_sha']")" = "$FSHA" ] && ok "impronta dei fatti uguale tra pagina e bozza (dati fermi)" || no "impronta" "$FSHA"
# un nuovo assegnatario tra la bozza e la firma sposta i riferimenti delle persone: la firma si ferma
sql "UPDATE app.incidents SET assigned_user='$OP2' WHERE id='$I1' AND tenant_id='$TID'" >/dev/null
E=$(call A POST "/api/incidents/$I1/reports" "{\"expected_version\":0,\"facts_sha\":\"$FSHA\",\"sections\":[{\"key\":\"accaduto\",\"text\":\"x\"}]}")
C=$(code A POST "/api/incidents/$I1/reports" "{\"expected_version\":0,\"facts_sha\":\"$FSHA\",\"sections\":[{\"key\":\"accaduto\",\"text\":\"x\"}]}")
F2=$(call A GET "/api/incidents/$I1/report")
sql "UPDATE app.incidents SET assigned_user=NULL WHERE id='$I1' AND tenant_id='$TID'" >/dev/null
[ "$C" = "409" ] && echo "$E" | grep -q "cambiati" && echo "$F2" | py "d['facts_sha']!='$FSHA' and any(p['nome']=='op2@$SLUG.test' or 'assegnatario' in p['ruolo_nell_allarme'] for p in d['facts']['persone_coinvolte'])" | grep -q True \
  && [ "$(sql "SELECT count(*) FROM app.incident_reports WHERE incident_id='$I1'")" = "0" ] \
  && ok "nuovo assegnatario tra bozza e firma: 409 «i dati sono cambiati», nulla salvato" || no "fatti cambiati" "$C $E"
C1=$(code A POST "/api/incidents/$I1/reports" "{\"facts_sha\":\"$FSHA\",\"sections\":[]}"); C2=$(code A POST "/api/incidents/$I1/reports" '{"expected_version":0,"sections":[]}')
[ "$C1" = "400" ] && [ "$C2" = "400" ] && ok "versione di partenza e impronta dei fatti obbligatorie (400 senza)" || no "obbligatori" "$C1 $C2"
SAVE=$(echo "$X" | python -c "
import sys,json; d=json.load(sys.stdin); s={x['key']:x for x in d['sections']}
print(json.dumps({'expected_version':0,'facts_sha':d['facts_sha'],'sections':[
 {'key':'accaduto','text':s['accaduto']['text'],'draft_id':s['accaduto']['draft_id']},
 {'key':'esito','text':s['esito']['text']+' Verificato con la reperibile.','draft_id':s['esito']['draft_id']},
 {'key':'fattori','text':'Badge premuto per errore durante il carico [T5] [T77]'},
 {'key':'azioni','text':''}]}))")
SV=$(call A POST "/api/incidents/$I1/reports" "$SAVE"); RID=$(echo "$SV" | py "d.get('id','')")
echo "$SV" | py "(lambda r,s: d['version']==1 and s['accaduto']['ai']=={'provider':'OpenAI','edited':False} and s['esito']['ai']['edited'] is True and s['fattori']['ai'] is None and s['fattori']['lines'][0]['refs']==['T5'] and s['fattori']['dropped_refs']==1 and s['azioni']['todo'] and r['signer']=='Anna Admin')(d['report'],{x['key']:x for x in d['report']['sections']})" | grep -q True \
  && ok "salvato v1 firmato da chi è collegato: testo dell'AI, dell'AI modificato da chi firma, della persona (fonti verificate anche qui), da compilare" || no "salvataggio" "$(echo "$SV" | head -c 400)"
[ "$(sql "SELECT signed_by||'|'||signer_name||'|'||version||'|'||ai_sections||'|'||ai_edited||'|'||ai_provider FROM app.incident_reports WHERE id='$RID' AND tenant_id='$TID'")" = "$AID|Anna Admin|1|2|1|OpenAI" ] \
  && ok "nel DB: chi firma (id e nome), versione, sezioni dell'AI e modificate, fornitore" || no "riga DB" "$(sql "SELECT signed_by||'|'||signer_name||'|'||version||'|'||ai_sections||'|'||ai_edited FROM app.incident_reports WHERE id='$RID'")"
sql "SELECT facts::text FROM app.incident_reports WHERE id='$RID' AND tenant_id='$TID'" | grep -q '"fonti"' && ok "fatti ricalcolati dal core e salvati con le fonti" || no "fatti salvati" "-"
S1=$(sql "SELECT md5(sections::text||facts::text) FROM app.incident_reports WHERE id='$RID'")
C=$(code A POST "/api/incidents/$I1/reports" "{\"expected_version\":0,\"facts_sha\":\"$FSHA\",\"sections\":[{\"key\":\"accaduto\",\"text\":\"altro\"}]}")
[ "$C" = "409" ] && ok "versione vecchia (expected 0 con v1 salvata): 409, nessuna sovrascrittura silenziosa" || no "409" "$C"
FAKE=$(python -c "import uuid;print(uuid.uuid4())")
C=$(code A POST "/api/incidents/$I1/reports" "{\"expected_version\":1,\"facts_sha\":\"$FSHA\",\"sections\":[{\"key\":\"accaduto\",\"text\":\"Testo qualsiasi\",\"draft_id\":\"$FAKE\"}]}")
[ "$C" = "400" ] && ok "marchio dell'AI falso (impronta inesistente): rifiutato" || no "impronta falsa" "$C"
XO=$(call O POST "/api/incidents/$I1/report/ai"); OD=$(echo "$XO" | py "d['sections'][0]['draft_id']"); OT=$(echo "$XO" | py "json.dumps(d['sections'][0]['text'])")
C=$(code A POST "/api/incidents/$I1/reports" "{\"expected_version\":1,\"facts_sha\":\"$FSHA\",\"sections\":[{\"key\":\"accaduto\",\"text\":$OT,\"draft_id\":\"$OD\"}]}")
[ "$C" = "400" ] && ok "impronta di un'altra persona: rifiutata" || no "impronta altrui" "$C"
AD=$(echo "$X" | py "d['sections'][0]['draft_id']"); AT=$(echo "$X" | py "json.dumps(d['sections'][0]['text'])")
E=$(call A POST "/api/incidents/$I1/reports" "{\"expected_version\":1,\"facts_sha\":\"$FSHA\",\"sections\":[{\"key\":\"esito\",\"text\":$AT,\"draft_id\":\"$AD\"}]}")
echo "$E" | grep -q "un'altra sezione" && ok "impronta della sezione «Cosa è successo» usata in «Esito»: rifiutata" || no "sezione" "$E"
BIG=$(python -c "import json;print(json.dumps({'expected_version':1,'facts_sha':'$FSHA','sections':[{'key':k,'text':('\"'*995+chr(10))*4} for k in ['accaduto','esito','fattori','azioni']]}))")
echo "$BIG" > "$J/big.json"; E=$(curl -s -b "$J/A" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf A)" -H 'content-type: application/json' -X POST "$BASE/api/incidents/$I1/reports" --data-binary @"$J/big.json"); echo "$E" | grep -q "troppo lungo" && ok "rapporto oltre il limite del database: 400 in parole («troppo lungo»)" || no "40000" "$(echo "$E" | head -c 200)"
SV2=$(call A POST "/api/incidents/$I1/reports" "{\"expected_version\":1,\"facts_sha\":\"$FSHA\",\"sections\":[{\"key\":\"accaduto\",\"text\":$OT},{\"key\":\"esito\",\"text\":\"Chiuso, nessun danno.\"}]}")
echo "$SV2" | py "d['version']==2 and d['report']['sections'][0]['ai']=={'provider':'OpenAI','edited':False} and d['report']['sections'][1]['ai']=={'provider':'OpenAI','edited':True} and d['report']['sections'][2]['ai'] is None" | grep -q True \
  && ok "v2: testo dell'AI salvato senza dichiararlo resta marcato; «Esito» (dell'AI nella v1) riscritto = «modificato da chi firma»; testo della persona senza marchio" || no "non dichiarato" "$(echo "$SV2" | py "[s['ai'] for s in d['report']['sections']]")"
[ "$(sql "SELECT md5(sections::text||facts::text) FROM app.incident_reports WHERE id='$RID'")" = "$S1" ] && [ "$(sql "SELECT count(*) FROM app.incident_reports WHERE tenant_id='$TID' AND incident_id='$I1'")" = "2" ] \
  && ok "v1 identica dopo la v2: due versioni, nessuna sovrascritta" || no "versioni" "-"
L=$(call O GET "/api/incidents/$I1/reports"); echo "$L" | py "[x['version'] for x in d]==[2,1] and d[1]['signer']=='Anna Admin'" | grep -q True \
  && ok "la scheda dell'allarme legge le versioni (dalla più recente), anche l'operatore della sede" || no "elenco" "$(echo "$L" | head -c 200)"
RLS=$(docker exec -i ywdb psql -U postgres -d youworkforce -tA <<SQL 2>&1 | tr -d '\r' | tr '\n' ' '
BEGIN; SET LOCAL ROLE app_rt; SELECT set_config('app.current_tenant','$TID2',true);
SELECT count(*) FROM app.incident_reports WHERE id='$RID';
SELECT set_config('app.current_tenant','$TID',true);
SELECT count(*) FROM app.incident_reports WHERE id='$RID';
UPDATE app.incident_reports SET sections='[]' WHERE id='$RID'; ROLLBACK;
SQL
)
echo "$RLS" | grep -q "$TID2 0 $TID 1" && echo "$RLS" | grep -qi "permission denied" && ok "RLS: l'altra azienda vede 0 righe; il ruolo applicativo non può modificare un rapporto firmato" || no "RLS" "$RLS"
[ "$(sql "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='incident_report_saved'")" = "2" ] && ok "registro attività: 2 rapporti firmati" || no "audit" "-"
# firma fotografata: nome e ruolo di allora anche se la persona cambia nome dopo
sql "UPDATE app.users SET full_name='Anna Cambiata' WHERE id='$AID'" >/dev/null
L=$(call O GET "/api/incidents/$I1/reports"); sql "UPDATE app.users SET full_name='Anna Admin' WHERE id='$AID'" >/dev/null
echo "$L" | py "all(x['signer']=='Anna Admin' and x['signer_role']=='Amministratore' for x in d)" | grep -q True \
  && [ "$(sql "SELECT signer_role FROM app.incident_reports WHERE id='$RID'")" = "Amministratore" ] && ok "firma fotografata: nome e ruolo di chi ha firmato restano quelli della firma" || no "firma" "$(echo "$L" | head -c 200)"
# «Nuova versione»: testo della v2 proposto con i riferimenti aggiornati e marchio dell'AI portato avanti
F3=$(call A GET "/api/incidents/$I1/report")
echo "$F3" | OT="$OT" python -c "import sys,json,os;d=json.load(sys.stdin);print(d['latest_version']==2 and d['sections'][0]['prev_ai']['provider']=='OpenAI' and d['sections'][0]['text']==json.loads(os.environ['OT']) and d['sections'][1]['text']=='Chiuso, nessun danno.')" | grep -q True \
  && ok "nuova versione: si parte dal testo della v2 (stesse fonti) con il suo marchio dell'AI" || no "precompilato" "$(echo "$F3" | py "d['sections']" | head -c 300)"
SAVE3=$(echo "$F3" | python -c "import sys,json;d=json.load(sys.stdin);print(json.dumps({'expected_version':2,'facts_sha':d['facts_sha'],'sections':[{'key':x['key'],'text':x['text']} for x in d['sections']]}))")
SV3=$(call A POST "/api/incidents/$I1/reports" "$SAVE3")
echo "$SV3" | py "(lambda s: d['version']==3 and s['accaduto']['ai']=={'provider':'OpenAI','edited':False} and s['esito']['ai']=={'provider':'OpenAI','edited':True} and s['fattori']['ai'] is None and s['accaduto']['lines'][0]['sources'][0]['kind']=='timeline')({x['key']:x for x in d['report']['sections']})" | grep -q True \
  && ok "v3 senza nuova bozza: marchio dell'AI portato avanti dalla v2; fonti salvate con tipo e id veri" || no "marchio portato" "$(echo "$SV3" | head -c 400)"
# gara: due firme sulla stessa versione nello stesso momento, una sola passa (i due codici vanno su
# righe separate prima di ordinarli: «409200» su una riga sola falliva quando vinceva la seconda)
F4=$(call A GET "/api/incidents/$I1/report" | py "d['facts_sha']"); BODY="{\"expected_version\":3,\"facts_sha\":\"$F4\",\"sections\":[{\"key\":\"accaduto\",\"text\":\"Gara\"}]}"
code A POST "/api/incidents/$I1/reports" "$BODY" > "$J/r1" & P1=$!; code A POST "/api/incidents/$I1/reports" "$BODY" > "$J/r2" & P2=$!; wait $P1 $P2
[ "$(printf '%s\n%s\n' "$(cat "$J/r1")" "$(cat "$J/r2")" | sort | tr -d '\n')" = "200409" ] && [ "$(sql "SELECT count(*) FROM app.incident_reports WHERE tenant_id='$TID' AND incident_id='$I1' AND version=4")" = "1" ] \
  && ok "due firme contemporanee sulla stessa versione: una salvata (v4), l'altra 409" || no "gara" "$(cat "$J/r1") $(cat "$J/r2")"

echo "== Art. 9: fornitore esterno =="
N0=$(nreq); U0=$(sql "SELECT count(*) FROM app.ai_usage WHERE tenant_id='$TID'")
F=$(call A GET "/api/incidents/$IM/report"); C1=$(code A POST "/api/incidents/$IM/report/ai"); C2=$(code A POST "/api/incidents/$IH/report/ai")
echo "$F" | py "d['ai']['on'] is False and 'art. 9' in d['ai']['off_reason'] and 'OpenAI' in d['ai']['off_reason']" | grep -q True && [ "$C1" = "403" ] && [ "$C2" = "403" ] \
  && [ "$(nreq)" = "$N0" ] && [ "$(sql "SELECT count(*) FROM app.ai_usage WHERE tenant_id='$TID'")" = "$U0" ] \
  && ok "uomo a terra e allarme da battito: bozza spenta con il motivo (403), nulla al fornitore, nessun consumo" || no "art. 9 esterno" "$C1 $C2 $(echo "$F" | py "d['ai']")"
FM=$(echo "$F" | py "d['facts_sha']")
C=$(code A POST "/api/incidents/$IM/reports" "{\"expected_version\":0,\"facts_sha\":\"$FM\",\"sections\":[{\"key\":\"accaduto\",\"text\":\"Caduta nel magazzino [T1]\"}]}")
[ "$C" = "200" ] && ok "art. 9: il rapporto si scrive e si firma senza AI" || no "art9 manuale" "$C"

echo "== Sedi, permessi, altra azienda, stato =="
N0=$(nreq)
C1=$(code O2 POST "/api/incidents/$I1/report/ai"); C2=$(code O2 GET "/api/incidents/$I1/reports"); C3=$(code O POST "/api/incidents/$ISS/report/ai")
[ "$C1" = "403" ] && [ "$C2" = "403" ] && [ "$C3" = "403" ] && [ "$(nreq)" = "$N0" ] && ok "sedi: allarme di un'altra sede rifiutato (bozza e lettura), nulla al fornitore" || no "sedi" "$C1 $C2 $C3"
C1=$(code L POST "/api/incidents/$I1/report/ai"); C2=$(code L GET "/api/incidents/$I1/report"); C3=$(code L POST "/api/incidents/$I1/reports" '{"sections":[]}')
[ "$C1" = "403" ] && [ "$C2" = "403" ] && [ "$C3" = "403" ] && ok "lavoratore (senza gestione allarmi): bozza, dati e firma rifiutati" || no "permesso" "$C1 $C2 $C3"
C1=$(code A POST "/api/incidents/$IB/report/ai"); C2=$(code A GET "/api/incidents/$IB/reports"); C3=$(code A POST "/api/incidents/$IB/reports" '{"sections":[]}'); C4=$(code A GET "/api/incidents/$IB/report")
[ "$C1" = "404" ] && [ "$C2" = "404" ] && [ "$C3" = "404" ] && [ "$C4" = "404" ] && [ "$(nreq)" = "$N0" ] && [ "$(sql "SELECT count(*) FROM app.incident_reports WHERE incident_id='$IB'")" = "0" ] \
  && ok "allarme di un'altra azienda: 404 ovunque, nulla al fornitore, nulla salvato" || no "altra azienda" "$C1 $C2 $C3 $C4"
C1=$(code A POST "/api/incidents/$IO/report/ai"); C2=$(code A POST "/api/incidents/$IO/reports" '{"sections":[]}')
[ "$C1" = "409" ] && [ "$C2" = "409" ] && [ "$(nreq)" = "$N0" ] && ok "allarme ancora aperto: bozza e firma rifiutate (409), nulla al fornitore" || no "stato" "$C1 $C2"

echo "== Risposte non utilizzabili =="
D0=$(sql "SELECT count(*) FROM app.ai_drafts WHERE tenant_id='$TID'")
mode empty; E1=$(call A POST "/api/incidents/$I1/report/ai"); C1=$(code A POST "/api/incidents/$I1/report/ai")
mode trunc; E2=$(call A POST "/api/incidents/$I1/report/ai")
mode nosec; E3=$(call A POST "/api/incidents/$I1/report/ai"); C3=$(code A POST "/api/incidents/$I1/report/ai"); mode normal
echo "$E1" | grep -q "vuota" && echo "$E2" | grep -q "interrotta" && echo "$E3" | grep -q "sezioni" && [ "$C1" = "502" ] && [ "$C3" = "502" ] \
  && [ "$(sql "SELECT count(*) FROM app.ai_drafts WHERE tenant_id='$TID'")" = "$D0" ] \
  && ok "risposta vuota, troncata o senza sezioni: errore in parole (502), nessuna impronta" || no "errori" "$E1 | $E2 | $E3"

echo "== Art. 9 in sede =="
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"chat_path\":\"/v1/chat/completions\",\"onprem\":true}" >/dev/null
for f in incident_report agent; do call A POST /api/ai/features "{\"feature\":\"$f\",\"enabled\":true,\"privacy_ack\":true}" >/dev/null; done
N0=$(nreq); X=$(call A POST "/api/incidents/$IM/report/ai")
U=$(lastu)
echo "$X" | py "d['provider_label']=='server interno 127.0.0.1' and len(d['sections'])==4 and d['free_text'] is True" | grep -q True && [ "$(nreq)" = "$((N0+1))" ] \
  && ok "con server interno: bozza dell'uomo a terra consentita, note comprese" || no "art9 in sede" "$(echo "$X" | head -c 200)"
echo "$U" | grep -q "Nota di prova" && echo "$U" | grep -q "30/11/2026 20:33" && [ "$(echo "$U" | grep -o "telefono nascosto" | wc -l)" -ge 6 ] \
  && ! echo "$U" | grep -q "1234567\|7654321\|1234 5678\|333-\|333/\|345\." \
  && ok "telefoni nascosti in tutti i formati (333-…, +39 333-…, (02) …, 333/…, 345.…, +39 (0)2 …); data e orario restano" || no "formati telefono" "$(echo "$U" | grep -o 'Nota di prova[^"]*' | head -1)"
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"chat_path\":\"/v1/chat/completions\",\"onprem\":false}" >/dev/null
for f in incident_report agent; do call A POST /api/ai/features "{\"feature\":\"$f\",\"enabled\":true,\"privacy_ack\":true}" >/dev/null; done

echo "== Report per ambito =="
# dati di ogni ambito (periodo: ultimi 30 giorni)
for st in confermato confermato confermato scaduto; do sql "INSERT INTO app.checkins(tenant_id,user_id,site_id,due_at,state) VALUES('$TID','$W','$SN',now()-interval '2 days','$st')" >/dev/null; done
sql "INSERT INTO app.checkins(tenant_id,user_id,site_id,due_at,state) VALUES('$TID','$W','$SS',now()-interval '2 days','scaduto')" >/dev/null
RT=$(sql "INSERT INTO app.patrol_routes(tenant_id,name,site_id) VALUES('$TID','Giro perimetrale','$SN') RETURNING id")
for st in completato completato abbandonata; do sql "INSERT INTO app.patrol_rounds(tenant_id,route_id,user_id,started_at,ended_at,status) VALUES('$TID','$RT','$W',now()-interval '3 days',now()-interval '3 days'+interval '40 minutes','$st')" >/dev/null; done
for i in 1 2 3; do sql "INSERT INTO app.work_orders(tenant_id,title,site_id,state,created_at) VALUES('$TID','Manutenzione $i','$SN','assegnato',now()-interval '4 days')" >/dev/null; done
OW=$(sql "INSERT INTO app.work_orders(tenant_id,title,site_id,state,created_at) VALUES('$TID','Ordine consuntivo','$SN','completato',now()-interval '60 days') RETURNING id")
TS=$(sql "INSERT INTO app.timesheets(tenant_id,user_id,work_order_id,state) VALUES('$TID','$W','$OW','in_revisione') RETURNING id")
sql "INSERT INTO app.timesheet_lines(tenant_id,timesheet_id,activity,work_date,minutes) VALUES('$TID','$TS','Potatura',current_date-1,90),('$TID','$TS','Pulizia',current_date-1,30)" >/dev/null
sql "INSERT INTO app.iot_alerts(tenant_id,device_id,kind,severity,state,metric,message,opened_at) VALUES('$TID','$DV','soglia','warning','aperto','temperature','alta',now()-interval '1 day'),('$TID','$DV','soglia','critical','aperto','heart_rate','battito',now()-interval '1 day')" >/dev/null
SCO=$(call A GET /api/ai/report-scopes)
echo "$SCO" | py "[s['key'] for s in d['scopes']]==['allarmi','checkin','escalation','ronde','interventi','consuntivi','iot','dispositivi'] and len(d['sites'])==2" | grep -q True \
  && ok "amministratore: gli 8 ambiti dei moduli attivi e le sedi del filtro" || no "ambiti" "$(echo "$SCO" | head -c 300)"
scope(){ call A POST /api/ai/reports/generate "{\"scope\":\"$1\",\"days\":30}"; }
val(){ python -c "import sys,json;d=json.load(sys.stdin);c={x['voce']:x['valore'] for x in d['facts']['cifre']};print(c.get(sys.argv[1]))" "$1"; }
NA=$(sql "SELECT count(*) FROM app.incidents i WHERE tenant_id='$TID' AND opened_at >= now()-interval '30 days' AND etype NOT IN ('man_down','immobilita') AND correlation NOT LIKE 'iot-%heart_rate%'")
X=$(scope allarmi); U=$(lastu)
[ "$(echo "$X" | val 'Allarmi aperti nel periodo')" = "$NA" ] && echo "$X" | py "d['art9_excluded']==2 and d['scope']=='allarmi' and '987654' in d['flagged_numbers'] and str(d['facts']['cifre'][0]['valore']) not in d['flagged_numbers'] and not any('Uomo a terra' in v['voce'] for c in d['facts']['classifiche'] for v in c['voci'])" | grep -q True \
  && echo "$U" | grep -q 'periodo_giorni' && ! echo "$U" | grep -q "Uomo a terra\",\|\"Uomo a terra\"" \
  && ok "allarmi: cifre dal codice uguali al DB ($NA), art. 9 escluso con fornitore esterno (2 solo in pagina), numero inventato segnalato" || no "ambito allarmi" "NA=$NA $(echo "$X" | head -c 400)"
X=$(scope checkin); echo "$X" | python -c "import sys,json;d=json.load(sys.stdin);c={x['voce']:x['valore'] for x in d['facts']['cifre']};print(c['Check-in con scadenza nel periodo']==5 and c['Confermati']==3 and c['Scaduti (mancati)']==2 and c['Quota di check-in mancati']=='40%' and c['Persone con almeno un check-in mancato']==1)" | grep -q True \
  && ok "check-in: 5 con scadenza, 3 confermati, 2 mancati (uno al Deposito Sud), quota 40%" || no "ambito checkin" "$(echo "$X" | head -c 300)"
X=$(scope escalation); echo "$X" | python -c "import sys,json;d=json.load(sys.stdin);c={x['voce']:x['valore'] for x in d['facts']['cifre']};print(c['Avvisi inviati']==2 and c['Allarmi arrivati oltre il primo passo']==1 and c['Allarmi con avvisi della catena di avviso']==1)" | grep -q True \
  && ok "escalation: 2 avvisi inviati su 1 allarme, oltre il primo passo" || no "ambito escalation" "$(echo "$X" | head -c 300)"
X=$(scope ronde); echo "$X" | python -c "import sys,json;d=json.load(sys.stdin);c={x['voce']:x['valore'] for x in d['facts']['cifre']};print(c['Ronde iniziate nel periodo']==3 and c['Completate']==2 and c['Abbandonate']==1 and c['Durata mediana di una ronda completata']=='40 minuti')" | grep -q True \
  && ok "ronde: 3 iniziate, 2 completate, 1 abbandonata, durata mediana 40 minuti" || no "ambito ronde" "$(echo "$X" | head -c 300)"
# completati: data di completamento vera (completed_at), non l'ultimo aggiornamento
CL=$(sql "INSERT INTO app.clients(tenant_id,name) VALUES('$TID','Cliente prova') RETURNING id")
OLD=$(sql "INSERT INTO app.work_orders(tenant_id,title,site_id,state,client_id,created_at,completed_at,updated_at) VALUES('$TID','Completato 60 giorni fa','$SN','completato','$CL',now()-interval '70 days',now()-interval '60 days',now()-interval '60 days') RETURNING id")
OC=$(sql "INSERT INTO app.work_orders(tenant_id,title,site_id,state,created_at,work_started_at) VALUES('$TID','Da completare','$SN','in_corso',now()-interval '40 days',now()-interval '1 hour') RETURNING id")
CC=$(code A POST "/api/orders/$OC/complete" '{"version":1,"outcome":"fatto"}')
sql "DELETE FROM app.clients WHERE id='$CL' AND tenant_id='$TID'" >/dev/null
[ "$CC" = "200" ] && [ "$(sql "SELECT (completed_at > now()-interval '5 minutes')::text FROM app.work_orders WHERE id='$OC'")" = "true" ] \
  && [ "$(sql "SELECT (updated_at > now()-interval '5 minutes' AND completed_at < now()-interval '59 days' AND client_id IS NULL)::text FROM app.work_orders WHERE id='$OLD'")" = "true" ] \
  && ok "completamento dalla console: completed_at scritto; cliente cancellato: l'intervento di 60 giorni fa cambia updated_at ma non completed_at" || no "completed_at" "$CC"
X=$(scope interventi); echo "$X" | python -c "import sys,json;d=json.load(sys.stdin);c={x['voce']:x['valore'] for x in d['facts']['cifre']};print(c['Interventi creati nel periodo']==3 and c['Completati nel periodo']==1)" | grep -q True \
  && ok "interventi: 3 creati nel periodo, 1 completato nel periodo (quello di 60 giorni fa, appena toccato dalla cancellazione del cliente, no)" || no "ambito interventi" "$(echo "$X" | head -c 300)"
X=$(scope consuntivi); echo "$X" | python -c "import sys,json;d=json.load(sys.stdin);c={x['voce']:x['valore'] for x in d['facts']['cifre']};print(c['Ore registrate nel periodo']=='2 ore' and c['Righe di ore']==2)" | grep -q True \
  && ok "ore e spese: 2 ore registrate in 2 righe" || no "ambito consuntivi" "$(echo "$X" | head -c 300)"
X=$(scope iot); U=$(lastu); echo "$X" | python -c "import sys,json;d=json.load(sys.stdin);c={x['voce']:x['valore'] for x in d['facts']['cifre']};print(c['Allarmi IoT aperti nel periodo']==1 and d['art9_excluded']==1)" | grep -q True \
  && ! echo "$U" | grep -q "heart_rate" && ok "IoT: grandezza sanitaria esclusa con fornitore esterno (1 su 2), mai al fornitore" || no "ambito iot" "$(echo "$X" | head -c 300)"
ND=$(sql "SELECT count(*) FROM app.devices WHERE tenant_id='$TID'")
X=$(scope dispositivi); [ "$(echo "$X" | val 'Dispositivi')" = "$ND" ] && ok "dispositivi: conteggio uguale al DB ($ND)" || no "ambito dispositivi" "$(echo "$X" | head -c 300)"
RPID=$(echo "$X" | py "d['id']"); G=$(call A GET "/api/ai/reports/$RPID")
echo "$G" | py "d['facts']['ambito']=='Dispositivi' and d['provider_label']=='OpenAI' and '987654' in d['flagged_numbers'] and d['period']['days']==30" | grep -q True \
  && ok "report salvato con cifre, periodo, fornitore e numeri da verificare (riletto dall'elenco)" || no "report salvato" "$(echo "$G" | head -c 300)"
X=$(call A POST /api/ai/reports/generate '{"prompt":"report allarmi","kind":"incidenti"}'); echo "$X" | py "d['scope']=='allarmi'" | grep -q True && ok "compatibilità: il vecchio tipo «incidenti» vale come ambito «allarmi»" || no "kind" "$(echo "$X" | head -c 200)"
# sedi, permessi, modulo spento
X=$(call O POST /api/ai/reports/generate '{"scope":"allarmi","days":30}'); NO=$(sql "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND opened_at >= now()-interval '30 days' AND (site_id IS NULL OR site_id='$SN') AND etype NOT IN ('man_down','immobilita') AND correlation NOT LIKE 'iot-%heart_rate%'")
[ "$(echo "$X" | val 'Allarmi aperti nel periodo')" = "$NO" ] && [ "$NO" != "$NA" ] && ok "operatore del Magazzino Nord: solo le sue sedi ($NO su $NA)" || no "sedi report" "NO=$NO $(echo "$X" | head -c 200)"
C1=$(code O POST /api/ai/reports/generate "{\"scope\":\"allarmi\",\"site_id\":\"$SS\"}"); C2=$(code O POST /api/ai/reports/generate '{"scope":"escalation"}'); C3=$(code L POST /api/ai/reports/generate '{"scope":"allarmi"}')
SO=$(call O GET /api/ai/report-scopes)
[ "$C1" = "403" ] && [ "$C2" = "403" ] && [ "$C3" = "403" ] && echo "$SO" | py "'escalation' not in [s['key'] for s in d['scopes']] and 'allarmi' in [s['key'] for s in d['scopes']] and len(d['sites'])==1" | grep -q True \
  && ok "permessi: sede non sua, escalation senza gestione della reperibilità, lavoratore: rifiutati; elenco degli ambiti filtrato" || no "permessi report" "$C1 $C2 $C3 $(echo "$SO" | head -c 200)"
login B "a@$SLUG2.test" DirectPass9 "$SLUG2"
callb(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/B" -H "x-tenant-slug: $SLUG2" -H "x-csrf-token: $(csrf B)" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
curl -s -b "$J/B" -H "x-tenant-slug: $SLUG2" -H "x-csrf-token: $(csrf B)" -H 'content-type: application/json' -X POST "$BASE/api/ai/features" -d '{"feature":"agent","enabled":true,"privacy_ack":true}' >/dev/null
N0=$(nreq); CB=$(callb POST /api/ai/reports/generate '{"scope":"ronde"}'); CI=$(callb POST /api/ai/reports/generate '{"scope":"interventi"}')
SB=$(curl -s -b "$J/B" -H "x-tenant-slug: $SLUG2" "$BASE/api/ai/report-scopes")
[ "$CB" = "403" ] && [ "$CI" = "403" ] && [ "$(nreq)" = "$N0" ] && echo "$SB" | py "'ronde' not in [s['key'] for s in d['scopes']] and 'iot' not in [s['key'] for s in d['scopes']]" | grep -q True \
  && ok "modulo spento (ronde, interventi): ambito rifiutato e non proposto, nulla al fornitore" || no "modulo spento" "$CB $CI $(echo "$SB" | head -c 200)"
X=$(call A POST /api/ai/reports/generate "{\"scope\":\"checkin\",\"prompt\":\"$PHN\"}"); U=$(lastu)
echo "$U" | grep -q "30/11/2026 20:33" && ! echo "$U" | grep -q "1234567\|7654321\|1234 5678" && ok "richiesta della persona nel report: telefoni nascosti, data e orario restano" || no "telefoni richiesta" "$(echo "$U" | grep -o 'Richiesta della persona[^D]*' | head -1)"
mode empty; C=$(code A POST /api/ai/reports/generate '{"scope":"checkin"}'); mode normal
[ "$C" = "502" ] && ok "report con risposta vuota: errore (502)" || no "report vuoto" "$C"
SA POST "/api/superadmin/tenants/$TID/ai" "{\"provider\":\"openai\",\"base_url\":\"http://127.0.0.1:$MPORT\",\"chat_path\":\"/v1/chat/completions\",\"onprem\":true}" >/dev/null
call A POST /api/ai/features '{"feature":"agent","enabled":true,"privacy_ack":true}' >/dev/null
X=$(scope allarmi); NT=$(sql "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND opened_at >= now()-interval '30 days'")
[ "$(echo "$X" | val 'Allarmi aperti nel periodo')" = "$NT" ] && echo "$X" | py "d['art9_excluded']==0" | grep -q True && ok "in sede: tutti gli allarmi nel report ($NT)" || no "allarmi in sede" "NT=$NT $(echo "$X" | head -c 200)"

echo "== L'AI non cambia mai lo stato e niente contatti al fornitore =="
AFTER=$(snap)
[ "$BEFORE" = "$AFTER" ] && ok "prima/dopo identico: allarmi, catena di avviso, cronologia, consegne (l'AI non prende in carico, non chiude, non avvisa)" || no "stato cambiato" "$BEFORE $AFTER"
! grep -q "@$SLUG" "$J/req.log" && ! grep -q "1234567\|7654321\|+39333" "$J/req.log" && ! grep -q "45\.46\|9\.189" "$J/req.log" \
  && ok "in tutta la prova: al fornitore mai email, telefoni o coordinate" || no "contatti" "$(grep -o "[a-z.]*@$SLUG[a-z.]*\|+39333[0-9]*\|45\.46[0-9]*" "$J/req.log" | sort -u | head -5)"

echo "== GDPR =="
NS=$(sql "SELECT count(*) FROM app.incident_reports WHERE tenant_id='$TID' AND signed_by='$AID'")
EX=$(call A GET "/api/gdpr/export/$AID"); echo "$EX" | py "len(d['altri_dati']['rapporti_post_incidente'])==$NS and all(x['firmato_dalla_persona'] and x['sezioni_convalidate'] for x in d['altri_dati']['rapporti_post_incidente'])" | grep -q True \
  && ok "export GDPR: i rapporti firmati dalla persona ($NS), con le sezioni convalidate" || no "export" "$(echo "$EX" | py "d['altri_dati'].get('rapporti_post_incidente')" | head -c 300)"
NR=$(sql "SELECT count(*) FROM app.incident_reports WHERE tenant_id='$TID' AND strpos(facts::text,'$RP')>0")
EX=$(call A GET "/api/gdpr/export/$RP"); echo "$EX" | py "(lambda r: len(r)==$NR and $NR>0 and all(not x['firmato_dalla_persona'] and x['sezioni_convalidate'] is None and 'ha preso in carico' in x['ruolo_nell_allarme'] for x in r))(d['altri_dati']['rapporti_post_incidente'])" | grep -q True \
  && ok "export GDPR della reperibile citata ma non firmataria: solo il suo ruolo nell'allarme, nessun testo dei rapporti" || no "export citata" "$(echo "$EX" | py "d['altri_dati'].get('rapporti_post_incidente')" | head -c 300)"
C=$(code A POST "/api/gdpr/anonymize/$W")
[ "$C" = "200" ] && [ "$(sql "SELECT count(*) FROM app.incident_reports WHERE tenant_id='$TID' AND (facts::text||sections::text) LIKE '%Mario Bianchi%'")" = "0" ] \
  && ok "anonimizzazione: il nome del lavoratore sparisce dai rapporti salvati" || no "anonimizzazione" "$C"

echo "== Console (Chrome senza finestra) =="
CONSOLE="${CONSOLE:-http://localhost:8081}"
if command -v node >/dev/null && curl -s -m 3 -o /dev/null "$CONSOLE/app.html"; then
cat > "$J/ui.js" <<'JS'
const c=[process.env.PLAYWRIGHT_CORE,"playwright-core",(process.env.HOME||"")+"/node_modules/playwright-core",(process.env.USERPROFILE||"")+"/node_modules/playwright-core"].filter(Boolean);
let pw=null; for (const x of c) { try { pw=require(x); break; } catch(e){} }
if (!pw) { console.log("SKIP playwright-core"); process.exit(0); }
const [C, S, I1, IM] = process.argv.slice(2);
const exe = process.env.CHROME || "C:/Program Files/Google/Chrome/Application/chrome.exe";
(async () => {
  const b = await pw.chromium.launch({ headless: true, executablePath: exe }); const p = await (await b.newContext({ viewport: { width: 1440, height: 1000 } })).newPage();
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.goto(C + '/app.html'); await p.evaluate(() => { try { localStorage.setItem('yw_lang', 'it') } catch (e) {} });
  await p.fill('#slug', S); await p.fill('#email', `a@${S}.test`); await p.fill('#pw', 'DirectPass9'); await p.click('#go');
  await p.waitForSelector('#nav a[data-k]', { state: 'attached' }); await p.waitForTimeout(1000);
  await p.evaluate(() => { try { closeDrawer() } catch (e) {} try { almClose() } catch (e) {} location.hash = '#/centrale'; }); await p.waitForTimeout(1200);
  await p.click('button.seg-btn:has-text("Chiusi")'); await p.click(`[data-inc="${I1}"]`);
  await p.waitForFunction(() => document.querySelectorAll('#repInc .ho-item').length > 0, null, { timeout: 15000 });
  const v = await p.evaluate(() => [...document.querySelectorAll('#repInc .ho-item')].map(x => x.innerText.replace(/\s+/g, ' ')));
  console.log((v.length >= 4 && /^Versione 4 · Anna Admin/.test(v[0])) ? 'OK versioni ' + v.length : 'KO versioni ' + JSON.stringify(v));
  await p.click('#repInc button:has-text("Nuova versione del rapporto")'); await p.waitForSelector('#repBox .rep-doc', { timeout: 15000 });
  const e = await p.evaluate(() => ({ dis: [...document.querySelectorAll('#repBox button')].find(x => /Scrivi la bozza/.test(x.innerText))?.disabled, ft: document.querySelector('#repBox .ai-hint')?.innerText || '',
     acc: document.querySelector('#repS-accaduto')?.value || '' }));
  console.log(e.dis === false && /Gara/.test(e.acc) ? 'OK editor' : 'KO editor ' + JSON.stringify(e));
  console.log(errs.length ? 'KO errori ' + errs.join(' | ') : 'OK nessun errore');
  await b.close();
})().catch(e => { console.log('KO eccezione ' + e.message); process.exit(0); });
JS
  UI=$(node "$J/ui.js" "$CONSOLE" "$SLUG" "$I1" "$IM" 2>&1)
  if echo "$UI" | grep -q "^SKIP"; then echo "SKIP  console: playwright-core non disponibile"
  else echo "$UI" | grep -q "OK versioni" && echo "$UI" | grep -q "OK editor" && echo "$UI" | grep -q "OK nessun errore" \
    && ok "console vera: la scheda dell'allarme elenca le 4 versioni, «Nuova versione» parte dall'ultima, nessun errore JavaScript" || no "console" "$UI"; fi
else echo "SKIP  console: node o console non disponibili"; fi

echo; echo "ai-documenti-e2e: $PASS passati, $FAIL falliti"
[ "$FAIL" = 0 ]
