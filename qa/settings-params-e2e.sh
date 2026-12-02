#!/usr/bin/env bash
# Fase P del collaudo (29/11/2026): i parametri di funzionamento si gestiscono da UI (registro unico
# core/src/settings.rs, valori in app.tenant_settings / app.platform_settings, migrazione 0174).
# Prova: elenco per moduli attivi, validazione con messaggi in parole, permesso settings.manage,
# isolamento fra aziende, EFFETTO reale (raggio della timbratura con la distanza dalla commessa,
# chiusura d'ufficio delle presenze col limite dell'azienda) e parametri della piattaforma (superadmin).
# Aziende di prova: acme (cantieri attivo) e globex (senza cantieri). Lascia tutto come l'ha trovato.
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  (${2:-})"; FAIL=$((FAIL+1)); }
jv(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)" 2>/dev/null; }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1"; }
one(){ sql "$1" | head -1 | tr -d '[:space:]'; }
TMP=$(mktemp -d)
login(){ # slug email password -> csrf, cookie in $TMP/<slug>_<user>
  curl -s -c "$TMP/$1_${2%%@*}" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: $1" \
    -d "{\"email\":\"$2\",\"password\":\"$3\"}" | jv 'd.get("csrf","")'; }
call(){ # slug user csrf curl-args...
  curl -s -b "$TMP/$1_$2" -H "x-tenant-slug: $1" -H "x-csrf-token: $3" -H 'content-type: application/json' "${@:4}"; }
setp(){ call acme admin "$CA" -X POST "$BASE/api/settings/params" -d "{\"key\":\"$1\",\"value\":$2}"; }

TID=$(one "SELECT id FROM app.tenants WHERE slug='acme'")
sql "DELETE FROM app.tenant_settings WHERE tenant_id='$TID'" >/dev/null

CA=$(login acme admin@acme.loneworker.eu demo)
R=$(call acme admin "$CA" "$BASE/api/settings/params")
KEYS=$(echo "$R" | jv '",".join(p["key"] for p in d["params"])')
echo "$KEYS" | grep -q "cantieri.presence_radius_m" && echo "$KEYS" | grep -q "privacy.retention_days" \
  && ok "admin acme: elenco con i parametri dei moduli attivi ($KEYS)" || no "elenco parametri" "$R"
echo "$R" | jv 'all(p["label"] and p["help"] and "default" in p for p in d["params"])' | grep -q True \
  && ok "ogni parametro ha nome, spiegazione e predefinito" || no "campi mancanti" "-"
echo "$KEYS" | grep -q "platform\." && no "parametri della piattaforma visibili all'azienda" "$KEYS" || ok "nessun parametro della piattaforma nella pagina dell'azienda"

E=$(setp cantieri.presence_radius_m 10)
echo "$E" | grep -q "tra 50 e 5000 metri" && ok "fuori limiti: errore in parole con i limiti" || no "validazione raggio" "$E"
E=$(setp privacy.retention_days 5)
echo "$E" | grep -q "oppure 0" && ok "conservazione 5 giorni rifiutata (min 30, 0 = mai)" || no "validazione conservazione" "$E"
E=$(call acme admin "$CA" -X POST "$BASE/api/settings/params" -d '{"key":"platform.public_base","value":"https://x.it"}')
echo "$E" | grep -q "sconosciuto" && ok "l'azienda non può scrivere un parametro della piattaforma" || no "scrittura piattaforma da azienda" "$E"

CO=$(login acme operatore@acme.loneworker.eu demo)
E=$(call acme operatore "$CO" "$BASE/api/settings/params")
echo "$E" | grep -q "settings.manage" && ok "operatore: niente accesso ai parametri" || no "operatore vede i parametri" "$E"

R=$(setp cantieri.presence_radius_m 800)
echo "$R" | jv '[p for p in d["params"] if p["key"]=="cantieri.presence_radius_m"][0]["value"]' | grep -q 800 \
  && ok "raggio salvato a 800 m" || no "salvataggio raggio" "$R"
CG=$(login globex admin@globex.loneworker.eu demo)
R=$(call globex admin "$CG" "$BASE/api/settings/params")
echo "$R" | grep -q "presence_radius" && no "globex (senza cantieri) vede il raggio" "$R" || ok "globex: niente parametri di Cantieri (modulo non attivo)"
[ "$(one "SELECT count(*) FROM app.tenant_settings s JOIN app.tenants t ON t.id=s.tenant_id WHERE t.slug='globex'")" = "0" ] \
  && ok "isolamento: il valore di acme non tocca globex" || no "valore finito su globex" "-"

# effetto reale: commessa con posizione propria (senza sede georeferenziata), entrata a ~600 m
CID=$(one "INSERT INTO app.commesse(tenant_id,code,name,lat,lon) VALUES('$TID','PRM-$(date +%s%N)','Collaudo parametri',45.4642,9.19) RETURNING id")
CM=$(login acme mario@acme.loneworker.eu demo)
clock(){ call acme mario "$CM" -X POST "$BASE/api/commesse/$CID/presenze/in" -d '{"lat":45.4696,"lon":9.19}'; }
out(){ call acme mario "$CM" -X POST "$BASE/api/commesse/$CID/presenze/out" -d '{}' >/dev/null; }
sql "UPDATE app.commessa_presenze SET clock_out=clock_in WHERE tenant_id='$TID' AND user_id=(SELECT id FROM app.users WHERE email='mario@acme.loneworker.eu') AND clock_out IS NULL" >/dev/null
R=$(clock); out
D=$(echo "$R" | jv 'd["distance_m"]'); O=$(echo "$R" | jv 'd["outside_area"]')
[ "${D%.*}" -ge 550 ] 2>/dev/null && [ "${D%.*}" -le 650 ] && ok "distanza calcolata dalla posizione della commessa (${D} m)" || no "distanza" "$R"
[ "$O" = "False" ] && ok "raggio 800: entrata a ~600 m dentro l'area" || no "raggio 800 non applicato" "$R"
setp cantieri.presence_radius_m null >/dev/null
R=$(clock); out
[ "$(echo "$R" | jv 'd["outside_area"]')" = "True" ] && [ "$(echo "$R" | jv 'int(d["radius_m"])')" = "500" ] \
  && ok "ripristinato il predefinito (500 m): la stessa entrata è «fuori area»" || no "ripristino raggio" "$R"

# chiusura d'ufficio: limite dell'azienda 4 ore; presenza aperta da 5 ore -> chiusa entro un giro del worker
setp cantieri.presence_autoclose_h 4 >/dev/null
UID_M=$(one "SELECT id FROM app.users WHERE email='mario@acme.loneworker.eu'")
PID=$(one "INSERT INTO app.commessa_presenze(tenant_id,commessa_id,user_id,source,clock_in) VALUES('$TID','$CID','$UID_M','manuale',now()-interval '5 hours') RETURNING id")
AC=""; for i in $(seq 1 45); do AC=$(one "SELECT auto_closed FROM app.commessa_presenze WHERE id='$PID'"); [ "$AC" = "t" ] && break; sleep 2; done
[ "$AC" = "t" ] && ok "presenza aperta da 5 ore chiusa d'ufficio col limite di 4 ore dell'azienda" || no "chiusura d'ufficio col limite dell'azienda" "auto_closed=$AC"
setp cantieri.presence_autoclose_h null >/dev/null
PID2=$(one "INSERT INTO app.commessa_presenze(tenant_id,commessa_id,user_id,source,clock_in) VALUES('$TID','$CID','$UID_M','manuale',now()-interval '5 hours') RETURNING id")
sleep 65
[ "$(one "SELECT auto_closed FROM app.commessa_presenze WHERE id='$PID2'")" = "f" ] \
  && ok "col predefinito (16 ore) una presenza di 5 ore resta aperta" || no "predefinito 16 ore" "-"
sql "DELETE FROM app.commessa_presenze WHERE commessa_id='$CID'; DELETE FROM app.commesse WHERE id='$CID'" >/dev/null

# piattaforma (superadmin)
curl -s -c "$TMP/sa" -o /dev/null -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' \
  -d "{\"email\":\"$SA_EMAIL\",\"password\":\"$SA_PASS\"}"
SCS=$(grep -i csrf "$TMP/sa" | awk '{print $NF}' | head -1)
sa(){ curl -s -b "$TMP/sa" -H "x-csrf-token: $SCS" -H 'content-type: application/json' "$@"; }
R=$(sa "$BASE/api/superadmin/params")
echo "$R" | jv '",".join(p["key"] for p in d["params"])' | grep -q "platform.public_base" && ok "superadmin: parametri della piattaforma" || no "superadmin params" "$R"
PREV=$(one "SELECT value #>> '{}' FROM app.platform_settings WHERE key='platform.email_domain'")
E=$(sa -X POST "$BASE/api/superadmin/params" -d '{"key":"platform.email_domain","value":"non valido"}')
echo "$E" | grep -q "dominio non valido" && ok "dominio non valido rifiutato in parole" || no "validazione dominio" "$E"
R=$(sa -X POST "$BASE/api/superadmin/params" -d '{"key":"platform.email_domain","value":"avvisi.collaudo.it"}')
echo "$R" | jv '[p for p in d["params"] if p["key"]=="platform.email_domain"][0]["source"]' | grep -q piattaforma \
  && ok "dominio salvato dal superadmin (fonte: piattaforma)" || no "salvataggio dominio" "$R"
if [ -n "$PREV" ]; then sa -X POST "$BASE/api/superadmin/params" -d "{\"key\":\"platform.email_domain\",\"value\":\"$PREV\"}" >/dev/null
else sa -X POST "$BASE/api/superadmin/params" -d '{"key":"platform.email_domain","value":null}' >/dev/null; fi
E=$(call acme admin "$CA" "$BASE/api/superadmin/params")
echo "$E" | grep -q '"params"' && no "un'azienda legge i parametri della piattaforma" "$E" || ok "i parametri della piattaforma restano del superadmin"

sql "DELETE FROM app.tenant_settings WHERE tenant_id='$TID'" >/dev/null
rm -rf "$TMP"
echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ]
