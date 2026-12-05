#!/usr/bin/env bash
# App dell'operaio M4 — squadre: caposquadra e vice, modalità dell'azienda («Come lavorano le squadre»),
# chi guida (caposquadra non assente → vice non assente → chiunque) e rifiuti a chi non guida.
# Spec: docs/superpowers/specs/2026-12-05-app-operaio-m4-design.md. Tenant usa-e-getta (cancellati alla fine).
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
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="tp$R"; SLUG2="tq$R"
mkt(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$1\",\"name\":\"Tp $1\",\"admin_email\":\"a@$1.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"interventi\"]}" | py "d.get('id','')"; }
TID=$(mkt $SLUG); TID2=$(mkt $SLUG2)
trap 'for p in "$TID:$SLUG" "$TID2:$SLUG2"; do curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/${p%%:*}" -d "{\"slug\":\"${p#*:}\"}"; done; rm -rf "$J"' EXIT
[ -n "$TID" ] && [ -n "$TID2" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: ${4:-$SLUG}" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; echo "${4:-$SLUG}" > "$J/$1.slug"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: $(cat "$J/$1.slug")" -H "x-csrf-token: $(csrf "$1")" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $(cat "$J/$1.slug")" -H "x-csrf-token: $(csrf "$1")" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
# body+code: stampa «codice corpo»
cb(){ curl -s -w " %{http_code}" -b "$J/$1" -H "x-tenant-slug: $(cat "$J/$1.slug")" -H "x-csrf-token: $(csrf "$1")" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
setmods(){ sqlq "DELETE FROM app.tenant_modules WHERE tenant_id='$1'"; local t=$1; shift
  for m in "$@"; do sqlq "INSERT INTO app.tenant_modules(tenant_id,module_code,state) VALUES('$t','$m','attivo')"; done; }

login A "a@$SLUG.test" DirectPass9
mk(){ call A POST /api/users "{\"email\":\"$1@$SLUG.test\",\"role\":\"$2\",\"password\":\"WorkPass9\"}" | py "d['id']"; }
PL=$(mk pl pianificatore); W1=$(mk w1 lavoratore); W2=$(mk w2 lavoratore); W3=$(mk w3 lavoratore)
sqlq "UPDATE app.users SET full_name='Marco Bianchi' WHERE id='$W1'"
sqlq "UPDATE app.users SET full_name='Luca Ferri' WHERE id='$W2'"
sqlq "UPDATE app.users SET full_name='Gino Verdi' WHERE id='$W3'"
for u in pl w1 w2 w3; do login $u "$u@$SLUG.test" WorkPass9; done
login X "a@$SLUG2.test" DirectPass9 $SLUG2
G1=$(call A POST /api/user-groups '{"name":"Squadra Nord","kind":"squadra"}' | py "d['id']")
for u in $W1 $W2 $W3; do call A POST "/api/user-groups/$G1/members" "{\"user_id\":\"$u\"}" >/dev/null; done
S1=$(call A POST /api/sites '{"name":"Condominio Le Querce","lat":45.53,"lon":9.20}' | py "d['id']")
TD=$(call w1 GET /api/my/day | py "d['date']")
# at <giorni da oggi> <HH:MM> -> istante ISO nel fuso Europe/Rome
at(){ python -c "import datetime as t,zoneinfo as z;d=t.date.fromisoformat('$TD')+t.timedelta(days=$1);h,m=map(int,'$2'.split(':'));print(t.datetime(d.year,d.month,d.day,h,m,tzinfo=z.ZoneInfo('Europe/Rome')).isoformat())"; }
ver(){ sqlv "SELECT version FROM app.work_orders WHERE id='$1'"; }
role(){ cb A POST "/api/user-groups/$G1/members/$1/role" "{\"role\":\"$2\"}"; }
grp(){ call A GET /api/user-groups | py "[g for g in d if g['id']=='$G1'][0]$1"; }
mem(){ call A GET /api/user-groups | py "[m for m in [g for g in d if g['id']=='$G1'][0]['members'] if m['user_id']=='$1'][0]$2"; }
absent(){ sqlq "INSERT INTO app.worker_absences(tenant_id,user_id,starts_at,ends_at,kind) VALUES('$TID','$1','$(at 0 00:00)','$(at 1 00:00)','${2:-ferie}')"; }
present(){ sqlq "DELETE FROM app.worker_absences WHERE user_id='$1'"; }
mode(){ cb A POST /api/settings/params "{\"key\":\"campo.modo_squadre\",\"value\":\"$1\"}" | awk '{print $NF}'; }
neword(){ call pl POST /api/orders "{\"title\":\"$1\",\"site_id\":\"$S1\",${2:-\"assigned_group\":\"$G1\"},\"scheduled_start\":\"$(at 0 09:00)\",\"scheduled_end\":\"$(at 0 10:00)\"}" | py "d['id']"; }
start(){ code $1 POST "/api/orders/$2/start" "{\"version\":$(ver $2)}"; }

echo "== ruoli e chi guida =="
RC=$(role $W1 caposquadra); [ "${RC##* }" = 200 ] && ok "W1 caposquadra" || no "ruolo caposquadra" "$RC"
RC=$(role $W2 caposquadra); [ "${RC##* }" = 409 ] && echo "$RC" | grep -q "La squadra ha già un caposquadra" \
  && ok "secondo caposquadra: 409 «La squadra ha già un caposquadra»" || no "secondo caposquadra" "$RC"
RC=$(role $W2 vice); [ "${RC##* }" = 200 ] && ok "W2 vice" || no "vice" "$RC"
RC=$(role $W3 vice); [ "${RC##* }" = 409 ] && echo "$RC" | grep -q "già un vice" && ok "secondo vice: 409" || no "secondo vice" "$RC"
RC=$(role $W3 capo); [ "${RC##* }" = 400 ] && ok "ruolo sconosciuto: 400" || no "ruolo sconosciuto" "$RC"
[ "$(sqlv "SELECT role FROM app.user_group_members WHERE group_id='$G1' AND user_id='$W1'")" = caposquadra ] && ok "ruolo salvato nel DB" || no "db" "-"
[ "$(mem $W1 "['role']")" = caposquadra ] && [ "$(mem $W3 "['role']")" = membro ] && ok "elenco gruppi: ruolo per membro" || no "role in GET" "$(call A GET /api/user-groups | head -c 400)"
[ "$(mem $W1 "['absent_kind']")" = None ] && ok "W1 presente oggi: absent_kind vuoto" || no "absent_kind vuoto" "$(mem $W1 "")"
[ "$(grp "['lead']['name']")" = "Marco Bianchi" ] && [ "$(grp "['lead']['anyone']")" = False ] && ok "chi guida adesso: Marco Bianchi (caposquadra)" || no "lead" "$(grp "['lead']")"
absent $W1 ferie
[ "$(mem $W1 "['absent_kind']")" = ferie ] && ok "W1 in ferie oggi: absent_kind=ferie" || no "absent_kind" "$(mem $W1 "")"
[ "$(grp "['lead']['user_id']")" = "$W2" ] && [ "$(grp "['lead']['name']")" = "Luca Ferri" ] && ok "caposquadra assente: guida il vice" || no "lead vice" "$(grp "['lead']")"
absent $W2 malattia
[ "$(grp "['lead']['anyone']")" = True ] && [ "$(grp "['lead']['user_id']")" = None ] && ok "caposquadra e vice assenti: chiunque della squadra" || no "lead anyone" "$(grp "['lead']")"
present $W1; present $W2
[ "$(code X POST "/api/user-groups/$G1/members/$W1/role" '{"role":"membro"}')" = 404 ] && ok "un'altra azienda non cambia i ruoli" || no "cross-tenant" "-"
[ "$(code w1 POST "/api/user-groups/$G1/members/$W1/role" '{"role":"membro"}')" = 403 ] && ok "un operaio non cambia i ruoli" || no "cap" "-"
[ "$(code A POST "/api/user-groups/$G1/members/$PL/role" '{"role":"vice"}')" = 404 ] && ok "persona non nel gruppo: 404" || no "non membro" "-"

echo "== modalità dell'azienda =="
[ "$(call A GET /api/settings/params | py "[p for p in d['params'] if p['key']=='campo.modo_squadre'][0]['value']")" = come_oggi ] \
  && ok "predefinito: «Come oggi»" || no "predefinito" "$(call A GET /api/settings/params | head -c 200)"
call A GET /api/settings/params | py "[o['label'] for o in [p for p in d['params'] if p['key']=='campo.modo_squadre'][0]['kind']['options']]" | grep -q "Un telefono per squadra" \
  && ok "scelte in parole («Un telefono per squadra»)" || no "etichette" "-"
[ "$(mode ognuno)" = 200 ] && ok "«Ognuno il suo telefono» salvato" || no "param ognuno" "-"
[ "$(mode tutti)" = 400 ] && ok "valore fuori elenco: 400" || no "param fuori elenco" "-"

echo "== chi guida sulle rotte dell'intervento =="
[ "$(mode telefono_squadra)" = 200 ] || no "param telefono" "-"
O1=$(neword "Potatura siepi")
RC=$(cb w2 POST "/api/orders/$O1/arrive"); [ "${RC##* }" = 403 ] && echo "$RC" | grep -q "Marco Bianchi" \
  && ok "un telefono per squadra: arrivo di un membro rifiutato, con il nome di chi guida" || no "arrivo membro" "$RC"
[ "$(code w1 POST "/api/orders/$O1/arrive")" = 200 ] && ok "arrivo del caposquadra: 200" || no "arrivo capo" "-"
[ "$(start w2 $O1)" = 403 ] && ok "avvio di un membro rifiutato" || no "avvio membro" "-"
[ "$(start w1 $O1)" = 200 ] && ok "avvio del caposquadra" || no "avvio capo" "-"
[ "$(code w3 POST "/api/orders/$O1/complete" "{\"version\":$(ver $O1),\"outcome\":\"ok\"}")" = 403 ] && ok "chiusura di un membro rifiutata" || no "chiusura membro" "-"
[ "$(code w1 POST "/api/orders/$O1/complete" "{\"version\":$(ver $O1),\"outcome\":\"ok\"}")" = 200 ] && ok "chiusura del caposquadra" || no "chiusura capo" "-"
absent $W1 ferie
O2=$(neword "Sfalcio prato")
[ "$(code w2 POST "/api/orders/$O2/arrive")" = 200 ] && ok "caposquadra in ferie: il vice registra l'arrivo" || no "vice" "-"
RC=$(cb w3 POST "/api/orders/$O2/arrive"); [ "${RC##* }" = 403 ] && echo "$RC" | grep -q "Luca Ferri" && ok "con il vice che guida, il membro è rifiutato col nome del vice" || no "vice nome" "$RC"
present $W1
role $W1 membro >/dev/null; role $W2 membro >/dev/null
O3=$(neword "Pulizia aiuole")
[ "$(code w3 POST "/api/orders/$O3/arrive")" = 200 ] && [ "$(start w3 $O3)" = 200 ] && ok "senza caposquadra né vice: chiunque della squadra" || no "anyone" "-"
role $W1 caposquadra >/dev/null
[ "$(mode ognuno)" = 200 ] || no "param ognuno 2" "-"
O4=$(neword "Raccolta foglie")
[ "$(code w3 POST "/api/orders/$O4/arrive")" = 200 ] && ok "ognuno il suo telefono: l'arrivo resta libero" || no "ognuno arrivo" "-"
[ "$(start w3 $O4)" = 403 ] && ok "ognuno il suo telefono: avvio solo di chi guida" || no "ognuno avvio" "-"
[ "$(start w1 $O4)" = 200 ] && ok "ognuno il suo telefono: avvio del caposquadra" || no "ognuno avvio capo" "-"
[ "$(mode come_oggi)" = 200 ] || no "param come_oggi" "-"
O5=$(neword "Taglio erba")
[ "$(code w3 POST "/api/orders/$O5/arrive")" = 200 ] && [ "$(start w3 $O5)" = 200 ] && ok "come oggi: chiunque della squadra" || no "come oggi" "-"
[ "$(mode telefono_squadra)" = 200 ] || no "param telefono 2" "-"
O6=$(neword "Concimazione")
[ "$(code pl POST "/api/orders/$O6/arrive")" = 200 ] && [ "$(start pl $O6)" = 200 ] && ok "il pianificatore può sempre" || no "pianificatore" "-"
O7=$(neword "Da solo" "\"assigned_user\":\"$W3\"")
[ "$(code w3 POST "/api/orders/$O7/arrive")" = 200 ] && [ "$(start w3 $O7)" = 200 ] && ok "intervento di una persona sola: fa tutto lei" || no "persona" "-"
sqlq "UPDATE app.users SET disabled_at=now() WHERE id='$W1'"
O8=$(neword "Caposquadra disattivato")
[ "$(code w2 POST "/api/orders/$O8/arrive")" = 200 ] && ok "caposquadra disattivato: la squadra non si blocca" || no "disattivato" "-"
sqlq "UPDATE app.users SET disabled_at=NULL WHERE id='$W1'"

echo "== coda =="
# Azioni rimandate dalla coda del telefono: chiave d'azione (client_key) = un solo effetto, ora del
# telefono (at) se plausibile, nessun confronto di versione, rifiuti in parole solo se il passo non è più possibile.
role $W2 vice >/dev/null
[ "$(mode telefono_squadra)" = 200 ] || no "param telefono coda" "-"
DNOW=$(curl -s -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d '{"seconds":0}' | py "d['now']")
[ -n "$DNOW" ] || DNOW=$(python -c "import datetime as t;print(t.datetime.now(t.timezone.utc).isoformat())")
# ago <secondi> -> ora di dominio meno i secondi (negativo = nel futuro), al secondo; ep <iso> -> epoch
ago(){ python -c "import datetime as t;n=t.datetime.fromisoformat('$DNOW'.replace('Z','+00:00')).replace(microsecond=0);print((n-t.timedelta(seconds=$1)).isoformat())"; }
ep(){ python -c "import datetime as t;print(int(t.datetime.fromisoformat('$1').timestamp()))"; }
wo(){ sqlv "SELECT $2 FROM app.work_orders WHERE id='$1'"; }
audits(){ sqlv "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='$1' AND detail->>'order'='$2'"; }
photo(){ printf 'FOTO-PROVA-%s' "$R" | curl -s -b "$J/$1" -H "x-tenant-slug: $(cat "$J/$1.slug")" -H "x-csrf-token: $(csrf "$1")" \
  -H 'content-type: image/png' -X POST "$BASE/api/orders/$2/attachments?kind=photo&filename=f.png&$3" --data-binary @-; }
png(){ python -c "import base64,sys;sys.stdout.buffer.write(base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='))"; }
rphoto(){ png | curl -s -b "$J/$1" -H "x-tenant-slug: $(cat "$J/$1.slug")" -H "x-csrf-token: $(csrf "$1")" \
  -H 'content-type: image/png' -X POST "$BASE/api/requests/$2/attachments?filename=f.png&$3" --data-binary @-; }

Q1=$(neword "Coda avvio")
V0=$(ver $Q1)
call pl POST "/api/orders/$Q1/edit" "{\"version\":$V0,\"title\":\"Coda avvio (ritoccato)\"}" >/dev/null
[ "$(ver $Q1)" != "$V0" ] || no "ritocco del pianificatore" "versione invariata"
AT1=$(ago 600)
R1=$(cb w1 POST "/api/orders/$Q1/start" "{\"version\":$V0,\"client_key\":\"k1\",\"at\":\"$AT1\"}")
[ "${R1##* }" = 200 ] && ok "avvio dalla coda con la versione di prima del ritocco del pianificatore: 200" || no "avvio coda" "$R1"
[ "$(wo $Q1 "extract(epoch from work_started_at)::bigint")" = "$(ep "$AT1")" ] && ok "inizio lavoro all'ora del telefono (10 minuti fa)" \
  || no "work_started_at = at" "$(wo $Q1 work_started_at) vs $AT1"
R1B=$(cb w1 POST "/api/orders/$Q1/start" "{\"version\":$V0,\"client_key\":\"k1\",\"at\":\"$AT1\"}")
[ "$R1B" = "$R1" ] && ok "stessa chiave di nuovo: stessa risposta" || no "replay k1" "$R1B vs $R1"
[ "$(audits order_start $Q1)" = 1 ] && ok "stessa chiave di nuovo: una sola riga «order_start» nel registro attività" || no "audit order_start" "$(audits order_start $Q1)"
RC=$(cb w1 POST "/api/orders/$Q1/start" '{}'); [ "${RC##* }" = 400 ] && echo "$RC" | grep -q "Manca la versione dell'intervento" \
  && ok "avvio senza versione né chiave: 400 «Manca la versione dell'intervento»" || no "senza versione" "$RC"
LONGK=$(python -c "print('k'*201)")
RC=$(cb w1 POST "/api/orders/$Q1/complete" "{\"client_key\":\"$LONGK\"}"); [ "${RC##* }" = 400 ] && ok "chiave dell'azione troppo lunga: 400" || no "chiave lunga" "$RC"
[ "$(wo $Q1 state)" = in_corso ] || no "chiave lunga non applica" "$(wo $Q1 state)"

# foto ripetuta con la stessa chiave = un solo allegato
F1=$(photo w1 $Q1 "client_key=f1" | py "d['id']"); F2=$(photo w1 $Q1 "client_key=f1" | py "d['id']")
[ -n "$F1" ] && [ "$F1" = "$F2" ] && [ "$(sqlv "SELECT count(*) FROM app.work_order_attachments WHERE work_order_id='$Q1'")" = 1 ] \
  && ok "foto con la stessa chiave due volte: un solo allegato" || no "foto doppia" "$F1 / $F2"
# rapporto con minuti da aggiungere ripetuto = minuti aggiunti una volta
for i in 1 2; do call w1 POST "/api/orders/$Q1/report" '{"add_work_minutes":30,"client_key":"r1"}' >/dev/null; done
[ "$(wo $Q1 work_minutes)" = 30 ] && ok "rapporto con la stessa chiave due volte: minuti aggiunti una volta" || no "rapporto doppio" "$(wo $Q1 work_minutes)"
# invii CONTEMPORANEI con la stessa chiave (risposta persa e ritentata mentre il primo è ancora in corso):
# la chiave si prende nella stessa transazione dell'effetto, quindi un solo effetto e la stessa risposta a tutti
NA=$(sqlv "SELECT count(*) FROM app.work_order_attachments WHERE work_order_id='$Q1'")
PIDS=""; for i in 1 2 3 4 5; do photo w1 $Q1 "client_key=fc" > "$J/fc$i" & PIDS="$PIDS $!"; done
for p in $PIDS; do wait "$p"; done
[ "$(sqlv "SELECT count(*) FROM app.work_order_attachments WHERE work_order_id='$Q1'")" = $((NA+1)) ] \
  && [ "$(for f in "$J"/fc?; do py "d['id']" < "$f"; done | sort -u | wc -l | tr -d ' ')" = 1 ] \
  && ok "5 foto contemporanee con la stessa chiave: un solo allegato, la stessa risposta a tutti" \
  || no "foto contemporanee" "$(sqlv "SELECT count(*) FROM app.work_order_attachments WHERE work_order_id='$Q1'") / $(cat "$J"/fc?)"
PIDS=""; for i in 1 2 3 4 5; do call w1 POST "/api/orders/$Q1/report" '{"add_work_minutes":20,"client_key":"rc"}' > "$J/rc$i" & PIDS="$PIDS $!"; done
for p in $PIDS; do wait "$p"; done
[ "$(wo $Q1 work_minutes)" = 50 ] && ok "5 rapporti contemporanei con la stessa chiave: minuti aggiunti una volta (30+20)" || no "rapporti contemporanei" "$(wo $Q1 work_minutes) / $(cat "$J"/rc?)"
# segnalazione e sua foto ripetute = una richiesta, una foto
I1=$(call w2 POST "/api/orders/$Q1/issues" '{"kind":"problema","description":"Cancello rotto","client_key":"s1"}' | py "d['id']")
I2=$(call w2 POST "/api/orders/$Q1/issues" '{"kind":"problema","description":"Cancello rotto","client_key":"s1"}' | py "d['id']")
[ -n "$I1" ] && [ "$I1" = "$I2" ] && [ "$(sqlv "SELECT count(*) FROM app.service_requests WHERE source_order_id='$Q1'")" = 1 ] \
  && ok "segnalazione con la stessa chiave due volte: una sola richiesta" || no "segnalazione doppia" "$I1 / $I2"
P1=$(rphoto w2 $I1 "client_key=s1-f1" | py "d['id']"); P2=$(rphoto w2 $I1 "client_key=s1-f1" | py "d['id']")
[ -n "$P1" ] && [ "$P1" = "$P2" ] && [ "$(sqlv "SELECT count(*) FROM app.service_request_attachments WHERE request_id='$I1'")" = 1 ] \
  && ok "foto della segnalazione con la stessa chiave due volte: una sola foto" || no "foto segnalazione doppia" "$P1 / $P2"

# intervento annullato dal pianificatore: la chiusura dalla coda è rifiutata in parole, la chiave non resta
Q2=$(neword "Coda annullato")
[ "$(start w1 $Q2)" = 200 ] || no "avvio Q2" "-"
call pl POST "/api/orders/$Q2/cancel" "{\"version\":$(ver $Q2),\"reason\":\"pioggia\"}" >/dev/null
RC=$(cb w1 POST "/api/orders/$Q2/complete" '{"client_key":"k2","outcome":"ok"}')
[ "${RC##* }" = 409 ] && echo "$RC" | grep -q "annullato" && ok "chiusura dalla coda su intervento annullato: 409 «annullato»" || no "annullato" "$RC"
[ "$(sqlv "SELECT count(*) FROM app.client_actions WHERE tenant_id='$TID' AND client_key='k2'")" = 0 ] \
  && ok "un'azione rifiutata non viene ricordata (un nuovo invio la rivaluta)" || no "rifiuto salvato" "-"
RC=$(cb w1 POST "/api/orders/$Q2/arrive" '{"client_key":"a2"}')
[ "${RC##* }" = 409 ] && echo "$RC" | grep -q "annullato" && [ "$(sqlv "SELECT count(*) FROM app.client_actions WHERE tenant_id='$TID' AND client_key='a2'")" = 0 ] \
  && ok "arrivo dalla coda su intervento annullato: 409 «annullato», niente ricordato" || no "arrivo annullato" "$RC"

# stessa chiusura da due telefoni: il caposquadra ha chiuso un'ora fa (poi è andato via, assente da mezz'ora),
# il vice ha chiuso 10 minuti fa; il vice invia per primo, poi arriva la chiusura del caposquadra
Q3=$(neword "Coda due telefoni")
RC=$(cb w1 POST "/api/orders/$Q3/start" "{\"client_key\":\"k3s\",\"at\":\"$(ago 5400)\"}"); [ "${RC##* }" = 200 ] || no "avvio Q3" "$RC"
sqlq "INSERT INTO app.worker_absences(tenant_id,user_id,starts_at,ends_at,kind) VALUES('$TID','$W1','$(ago 1800)','$(at 1 00:00)','malattia')"
AT2=$(ago 600)
RC=$(cb w2 POST "/api/orders/$Q3/complete" "{\"client_key\":\"k3b\",\"at\":\"$AT2\",\"outcome\":\"ok\"}")
[ "${RC##* }" = 200 ] && ! echo "$RC" | grep -q already && ok "chiusura del vice (caposquadra assente a quell'ora): 200" || no "chiusura vice" "$RC"
RC=$(cb w1 POST "/api/orders/$Q3/complete" "{\"client_key\":\"k3a\",\"at\":\"$(ago 3600)\",\"outcome\":\"ok\"}")
[ "${RC##* }" = 200 ] && echo "$RC" | grep -q '"already":true' \
  && ok "chiusura del caposquadra fatta quando c'era: «già chiuso» senza errore (chi guida all'ora dell'azione)" || no "seconda chiusura" "$RC"
[ "$(wo $Q3 "extract(epoch from completed_at)::bigint")" = "$(ep "$AT2")" ] && [ "$(audits order_complete $Q3)" = 1 ] \
  && ok "una sola chiusura: all'ora del vice, una riga nel registro" || no "una chiusura" "$(wo $Q3 completed_at) / $(audits order_complete $Q3)"
RC=$(cb w1 POST "/api/orders/$Q3/start" "{\"client_key\":\"k3s2\",\"at\":\"$(ago 5400)\"}")
[ "${RC##* }" = 200 ] && echo "$RC" | grep -q '"already":true' && ok "avvio dalla coda di un intervento già chiuso: «già fatto», non un errore" || no "avvio dopo chiusura" "$RC"
RC=$(cb w2 POST "/api/orders/$Q3/arrive" "{\"client_key\":\"a3\",\"at\":\"$(ago 300)\"}")
[ "${RC##* }" = 200 ] && echo "$RC" | grep -q '"already":true' && ok "arrivo dalla coda su intervento già chiuso: «già fatto»" || no "arrivo chiuso" "$RC"
present $W1

# ora del telefono non plausibile: vale l'ora del server, segnata
Q4=$(neword "Coda ora sbagliata")
AT3=$(ago -10800)
RC=$(cb w1 POST "/api/orders/$Q4/start" "{\"client_key\":\"k4\",\"at\":\"$AT3\"}")
[ "${RC##* }" = 200 ] && echo "$RC" | grep -q '"time_corrected":true' && ok "ora del telefono 3 ore avanti: ora del server, «time_corrected»" || no "time_corrected +3h" "$RC"
[ "$(wo $Q4 "extract(epoch from work_started_at)::bigint")" -lt "$(( $(ep "$AT3") - 3600 ))" ] && ok "inizio lavoro all'ora del server, non a quella sbagliata" || no "ora corretta" "$(wo $Q4 work_started_at)"
RC=$(cb w1 POST "/api/orders/$Q4/arrive" "{\"client_key\":\"a4\",\"at\":\"$(ago 90000)\"}")
[ "${RC##* }" = 200 ] && echo "$RC" | grep -q '"time_corrected":true' && ok "arrivo con ora di 25 ore fa: ora del server, «time_corrected»" || no "time_corrected -25h" "$RC"
A1=$(call w1 POST "/api/orders/$Q4/arrive" | py "d['arrived_at']"); A2=$(call w1 POST "/api/orders/$Q4/arrive" "{\"client_key\":\"a5\",\"at\":\"$(ago 60)\"}" | py "d['arrived_at']")
[ -n "$A1" ] && [ "$A1" = "$A2" ] && ok "secondo arrivo: la risposta riporta l'ora d'arrivo che resta (la prima)" || no "arrivo ripetuto" "$A1 / $A2"
[ "$(code w1 POST "/api/orders/$Q4/arrive" '{"at":"ieri"}')" = 400 ] && ok "arrivo con ora illeggibile: 400" || no "at illeggibile" "-"

echo "== modulo spento =="
setmods $TID
[ "$(code A POST "/api/user-groups/$G1/members/$W1/role" '{"role":"membro"}')" = 403 ] && ok "Interventi spento: ruoli non si cambiano" || no "modulo ruolo" "-"
[ "$(call A GET /api/user-groups | py "[g for g in d if g['id']=='$G1'][0]['lead']")" = None ] && ok "Interventi spento: nessun «chi guida»" || no "modulo lead" "-"
[ "$(cb w1 POST "/api/orders/$Q1/start" "{\"version\":$V0,\"client_key\":\"k1\",\"at\":\"$AT1\"}")" = "$R1" ] \
  && ok "azione già applicata rimandata col modulo spento: stesso esito (risposta persa, non «non applicata»)" || no "replay modulo spento" "-"
[ "$(code w1 POST "/api/orders/$Q1/complete" '{"client_key":"k-nuova"}')" = 403 ] && ok "Interventi spento: un'azione nuova dalla coda è rifiutata" || no "modulo nuova" "-"
setmods $TID interventi

echo "== schema =="
[ "$(sqlv "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='app' AND c.relname IN ('work_order_presence','client_actions') AND c.relrowsecurity")" = 2 ] \
  && ok "presenze e azioni dal telefono: tabelle con isolamento per azienda" || no "rls" "-"
[ "$(sqlv "SELECT count(*) FROM pg_trigger WHERE tgname='yw_same_tenant' AND tgrelid IN ('app.work_order_presence'::regclass,'app.client_actions'::regclass)")" = 2 ] \
  && ok "presenze e azioni: riferimenti solo alla propria azienda" || no "same tenant" "-"
[ "$(sqlv "SELECT reloptions::text LIKE '%security_invoker=true%' FROM pg_class WHERE oid='app.work_hours'::regclass")" = t ] \
  && ok "registro ore: vista con i diritti di chi legge" || no "security_invoker" "-"
# O1 è di squadra e completato: un tratto chiuso entra nel registro ore, uno aperto no
PID=$(sqlv "INSERT INTO app.work_order_presence(tenant_id,work_order_id,user_id,in_at,out_at) VALUES('$TID','$O1','$W2','$(at 0 08:00)','$(at 0 10:30)') RETURNING id" | head -c 36)
sqlq "INSERT INTO app.work_order_presence(tenant_id,work_order_id,user_id,in_at) VALUES('$TID','$O1','$W3','$(at 0 08:00)')"
[ "$(sqlv "SELECT count(*)||':'||max(kind)||':'||bool_and(billable)||':'||max(extract(epoch from ended_at-started_at)::int) FROM app.work_hours WHERE work_order_id='$O1'")" = "1:intervento:true:9000" ] \
  && [ "$(sqlv "SELECT source_id FROM app.work_hours WHERE work_order_id='$O1'")" = "$PID" ] \
  && ok "registro ore: un tratto chiuso dell'intervento di squadra = una riga «intervento», quello aperto no" || no "work_hours presenze" "$(sqlv "SELECT count(*) FROM app.work_hours WHERE work_order_id='$O1'")"
docker exec -i ywdb psql -U postgres -d youworkforce -qc "INSERT INTO app.work_order_presence(tenant_id,work_order_id,user_id,in_at) VALUES('$TID','$O1','$W3','$(at 0 09:00)')" >/dev/null 2>&1 \
  && no "tratto aperto doppio" "accettato" || ok "al più un tratto aperto per persona sull'intervento"
docker exec -i ywdb psql -U postgres -d youworkforce -qc "INSERT INTO app.work_order_presence(tenant_id,work_order_id,user_id,in_at) VALUES('$TID2','$O1','$W2','$(at 0 09:00)')" >/dev/null 2>&1 \
  && no "presenza fra aziende" "accettata" || ok "presenza su un intervento di un'altra azienda rifiutata"

echo
echo "RISULTATO team-presence: $PASS passati, $FAIL falliti"
[ "$FAIL" = 0 ]
