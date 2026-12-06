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
# orologio di dominio spostato nella sezione presenze: rimesso a posto alla fine (anche se lo script si ferma)
ADV=0; adv(){ curl -s -o /dev/null -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d "{\"seconds\":$1}"; ADV=$((ADV+$1)); }
trap '[ "$ADV" = 0 ] || adv $((-ADV)); for p in "$TID:$SLUG" "$TID2:$SLUG2"; do curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/${p%%:*}" -d "{\"slug\":\"${p#*:}\"}"; done; rm -rf "$J"' EXIT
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
# «Sono arrivato» dal vecchio pulsante d'arrivo (Ognuno): è anche la presenza di chi arriva
[ "$(sqlv "SELECT count(*) FROM app.work_order_presence WHERE work_order_id='$O4' AND user_id='$W3' AND out_at IS NULL")" = 1 ]   && ok "ognuno il suo telefono: l'arrivo di un membro apre la sua presenza" || no "arrivo = presenza" "$(sqlv "SELECT count(*) FROM app.work_order_presence WHERE work_order_id='$O4'")"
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
# I2 (revisione tappa 6): i ruoli contano solo nelle squadre. Squadra Nord diventata «reparto» col caposquadra
# ancora salvato: nessuno guida, l'arrivo di un membro passa; tornata squadra, il caposquadra guida di nuovo.
[ "$(code A POST "/api/user-groups/$G1" '{"name":"Squadra Nord","kind":"reparto"}')" = 200 ] || no "tipo reparto" "-"
OR=$(neword "Gruppo reparto")
[ "$(code w3 POST "/api/orders/$OR/arrive")" = 200 ] && [ "$(grp "['lead']")" = None ]   && ok "gruppo non più squadra: il caposquadra rimasto nel DB non guida (arrivo del membro 200, nessun «chi guida»)" || no "ruoli fuori squadra" "$(grp "['lead']")"
[ "$(code A POST "/api/user-groups/$G1" '{"name":"Squadra Nord","kind":"squadra"}')" = 200 ] || no "tipo squadra" "-"
OS=$(neword "Gruppo di nuovo squadra")
[ "$(code w3 POST "/api/orders/$OS/arrive")" = 403 ] && [ "$(grp "['lead']['name']")" = "Marco Bianchi" ]   && ok "di nuovo squadra: guida ancora il caposquadra (arrivo del membro 403)" || no "ruoli squadra di nuovo" "$(grp "['lead']")"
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

