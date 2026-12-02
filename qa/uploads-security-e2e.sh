#!/usr/bin/env bash
# Audit 30/11/2026 (GP-04, CA-01): i file caricati dagli utenti non diventano pagine eseguibili.
#  - piantina: solo PNG/JPEG/WebP riconosciuti dai byte (HTML/SVG rifiutati), servita come immagine
#  - allegati di intervento e commessa: tipo dai byte; HTML/altro = download (attachment), mai pagina
#  - sempre nosniff + CSP chiusa; anche i file caricati PRIMA della correzione
#  - allegati di commessa: fatture/SAL solo a chi vede i costi (prima bastava il modulo)
# Tenant usa-e-getta sul core reale.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)"; }
sqlq(){ docker exec -i ywdb psql -U postgres -d youworkforce -qtAc "$1"; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="up$R"
TID=$(curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$SLUG\",\"name\":\"Upload $R\",\"admin_email\":\"a@$SLUG.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"gps\",\"interventi\",\"cantieri\"]}" | py "d.get('id','')")
trap 'curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/$TID" -d "{\"slug\":\"$SLUG\"}"; rm -rf "$J"' EXIT
[ -n "$TID" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $SLUG" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
up(){ curl -s -b "$J/$1" -H "x-tenant-slug: $SLUG" -H "x-csrf-token: $(csrf $1)" -H "content-type: $2" -X POST "$BASE$3" --data-binary "@$4" ${5:+-w "$5"}; }
hdr(){ curl -s -D - -o /dev/null -b "$J/$1" -H "x-tenant-slug: $SLUG" "$BASE$2" | tr -d '\r'; }
login A "a@$SLUG.test" DirectPass9
printf '<html><body><script>document.title="PWNED"</script></body></html>' > "$J/evil.html"
python -c "import base64,sys;open(sys.argv[1],'wb').write(base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='))" "$J/p.png"

echo "== piantine =="
C=$(up A text/html "/api/floorplans?name=Evil&width=10&height=10" "$J/evil.html" "%{http_code}" | tail -c 3)
[ "$C" = "415" ] && ok "piantina HTML dichiarata text/html: rifiutata (415)" || no "piantina html" "$C"
FP=$(up A text/html "/api/floorplans?name=Png&width=1&height=1" "$J/p.png" | py "d['id']")
H=$(hdr A "/api/floorplans/$FP/image")
echo "$H" | grep -qi "^content-type: image/png" && echo "$H" | grep -qi "x-content-type-options: nosniff" && echo "$H" | grep -qi "content-security-policy: default-src 'none'" \
  && ok "PNG dichiarato text/html: salvato e servito come image/png, nosniff, CSP chiusa" || no "piantina png" "$H"
# piantina HTML caricata PRIMA della correzione (scritta a mano nel DB)
sqlq "INSERT INTO app.floorplans(tenant_id,name,content_type,width,height,image) VALUES('$TID','Vecchia','text/html',10,10,convert_to('<html><script>x</script></html>','UTF8'))" >/dev/null
FV=$(sqlq "SELECT id FROM app.floorplans WHERE tenant_id='$TID' AND name='Vecchia'" | head -1)
H=$(hdr A "/api/floorplans/$FV/image")
echo "$H" | grep -qi "^content-type: application/octet-stream" && echo "$H" | grep -qi "content-disposition: attachment" \
  && ok "piantina HTML già presente nel DB: ora è un download, mai una pagina" || no "piantina vecchia" "$H"

echo "== allegati di intervento =="
O=$(call A POST /api/orders '{"title":"Intervento allegati"}' | py "d['id']")
AT=$(up A text/html "/api/orders/$O/attachments?kind=doc&filename=fattura.html" "$J/evil.html" | py "d['id']")
H=$(hdr A "/api/orders/attachments/$AT")
echo "$H" | grep -qi "^content-type: application/octet-stream" && echo "$H" | grep -qi 'content-disposition: attachment; filename="fattura.html"' && echo "$H" | grep -qi "nosniff" \
  && ok "allegato HTML: scaricato come file (attachment), non aperto come pagina" || no "allegato html" "$H"
AP=$(up A application/octet-stream "/api/orders/$O/attachments?kind=photo" "$J/p.png" | py "d['id']")
hdr A "/api/orders/attachments/$AP" | grep -qi "^content-type: image/png" && ok "foto PNG: riconosciuta dai byte e mostrata come immagine" || no "foto" "-"

echo "== allegati di commessa: fatture e SAL =="
CM=$(call A POST /api/commesse "{\"code\":\"C$R\",\"name\":\"Commessa\"}" | py "d['id']")
AF=$(up A application/pdf "/api/commesse/$CM/attachments?kind=doc&entity_kind=fattura&filename=f.pdf" "$J/p.png" | py "d['id']")
call A POST /api/users "{\"email\":\"w@$SLUG.test\",\"role\":\"lavoratore\",\"password\":\"WorkPass9\"}" >/dev/null
login W "w@$SLUG.test" WorkPass9
CW=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/W" -H "x-tenant-slug: $SLUG" "$BASE/api/commessa-attachments/$AF")
CA=$(curl -s -o /dev/null -w "%{http_code}" -b "$J/A" -H "x-tenant-slug: $SLUG" "$BASE/api/commessa-attachments/$AF")
[ "$CW" = "403" ] && [ "$CA" = "200" ] && ok "fattura di commessa: il lavoratore non la scarica (403), l'amministratore sì" || no "fattura" "lav=$CW admin=$CA"

echo
echo "RISULTATO: $PASS PASS, $FAIL FAIL"
[ "$FAIL" = "0" ]
