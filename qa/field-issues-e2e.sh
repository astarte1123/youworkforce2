#!/usr/bin/env bash
# App dell'operaio M2 — segnalazioni dal campo (problema / lavoro extra) con foto, foto prima/dopo
# dell'intervento, permessi delle richieste. Spec: docs/superpowers/specs/2026-12-04-app-operaio-m2-design.md
# Tenant usa-e-getta (cancellato alla fine).
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)" 2>/dev/null; }
sqlq(){ docker exec -i ywdb psql -U postgres -d youworkforce -qc "$1" >/dev/null; }
sqlv(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | tr -d '[:space:]'; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="fi$R"; SLUG2="fj$R"
mkt(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$1\",\"name\":\"Fi $1\",\"admin_email\":\"a@$1.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"interventi\"]}" | py "d.get('id','')"; }
TID=$(mkt $SLUG); TID2=$(mkt $SLUG2)
# la cancellazione del tenant chiede lo slug come conferma
trap 'for p in "$TID:$SLUG" "$TID2:$SLUG2"; do curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/${p%%:*}" -d "{\"slug\":\"${p#*:}\"}"; done; rm -rf "$J"' EXIT
[ -n "$TID" ] && [ -n "$TID2" ] || { echo "FAIL crea tenant"; exit 1; }
# login <cookie> <email> <password> [slug]
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: ${4:-$SLUG}" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; echo "${4:-$SLUG}" > "$J/$1.slug"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
# call <chi> <metodo> <percorso> [json]  -> corpo
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: $(cat "$J/$1.slug")" -H "x-csrf-token: $(csrf "$1")" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
# code <chi> <metodo> <percorso> [json]  -> codice HTTP
code(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $(cat "$J/$1.slug")" -H "x-csrf-token: $(csrf "$1")" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
# upload <chi> <percorso con query> <file> -> "codice corpo"
upload(){ curl -s -w " %{http_code}" -b "$J/$1" -H "x-tenant-slug: $(cat "$J/$1.slug")" -H "x-csrf-token: $(csrf "$1")" -H 'content-type: application/octet-stream' -X POST "$BASE$2" --data-binary "@$3"; }

login A "a@$SLUG.test" DirectPass9
mk(){ call A POST /api/users "{\"email\":\"$1@$SLUG.test\",\"role\":\"$2\",\"password\":\"WorkPass9\"}" | py "d['id']"; }
PL=$(mk pl pianificatore); PR=$(mk pr pianificatore); AU=$(mk au auditor)
W1=$(mk w1 lavoratore); W2=$(mk w2 lavoratore); W3=$(mk w3 lavoratore)
sqlq "UPDATE app.users SET full_name='Marco Bianchi' WHERE id='$W1'"
for u in pl pr au w1 w2 w3; do login $u "$u@$SLUG.test" WorkPass9; done
login X "a@$SLUG2.test" DirectPass9 $SLUG2
G1=$(call A POST /api/user-groups '{"name":"Squadra Nord","kind":"squadra"}' | py "d['id']")
for u in $W1 $W2; do call A POST "/api/user-groups/$G1/members" "{\"user_id\":\"$u\"}" >/dev/null; done
S1=$(call A POST /api/sites '{"name":"Condominio Le Querce","lat":45.53,"lon":9.20}' | py "d['id']")
S2=$(call A POST /api/sites '{"name":"Villa Rosa","lat":45.58,"lon":9.27}' | py "d['id']")
sqlq "INSERT INTO app.operator_sites(tenant_id,user_id,site_id) VALUES('$TID','$PR','$S1')"
CL=$(call A POST /api/clients '{"name":"Le Querce srl"}' | py "d['id']")
O(){ call A POST /api/orders "{\"title\":\"$1\",\"site_id\":\"$2\",\"client_id\":\"$CL\"${3:+,$3}}" | py "d['id']"; }
O1=$(O "Potatura siepi" $S1 "\"assigned_group\":\"$G1\"")
O2=$(O "Sfalcio prato" $S2 "\"assigned_group\":\"$G1\"")

echo "== permessi delle richieste =="
[ "$(code w1 GET /api/requests)" = 403 ] && ok "l'operaio non legge l'elenco delle richieste" || no "w1 legge" "$(code w1 GET /api/requests)"
[ "$(code au GET /api/requests)" = 200 ] && ok "chi vede tutti gli interventi (auditor) legge le richieste" || no "auditor" "$(code au GET /api/requests)"
[ "$(code w1 POST /api/requests '{"title":"x"}')" = 403 ] && ok "l'operaio non crea richieste in console" || no "w1 crea" "-"
[ "$(code au POST /api/requests '{"title":"x"}')" = 403 ] && ok "l'auditor non crea richieste" || no "au crea" "-"
[ "$(code pl POST /api/requests '{"title":"Perdita acqua"}')" = 200 ] && ok "il pianificatore crea richieste" || no "pl crea" "-"
RS2=$(sqlv "INSERT INTO app.service_requests(tenant_id,title,site_id) VALUES('$TID','Sede due','$S2') RETURNING id" | head -c 36)
RN=$(sqlv "INSERT INTO app.service_requests(tenant_id,title) VALUES('$TID','Senza sede') RETURNING id" | head -c 36)
call pr GET /api/requests | py "('$RN' in [r['id'] for r in d], '$RS2' in [r['id'] for r in d])" | grep -q "(True, False)" \
  && ok "pianificatore ristretto: richieste senza sede sì, di altre sedi no" || no "ristretto" "$(call pr GET /api/requests | head -c 300)"
call pl GET /api/requests | py "('$RN' in [r['id'] for r in d], '$RS2' in [r['id'] for r in d])" | grep -q "(True, True)" \
  && ok "pianificatore senza restrizioni: tutte" || no "pl tutte" "-"

echo "== segnalazioni dal campo =="
ISS=$(call w1 POST "/api/orders/$O1/issues" '{"kind":"extra","description":"Il cliente chiede la potatura del gelso nel cortile"}' | py "d.get('id','')")
[ -n "$ISS" ] && ok "l'operaio della squadra assegnata segnala un lavoro extra" || no "w1 segnala" "-"
call pl GET /api/requests | py "next(((r['kind'],r['site_id']=='$S1',r['client_id']=='$CL',r['source_order_id']=='$O1',r['requester'],r['title'],r['created_by_name']) for r in d if r['id']=='$ISS'),None)" \
  | grep -q "('extra', True, True, True, 'Marco Bianchi', 'Lavoro extra · Potatura siepi · Condominio Le Querce', 'Marco Bianchi')" \
  && ok "la richiesta ha tipo, sede, cliente, intervento di origine, chi e titolo generato" || no "richiesta" "$(call pl GET /api/requests | py "[r for r in d if r['id']=='$ISS']")"
[ "$(sqlv "SELECT reported_at IS NOT NULL AND status='nuova' FROM app.service_requests WHERE id='$ISS'")" = t ] && ok "ora della segnalazione e stato «nuova»" || no "reported_at" "-"
[ "$(code w2 POST "/api/orders/$O1/issues" '{"kind":"problema","description":"Irrigatore rotto","priority":3}')" = 200 ] && ok "anche il collega della squadra segnala (urgente)" || no "w2" "-"
[ "$(code w3 POST "/api/orders/$O1/issues" '{"kind":"problema","description":"x"}')" = 403 ] && ok "un operaio non assegnato non segnala" || no "w3" "$(code w3 POST "/api/orders/$O1/issues" '{"kind":"problema","description":"x"}')"
C=$(code X POST "/api/orders/$O1/issues" '{"kind":"problema","description":"x"}'); [ "$C" = 403 ] || [ "$C" = 404 ] && ok "un altro tenant non segnala ($C)" || no "altro tenant" "$C"
[ "$(code w1 POST "/api/orders/$O1/issues" '{"kind":"extra","description":"   "}')" = 400 ] && ok "descrizione vuota: 400" || no "vuota" "-"
[ "$(code w1 POST "/api/orders/$O1/issues" '{"kind":"altro","description":"x"}')" = 400 ] && ok "tipo sconosciuto: 400" || no "kind" "-"
[ "$(code w1 POST "/api/orders/$O1/issues" '{"kind":"extra","description":"x","priority":7}')" = 400 ] && ok "urgenza non valida: 400" || no "priority" "-"
OC=$(O "Annullato" $S1 "\"assigned_group\":\"$G1\""); sqlq "UPDATE app.work_orders SET state='annullato' WHERE id='$OC'"
[ "$(code w1 POST "/api/orders/$OC/issues" '{"kind":"extra","description":"x"}')" = 409 ] && ok "intervento annullato: non si segnala (409)" || no "annullato" "$(code w1 POST "/api/orders/$OC/issues" '{"kind":"extra","description":"x"}')"
OD=$(O "Fatto ieri" $S1 "\"assigned_group\":\"$G1\""); sqlq "UPDATE app.work_orders SET state='completato' WHERE id='$OD'"
[ "$(code w1 POST "/api/orders/$OD/issues" '{"kind":"problema","description":"Visto dopo"}')" = 200 ] && ok "intervento completato: si segnala lo stesso" || no "completato" "-"
call w2 GET "/api/orders/$O1/issues" | py "[(i['kind'],i['mine'],i['status']) for i in d]" | grep -q "('problema', True, 'nuova'), ('extra', False, 'nuova')" \
  && ok "il collega vede le segnalazioni dell'intervento (le sue e quelle degli altri)" || no "elenco w2" "$(call w2 GET "/api/orders/$O1/issues" | head -c 300)"
[ "$(code w3 GET "/api/orders/$O1/issues")" = 403 ] && ok "chi non vede l'intervento non vede le segnalazioni" || no "w3 elenco" "-"
[ "$(code au GET "/api/orders/$O1/issues")" = 200 ] && ok "l'auditor (sola lettura) le vede" || no "au elenco" "-"
call w1 GET /api/my/issues | py "sorted((i['source_order_title'],i['status']) for i in d)" | grep -q "\[('Fatto ieri', 'nuova'), ('Potatura siepi', 'nuova')\]" \
  && ok "«le mie segnalazioni» dell'operaio con lo stato" || no "my/issues" "$(call w1 GET /api/my/issues | head -c 300)"
[ "$(sqlv "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='request_from_field' AND detail->>'request_id'='$ISS' AND detail->>'order_id'='$O1'")" = 1 ] \
  && ok "registro attività: request_from_field" || no "audit" "-"

echo "== foto delle segnalazioni =="
python -c "import sys;open(sys.argv[1],'wb').write(bytes.fromhex('ffd8ffe000104a46494600010100000100010000')+b'\0'*200+bytes.fromhex('ffd9'))" "$(cygpath -w "$J/f.jpg" 2>/dev/null || echo "$J/f.jpg")"
printf '%%PDF-1.4\n%%fine\n' > "$J/f.pdf"
python -c "import sys;open(sys.argv[1],'wb').write(bytes.fromhex('ffd8ffe0')+b'\0'*11000000)" "$(cygpath -w "$J/big.jpg" 2>/dev/null || echo "$J/big.jpg")"
R1=$(upload w1 "/api/requests/$ISS/attachments?filename=gelso.jpg" "$J/f.jpg"); PH1=$(echo "$R1" | cut -d' ' -f1 | py "d.get('id','')")
[ "${R1##* }" = 200 ] && [ -n "$PH1" ] && ok "chi ha segnalato aggiunge una foto" || no "foto w1" "$R1"
R=$(upload w1 "/api/requests/$ISS/attachments?filename=x.pdf" "$J/f.pdf"); [ "${R##* }" = 400 ] && ok "un PDF non è una foto: 400" || no "pdf" "$R"
R=$(upload w1 "/api/requests/$ISS/attachments?filename=big.jpg" "$J/big.jpg"); [ "${R##* }" = 400 ] && ok "oltre 10 MB: 400" || no "10MB" "${R##* }"
R=$(upload w2 "/api/requests/$ISS/attachments?filename=x.jpg" "$J/f.jpg"); [ "${R##* }" = 403 ] && ok "il collega non aggiunge foto alla segnalazione altrui" || no "w2 aggiunge" "$R"
call w2 GET "/api/orders/$O1/issues" | py "[len(i['photos']) for i in d if i['id']=='$ISS']" | grep -q "\[1\]" && ok "la foto compare nella segnalazione" || no "foto in elenco" "-"
[ "$(code w2 GET "/api/requests/attachments/$PH1")" = 200 ] && ok "il collega di squadra vede la foto" || no "w2 legge" "$(code w2 GET "/api/requests/attachments/$PH1")"
[ "$(code w3 GET "/api/requests/attachments/$PH1")" = 403 ] && ok "un operaio estraneo non la vede" || no "w3 legge" "$(code w3 GET "/api/requests/attachments/$PH1")"
[ "$(code pr GET "/api/requests/attachments/$PH1")" = 200 ] && ok "il pianificatore della sede la vede" || no "pr legge" "-"
[ "$(code X GET "/api/requests/attachments/$PH1")" != 200 ] && ok "un altro tenant non la vede" || no "X legge" "-"
[ "$(code au GET "/api/requests/$ISS/attachments")" = 200 ] && ok "l'auditor legge l'elenco delle foto" || no "au elenco foto" "-"
PS2=$(upload pl "/api/requests/$RS2/attachments?filename=s2.jpg" "$J/f.jpg" | cut -d' ' -f1 | py "d.get('id','')")
[ "$(code pr GET "/api/requests/attachments/$PS2")" = 403 ] && ok "pianificatore ristretto: foto di un'altra sede no" || no "pr altra sede" "$(code pr GET "/api/requests/attachments/$PS2")"
PH2=$(upload w1 "/api/requests/$ISS/attachments?filename=g2.jpg" "$J/f.jpg" | cut -d' ' -f1 | py "d.get('id','')")
[ "$(code w1 DELETE "/api/requests/attachments/$PH2")" = 200 ] && ok "chi ha segnalato toglie una sua foto finché è «nuova»" || no "w1 toglie" "-"
# presa in carico dal pianificatore (stato scritto nel DB: curl su Windows altera il «·» del titolo nel corpo)
sqlq "UPDATE app.service_requests SET status='presa' WHERE id='$ISS'"
R=$(upload w1 "/api/requests/$ISS/attachments?filename=x.jpg" "$J/f.jpg"); [ "${R##* }" = 409 ] && ok "presa in carico: l'operaio non aggiunge più foto (409)" || no "w1 dopo presa" "$R"
[ "$(code w1 DELETE "/api/requests/attachments/$PH1")" = 409 ] && ok "presa in carico: l'operaio non toglie più foto (409)" || no "w1 toglie dopo presa" "$(code w1 DELETE "/api/requests/attachments/$PH1")"
call w1 GET /api/my/issues | py "[i['status'] for i in d if i['id']=='$ISS']" | grep -q "presa" && ok "l'operaio vede «presa in carico»" || no "stato presa" "-"

echo "== foto prima, durante, dopo dell'intervento =="
R=$(upload w1 "/api/orders/$O1/attachments?kind=photo&phase=prima&filename=p.jpg" "$J/f.jpg"); OP1=$(echo "$R" | cut -d' ' -f1 | py "d.get('id','')")
upload w1 "/api/orders/$O1/attachments?kind=photo&phase=dopo&filename=d.jpg" "$J/f.jpg" >/dev/null
upload w1 "/api/orders/$O1/attachments?kind=photo&filename=n.jpg" "$J/f.jpg" >/dev/null
call w1 GET "/api/orders/$O1/attachments" | py "[a['phase'] for a in d]" | grep -q "\['prima', 'dopo', None\]" && ok "le foto portano la fase (senza fase: nessuna)" || no "fasi" "$(call w1 GET "/api/orders/$O1/attachments" | head -c 300)"
R=$(upload w1 "/api/orders/$O1/attachments?kind=photo&phase=boh&filename=b.jpg" "$J/f.jpg"); [ "${R##* }" = 400 ] && ok "fase sconosciuta: 400" || no "fase boh" "$R"
R=$(upload w1 "/api/orders/$O1/attachments?kind=doc&phase=prima&filename=x.pdf" "$J/f.pdf"); [ "${R##* }" = 400 ] && ok "la fase vale solo per le foto: 400" || no "fase doc" "$R"
[ "$(code au GET "/api/orders/attachments/$OP1")" = 200 ] && ok "chi vede l'intervento in sola lettura apre la foto" || no "au foto" "$(code au GET "/api/orders/attachments/$OP1")"
[ "$(code au DELETE "/api/orders/attachments/$OP1")" = 403 ] && ok "ma non la cancella" || no "au cancella" "$(code au DELETE "/api/orders/attachments/$OP1")"
[ "$(code w3 GET "/api/orders/attachments/$OP1")" = 403 ] && ok "un operaio estraneo non apre la foto" || no "w3 foto" "-"

echo "== conversione in intervento =="
ISS3=$(call w1 POST "/api/orders/$O1/issues" '{"kind":"problema","description":"Irrigatore rotto vicino all ingresso"}' | py "d['id']")
upload w1 "/api/requests/$ISS3/attachments?filename=irr.jpg" "$J/f.jpg" >/dev/null
NO=$(call pl POST "/api/requests/$ISS3/convert" '{}' | py "d.get('id','')")
[ -n "$NO" ] && ok "il pianificatore converte la segnalazione" || no "converti" "-"
[ "$(sqlv "SELECT site_id='$S1' AND client_id='$CL' AND is_extra AND origin='richiesta' AND instructions LIKE '%Segnalato da Marco Bianchi durante %Potatura siepi% del __/__/____' FROM app.work_orders WHERE id='$NO'")" = t ] \
  && ok "l'intervento nuovo ha sede, cliente e «Segnalato da … durante …»" || no "intervento nuovo" "$(docker exec -i ywdb psql -U postgres -d youworkforce -tAc "SELECT site_id,client_id,instructions FROM app.work_orders WHERE id='$NO'")"
call pl GET "/api/orders/$NO/attachments" | py "[(a['kind'],a['phase']) for a in d]" | grep -q "\[('photo', 'prima')\]" \
  && ok "le foto della segnalazione diventano foto «prima» dell'intervento" || no "foto copiate" "$(call pl GET "/api/orders/$NO/attachments" | head -c 200)"
call w1 GET /api/my/issues | py "[(i['status'], i['order_id']=='$NO') for i in d if i['id']=='$ISS3']" | grep -q "('convertita', True)" \
  && ok "l'operaio vede «diventata un intervento»" || no "stato convertita" "-"
OX=$(O "Da cancellare" $S1 "\"assigned_group\":\"$G1\""); ISS4=$(call w1 POST "/api/orders/$OX/issues" '{"kind":"extra","description":"Siepe in piu"}' | py "d['id']")
sqlq "DELETE FROM app.work_orders WHERE id='$OX'"
[ "$(sqlv "SELECT source_order_id IS NULL FROM app.service_requests WHERE id='$ISS4'")" = t ] && ok "intervento d'origine cancellato: la richiesta resta" || no "origine cancellata" "-"
NO4=$(call pl POST "/api/requests/$ISS4/convert" '{}' | py "d.get('id','')")
[ -n "$NO4" ] && [ "$(sqlv "SELECT COALESCE(instructions,'') NOT LIKE '%Segnalato da%' AND site_id='$S1' FROM app.work_orders WHERE id='$NO4'")" = t ] \
  && ok "e si converte, senza riferimento all'intervento che non c'è più" || no "converti senza origine" "$NO4"

echo "== revisione finale: sede anche in scrittura, stati, foto dopo la conversione, privacy =="
# pianificatore ristretto alla sede S1: niente modifica, cancellazione o conversione di richieste della sede S2
[ "$(code pr POST "/api/requests/$RS2/convert" '{}')" = 403 ] && ok "ristretto: non converte una richiesta di un'altra sede (403)" || no "pr converte RS2" "$(code pr POST "/api/requests/$RS2/convert" '{}')"
[ "$(code pr POST "/api/requests/$RS2" '{"title":"x","status":"chiusa"}')" = 403 ] && ok "ristretto: non modifica una richiesta di un'altra sede (403)" || no "pr modifica RS2" "-"
[ "$(code pr DELETE "/api/requests/$RS2")" = 403 ] && ok "ristretto: non cancella una richiesta di un'altra sede (403)" || no "pr cancella RS2" "-"
[ "$(sqlv "SELECT count(*) FROM app.service_requests WHERE id='$RS2' AND status='nuova' AND order_id IS NULL")" = 1 ] && ok "la richiesta dell'altra sede è intatta" || no "RS2 toccata" "-"
# stati: solo nuova, presa, chiusa; una richiesta convertita non si riapre (niente seconda conversione)
[ "$(code pl POST "/api/requests/$RN" '{"title":"Senza sede","status":"boh"}')" = 400 ] && ok "stato sconosciuto: 400" || no "stato boh" "$(code pl POST "/api/requests/$RN" '{"title":"Senza sede","status":"boh"}')"
[ "$(code pl POST "/api/requests/$RN" '{"title":"Senza sede","status":"convertita"}')" = 400 ] && ok "«convertita» non si imposta a mano: 400" || no "stato convertita a mano" "-"
[ "$(code pl POST "/api/requests/$ISS3" '{"title":"x","status":"nuova"}')" = 409 ] && ok "una richiesta convertita non si riapre (409)" || no "riapre convertita" "$(code pl POST "/api/requests/$ISS3" '{"title":"x","status":"nuova"}')"
[ "$(code pl POST "/api/requests/$ISS3/convert" '{}')" = 409 ] && [ "$(sqlv "SELECT count(*) FROM app.work_orders WHERE tenant_id='$TID' AND origin='richiesta' AND site_id='$S1' AND instructions LIKE '%Irrigatore rotto vicino%'")" = 1 ] \
  && ok "e non si converte una seconda volta" || no "seconda conversione" "-"
# foto: su una richiesta già diventata intervento non si aggiungono né si tolgono (vanno sull'intervento)
R=$(upload pl "/api/requests/$ISS3/attachments?filename=tardi.jpg" "$J/f.jpg"); [ "${R##* }" = 409 ] && ok "foto su richiesta convertita: 409 anche per chi pianifica" || no "pl foto su convertita" "$R"
PA3=$(call pl GET "/api/requests/$ISS3/attachments" | py "d[0]['id']")
[ "$(code pl DELETE "/api/requests/attachments/$PA3")" = 409 ] && ok "e non se ne tolgono (409)" || no "pl toglie foto convertita" "$(code pl DELETE "/api/requests/attachments/$PA3")"
# privacy: anonimizzato l'operaio, il suo nome sparisce dalle richieste e dalle istruzioni «Segnalato da …»
[ "$(code A POST "/api/gdpr/anonymize/$W1" '{}')" = 200 ] && ok "anonimizzazione dell'operaio che ha segnalato" || no "anonimizza w1" "$(call A POST "/api/gdpr/anonymize/$W1" '{}' | head -c 200)"
[ "$(sqlv "SELECT count(*) FROM app.service_requests WHERE tenant_id='$TID' AND requester LIKE '%Marco Bianchi%'")" = 0 ] && ok "il nome non resta nelle richieste" || no "nome nelle richieste" "-"
[ "$(sqlv "SELECT count(*) FROM app.work_orders WHERE tenant_id='$TID' AND instructions LIKE '%Marco Bianchi%'")" = 0 ] \
  && [ "$(sqlv "SELECT instructions LIKE '%Segnalato da anonimizzato-% durante %' FROM app.work_orders WHERE id='$NO'")" = t ] \
  && ok "né nelle istruzioni degli interventi creati (resta lo pseudonimo)" || no "nome nelle istruzioni" "$(sqlv "SELECT instructions FROM app.work_orders WHERE id='$NO'")"

echo "== risultato: $PASS passati, $FAIL falliti =="
[ "$FAIL" -eq 0 ]