echo "== presenze =="
# i tratti delle sezioni di prima (aperti all'ora vera, non a orari fissi) si tolgono: una persona è in un posto alla
# volta (F2), e un tratto aperto altrove a un'ora qualunque cambierebbe gli orari attesi qui sotto
sqlq "DELETE FROM app.work_order_presence WHERE tenant_id='$TID'"
# «Ognuno il suo telefono»: W1 caposquadra, W2 vice, W3 membro. Orologio di dominio a oggi 12:00 (ora di Roma),
# così gli orari della mattina sono nel passato qualunque sia l'ora vera.
[ "$(mode ognuno)" = 200 ] || no "param ognuno presenze" "-"
role $W1 caposquadra >/dev/null; role $W2 vice >/dev/null; role $W3 membro >/dev/null
NOWD=$(curl -s -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d '{"seconds":0}' | py "d['now']")
adv $(( $(ep "$(at 0 12:00)") - $(ep "$(python -c "import datetime as t;print(t.datetime.fromisoformat('$NOWD'.replace('Z','+00:00')).replace(microsecond=0).isoformat())")") ))
pres(){ cb $1 POST "/api/orders/$2/presence" "$3"; }
pin(){ pres $1 $2 "{\"action\":\"in\",\"at\":\"$(at 0 $3)\"${4:+,$4}}"; }
pout(){ pres $1 $2 "{\"action\":\"out\",\"at\":\"$(at 0 $3)\"${4:+,$4}}"; }
pmin(){ sqlv "SELECT COALESCE(sum(extract(epoch from ended_at-started_at))/60,0)::int||':'||count(*) FROM app.work_hours WHERE work_order_id='$1' AND user_id='$2'"; }
ival(){ sqlv "SELECT string_agg(to_char(in_at AT TIME ZONE 'Europe/Rome','HH24:MI')||'-'||COALESCE(to_char(out_at AT TIME ZONE 'Europe/Rome','HH24:MI'),'..'),',' ORDER BY in_at) FROM app.work_order_presence WHERE work_order_id='$1' AND user_id='$2'"; }
P1=$(neword "Presenze potatura")
RC=$(pin w3 $P1 09:05 '"client_key":"p-in-1"'); [ "${RC##* }" = 200 ] && ok "W3 «Sono arrivato» alle 9:05: 200" || no "presenza in" "$RC"
[ "$(wo $P1 "to_char(arrived_at AT TIME ZONE 'Europe/Rome','HH24:MI')")" = "09:05" ] && ok "il primo arrivo della squadra vale come arrivo dell'intervento (9:05)" || no "arrived_at" "$(wo $P1 arrived_at)"
RC2=$(pin w3 $P1 09:05 '"client_key":"p-in-1"'); [ "$RC2" = "$RC" ] && [ "$(ival $P1 $W3)" = "09:05-.." ] && ok "stessa chiave di nuovo: stessa risposta, un solo tratto" || no "presenza replay" "$RC2"
RC=$(pin w3 $P1 09:10); [ "${RC##* }" = 409 ] && echo "$RC" | grep -q "già segnato come presente" && ok "di nuovo «Sono arrivato» con un tratto aperto: 409" || no "in doppio" "$RC"
RC=$(pout w3 $P1 10:00); [ "${RC##* }" = 200 ] && ok "W3 «Vado via» alle 10:00" || no "out" "$RC"
RC=$(pout w3 $P1 10:05); [ "${RC##* }" = 409 ] && ok "«Vado via» senza essere presente: 409" || no "out senza tratto" "$RC"
RC=$(pin w3 $P1 09:30); [ "${RC##* }" = 409 ] && echo "$RC" | grep -q "sovrappone" && ok "entrata dentro un tratto già chiuso: 409 «sovrappone»" || no "in sovrapposto" "$RC"
RC=$(pin w3 $P1 10:30); [ "${RC##* }" = 200 ] && ok "W3 rientra alle 10:30 (nuovo tratto)" || no "rientro" "$RC"
[ "$(wo $P1 "to_char(arrived_at AT TIME ZONE 'Europe/Rome','HH24:MI')")" = "09:05" ] && ok "il rientro non sposta l'arrivo dell'intervento" || no "arrived_at fisso" "$(wo $P1 arrived_at)"
RC=$(cb w1 POST "/api/orders/$P1/start" "{\"version\":$(ver $P1),\"at\":\"$(at 0 10:15)\"}"); [ "${RC##* }" = 200 ] || no "avvio P1" "$RC"
[ "$(ival $P1 $W1)" = "10:15-.." ] && ok "il caposquadra avvia senza aver segnato l'arrivo: presente dall'avvio (10:15)" || no "tratto capo all'avvio" "$(ival $P1 $W1)"
[ "$(ival $P1 $W2)" = "" ] && ok "il vice non segnato resta senza presenze" || no "vice" "$(ival $P1 $W2)"
RC=$(cb w1 POST "/api/orders/$P1/complete" "{\"version\":$(ver $P1),\"outcome\":\"ok\",\"at\":\"$(at 0 11:30)\"}"); [ "${RC##* }" = 200 ] || no "chiusura P1" "$RC"
[ "$(ival $P1 $W3)" = "09:05-10:00,10:30-11:30" ] && [ "$(ival $P1 $W1)" = "10:15-11:30" ] && ok "chiusura alle 11:30: i tratti aperti si chiudono alle 11:30" || no "chiusura tratti" "$(ival $P1 $W3) / $(ival $P1 $W1)"
[ "$(pmin $P1 $W3)" = "115:2" ] && ok "ore di W3: 55+60 minuti, una riga per tratto (pausa esclusa)" || no "ore W3" "$(pmin $P1 $W3)"
[ "$(pmin $P1 $W1)" = "75:1" ] && ok "ore del caposquadra: 75 minuti" || no "ore W1" "$(pmin $P1 $W1)"
[ "$(sqlv "SELECT count(*)||':'||count(*) FILTER (WHERE user_id IS NULL) FROM app.work_hours WHERE work_order_id='$P1'")" = "3:0" ] && ok "registro ore dell'intervento: 3 righe, nessuna doppia né senza persona" || no "righe doppie" "$(sqlv "SELECT count(*) FROM app.work_hours WHERE work_order_id='$P1'")"
GP=$(call w2 GET "/api/orders/$P1/presences")
echo "$GP" | py "[p for p in d['people'] if p['user_id']=='$W3'][0]['intervals'][0]['in_at'] is not None and len(d['people'])==3 and d['can_edit']==False" | grep -q True \
  && ok "il vice vede le presenze della squadra (3 persone), senza poterle cambiare" || no "GET vice" "$GP"
echo "$GP" | py "[p for p in d['people'] if p['user_id']=='$W1'][0]['role']" | grep -q caposquadra && ok "elenco presenze: ruolo nella squadra" || no "GET ruolo" "$GP"
[ "$(call w1 GET "/api/orders/$P1/presences" | py "d['can_edit']")" = True ] && ok "chi guida può correggere nel giorno di chiusura" || no "can_edit capo" "-"
[ "$(call pl GET "/api/orders/$P1/presences" | py "d['mode']")" = ognuno ] && ok "elenco presenze: modalità dell'azienda («mode»)" || no "mode in GET" "-"
# correzioni
CORR="{\"people\":[{\"user_id\":\"$W3\",\"intervals\":[{\"in_at\":\"$(at 0 09:00)\",\"out_at\":\"$(at 0 10:00)\"},{\"in_at\":\"$(at 0 10:30)\",\"out_at\":\"$(at 0 11:30)\"}]}]}"
RC=$(cb w3 PUT "/api/orders/$P1/presences" "$CORR"); [ "${RC##* }" = 403 ] && ok "un membro non corregge le presenze: 403" || no "PUT membro" "$RC"
RC=$(cb w1 PUT "/api/orders/$P1/presences" "{\"people\":[{\"user_id\":\"$W3\",\"intervals\":[{\"in_at\":\"$(at 0 10:00)\",\"out_at\":\"$(at 0 09:00)\"}]}]}"); [ "${RC##* }" = 400 ] && ok "uscita prima dell'entrata: 400" || no "PUT out<in" "$RC"
RC=$(cb w1 PUT "/api/orders/$P1/presences" "{\"people\":[{\"user_id\":\"$W3\",\"intervals\":[{\"in_at\":\"$(at 0 09:00)\",\"out_at\":\"$(at 0 10:00)\"},{\"in_at\":\"$(at 0 09:30)\",\"out_at\":\"$(at 0 11:00)\"}]}]}"); [ "${RC##* }" = 400 ] && ok "tratti sovrapposti: 400" || no "PUT sovrapposti" "$RC"
RC=$(cb w1 PUT "/api/orders/$P1/presences" "{\"people\":[{\"user_id\":\"$W3\",\"intervals\":[{\"in_at\":\"$(at 0 11:00)\",\"out_at\":\"$(at 0 15:00)\"}]}]}"); [ "${RC##* }" = 400 ] && ok "uscita nel futuro: 400" || no "PUT futuro" "$RC"
RC=$(cb w1 PUT "/api/orders/$P1/presences" "{\"people\":[{\"user_id\":\"$PL\",\"intervals\":[]}]}"); [ "${RC##* }" = 403 ] && ok "persona fuori dalla squadra: 403" || no "PUT estraneo" "$RC"
RC=$(cb w1 PUT "/api/orders/$P1/presences" "$CORR"); [ "${RC##* }" = 200 ] && ok "il caposquadra corregge W3 nel giorno di chiusura: 200" || no "PUT capo" "$RC"
[ "$(ival $P1 $W3)" = "09:00-10:00,10:30-11:30" ] && [ "$(sqlv "SELECT bool_and(corrected)::text||':'||count(DISTINCT set_by) FROM app.work_order_presence WHERE work_order_id='$P1' AND user_id='$W3' AND in_at='$(at 0 09:00)'")" = "true:1" ] \
  && ok "tratto corretto marcato «corretto», scritto dal caposquadra" || no "corrected" "$(ival $P1 $W3)"
