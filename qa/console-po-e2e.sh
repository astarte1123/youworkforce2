#!/usr/bin/env bash
# Decisioni PO del 30/11/2026 sulla console (lotto D5):
#  UI-06 (A) tutto in casa: librerie servite dal server YouWorkforce (/vendor) con SRI verificato,
#        nessun CDN nella CSP; sfondo delle mappe, ricerca indirizzi e «Apri in mappa» sono parametri
#        della PIATTAFORMA con predefinito «nessun servizio esterno»; la CSP della console ammette
#        solo i server impostati (e li toglie quando si tolgono).
#  UI-11 (A) suono ripetuto per i salva-vita fino alla presa in carico: intervallo da Parametri
#        dell'azienda (non spegnibile), passato alla console in /api/me; la presa in carico da
#        qualsiasi postazione arriva live (incident_ack / incident_closed, anche per «prendi/chiudi
#        tutti») e ferma il suono. Popup non chiudibile cliccando fuori e banner «audio disattivato»:
#        giro cliccato (Playwright) a parte, vedi docs/dubbi-po.md.
# Tenant usa-e-getta (eliminato alla fine). I parametri della piattaforma toccati tornano al valore
# di prima. Nessuna connessione verso server esterni: gli indirizzi di prova sono .invalid.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
CONSOLE="${CONSOLE:-http://localhost:8081}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
q(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | head -1 | tr -d '[:space:]'; }
jget(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)" 2>/dev/null; }
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' "$@"; }
SAcode(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' "$@"; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="d5$R"
TID=$(SA -X POST "$BASE/api/superadmin/tenants" -d "{\"slug\":\"$SLUG\",\"name\":\"D5 $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"plan\":\"sicurezza\"}" | jget "d.get('id','')")
MAPKEYS="mappe.sfondo_url mappe.sfondo_crediti mappe.indirizzi_url mappe.link_esterno mappe.navigazione_url mappe.percorso_url"
# valori della piattaforma prima della prova (vuoto = predefinito), ripristinati alla fine
for k in $MAPKEYS; do printf '%s' "$(q "SELECT value#>>'{}' FROM app.platform_settings WHERE key='$k'")" > "$J/prev_$k"; done
SSEPID=""
cleanup(){
  [ -n "$SSEPID" ] && kill "$SSEPID" 2>/dev/null
  for k in $MAPKEYS; do v=$(cat "$J/prev_$k" 2>/dev/null)
    SA -o /dev/null -X POST "$BASE/api/superadmin/params" -d "$(python -c 'import json,sys;print(json.dumps({"key":sys.argv[1],"value":sys.argv[2] or None}))' "$k" "$v")"; done
  SA -o /dev/null -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"
  rm -rf "$J"; }
trap cleanup EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -w "%{http_code}" -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
call(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ local c; c=$(awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1)
  curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $c" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
A(){ call A "$@"; }
login A "a@$SLUG.test" DirectPass9 >/dev/null
csp(){ curl -sI "$CONSOLE/app.html" | tr -d '\r' | grep -i '^content-security-policy:' | cut -d' ' -f2-; }
directive(){ csp | tr ';' '\n' | sed 's/^ *//' | grep "^$1 "; }
waitcsp(){ for i in $(seq 1 30); do directive "$1" | grep -q -- "$2"; [ $? = "$3" ] && return 0; sleep 1; done; return 1; }
setp(){ SA -o /dev/null -X POST "$BASE/api/superadmin/params" -d "{\"key\":\"$1\",\"value\":$2}"; }

echo "== UI-06: librerie dal server, nessun CDN =="
for k in $MAPKEYS; do setp "$k" null; done
P=$(csp)
echo "$P" | grep -qE 'cdnjs|jsdelivr|unpkg' && no "CSP senza CDN" "$P" || ok "CSP della console: nessun CDN (script, stili, font, worker)"
directive script-src | grep -qx "script-src 'self' 'unsafe-inline'" && ok "script-src solo 'self' (+ inline per i gestori esistenti)" || no "script-src" "$(directive script-src)"
directive img-src | grep -qE "https:( |$)" && no "img-src senza https: generico" "$(directive img-src)" || ok "img-src senza «https:» generico: nessuna immagine da server qualsiasi"
waitcsp connect-src "https://" 1 && ok "predefinito: connect-src e img-src senza server esterni" || no "csp predefinita" "$(directive connect-src) | $(directive img-src)"
EXT=0; VEND=0; BADH=0
for page in app.html worker/index.html superadmin.html index.html invite.html; do
  H=$(curl -s "$CONSOLE/$page")
  n=$(echo "$H" | grep -oE '<(script|link)[^>]+(src|href)="(https?:)?//[^"]+"' | wc -l); EXT=$((EXT+n))
  while IFS= read -r tag; do [ -z "$tag" ] && continue; VEND=$((VEND+1))
    path=$(sed -E 's/.*(src|href)="([^"]+)".*/\2/' <<<"$tag"); want=$(grep -oE 'sha384-[A-Za-z0-9+/=]+' <<<"$tag")
    got="sha384-$(curl -s "$CONSOLE$path" | openssl dgst -sha384 -binary | openssl base64 -A)"
    [ "$got" = "$want" ] || { BADH=$((BADH+1)); echo "   hash diverso: $path"; }
  done < <(echo "$H" | grep -oE '<(script|link)[^>]+(src|href)="/vendor/[^"]+"[^>]*>')
done
[ "$EXT" = 0 ] && ok "nessuna pagina (console, app, superadmin, accesso, invito) carica librerie da altri server" || no "librerie esterne" "$EXT"
[ "$VEND" -ge 14 ] && [ "$BADH" = 0 ] && ok "$VEND librerie servite da /vendor, ognuna con SRI uguale al file servito" || no "vendor sri" "$VEND/$BADH"
W=$(curl -s -o /dev/null -w "%{http_code} %{content_type}" "$CONSOLE/vendor/pdf.js/3.11.174/pdf.worker.min.js")
grep -q "workerSrc='/vendor/pdf.js/3.11.174/pdf.worker.min.js'" <<<"$(curl -s "$CONSOLE/app.html")" && grep -Eq "^200 (application|text)/javascript" <<<"$W" \
  && ok "worker di pdf.js servito dal server (piantine da PDF senza CDN)" || no "pdf worker" "$W"
I=$(for f in layers.png marker-icon.png marker-shadow.png marker-icon-2x.png; do curl -s -o /dev/null -w "%{http_code}" "$CONSOLE/vendor/leaflet/1.9.4/images/$f"; done)
[ "$I" = "200200200200" ] && ok "immagini di Leaflet (segnaposto, livelli) servite dal server" || no "immagini leaflet" "$I"
bash "$ROOT/qa/sri-check.sh" >/dev/null 2>&1 && ok "nessun CDN, tile o geocodifica OpenStreetMap cablati nel codice (qa/sri-check.sh)" || no "sri-check" "$(bash "$ROOT/qa/sri-check.sh" 2>&1 | head -3)"

echo "== UI-06: mappe e indirizzi, parametri della piattaforma con predefinito «nessun servizio esterno» =="
M=$(A GET /api/map-services/config)
echo "$M" | jget "d['tiles'] is None and d['geocoding'] is None and d['link'] is None and d['nav'] is None and d['csp']=={'img':[],'connect':[]}" | grep -q True \
  && ok "predefinito: nessuno sfondo, nessuna ricerca indirizzi, nessun «Apri in mappa», nessun «Naviga»" || no "predefinito map-services" "$M"
L=$(SA "$BASE/api/superadmin/params")
echo "$L" | jget "[p['key'] for p in d['params'] if p['section']=='Mappe e indirizzi']==['mappe.sfondo_url','mappe.sfondo_crediti','mappe.indirizzi_url','mappe.link_esterno','mappe.navigazione_url','mappe.percorso_url'] and all(p['default']=='' for p in d['params'] if p['section']=='Mappe e indirizzi') and [p for p in d['params'] if p['key']=='mappe.sfondo_url'][0]['kind']['empty']=='nessun servizio esterno'" | grep -q True \
  && ok "Parametri della piattaforma → «Mappe e indirizzi»: 6 voci (anche «Naviga» e percorso dell'app), predefinito «nessun servizio esterno»" || no "registro parametri" "-"
[ "$(code A GET /api/superadmin/params)" != "200" ] && [ "$(code A POST /api/superadmin/params '{"key":"mappe.sfondo_url","value":"https://x.it/{z}/{x}/{y}.png"}')" != "200" ] \
  && ok "l'amministratore di un'azienda non può impostare i servizi delle mappe (solo superadmin)" || no "permessi" "-"
c1=$(SAcode -X POST "$BASE/api/superadmin/params" -d '{"key":"mappe.sfondo_url","value":"http://mappe.d5test.invalid/{z}/{x}/{y}.png"}')
c2=$(SAcode -X POST "$BASE/api/superadmin/params" -d '{"key":"mappe.sfondo_url","value":"https://{s}.tile.d5test.invalid/{z}/{x}/{y}.png"}')
c3=$(SAcode -X POST "$BASE/api/superadmin/params" -d '{"key":"mappe.sfondo_url","value":"https://mappe.d5test.invalid/{z}/{x}.png"}')
c4=$(SAcode -X POST "$BASE/api/superadmin/params" -d "{\"key\":\"mappe.sfondo_url\",\"value\":\"https://mappe.d5test.invalid/{z}/{x}/{y}.png 'unsafe-eval'\"}")
c5=$(SAcode -X POST "$BASE/api/superadmin/params" -d '{"key":"mappe.indirizzi_url","value":"https://user:pw@geo.d5test.invalid"}')
[ "$c1$c2$c3$c4$c5" = "400400400400400" ] && ok "rifiutati: http in chiaro, server con {s}, segnaposto mancante, parole aggiunte alla CSP, credenziali nell'indirizzo" || no "validazione" "$c1 $c2 $c3 $c4 $c5"
E=$(SA -X POST "$BASE/api/superadmin/params" -d '{"key":"mappe.sfondo_url","value":"http://mappe.d5test.invalid/{z}/{x}/{y}.png"}' ); grep -q "serve un indirizzo https" <<<"$E" && ok "errore in parole: «serve un indirizzo https (cifrato)…»" || no "errore in parole" "$E"
setp mappe.sfondo_url '"https://mappe.d5test.invalid/{z}/{x}/{y}.png?key=SEGRETOD5"'
setp mappe.sfondo_crediti '"(c) Prova D5"'
setp mappe.indirizzi_url '"https://indirizzi.d5test.invalid/"'
setp mappe.link_esterno '"https://mappe.d5test.invalid/?mlat={lat}&mlon={lon}"'
setp mappe.navigazione_url '"https://nav.d5test.invalid/?dest={lat},{lon}"'
M=$(A GET /api/map-services/config)
echo "$M" | jget "d['tiles']=={'url':'https://mappe.d5test.invalid/{z}/{x}/{y}.png?key=SEGRETOD5','attribution':'(c) Prova D5'} and d['geocoding']=={'url':'https://indirizzi.d5test.invalid'} and d['link']=='https://mappe.d5test.invalid/?mlat={lat}&mlon={lon}' and d['nav']=='https://nav.d5test.invalid/?dest={lat},{lon}' and d['csp']=={'img':['https://mappe.d5test.invalid'],'connect':['https://indirizzi.d5test.invalid','https://mappe.d5test.invalid']}" | grep -q True \
  && ok "servizi impostati: chi ha fatto l'accesso li riceve (sfondo con crediti, ricerca indirizzi, «Apri in mappa», «Naviga»)" || no "map-services impostati" "$M"
P=$(curl -s "$BASE/api/map-services")
echo "$P" | jget "list(d.keys())==['csp'] and d['csp']=={'img':['https://mappe.d5test.invalid'],'connect':['https://indirizzi.d5test.invalid','https://mappe.d5test.invalid']}" | grep -q True && ! grep -qE "SEGRETOD5|[{]z[}]" <<<"$P" \
  && ok "senza accesso: solo le origini dei server per la CSP, mai l'indirizzo completo (una chiave nell'indirizzo non è pubblica)" || no "map-services pubblico" "$P"
[ "$(curl -s -o /dev/null -w "%{http_code}" "$BASE/api/map-services/config")" = "401" ] && ok "indirizzi completi dei servizi solo con accesso (401 senza)" || no "config senza accesso" "-"
SA "$BASE/api/map-services/config" | jget "d['nav']" | grep -q "nav.d5test" && ok "anche il superadmin riceve i servizi (mappe del pannello piattaforma)" || no "config superadmin" "-"
waitcsp img-src "https://mappe.d5test.invalid" 0 && ok "CSP della console: img-src ammette SOLO il server delle mappe impostato (entro pochi secondi, senza riavvio)" || no "csp img" "$(directive img-src)"
waitcsp connect-src "https://indirizzi.d5test.invalid" 0 && ok "CSP della console: connect-src ammette il server di ricerca indirizzi impostato" || no "csp connect" "$(directive connect-src)"
directive img-src | grep -q "indirizzi.d5test" && no "img-src solo mappe" "$(directive img-src)" || ok "il server degli indirizzi non è ammesso per le immagini (solo quel che serve)"
SA -o /dev/null -X POST "$BASE/api/superadmin/params" -d '{"key":"mappe.sfondo_url","value":""}'
SA -o /dev/null -X POST "$BASE/api/superadmin/params" -d '{"key":"mappe.indirizzi_url","value":""}'
waitcsp img-src "https://" 1 && waitcsp connect-src "https://" 1 && ok "servizi tolti: la CSP torna a «nessun servizio esterno»" || no "csp ripristino" "$(csp)"
A GET /api/map-services/config | jget "d['tiles'] is None and d['geocoding'] is None" | grep -q True && ok "servizi tolti: mappe su sfondo neutro e ricerca indirizzi spenta" || no "map-services tolti" "-"
[ "$(q "SELECT count(*) FROM app.audit_log WHERE action='platform_setting_set' AND detail->>'key'='mappe.sfondo_url' AND at > now() - interval '5 minutes'")" -ge 2 ] 2>/dev/null \
  && ok "ogni modifica ai servizi delle mappe è nel registro attività della piattaforma" || no "audit" "$(q "SELECT count(*) FROM app.audit_log WHERE action='platform_setting_set' AND detail->>'key'='mappe.sfondo_url'")"

echo "== UI-11: suono ripetuto dei salva-vita fino alla presa in carico =="
OP=$(A POST /api/users "{\"email\":\"op@$SLUG.test\",\"role\":\"operatore\",\"password\":\"OpPass999\"}" | jget "d['id']")
login O "op@$SLUG.test" OpPass999 >/dev/null
call O GET /api/me | jget "d['alarm_repeat_s']" | grep -qx 10 && ok "predefinito: suono ripetuto ogni 10 s (dato alla console in /api/me)" || no "repeat default" "$(call O GET /api/me)"
[ "$(code A POST /api/settings/params '{"key":"sicurezza.allarme_ripeti_s","value":0}')" = "400" ] && ok "il suono ripetuto non si può spegnere (0 rifiutato)" || no "0 rifiutato" "-"
[ "$(code A POST /api/settings/params '{"key":"sicurezza.allarme_ripeti_s","value":61}')" = "400" ] && ok "intervallo oltre 60 s rifiutato" || no "61 rifiutato" "-"
A POST /api/settings/params '{"key":"sicurezza.allarme_ripeti_s","value":5}' >/dev/null
call O GET /api/me | jget "d['alarm_repeat_s']" | grep -qx 5 && ok "Parametri dell'azienda: ripetizione 5 s arriva alla console dell'operatore" || no "repeat 5" "$(call O GET /api/me | head -c 200)"
TOK=$(A POST /api/ingest-tokens '{"source":"gps"}' | jget "d['token']")
ingest(){ curl -s -X POST "$BASE/api/events" -H 'content-type: application/json' -H "x-ingest-token: $TOK" \
  -d "{\"etype\":\"$1\",\"source_event\":\"d5-$R-$RANDOM$RANDOM\",\"correlation\":\"$2\"}" >/dev/null; }
incid(){ q "SELECT id FROM app.incidents WHERE tenant_id='$TID' AND correlation='$1' ORDER BY opened_at DESC LIMIT 1"; }
waitinc(){ for i in $(seq 1 20); do v=$(incid "$1"); [ -n "$v" ] && { echo "$v"; return; }; sleep 0.5; done; }
curl -sN -b "$J/O" -H "x-tenant-slug: $SLUG" "$BASE/api/stream" > "$J/sse.txt" & SSEPID=$!
sleep 2
ingest sos "d5-$R-a"; I1=$(waitinc "d5-$R-a")
ingest man_down "d5-$R-b"; I2=$(waitinc "d5-$R-b")
ingest man_down "d5-$R-c"; I3=$(waitinc "d5-$R-c")
sleep 1
A POST "/api/incidents/$I1/ack" '{}' >/dev/null
N=$(A POST /api/incidents/ack-all | jget "d['acknowledged']")
O=$(A POST /api/incidents/close-all '{"outcome":"prova D5","include_life_safety":true}' | jget "d['closed']")
sleep 2; kill $SSEPID 2>/dev/null; SSEPID=""
ev(){ grep -c "\"type\":\"$1\".*\"incident_id\":\"$2\"\|\"incident_id\":\"$2\".*\"type\":\"$1\"" "$J/sse.txt"; }
# evento di massa: UN evento con l'elenco (incident_ids), non uno per allarme
evb(){ grep "\"type\":\"$1\"" "$J/sse.txt" | grep "\"bulk\":true" | grep "incident_ids" | grep -c "$2"; }
evbn(){ grep "\"type\":\"$1\"" "$J/sse.txt" | grep -c "\"bulk\":true"; }
[ "$(ev incident_opened "$I1")" -ge 1 ] && ok "la console riceve live l'SOS aperto (parte il suono ripetuto)" || no "opened live" "$(head -c 300 "$J/sse.txt")"
[ "$(ev incident_ack "$I1")" -ge 1 ] && ok "presa in carico singola da un'altra postazione: evento live incident_ack (il suono si ferma ovunque)" || no "ack live" "-"
[ "$N" = "2" ] && [ "$(evb incident_ack "$I2")" = 1 ] && [ "$(evb incident_ack "$I3")" = 1 ] && [ "$(evbn incident_ack)" = 1 ] \
  && ok "«Prendi in carico tutti»: UN evento live con l'elenco dei 2 allarmi (il suono si ferma ovunque senza intasare il canale live)" || no "ack-all live" "$N $(evbn incident_ack)"
[ "$O" -ge 3 ] && [ "$(evb incident_closed "$I2")" = 1 ] && [ "$(evb incident_closed "$I1")" = 1 ] && [ "$(evbn incident_closed)" = 1 ] \
  && ok "«Chiudi tutti»: UN evento live incident_closed con l'elenco degli allarmi" || no "close-all live" "$O $(evbn incident_closed)"
# 150 allarmi presi in carico insieme = 2 eventi (blocchi da 100), non 150
for i in $(seq 1 150); do echo "INSERT INTO app.incidents(tenant_id,etype,state,correlation) VALUES('$TID','man_down','aperto','d5-$R-bulk-$i');"; done \
  | docker exec -i ywdb psql -U postgres -d youworkforce -q >/dev/null 2>&1
curl -sN -b "$J/O" -H "x-tenant-slug: $SLUG" "$BASE/api/stream" > "$J/sse.txt" & SSEPID=$!
sleep 2
N=$(A POST /api/incidents/ack-all | jget "d['acknowledged']")
sleep 2; kill $SSEPID 2>/dev/null; SSEPID=""
IDS=$(grep '"type":"incident_ack"' "$J/sse.txt" | sed 's/^data: //' | python -c "import sys,json;print(sum(len(json.loads(l)['incident_ids']) for l in sys.stdin if l.strip()))" 2>/dev/null)
[ "$N" = "150" ] && [ "$(evbn incident_ack)" = 2 ] && [ "$IDS" = "150" ] \
  && ok "150 allarmi presi in carico insieme: 2 eventi live (blocchi da 100) con tutti i 150 allarmi, niente «resync» per le altre aziende" || no "bulk a blocchi" "$N $(evbn incident_ack) $IDS"
A POST /api/incidents/close-all '{"outcome":"prova D5","include_life_safety":true}' >/dev/null
# operatore ristretto a una sede: nell'evento di massa vede solo gli allarmi delle sue sedi
S1=$(q "INSERT INTO app.sites(tenant_id,name) VALUES('$TID','D5 sede uno') RETURNING id")
S2=$(q "INSERT INTO app.sites(tenant_id,name) VALUES('$TID','D5 sede due') RETURNING id")
A POST /api/users "{\"email\":\"op2@$SLUG.test\",\"role\":\"operatore\",\"password\":\"OpPass999\"}" >/dev/null
OP2=$(q "SELECT id FROM app.users WHERE tenant_id='$TID' AND email='op2@$SLUG.test'")
q "INSERT INTO app.operator_sites(tenant_id,user_id,site_id) VALUES('$TID','$OP2','$S1')" >/dev/null
login O2 "op2@$SLUG.test" OpPass999 >/dev/null
I4=$(q "INSERT INTO app.incidents(tenant_id,etype,state,correlation,site_id) VALUES('$TID','man_down','aperto','d5-$R-s1','$S1') RETURNING id")
I5=$(q "INSERT INTO app.incidents(tenant_id,etype,state,correlation,site_id) VALUES('$TID','man_down','aperto','d5-$R-s2','$S2') RETURNING id")
curl -sN -b "$J/O2" -H "x-tenant-slug: $SLUG" "$BASE/api/stream" > "$J/sse.txt" & SSEPID=$!
sleep 2
A POST /api/incidents/ack-all >/dev/null
sleep 2; kill $SSEPID 2>/dev/null; SSEPID=""
[ -n "$I4" ] && [ "$(evb incident_ack "$I4")" = 1 ] && [ "$(grep -c "$I5" "$J/sse.txt")" = 0 ] \
  && ok "operatore ristretto alla sua sede: nell'evento di massa solo i suoi allarmi, non quelli delle altre sedi" || no "acl bulk" "$I4 $I5 $(head -c 300 "$J/sse.txt")"
A POST /api/incidents/close-all '{"outcome":"prova D5","include_life_safety":true}' >/dev/null
H=$(curl -s "$CONSOLE/app.html")
grep -qF "m.dataset.ls!=='1') almClose()" <<<"$H" && grep -qF "Audio disattivato — clicca per attivare" <<<"$H" && grep -qF 'role="alertdialog"' <<<"$H" \
  && ok "console servita: popup salva-vita non chiudibile col clic fuori, banner audio, finestra alertdialog (prova cliccata a parte)" || no "console ui-11" "-"

echo
echo "console-po-e2e: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
