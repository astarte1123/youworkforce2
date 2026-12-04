#!/usr/bin/env bash
# Audit 30/11/2026 — Console, superadmin e i18n: lotto medi/bassi (UI-07, UI-10, UI-17) e le rotte
# segnalate da qa/handler-guards (permesso dichiarato o pubblica per scelta), con effetti reali:
#  - UI-07 la cronologia dell'allarme restituisce l'ora di ogni passo («at»)
#  - UI-10 canali di consegna: un valore vuoto NON toglie più il canale (400, valore invariato);
#          solo «togli» (null) lo toglie
#  - UI-17 scadenziario: orizzonte e preavviso da Parametri (prima 60/30 cablati)
#  - handler-guards: annulla/assegna a gruppo/cancella allegato solo per chi pianifica o l'autore;
#          conservazione privacy solo con gdpr.manage; /api/policy pubblica ma senza dati del tenant
# Tenant usa-e-getta (eliminato alla fine). Il canale YW_ESC_FROM torna com'era.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" 2>&1 | head -1 | tr -d '\r'; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
SAc(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="ui$R"
FROM0=$(sql "SELECT value FROM app.delivery_channels WHERE key='YW_ESC_FROM'")
TID=$(SA POST /api/superadmin/tenants "{\"slug\":\"$SLUG\",\"name\":\"Ui $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"loneworker\",\"interventi\",\"mezzi\"]}" | py "d.get('id','')")
cleanup(){
  if [ -n "$FROM0" ]; then SA POST /api/superadmin/channels "{\"key\":\"YW_ESC_FROM\",\"value\":\"$FROM0\"}" >/dev/null
  else SA POST /api/superadmin/channels '{"key":"YW_ESC_FROM","value":null}' >/dev/null; fi
  curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"
  rm -rf "$J"; }
trap cleanup EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
upload(){ printf 'FOTO-PROVA-%s' "$R" | curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: image/png' -X POST "$BASE/api/orders/$2/attachments?kind=photo&filename=f.png" --data-binary @- | py "d.get('id','')"; }
login A "a@$SLUG.test" DirectPass9
call A PUT /api/settings/timezone '{"timezone":"Europe/Rome"}' >/dev/null
mk(){ call A POST /api/users "{\"email\":\"$1@$SLUG.test\",\"role\":\"$2\",\"password\":\"WorkPass9x\"}" | py "d.get('id','')"; }
UW=$(mk w lavoratore); UW2=$(mk w2 lavoratore); UO=$(mk op operatore); UP=$(mk plan pianificatore)
login W "w@$SLUG.test" WorkPass9x; login W2 "w2@$SLUG.test" WorkPass9x; login O "op@$SLUG.test" WorkPass9x; login P "plan@$SLUG.test" WorkPass9x
S1=$(call A POST /api/sites '{"name":"Nord"}' | py "d['id']")
ver(){ sql "SELECT version FROM app.work_orders WHERE id='$1'"; }

echo "== UI-07 ora dei passi nella cronologia dell'allarme =="
I=$(call W POST /api/sos "{\"lat\":45.1,\"lon\":9.1,\"client_key\":\"ui-$R\"}" | py "d.get('incident_id','')")
call O POST "/api/incidents/$I/ack" >/dev/null
TL=$(call O GET "/api/incidents/$I/timeline")
N=$(echo "$TL" | py "len(d)"); NAT=$(echo "$TL" | py "sum(1 for e in d if e.get('at'))")
{ [ "${N:-0}" -ge 2 ] && [ "$N" = "$NAT" ]; } && ok "ogni passo ha l'ora ($NAT/$N)" || no "at mancante" "$TL"
echo "$TL" | py "__import__('datetime').datetime.fromisoformat(d[0]['at'].replace('Z','+00:00')).year>=2024" | grep -q True && ok "ora in formato ISO leggibile dalla console" || no "formato at" "$TL"
echo "$TL" | py "[e['at'] for e in d]==sorted(e['at'] for e in d)" | grep -q True && ok "passi in ordine di tempo" || no "ordine" "$TL"

echo "== UI-10 canali di consegna: vuoto non toglie =="
SA POST /api/superadmin/channels '{"key":"YW_ESC_FROM","value":"+390200000077"}' >/dev/null
C=$(SAc POST /api/superadmin/channels '{"key":"YW_ESC_FROM","value":""}'); [ "$C" = "400" ] && ok "valore vuoto rifiutato (400)" || no "vuoto" "$C"
C=$(SAc POST /api/superadmin/channels '{"key":"YW_ESC_FROM","value":"   "}'); [ "$C" = "400" ] && ok "solo spazi rifiutato (400)" || no "spazi" "$C"
[ "$(sql "SELECT value FROM app.delivery_channels WHERE key='YW_ESC_FROM'")" = "+390200000077" ] && ok "il canale resta impostato" || no "canale tolto" "$(sql "SELECT value FROM app.delivery_channels WHERE key='YW_ESC_FROM'")"
SA POST /api/superadmin/channels '{"key":"YW_ESC_FROM","value":null}' >/dev/null
[ "$(sql "SELECT count(*) FROM app.delivery_channels WHERE key='YW_ESC_FROM'")" = "0" ] && ok "«togli» (null) toglie ancora il valore" || no "togli" "-"

echo "== UI-17 scadenze da Parametri =="
AS=$(call A POST /api/assets "{\"name\":\"Furgone $R\",\"kind\":\"veicolo\"}" | py "d['id']")
# «oggi» nel fuso dell'azienda, come lo conta il server (la data UTC del runner tra le 23 e mezzanotte
# è il giorno prima e dava 74 giorni invece di 75)
D75=$(sql "SELECT ((now() AT TIME ZONE COALESCE(NULLIF(timezone,''),'Europe/Rome'))::date + 75) FROM app.tenants WHERE id='$TID'")
call A POST "/api/assets/$AS/deadlines" "{\"kind\":\"revisione\",\"due_date\":\"$D75\"}" >/dev/null
DL=$(call A GET /api/deadlines)
echo "$DL" | py "d['days']==60 and d['warn_days']==30 and not d['items']" | grep -q True && ok "predefiniti 60/30: la scadenza a 75 giorni non compare" || no "predefiniti" "$DL"
C=$(code A POST /api/settings/params '{"key":"scadenze.orizzonte_giorni","value":3}'); [ "$C" = "400" ] && ok "orizzonte sotto il minimo rifiutato (400)" || no "minimo" "$C"
C=$(code O POST /api/settings/params '{"key":"scadenze.orizzonte_giorni","value":90}'); [ "$C" = "403" ] && ok "l'operatore non cambia i parametri (403)" || no "acl param" "$C"
call A POST /api/settings/params '{"key":"scadenze.orizzonte_giorni","value":90}' >/dev/null
call A POST /api/settings/params '{"key":"scadenze.preavviso_giorni","value":80}' >/dev/null
DL=$(call A GET /api/deadlines)
echo "$DL" | py "d['days']==90 and d['warn_days']==80 and len(d['items'])==1 and d['items'][0]['days_left']==75" | grep -q True && ok "orizzonte 90: la scadenza a 75 giorni compare, preavviso 80" || no "orizzonte" "$DL"
call A GET /api/assets | py "[a for a in d if a['id']=='$AS'][0]['next_deadline']['warn_days']==80" | grep -q True && ok "la scheda del mezzo riceve lo stesso preavviso" || no "asset warn" "-"
call A GET /api/settings/params | grep -q "Scadenze mostrate in anticipo" && ok "parametro con nome leggibile nella pagina Parametri" || no "label" "-"

echo "== handler-guards: rotte con permesso dichiarato =="
O1=$(call A POST /api/orders "{\"title\":\"Ui $R\",\"site_id\":\"$S1\",\"assigned_user\":\"$UW\"}" | py "d['id']")
G=$(call A POST /api/user-groups "{\"name\":\"Squadra $R\"}" | py "d.get('id','')")
C=$(code W POST "/api/orders/$O1/cancel" "{\"version\":$(ver "$O1"),\"reason\":\"x\"}"); [ "$C" = "403" ] && ok "il lavoratore non annulla l'intervento (403)" || no "cancel lavoratore" "$C"
C=$(code W POST "/api/orders/$O1/assign-group" "{\"version\":$(ver "$O1"),\"group_id\":\"$G\"}"); [ "$C" = "403" ] && ok "il lavoratore non assegna a un gruppo (403)" || no "assign-group lavoratore" "$C"
C=$(code P POST "/api/orders/$O1/assign-group" "{\"version\":$(ver "$O1"),\"group_id\":\"$G\"}"); [ "$C" = "200" ] && ok "chi pianifica assegna a un gruppo (200)" || no "assign-group planner" "$C"
AT=$(upload W "$O1")
C=$(code W2 DELETE "/api/orders/attachments/$AT"); [ "$C" = "403" ] && ok "un altro lavoratore non cancella la foto (403)" || no "del altro" "$C"
[ "$(sql "SELECT count(*) FROM app.work_order_attachments WHERE id='$AT' AND tenant_id='$TID'")" = "1" ] && ok "la foto è ancora nel DB" || no "foto sparita" "-"
C=$(code W DELETE "/api/orders/attachments/$AT"); [ "$C" = "200" ] && ok "l'autore cancella la sua foto (200)" || no "del autore" "$C"
C=$(code P POST "/api/orders/$O1/cancel" "{\"version\":$(ver "$O1"),\"reason\":\"prova\"}"); [ "$C" = "200" ] && ok "chi pianifica annulla (200)" || no "cancel planner" "$C"
C=$(code O POST /api/gdpr/retention/run); [ "$C" = "403" ] && ok "conservazione privacy: l'operatore non la avvia (403)" || no "retention operatore" "$C"
C=$(code A POST /api/gdpr/retention/run); { [ "$C" = "200" ] || [ "$C" = "400" ]; } && ok "conservazione privacy: l'amministratore sì ($C: disattivata = 400 con il motivo)" || no "retention admin" "$C"
PO=$(curl -s "$BASE/api/policy")
echo "$PO" | py "sorted(d)==['invite_days','password_initial_min','password_min','password_superadmin_min']" | grep -q True && ok "/api/policy pubblica: solo le regole delle password, nessun dato del tenant" || no "policy" "$PO"

echo "ui-guards: $PASS passed, $FAIL failed"
[ "$FAIL" = "0" ]