[ "$(sqlv "SELECT corrected::text FROM app.work_order_presence WHERE work_order_id='$P1' AND user_id='$W3' AND in_at='$(at 0 10:30)'")" = false ] && ok "il tratto rimasto uguale non diventa «corretto»" || no "tratto invariato" "-"
[ "$(pmin $P1 $W3)" = "120:2" ] && ok "le ore di W3 seguono la correzione (120 minuti)" || no "ore dopo correzione" "$(pmin $P1 $W3)"
[ "$(sqlv "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='presence_correct' AND detail->>'order'='$P1' AND detail->'people'->0->'before' IS NOT NULL AND detail->'people'->0->'after' IS NOT NULL")" = 1 ] \
  && ok "registro attività: «presence_correct» con prima e dopo" || no "audit presence_correct" "$(sqlv "SELECT detail FROM app.audit_log WHERE action='presence_correct' AND tenant_id='$TID'")"
call w2 GET "/api/orders/$P1/presences" | py "[i for p in d['people'] if p['user_id']=='$W3' for i in p['intervals'] if i['corrected']][0]['set_by_name']" | grep -q "Marco Bianchi" \
  && ok "elenco presenze: «corretta da Marco Bianchi»" || no "set_by_name" "-"
adv 86400
RC=$(cb w1 PUT "/api/orders/$P1/presences" "$CORR"); [ "${RC##* }" = 403 ] && echo "$RC" | grep -q "Dopo il giorno di chiusura le presenze le corregge l'ufficio" \
  && ok "giorno dopo: il caposquadra non corregge più (403 «… le corregge l'ufficio»)" || no "PUT capo giorno dopo" "$RC"
[ "$(call w1 GET "/api/orders/$P1/presences" | py "d['can_edit']")" = False ] && ok "giorno dopo: niente correzioni per chi guida" || no "can_edit giorno dopo" "-"
FORGED="{\"people\":[{\"user_id\":\"$W3\",\"intervals\":[{\"in_at\":\"$(at 0 09:00)\",\"out_at\":\"$(at 0 10:00)\"}]}],\"at\":\"$(at 0 23:59)\"}"
RC=$(cb w1 PUT "/api/orders/$P1/presences" "$FORGED"); [ "${RC##* }" = 403 ] && echo "$RC" | grep -q "le corregge l'ufficio" && [ "$(ival $P1 $W3)" = "09:00-10:00,10:30-11:30" ] \
  && ok "giorno dopo con l'ora del telefono finta (giorno di chiusura 23:59): 403, la finestra non si allunga" || no "PUT capo at finto" "$RC"
RC=$(cb pl PUT "/api/orders/$P1/presences" "{\"people\":[{\"user_id\":\"$W2\",\"intervals\":[{\"in_at\":\"$(at 0 09:00)\",\"out_at\":\"$(at 0 11:30)\"}]}]}"); [ "${RC##* }" = 200 ] && [ "$(pmin $P1 $W2)" = "150:1" ] \
  && ok "il pianificatore corregge anche il giorno dopo (aggiunge il vice: 150 minuti)" || no "PUT pianificatore" "$RC"
adv -86400
# ACL fra squadre e fra aziende
W4=$(mk w4 lavoratore); login w4 "w4@$SLUG.test" WorkPass9
G2=$(call A POST /api/user-groups '{"name":"Squadra Sud","kind":"squadra"}' | py "d['id']")
call A POST "/api/user-groups/$G2/members" "{\"user_id\":\"$W4\"}" >/dev/null
P2=$(neword "Presenze ACL")
RC=$(pin w4 $P2 09:00); [ "${RC##* }" = 403 ] && ok "persona di un'altra squadra: «Sono arrivato» 403" || no "altra squadra" "$RC"
RC=$(code X GET "/api/orders/$P2/presences"); [ "$RC" = 403 ] || [ "$RC" = 404 ] && ok "un'altra azienda non legge le presenze ($RC)" || no "cross tenant GET" "$RC"
[ "$(code w4 GET "/api/orders/$P2/presences")" = 403 ] && ok "un'altra squadra non legge le presenze" || no "GET altra squadra" "-"
RC=$(pres w3 $P2 '{"action":"boh"}'); [ "${RC##* }" = 400 ] && ok "azione sconosciuta: 400" || no "azione boh" "$RC"
O9=$(neword "Da solo presenze" "\"assigned_user\":\"$W3\"")
RC=$(pin w3 $O9 09:00); [ "${RC##* }" = 409 ] && ok "intervento di una persona sola: niente presenze (409)" || no "presenza su intervento singolo" "$RC"
[ "$(call pl GET "/api/orders/$O9/presences" | py "d['team'] is False and d['mode']=='ognuno'")" = True ] && ok "intervento di una persona sola: team false, con la modalità" || no "GET singolo" "-"
# Un telefono per squadra: la propria presenza non si segna, la segna chi guida per tutti
[ "$(mode telefono_squadra)" = 200 ] || no "param telefono presenze" "-"
RC=$(pin w3 $P2 09:00); [ "${RC##* }" = 409 ] && ok "un telefono per squadra: «Sono arrivato» del singolo rifiutato (409)" || no "telefono in" "$RC"
RC=$(cb w1 PUT "/api/orders/$P2/presences" "{\"people\":[{\"user_id\":\"$W2\",\"intervals\":[{\"in_at\":\"$(at 0 09:00)\",\"out_at\":null}]},{\"user_id\":\"$W3\",\"intervals\":[]}],\"client_key\":\"put-1\"}")
[ "${RC##* }" = 200 ] && [ "$(ival $P2 $W2)" = "09:00-.." ] && ok "«Chi c'è oggi» del caposquadra prima della chiusura: tratto aperto per il vice" || no "PUT telefono" "$RC"
RC2=$(cb w1 PUT "/api/orders/$P2/presences" "{\"people\":[{\"user_id\":\"$W2\",\"intervals\":[{\"in_at\":\"$(at 0 09:00)\",\"out_at\":null}]},{\"user_id\":\"$W3\",\"intervals\":[]}],\"client_key\":\"put-1\"}")
[ "$RC2" = "$RC" ] && [ "$(sqlv "SELECT count(*) FROM app.audit_log WHERE tenant_id='$TID' AND action='presence_correct' AND detail->>'order'='$P2'")" = 1 ] && ok "stessa chiave di nuovo: stessa risposta, una sola correzione" || no "PUT replay" "$RC2"
# Review Focus 2: cambio di modalità con un tratto aperto, poi chiusura (W3 è su P1 fino alle 11:30: un posto alla volta)
[ "$(mode ognuno)" = 200 ] || no "param ognuno RF2" "-"
P3=$(neword "Presenze cambio modo")
RC=$(pin w3 $P3 11:30); [ "${RC##* }" = 200 ] || no "in P3" "$RC"
[ "$(mode come_oggi)" = 200 ] || no "param come_oggi RF2" "-"
RC=$(cb w1 POST "/api/orders/$P3/start" "{\"version\":$(ver $P3),\"at\":\"$(at 0 11:35)\"}"); [ "${RC##* }" = 200 ] || no "avvio P3" "$RC"
[ "$(ival $P3 $W1)" = "" ] && ok "come oggi: l'avvio non apre presenze a chi avvia" || no "come oggi avvio" "$(ival $P3 $W1)"
RC=$(cb w1 POST "/api/orders/$P3/complete" "{\"version\":$(ver $P3),\"outcome\":\"ok\",\"at\":\"$(at 0 11:45)\"}"); [ "${RC##* }" = 200 ] || no "chiusura P3" "$RC"
[ "$(ival $P3 $W3)" = "11:30-11:45" ] && [ "$(pmin $P3 $W3)" = "15:1" ] && ok "modalità cambiata a metà giornata: la chiusura chiude il tratto e le ore ci sono" || no "RF2" "$(ival $P3 $W3) / $(pmin $P3 $W3)"
# Review Focus 3: tolto dalla squadra con un tratto aperto
[ "$(mode ognuno)" = 200 ] || no "param ognuno RF3" "-"
P4=$(neword "Presenze tolto dalla squadra")
RC=$(pin w3 $P4 11:45); [ "${RC##* }" = 200 ] || no "in P4" "$RC"
call A DELETE "/api/user-groups/$G1/members/$W3" >/dev/null
RC=$(pout w3 $P4 11:50); [ "${RC##* }" = 200 ] && ok "tolto dalla squadra con un tratto aperto: «Vado via» 200" || no "RF3 out" "$RC"
RC=$(pin w3 $P4 11:55); [ "${RC##* }" = 403 ] && ok "tolto dalla squadra: nuovo «Sono arrivato» 403" || no "RF3 in" "$RC"
call A POST "/api/user-groups/$G1/members" "{\"user_id\":\"$W3\"}" >/dev/null
# uscita fatta senza rete prima della chiusura e arrivata dopo: il tratto finisce all'ora dell'uscita
# P5 e P7 con persone senza altri tratti a quelle ore (W3 ne ha già: una persona è in un posto alla volta, F2)
W7=$(mk w7 lavoratore); W8=$(mk w8 lavoratore); login w7 "w7@$SLUG.test" WorkPass9; login w8 "w8@$SLUG.test" WorkPass9
for u in $W7 $W8; do call A POST "/api/user-groups/$G1/members" "{\"user_id\":\"$u\"}" >/dev/null; done
P5=$(neword "Presenze uscita in ritardo")
RC=$(pin w7 $P5 09:00); [ "${RC##* }" = 200 ] || no "in P5" "$RC"
RC=$(cb w1 POST "/api/orders/$P5/start" "{\"version\":$(ver $P5),\"at\":\"$(at 0 11:00)\"}"); [ "${RC##* }" = 200 ] || no "avvio P5" "$RC"
# chiusura con un'ora prima dell'avvio (telefono indietro): il tratto del caposquadra resta lungo zero (W1 è su P1 fino
# alle 11:30: il suo tratto su P5 parte da lì, un posto alla volta)
RC=$(cb w1 POST "/api/orders/$P5/complete" "{\"version\":$(ver $P5),\"outcome\":\"ok\",\"at\":\"$(at 0 10:50)\"}"); [ "${RC##* }" = 200 ] || no "chiusura P5" "$RC"
RC=$(pout w7 $P5 10:00 '"client_key":"p-out-late"'); [ "${RC##* }" = 200 ] && [ "$(ival $P5 $W7)" = "09:00-10:00" ] && [ "$(pmin $P5 $W7)" = "60:1" ]   && ok "uscita delle 10:00 arrivata dopo la chiusura: il tratto finisce alle 10:00 (60 minuti)" || no "uscita in ritardo" "$RC / $(ival $P5 $W7)"
RC=$(pout w7 $P5 10:30); [ "${RC##* }" = 200 ] && echo "$RC" | grep -q '"already":true' && ok "altra uscita dopo la chiusura: «già fatto»" || no "uscita già fatta" "$RC"
[ "$(wo $P5 "to_char(completed_at AT TIME ZONE 'Europe/Rome','HH24:MI')")" = "11:00" ] && ok "F5 chiusura con l'ora del telefono prima dell'avvio (10:50): chiuso all'ora d'avvio (11:00), mai prima" || no "F5 completed_at" "$(wo $P5 completed_at)"
[ "$(ival $P5 $W1)" = "11:30-11:30" ] && [ "$(pmin $P5 $W1)" = "0:0" ]   && ok "tratto lungo zero (chiusura con un'ora prima dell'entrata): fuori dal registro ore" || no "tratto zero" "$(pmin $P5 $W1) / $(ival $P5 $W1)"
# «Segna per lui»: il caposquadra segna W3 presente, W3 segna la sua uscita: il tratto resta «corretto da» lui
P6=$(neword "Presenze segna per lui")
RC=$(cb w1 PUT "/api/orders/$P6/presences" "{\"people\":[{\"user_id\":\"$W3\",\"intervals\":[{\"in_at\":\"$(at 0 09:00)\",\"out_at\":null}]}]}"); [ "${RC##* }" = 200 ] || no "segna per lui" "$RC"
RC=$(pout w3 $P6 10:00); [ "${RC##* }" = 200 ] || no "out su tratto segnato dal capo" "$RC"
GI=$(call w3 GET "/api/orders/$P6/presences" | py "[p for p in d['people'] if p['user_id']=='$W3'][0]['intervals'][0]")
[ "$(ival $P6 $W3)" = "09:00-10:00" ] && echo "$GI" | grep -q "'corrected': True" && echo "$GI" | grep -q "'set_by_name': 'Marco Bianchi'" \
  && ok "«Segna per lui» poi «Vado via» di W3: uscita alle 10:00, resta «corretta da Marco Bianchi»" || no "marcatore corretto" "$GI"
# uscita in ritardo dopo la chiusura su un tratto segnato dal caposquadra: il tratto non cambia
P7=$(neword "Presenze uscita su tratto del capo")
RC=$(cb w1 PUT "/api/orders/$P7/presences" "{\"people\":[{\"user_id\":\"$W8\",\"intervals\":[{\"in_at\":\"$(at 0 09:00)\",\"out_at\":null}]}]}"); [ "${RC##* }" = 200 ] || no "segna per lui P7" "$RC"
RC=$(cb w1 POST "/api/orders/$P7/start" "{\"version\":$(ver $P7),\"at\":\"$(at 0 09:30)\"}"); [ "${RC##* }" = 200 ] || no "avvio P7" "$RC"
RC=$(cb w1 POST "/api/orders/$P7/complete" "{\"version\":$(ver $P7),\"outcome\":\"ok\",\"at\":\"$(at 0 11:30)\"}"); [ "${RC##* }" = 200 ] || no "chiusura P7" "$RC"
RC=$(pout w8 $P7 10:00); [ "${RC##* }" = 200 ] && echo "$RC" | grep -q '"already":true' && [ "$(ival $P7 $W8)" = "09:00-11:30" ] \
  && [ "$(sqlv "SELECT corrected::text||':'||(set_by='$W1')::text FROM app.work_order_presence WHERE work_order_id='$P7' AND user_id='$W8'")" = "true:true" ] \
  && ok "uscita arrivata dopo la chiusura su un tratto segnato dal caposquadra: il tratto resta 09:00-11:30" || no "uscita in ritardo su tratto del capo" "$RC / $(ival $P7 $W8)"
# ===== revisione finale M4 =====
# F1: con «Come oggi» le presenze non le segna la squadra (né chi guida né chiunque se nessuno guida): solo l'ufficio
[ "$(mode come_oggi)" = 200 ] || no "param come_oggi F1" "-"
R1=$(neword "Revisione come oggi")
PUTW3="{\"people\":[{\"user_id\":\"$W3\",\"intervals\":[{\"in_at\":\"$(at 0 09:00)\",\"out_at\":\"$(at 0 10:00)\"}]}]}"
RC=$(cb w1 PUT "/api/orders/$R1/presences" "$PUTW3"); [ "${RC##* }" = 403 ] && echo "$RC" | grep -q "le presenze le segna l'ufficio" \
  && ok "F1 come oggi: il caposquadra non segna presenze (403 «… le presenze le segna l'ufficio»)" || no "F1 capo" "$RC"
role $W1 membro >/dev/null; role $W2 membro >/dev/null
RC=$(cb w3 PUT "/api/orders/$R1/presences" "$PUTW3"); [ "${RC##* }" = 403 ] && ok "F1 come oggi senza caposquadra né vice: un membro non segna presenze (403)" || no "F1 membro" "$RC"
RC=$(cb w2 PUT "/api/orders/$R1/presences" "{\"people\":[{\"user_id\":\"$W2\",\"intervals\":[{\"in_at\":\"$(at 0 08:00)\",\"out_at\":\"$(at 0 11:00)\"}]}]}"); [ "${RC##* }" = 403 ] \
  && ok "F1 come oggi: nemmeno le proprie presenze con «Chi c'è oggi» (403)" || no "F1 proprie" "$RC"
[ "$(call w3 GET "/api/orders/$R1/presences" | py "d['can_edit']")" = False ] && ok "F1 come oggi: la squadra non può cambiare le presenze (can_edit false)" || no "F1 can_edit" "-"
role $W1 caposquadra >/dev/null; role $W2 vice >/dev/null
[ "$(ival $R1 $W3)" = "" ] && [ "$(ival $R1 $W2)" = "" ] || no "F1 nessun tratto scritto" "$(ival $R1 $W3) / $(ival $R1 $W2)"
RC=$(cb pl PUT "/api/orders/$R1/presences" "$PUTW3"); [ "${RC##* }" = 200 ] && [ "$(ival $R1 $W3)" = "09:00-10:00" ] && ok "F1 come oggi: il pianificatore le segna (200)" || no "F1 pianificatore" "$RC"
[ "$(call pl GET "/api/orders/$R1/presences" | py "d['can_edit']")" = True ] || no "F1 can_edit pianificatore" "-"
# F1: entrata non più di 12 ore prima dell'inizio previsto (oggi 9:00), per chi non è il pianificatore
[ "$(mode ognuno)" = 200 ] || no "param ognuno F1" "-"
R2=$(neword "Revisione entrata lontana")
RC=$(cb w1 PUT "/api/orders/$R2/presences" "{\"people\":[{\"user_id\":\"$W3\",\"intervals\":[{\"in_at\":\"$(at -1 20:00)\",\"out_at\":\"$(at -1 21:00)\"}]}]}")
[ "${RC##* }" = 400 ] && echo "$RC" | grep -q "12 ore prima dell'inizio previsto" && [ "$(ival $R2 $W3)" = "" ] \
  && ok "F1 entrata 13 ore prima dell'inizio previsto: 400 in parole, niente scritto" || no "F1 limite basso" "$RC"
RC=$(cb w1 PUT "/api/orders/$R2/presences" "{\"people\":[{\"user_id\":\"$W3\",\"intervals\":[{\"in_at\":\"$(at -1 21:30)\",\"out_at\":\"$(at -1 22:00)\"}]}]}")
[ "${RC##* }" = 200 ] && ok "F1 entrata 11 ore e mezza prima dell'inizio previsto: 200" || no "F1 dentro il limite" "$RC"
RC=$(cb pl PUT "/api/orders/$R2/presences" "{\"people\":[{\"user_id\":\"$W3\",\"intervals\":[{\"in_at\":\"$(at -1 13:00)\",\"out_at\":\"$(at -1 14:00)\"}]}]}")
[ "${RC##* }" = 200 ] && ok "F1 il pianificatore corregge anche oltre le 12 ore (200)" || no "F1 limite pianificatore" "$RC"
# il limite vale solo per i tratti aggiunti o cambiati: un tratto già salvato oltre le 12 ore (dall'ufficio) rimandato
# uguale da chi guida insieme a uno nuovo non blocca il salvataggio; cambiato, sì
RC=$(cb w1 PUT "/api/orders/$R2/presences" "{\"people\":[{\"user_id\":\"$W3\",\"intervals\":[{\"in_at\":\"$(at -1 13:00)\",\"out_at\":\"$(at -1 14:00)\"},{\"in_at\":\"$(at 0 09:00)\",\"out_at\":\"$(at 0 10:00)\"}]}]}")
[ "${RC##* }" = 200 ] && [ "$(ival $R2 $W3)" = "13:00-14:00,09:00-10:00" ] && ok "F1 chi guida aggiunge un tratto lasciando uguale quello dell'ufficio oltre le 12 ore: 200" || no "F1 tratto invariato oltre il limite" "$RC / $(ival $R2 $W3)"
RC=$(cb w1 PUT "/api/orders/$R2/presences" "{\"people\":[{\"user_id\":\"$W3\",\"intervals\":[{\"in_at\":\"$(at -1 13:00)\",\"out_at\":\"$(at -1 14:30)\"},{\"in_at\":\"$(at 0 09:00)\",\"out_at\":\"$(at 0 10:00)\"}]}]}")
[ "${RC##* }" = 400 ] && echo "$RC" | grep -q "12 ore prima" && [ "$(ival $R2 $W3)" = "13:00-14:00,09:00-10:00" ] && ok "F1 chi guida cambia il tratto oltre le 12 ore: 400, niente cambiato" || no "F1 tratto cambiato oltre il limite" "$RC / $(ival $R2 $W3)"
# F2: una persona è in un posto alla volta. W5 su A dalle 8:00, «Sono arrivato» su B alle 10:00: il tratto su A finisce alle 10:00
W5=$(mk w5 lavoratore); W6=$(mk w6 lavoratore); login w5 "w5@$SLUG.test" WorkPass9; login w6 "w6@$SLUG.test" WorkPass9
for u in $W5 $W6; do call A POST "/api/user-groups/$G1/members" "{\"user_id\":\"$u\"}" >/dev/null; done
FA=$(neword "Revisione A"); FB=$(neword "Revisione B")
RC=$(pin w5 $FA 08:00); [ "${RC##* }" = 200 ] || no "F2 in A" "$RC"
RC=$(cb pl POST "/api/orders/$FA/start" "{\"version\":$(ver $FA),\"at\":\"$(at 0 08:30)\"}"); [ "${RC##* }" = 200 ] || no "F2 avvio A" "$RC"
RC=$(pin w5 $FB 10:00); [ "${RC##* }" = 200 ] || no "F2 in B" "$RC"
[ "$(ival $FA $W5)" = "08:00-10:00" ] && [ "$(ival $FB $W5)" = "10:00-.." ] && ok "F2 «Sono arrivato» su B alle 10:00: il tratto aperto su A finisce alle 10:00" || no "F2 chiude A" "$(ival $FA $W5) / $(ival $FB $W5)"
RC=$(cb pl POST "/api/orders/$FA/complete" "{\"version\":$(ver $FA),\"outcome\":\"ok\",\"at\":\"$(at 0 11:00)\"}"); [ "${RC##* }" = 200 ] || no "F2 chiusura A" "$RC"
[ "$(ival $FA $W5)" = "08:00-10:00" ] && ok "F2 chiusura di A alle 11:00: il tratto di W5 su A resta 8:00-10:00 (niente sovrapposizione)" || no "F2 A dopo chiusura" "$(ival $FA $W5)"
RC=$(cb pl POST "/api/orders/$FB/start" "{\"version\":$(ver $FB),\"at\":\"$(at 0 10:05)\"}"); [ "${RC##* }" = 200 ] || no "F2 avvio B" "$RC"
RC=$(cb pl POST "/api/orders/$FB/complete" "{\"version\":$(ver $FB),\"outcome\":\"ok\",\"at\":\"$(at 0 11:30)\"}"); [ "${RC##* }" = 200 ] || no "F2 chiusura B" "$RC"
[ "$(sqlv "SELECT (sum(extract(epoch from ended_at-started_at))/60)::int FROM app.work_hours WHERE user_id='$W5' AND work_order_id IN ('$FA','$FB')")" = 210 ] \
  && ok "F2 registro ore di W5: 120 + 90 = 210 minuti, nessuna ora contata due volte" || no "F2 ore" "$(sqlv "SELECT string_agg(started_at||'-'||ended_at,',') FROM app.work_hours WHERE user_id='$W5'")"
# chiusura di C con W6 ancora aperto su C ma già segnato su D dalle 10:00 (dall'ufficio): su C esce alle 10:00, non alla chiusura
FC=$(neword "Revisione C"); FD=$(neword "Revisione D")
RC=$(pin w6 $FC 08:00); [ "${RC##* }" = 200 ] || no "F2 in C" "$RC"
RC=$(cb pl PUT "/api/orders/$FD/presences" "{\"people\":[{\"user_id\":\"$W6\",\"intervals\":[{\"in_at\":\"$(at 0 10:00)\",\"out_at\":\"$(at 0 10:30)\"}]}]}"); [ "${RC##* }" = 200 ] || no "F2 D dall'ufficio" "$RC"
RC=$(cb pl POST "/api/orders/$FC/start" "{\"version\":$(ver $FC),\"at\":\"$(at 0 08:15)\"}"); [ "${RC##* }" = 200 ] || no "F2 avvio C" "$RC"
RC=$(cb pl POST "/api/orders/$FC/complete" "{\"version\":$(ver $FC),\"outcome\":\"ok\",\"at\":\"$(at 0 11:00)\"}"); [ "${RC##* }" = 200 ] || no "F2 chiusura C" "$RC"
[ "$(ival $FC $W6)" = "08:00-10:00" ] && ok "F2 chiusura di C alle 11:00: W6, presente su D dalle 10:00, su C esce alle 10:00" || no "F2 tetto alla chiusura" "$(ival $FC $W6)"
[ "$(sqlv "SELECT count(*) FROM app.work_order_presence a JOIN app.work_order_presence b ON b.user_id=a.user_id AND b.id<>a.id AND b.in_at < COALESCE(a.out_at,'infinity') AND a.in_at < COALESCE(b.out_at,'infinity') WHERE a.tenant_id='$TID' AND a.user_id IN ('$W5','$W6') AND a.out_at > a.in_at AND b.out_at > b.in_at")" = 0 ] \
  && ok "F2 nessun tratto di W5 e W6 sovrapposto a un altro" || no "F2 sovrapposti" "-"
# PO 06/12: «Sono arrivato» rimasto in coda e arrivato tardi, quando altrove c'è già un tratto che copre o segue quell'ora.
# W9 segnato dall'ufficio su E 7:30-10:00; il suo arrivo delle 8:00 su F arriva dopo: su F parte alle 10:00, quando ha lasciato E
W9=$(mk w9 lavoratore); login w9 "w9@$SLUG.test" WorkPass9; call A POST "/api/user-groups/$G1/members" "{\"user_id\":\"$W9\"}" >/dev/null
FE=$(neword "Revisione E"); FF=$(neword "Revisione F"); FG=$(neword "Revisione G"); FH=$(neword "Revisione H")
RC=$(cb pl PUT "/api/orders/$FE/presences" "{\"people\":[{\"user_id\":\"$W9\",\"intervals\":[{\"in_at\":\"$(at 0 07:30)\",\"out_at\":\"$(at 0 10:00)\"}]}]}"); [ "${RC##* }" = 200 ] || no "tardi E dall'ufficio" "$RC"
RC=$(pin w9 $FF 08:00); [ "${RC##* }" = 200 ] || no "tardi in F" "$RC"
[ "$(ival $FF $W9)" = "10:00-.." ] && [ "$(ival $FE $W9)" = "07:30-10:00" ] && ok "arrivo delle 8:00 arrivato tardi, già su E 7:30-10:00: su F parte alle 10:00" || no "arrivo tardi dentro un tratto" "$(ival $FF $W9) / $(ival $FE $W9)"
# W9 segnato dall'ufficio su G 11:00-11:30; il suo arrivo delle 10:30 su H arriva dopo: su H finisce alle 11:00, quando va su G
RC=$(cb pl PUT "/api/orders/$FG/presences" "{\"people\":[{\"user_id\":\"$W9\",\"intervals\":[{\"in_at\":\"$(at 0 11:00)\",\"out_at\":\"$(at 0 11:30)\"}]}]}"); [ "${RC##* }" = 200 ] || no "tardi G dall'ufficio" "$RC"
RC=$(pin w9 $FH 10:30); [ "${RC##* }" = 200 ] || no "tardi in H" "$RC"
[ "$(ival $FH $W9)" = "10:30-11:00" ] && [ "$(ival $FF $W9)" = "10:00-10:30" ] && [ "$(ival $FG $W9)" = "11:00-11:30" ] \
  && ok "arrivo delle 10:30 arrivato tardi, su G dalle 11:00: su H 10:30-11:00, F chiuso alle 10:30" || no "arrivo tardi prima di un tratto" "$(ival $FH $W9) / $(ival $FF $W9) / $(ival $FG $W9)"
[ "$(sqlv "SELECT count(*) FROM app.work_order_presence a JOIN app.work_order_presence b ON b.user_id=a.user_id AND b.id<>a.id AND b.in_at < COALESCE(a.out_at,'infinity') AND a.in_at < COALESCE(b.out_at,'infinity') WHERE a.tenant_id='$TID' AND a.user_id='$W9' AND COALESCE(a.out_at,'infinity') > a.in_at AND COALESCE(b.out_at,'infinity') > b.in_at")" = 0 ] \
  && ok "arrivi arrivati tardi: nessun tratto di W9 sovrapposto a un altro" || no "W9 sovrapposti" "$(sqlv "SELECT string_agg(work_order_id||':'||in_at||'-'||COALESCE(out_at::text,'..'),' ') FROM app.work_order_presence WHERE user_id='$W9'")"
# F3: rapporto e «Chi c'era» dalla coda dopo che un collega ha già chiuso: rifiuti in parole che dicono «già chiuso»
RC=$(cb w1 POST "/api/orders/$FB/report" '{"report":"Rapporto arrivato dopo la chiusura","client_key":"f3-rep"}')
[ "${RC##* }" = 409 ] && echo "$RC" | grep -q "già stato chiuso" && ok "F3 rapporto dalla coda su intervento già chiuso: 409 «già stato chiuso»" || no "F3 rapporto" "$RC"
RC=$(cb w1 PUT "/api/orders/$FB/presences" "{\"people\":[{\"user_id\":\"$W5\",\"intervals\":[{\"in_at\":\"$(at 0 10:00)\",\"out_at\":null}]}],\"client_key\":\"f3-put\"}")
[ "${RC##* }" = 409 ] && echo "$RC" | grep -q "L'intervento è già chiuso: segna anche l'uscita" && [ "$(ival $FB $W5)" = "10:00-11:30" ] \
  && ok "F3 «Chi c'era» con presenze aperte su intervento già chiuso: 409 «… segna anche l'uscita», niente cambiato" || no "F3 presenze" "$RC"

# modulo spento
setmods $TID
[ "$(code w3 POST "/api/orders/$P4/presence" '{"action":"in"}')" = 403 ] && [ "$(code w1 GET "/api/orders/$P1/presences")" = 403 ] \
  && [ "$(code pl PUT "/api/orders/$P1/presences" "$CORR")" = 403 ] && ok "Interventi spento: le tre rotte delle presenze 403" || no "modulo presenze" "-"
setmods $TID interventi
# GDPR: export e anonimizzazione di W3
[ "$(call A GET "/api/gdpr/export/$W3" | py "len(d['altri_dati']['presenze'])>=3")" = True ] && ok "export GDPR di W3: presenze incluse" || no "export presenze" "$(call A GET "/api/gdpr/export/$W3" | head -c 300)"
HB=$(sqlv "SELECT count(*) FROM app.work_hours WHERE user_id='$W3' AND kind='intervento'")
[ "$(sqlv "SELECT count(*) FROM app.client_actions WHERE user_id='$W3'")" -ge 1 ] || no "azioni dal telefono di W3 prima" "0"
[ "$(code A POST "/api/gdpr/anonymize/$W3")" = 200 ] || no "anonimizza W3" "-"
[ "$HB" -ge 3 ] && [ "$(sqlv "SELECT count(*) FROM app.work_hours WHERE user_id='$W3' AND kind='intervento'")" = "$HB" ] && [ "$(sqlv "SELECT anonymized_at IS NOT NULL FROM app.users WHERE id='$W3'")" = t ] \
  && ok "anonimizzato: le sue ore restano ($HB righe, legate allo pseudonimo)" || no "ore dopo anonimizzazione" "$HB / $(sqlv "SELECT count(*) FROM app.work_hours WHERE user_id='$W3'")"
[ "$(sqlv "SELECT count(*) FROM app.client_actions WHERE user_id='$W3'")" = 0 ] && ok "anonimizzato: azioni dal telefono cancellate" || no "client_actions anonimizzato" "-"

echo
echo "RISULTATO team-presence: $PASS passati, $FAIL falliti"
[ "$FAIL" = 0 ]
