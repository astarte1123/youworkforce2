#!/usr/bin/env bash
# App dell'operaio M3 — cambi di programma: registro dei cambi degli interventi, cambi per l'operaio e
# per la console, notifica «programma cambiato», moduli accesi e spenti.
# Spec: docs/superpowers/specs/2026-12-05-app-operaio-m3-design.md. Tenant usa-e-getta (cancellati alla fine).
. "$(dirname "$0")/lib/sa.sh"  # superadmin dei test (mai l'account vero)
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"
HERE="$(cd "$(dirname "$0")" && pwd)"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
py(){ python -c "import sys,json;d=json.load(sys.stdin);print($1)" 2>/dev/null; }
sqlq(){ docker exec -i ywdb psql -U postgres -d youworkforce -qc "$1" >/dev/null; }
sqlv(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1" | tr -d '[:space:]'; }
J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
R=$(python -c 'import random;print(random.randint(100000,999999))'); SLUG="fc$R"; SLUG2="fd$R"
mkt(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X POST "$BASE/api/superadmin/tenants" \
  -d "{\"slug\":\"$1\",\"name\":\"Fc $1\",\"admin_email\":\"a@$1.test\",\"admin_password\":\"DirectPass9\",\"modules\":[\"interventi\"]}" | py "d.get('id','')"; }
TID=$(mkt $SLUG); TID2=$(mkt $SLUG2)
PUSHPID=""
trap '[ "${ADV:-0}" != 0 ] && curl -s -o /dev/null -X POST "$BASE/api/_test/advance" -H "content-type: application/json" -d "{\"seconds\":$((-ADV))}"; docker exec -i ywdb psql -U postgres -d youworkforce -qc "GRANT SELECT ON app.work_order_change_seen TO app_rt" >/dev/null 2>&1; [ -n "$PUSHPID" ] && kill $PUSHPID 2>/dev/null; for p in "$TID:$SLUG" "$TID2:$SLUG2"; do curl -s -o /dev/null -b "$J/sa" -H "x-csrf-token: $SC" -H "content-type: application/json" -X DELETE "$BASE/api/superadmin/tenants/${p%%:*}" -d "{\"slug\":\"${p#*:}\"}"; done; rm -rf "$J"' EXIT
[ -n "$TID" ] && [ -n "$TID2" ] || { echo "FAIL crea tenant"; exit 1; }
login(){ curl -s -o /dev/null -c "$J/$1" -X POST "$BASE/api/login" -H 'content-type: application/json' -H "x-tenant-slug: ${4:-$SLUG}" -d "{\"email\":\"$2\",\"password\":\"$3\"}"; echo "${4:-$SLUG}" > "$J/$1.slug"; }
csrf(){ awk '$6=="yw_csrf"{print $7}' "$J/$1" | tail -1; }
call(){ curl -s -b "$J/$1" -H "x-tenant-slug: $(cat "$J/$1.slug")" -H "x-csrf-token: $(csrf "$1")" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
code(){ curl -s -o /dev/null -w "%{http_code}" -b "$J/$1" -H "x-tenant-slug: $(cat "$J/$1.slug")" -H "x-csrf-token: $(csrf "$1")" -H 'content-type: application/json' -X "$2" "$BASE$3" ${4:+-d "$4"}; }
setmods(){ sqlq "DELETE FROM app.tenant_modules WHERE tenant_id='$1'"; shift_t=$1; shift
  for m in "$@"; do sqlq "INSERT INTO app.tenant_modules(tenant_id,module_code,state) VALUES('$shift_t','$m','attivo')"; done; }

login A "a@$SLUG.test" DirectPass9
mk(){ call A POST /api/users "{\"email\":\"$1@$SLUG.test\",\"role\":\"$2\",\"password\":\"WorkPass9\"}" | py "d['id']"; }
PL=$(mk pl pianificatore); W1=$(mk w1 lavoratore); W2=$(mk w2 lavoratore); W3=$(mk w3 lavoratore); W4=$(mk w4 lavoratore)
sqlq "UPDATE app.users SET full_name='Marco Bianchi' WHERE id='$W1'"
sqlq "UPDATE app.users SET full_name='Paolo Rossi' WHERE id='$PL'"
sqlq "UPDATE app.users SET full_name='Luca Ferri' WHERE id='$W3'"
sqlq "UPDATE app.users SET full_name='Gino Verdi' WHERE id='$W4'"
for u in pl w1 w2 w3 w4; do login $u "$u@$SLUG.test" WorkPass9; done
login X "a@$SLUG2.test" DirectPass9 $SLUG2
G1=$(call A POST /api/user-groups '{"name":"Squadra Nord","kind":"squadra"}' | py "d['id']")
G2=$(call A POST /api/user-groups '{"name":"Squadra Sud","kind":"squadra"}' | py "d['id']")
for u in $W1 $W2; do call A POST "/api/user-groups/$G1/members" "{\"user_id\":\"$u\"}" >/dev/null; done
S1=$(call A POST /api/sites '{"name":"Condominio Le Querce","lat":45.53,"lon":9.20}' | py "d['id']")
S2=$(call A POST /api/sites '{"name":"Villa Rosa","lat":45.58,"lon":9.27}' | py "d['id']")
# «oggi» lo dà il server (orologio di prova), le ore nel fuso dell'azienda
TD=$(call w1 GET /api/my/day | py "d['date']")
# at <giorni da oggi> <HH:MM> -> istante ISO nel fuso Europe/Rome
at(){ python -c "import datetime as t,zoneinfo as z;d=t.date.fromisoformat('$TD')+t.timedelta(days=$1);h,m=map(int,'$2'.split(':'));print(t.datetime(d.year,d.month,d.day,h,m,tzinfo=z.ZoneInfo('Europe/Rome')).isoformat())"; }
ver(){ sqlv "SELECT version FROM app.work_orders WHERE id='$1'"; }
nch(){ sqlv "SELECT count(*) FROM app.work_order_changes WHERE work_order_id='$1'"; }
edit(){ call pl POST "/api/orders/$1/edit" "{\"version\":$(ver $1)${2:+,$2}}"; }

echo "== registro dei cambi =="
O1=$(call pl POST /api/orders "{\"title\":\"Potatura siepi\",\"site_id\":\"$S1\",\"assigned_group\":\"$G1\",\"scheduled_start\":\"$(at 1 09:00)\",\"scheduled_end\":\"$(at 1 10:30)\"}" | py "d['id']")
[ "$(nch $O1)" = 1 ] && ok "intervento creato già assegnato e con data: 1 cambio «nuovo»" || no "insert" "$(nch $O1)"
[ "$(sqlv "SELECT cardinality(old_rcpt)=0 AND '$W1'=ANY(new_rcpt) AND '$W2'=ANY(new_rcpt) FROM app.work_order_changes WHERE work_order_id='$O1'")" = t ] \
  && ok "destinatari calcolati al momento: la squadra intera" || no "rcpt insert" "-"
edit $O1 "\"scheduled_start\":\"$(at 1 11:30)\",\"scheduled_end\":\"$(at 1 13:00)\"" >/dev/null
[ "$(nch $O1)" = 2 ] && ok "spostamento d'orario registrato" || no "orario" "$(nch $O1)"
[ "$(sqlv "SELECT changed_by FROM app.work_order_changes WHERE work_order_id='$O1' ORDER BY at DESC, id LIMIT 1")" = "$PL" ] \
  && ok "chi ha cambiato: il pianificatore" || no "changed_by" "$(sqlv "SELECT changed_by FROM app.work_order_changes WHERE work_order_id='$O1' ORDER BY at DESC LIMIT 1")"
edit $O1 '"title":"Potatura siepi alte","priority":2' >/dev/null
[ "$(nch $O1)" = 2 ] && ok "titolo e priorità non contano come cambio" || no "titolo" "$(nch $O1)"
call w1 POST "/api/orders/$O1/arrive" '{}' >/dev/null
call w1 POST "/api/orders/$O1/start" "{\"version\":$(ver $O1)}" >/dev/null
[ "$(nch $O1)" = 2 ] && ok "arrivo e avvio dell'operaio non contano" || no "avvio" "$(nch $O1)"
O2=$(call pl POST /api/orders "{\"title\":\"Sfalcio prato\",\"site_id\":\"$S2\",\"assigned_group\":\"$G1\",\"scheduled_start\":\"$(at 2 09:00)\",\"scheduled_end\":\"$(at 2 10:00)\"}" | py "d['id']")
call pl POST "/api/orders/$O2/assign" "{\"version\":$(ver $O2),\"user_id\":\"$W3\"}" >/dev/null
[ "$(sqlv "SELECT '$W3'=ANY(new_rcpt) AND '$W1'=ANY(old_rcpt) FROM app.work_order_changes WHERE work_order_id='$O2' ORDER BY at DESC, id LIMIT 1")" = t ] \
  && ok "assegnazione a una persona: prima la squadra, dopo anche la persona" || no "assign" "-"
O3=$(call pl POST /api/orders "{\"title\":\"Pulizia aiuole\",\"site_id\":\"$S1\",\"assigned_group\":\"$G1\",\"scheduled_start\":\"$(at 1 14:00)\",\"scheduled_end\":\"$(at 1 16:00)\"}" | py "d['id']")
call pl POST "/api/orders/$O3/cancel" "{\"version\":$(ver $O3),\"reason\":\"pioggia\"}" >/dev/null
[ "$(sqlv "SELECT new_state FROM app.work_order_changes WHERE work_order_id='$O3' ORDER BY at DESC, id LIMIT 1")" = annullato ] \
  && ok "annullamento registrato" || no "cancel" "-"
OB=$(call pl POST /api/orders "{\"title\":\"Bozza senza data\",\"site_id\":\"$S1\"}" | py "d['id']")
[ "$(nch $OB)" = 0 ] && ok "bozza senza data né assegnazione: nessun cambio" || no "bozza" "$(nch $OB)"
OR=$(sqlv "INSERT INTO app.work_orders(tenant_id,title,site_id,assigned_group,scheduled_start,scheduled_end,state,origin,instructions)
  VALUES('$TID','Da richiesta','$S1','$G1','$(at 3 09:00)','$(at 3 10:00)','assegnato','richiesta','Segnalato da Gino Verdi durante Potatura del 01/12') RETURNING id" | head -c 36)
N0=$(nch $OR)
call A POST "/api/gdpr/anonymize/$W4" '{}' >/dev/null
[ "$(sqlv "SELECT strpos(instructions,'Gino Verdi')=0 FROM app.work_orders WHERE id='$OR'")" = t ] && [ "$(nch $OR)" = "$N0" ] \
  && ok "anonimizzazione GDPR: istruzioni riscritte senza registrare un cambio" || no "gdpr" "$(nch $OR) vs $N0"

echo "== cambi per l'operaio e per la console =="
# hh <iso> -> ora:minuti nel fuso Europe/Rome
mych(){ call $1 GET /api/my/changes; }
# part <chi> <ordine> <python sull'elemento e> -> valore
part(){ mych $1 | py "[e for e in d['changes'] if e['order_id']=='$2'][0]$3" ; }
has(){ mych $1 | py "'$2' in [e['order_id'] for e in d['changes']]"; }
call w1 POST /api/my/changes/seen '{"all":true}' >/dev/null; call w2 POST /api/my/changes/seen '{"all":true}' >/dev/null; call w3 POST /api/my/changes/seen '{"all":true}' >/dev/null
[ "$(mych w1 | py "d['count']")" = 0 ] && ok "«Ho visto»: nessun cambio da vedere" || no "seen all" "$(mych w1 | head -c 300)"
O4=$(call pl POST /api/orders "{\"title\":\"Taglio siepe\",\"site_id\":\"$S1\",\"assigned_group\":\"$G1\",\"scheduled_start\":\"$(at 1 09:00)\",\"scheduled_end\":\"$(at 1 10:30)\"}" | py "d['id']")
[ "$(part w1 $O4 "['kind']")" = nuovo ] && ok "intervento nuovo della squadra: «nuovo»" || no "nuovo" "$(mych w1 | head -c 300)"
call w1 POST /api/my/changes/seen "{\"order_ids\":[\"$O4\"]}" >/dev/null
[ "$(has w1 $O4)" = False ] && [ "$(has w2 $O4)" = True ] && ok "visto da W1 su un intervento: resta da vedere per W2" || no "seen uno" "$(has w1 $O4) $(has w2 $O4)"
call w2 POST /api/my/changes/seen '{"all":true}' >/dev/null
edit $O4 "\"scheduled_start\":\"$(at 1 11:30)\",\"scheduled_end\":\"$(at 1 13:00)\"" >/dev/null
P=$(part w1 $O4 "['parts'][0]")
echo "$P" | grep -q "'orario'" && [ "$(part w1 $O4 "['kind']")" = cambiato ] && ok "orario spostato: «cambiato» con l'orario prima e dopo" || no "orario" "$P"
[ "$(part w1 $O4 "['parts'][0]['from_start']")" = "$(at 1 09:00 | python -c "import sys,datetime as t;print(t.datetime.fromisoformat(sys.stdin.read().strip()).astimezone(t.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'))")" ] \
  && ok "orario di prima: quello già visto (9:00)" || no "from_start" "$(part w1 $O4 "['parts'][0]")"
edit $O4 "\"scheduled_start\":\"$(at 1 09:00)\",\"scheduled_end\":\"$(at 1 10:30)\"" >/dev/null
[ "$(has w1 $O4)" = False ] && ok "spostato e rimesso come prima: nessun cambio da mostrare" || no "andata e ritorno" "$(mych w1 | head -c 300)"
edit $O4 "\"site_id\":\"$S2\",\"instructions\":\"Portare la scala\"" >/dev/null
[ "$(mych w1 | py "sorted(x['k'] for x in [e for e in d['changes'] if e['order_id']=='$O4'][0]['parts'])")" = "['istruzioni', 'sede']" ] \
  && ok "sede e istruzioni cambiate" || no "sede/istruzioni" "$(mych w1 | head -c 400)"
[ "$(mych w1 | py "[x for x in [e for e in d['changes'] if e['order_id']=='$O4'][0]['parts'] if x['k']=='sede'][0]['to']")" = "Villa Rosa" ] \
  && ok "sede con il nome nuovo" || no "nome sede" "-"
TD1=$(python -c "import datetime as t;print(t.date.fromisoformat('$TD')+t.timedelta(days=1))")
call w2 GET "/api/my/day?date=$TD1" | py "[i['change']['kind'] for i in d['orders'] if i['id']=='$O4'][0]" | grep -q cambiato \
  && ok "«La mia giornata»: l'intervento porta il segno del cambio" || no "my/day change" "$(call w2 GET "/api/my/day?date=$TD1" | head -c 300)"
O5=$(call pl POST /api/orders "{\"title\":\"Sfalcio aiuole\",\"site_id\":\"$S1\",\"assigned_group\":\"$G1\",\"scheduled_start\":\"$(at 2 14:00)\",\"scheduled_end\":\"$(at 2 16:00)\"}" | py "d['id']")
call w1 POST /api/my/changes/seen '{"all":true}' >/dev/null
edit $O5 "\"clear_group\":true,\"assigned_user\":\"$W3\"" >/dev/null
[ "$(part w1 $O5 "['kind']")" = tolto ] && [ "$(part w1 $O5 "['parts'][0]['to']")" = "Luca Ferri" ] \
  && ok "passato a un'altra persona: per la squadra «tolto», con a chi è andato" || no "tolto" "$(mych w1 | head -c 400)"
[ "$(part w3 $O5 "['kind']")" = nuovo ] && ok "per chi lo riceve: «nuovo»" || no "nuovo w3" "$(mych w3 | head -c 300)"
O6=$(call pl POST /api/orders "{\"title\":\"Raccolta foglie\",\"site_id\":\"$S1\",\"assigned_group\":\"$G1\",\"scheduled_start\":\"$(at 1 15:00)\",\"scheduled_end\":\"$(at 1 16:00)\"}" | py "d['id']")
call w1 POST /api/my/changes/seen '{"all":true}' >/dev/null
call pl POST "/api/orders/$O6/cancel" "{\"version\":$(ver $O6),\"reason\":\"pioggia\"}" >/dev/null
[ "$(part w1 $O6 "['kind']")" = annullato ] && ok "annullato" || no "annullato" "$(mych w1 | head -c 300)"
O7=$(call pl POST /api/orders "{\"title\":\"Lontano\",\"site_id\":\"$S1\",\"assigned_group\":\"$G1\",\"scheduled_start\":\"$(at 20 09:00)\",\"scheduled_end\":\"$(at 20 10:00)\"}" | py "d['id']")
[ "$(has w1 $O7)" = False ] && ok "intervento fra 20 giorni: fuori dai 14 giorni" || no "finestra" "-"
[ "$(has w3 $O4)" = False ] && ok "chi non è della squadra non vede i cambi della squadra" || no "fuori squadra" "-"
[ "$(call X GET /api/my/changes | py "d['count']")" = 0 ] && ok "un altro tenant non vede nulla" || no "tenant" "$(call X GET /api/my/changes | head -c 200)"
W5=$(mk w5 lavoratore); login w5 "w5@$SLUG.test" WorkPass9
call A POST "/api/user-groups/$G1/members" "{\"user_id\":\"$W5\"}" >/dev/null
[ "$(mych w5 | py "d['count']")" = 0 ] && ok "chi entra in squadra dopo non riceve i cambi già fatti" || no "nuovo membro" "$(mych w5 | head -c 300)"
C=$(call pl GET "/api/orders/$O4/changes")
echo "$C" | py "[p for p in d['people'] if p['user_id']=='$W2'][0]['seen_at'] is None and [p for p in d['people'] if p['user_id']=='$W1'][0]['seen_at'] is not None" | grep -q True \
  && ok "console: chi non ha ancora visto (W2) e chi ha già visto con «Ho visto» (W1)" || no "console people" "$(echo "$C" | head -c 400)"
call w2 POST /api/my/changes/seen "{\"order_ids\":[\"$O4\"]}" >/dev/null
call pl GET "/api/orders/$O4/changes" | py "[p for p in d['people'] if p['user_id']=='$W2'][0]['seen_at'] is not None" | grep -q True \
  && ok "console: «visto alle» dopo che l'operaio ha visto" || no "console seen" "-"
call pl GET "/api/orders/$O4/changes" | py "d['changes'][0]['by']" | grep -q "Paolo Rossi" && ok "console: chi ha fatto il cambio" || no "by" "$(call pl GET "/api/orders/$O4/changes" | head -c 300)"
[ "$(code w3 GET "/api/orders/$O4/changes")" != 200 ] && ok "console: un operaio di fuori non legge i cambi dell'intervento" || no "acl console" "-"
setmods $TID
[ "$(code w1 GET /api/my/changes)" = 403 ] && [ "$(code w1 POST /api/my/changes/seen '{"all":true}')" = 403 ] && [ "$(code pl GET "/api/orders/$O4/changes")" = 403 ] \
  && ok "modulo Interventi spento: le tre rotte rispondono 403" || no "modulo" "$(code w1 GET /api/my/changes)"
setmods $TID interventi

echo "== notifica «programma cambiato» =="
PUSHPORT=18112; PUSHLOG="$J/push.jsonl"; : > "$PUSHLOG"
node "$HERE/push-sink.js" $PUSHPORT "$J/sub.json" "$PUSHLOG" & PUSHPID=$!
for i in $(seq 1 20); do [ -s "$J/sub.json" ] && break; sleep 0.3; done
adv(){ curl -s -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d "{\"seconds\":$1}" >/dev/null; ADV=$((ADV+$1)); }
ADV=0
# le notifiche non partono nelle ore di silenzio (21-7): se la prova gira di notte o a sera tardi,
# l'orologio di prova si porta alle 10:00 (le prove sul silenzio più sotto lo spostano da lì)
NOWS=$(curl -s -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d '{"seconds":0}' | py "d['now']")
TO10=$(python -c "import datetime as t,zoneinfo as z;n=t.datetime.fromisoformat('$NOWS'.replace('Z','+00:00'));r=n.astimezone(z.ZoneInfo('Europe/Rome'));x=r.replace(hour=10,minute=0,second=0,microsecond=0);print(0 if 8<=r.hour<19 else int(((x if x>r else x+t.timedelta(days=1))-r).total_seconds()))")
adv $TO10; ADV0=$ADV
pass(){ curl -s -o /dev/null -X POST "$BASE/api/_test/push-cambi" -H 'content-type: application/json' -d "{\"settle\":${1:-0}}"; }
np(){ grep -c '"payload":"{\\"k\\":\\"programma\\"}"' "$PUSHLOG"; }
K=$(call w1 GET /api/push/vapid)
echo "$K" | py "d['enabled'] and d['uses']['cambi'] and not d['uses']['stai_bene']" | grep -q True \
  && ok "azienda con soli Interventi: notifiche offerte per i cambi (senza modulo Sicurezza)" || no "vapid cambi" "$K"
[ "$(code w1 POST /api/push/subscribe "$(cat "$J/sub.json")")" = 200 ] && ok "iscrizione del telefono senza modulo Sicurezza" || no "subscribe" "-"
pass; N0=$(np)   # arretrato delle sezioni precedenti
call w1 POST /api/my/changes/seen '{"all":true}' >/dev/null; pass; N0=$(np)
for i in 1 2 3 4 5 6 7 8 9 10; do
  call pl POST /api/orders "{\"title\":\"Raffica $i\",\"site_id\":\"$S1\",\"assigned_group\":\"$G1\",\"scheduled_start\":\"$(at 3 08:00)\",\"scheduled_end\":\"$(at 3 09:00)\"}" >/dev/null
done
pass; N1=$(np)
[ $((N1-N0)) = 1 ] && ok "10 interventi nuovi insieme: una sola notifica" || no "raffica" "$((N1-N0))"
grep '"programma' "$PUSHLOG" | tail -1 | py "d['vapid_error'] is None and d.get('error') is None and set(__import__('json').loads(d['payload']).keys())=={'k'}" | grep -q True \
  && ok "contenuto minimo {\"k\":\"programma\"}, cifrato e firmato" || no "payload" "$(tail -1 "$PUSHLOG")"
pass; [ "$(np)" = "$N1" ] && ok "nessun nuovo cambio: nessuna notifica" || no "ripetuta" "$(np)"
call w1 POST /api/my/changes/seen '{"all":true}' >/dev/null
edit $O4 "\"scheduled_start\":\"$(at 1 10:00)\",\"scheduled_end\":\"$(at 1 11:00)\"" >/dev/null
edit $O4 "\"scheduled_start\":\"$(at 1 09:00)\",\"scheduled_end\":\"$(at 1 10:30)\"" >/dev/null
pass; [ "$(np)" = "$N1" ] && ok "spostato e rimesso come prima: nessuna notifica" || no "andata e ritorno push" "$(np)"
call A POST /api/settings/params '{"key":"campo.push_cambi","value":0}' >/dev/null
edit $O4 "\"scheduled_start\":\"$(at 1 10:00)\",\"scheduled_end\":\"$(at 1 11:00)\"" >/dev/null
pass; [ "$(np)" = "$N1" ] && [ "$(has w1 $O4)" = True ] && ok "parametro spento: niente notifica, il cambio si vede nell'app" || no "param" "$(np)"
call A POST /api/settings/params '{"key":"campo.push_cambi","value":1}' >/dev/null
call w1 POST /api/my/changes/seen '{"all":true}' >/dev/null
# ore di silenzio (predefinite 21-7): orologio di prova alle 22:00 di oggi
NOWS=$(curl -s -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d '{"seconds":0}' | py "d['now']")
TO22=$(python -c "import datetime as t,zoneinfo as z;n=t.datetime.fromisoformat('$NOWS'.replace('Z','+00:00'));r=n.astimezone(z.ZoneInfo('Europe/Rome'));x=r.replace(hour=22,minute=0,second=0,microsecond=0);x=x if x>r else x+t.timedelta(days=1);print(int((x-r).total_seconds()))")
adv $TO22
TD=$(call w1 GET /api/my/day | py "d['date']")
O8=$(call pl POST /api/orders "{\"title\":\"Di sera\",\"site_id\":\"$S1\",\"assigned_group\":\"$G1\",\"scheduled_start\":\"$(at 1 09:00)\",\"scheduled_end\":\"$(at 1 10:00)\"}" | py "d['id']")
pass; [ "$(np)" = "$N1" ] && ok "alle 22:00 (silenzio 21-7) la notifica aspetta" || no "silenzio" "$(np)"
call w1 POST /api/my/changes/seen '{"all":true}' >/dev/null
adv 32700   # 7:05 del giorno dopo
pass; [ "$(np)" = "$N1" ] && ok "al mattino: già visto nell'app, nessuna notifica" || no "visto prima" "$(np)"
TD=$(call w1 GET /api/my/day | py "d['date']")
edit $O8 "\"scheduled_start\":\"$(at 0 11:00)\",\"scheduled_end\":\"$(at 0 12:00)\"" >/dev/null
pass; [ "$(np)" = $((N1+1)) ] && ok "alle 7:05 un cambio nuovo: notifica" || no "mattino" "$(np)"
adv $((ADV0-ADV))
N2=$(np)
setmods $TID loneworker
T=$(call w1 POST /api/push/test '{}')
echo "$T" | py "d['delivered']" | grep -q 1 && ok "Interventi spento: la notifica di prova del «Stai bene?» arriva ancora" || no "stai bene" "$T"
sqlq "UPDATE app.work_orders SET scheduled_start=scheduled_start+interval '1 hour', scheduled_end=scheduled_end+interval '1 hour' WHERE id='$O4'"
pass; [ "$(np)" = "$N2" ] && [ "$(sqlv "SELECT push_state FROM app.work_order_changes WHERE work_order_id='$O4' ORDER BY at DESC, id LIMIT 1")" = scartato ] \
  && ok "Interventi spento: cambio scartato, nessuna notifica" || no "scartato" "$(np)"
setmods $TID interventi
[ "$(has w1 $O4)" = False ] && ok "Interventi riacceso: nessun arretrato" || no "arretrato" "$(mych w1 | head -c 300)"

echo "== revisione finale (05/12) =="
call w1 POST /api/my/changes/seen '{"all":true}' >/dev/null; call w2 POST /api/my/changes/seen '{"all":true}' >/dev/null; pass
# R1: chi esce dalla squadra non riceve i cambi fatti dopo (lasciare la squadra non è un cambio di programma)
O9=$(call pl POST /api/orders "{\"title\":\"Dopo l'uscita\",\"site_id\":\"$S1\",\"assigned_group\":\"$G1\",\"scheduled_start\":\"$(at 2 08:00)\",\"scheduled_end\":\"$(at 2 09:00)\"}" | py "d['id']")
call A DELETE "/api/user-groups/$G1/members/$W2" >/dev/null
edit $O9 "\"scheduled_start\":\"$(at 2 14:00)\",\"scheduled_end\":\"$(at 2 15:00)\"" >/dev/null
[ "$(has w2 $O9)" = False ] && ok "uscito dalla squadra: non vede i cambi fatti dopo sull'intervento della squadra" || no "ex membro" "$(mych w2 | head -c 300)"
call A POST "/api/user-groups/$G1/members" "{\"user_id\":\"$W2\"}" >/dev/null
call w1 POST /api/my/changes/seen '{"all":true}' >/dev/null; call w2 POST /api/my/changes/seen '{"all":true}' >/dev/null; pass
# R2: «Ho visto» vale per i cambi mostrati, non per quelli arrivati dopo
edit $O9 "\"scheduled_start\":\"$(at 2 15:00)\",\"scheduled_end\":\"$(at 2 16:00)\"" >/dev/null
ASOF=$(mych w1 | py "d['as_of']")
edit $O9 "\"site_id\":\"$S2\"" >/dev/null
call w1 POST /api/my/changes/seen "{\"all\":true,\"as_of\":\"$ASOF\"}" >/dev/null
[ "$(has w1 $O9)" = True ] && ok "«Ho visto» mentre arriva un cambio nuovo: il nuovo resta da vedere" || no "ho visto bound" "$ASOF $(mych w1 | head -c 300)"
call w1 POST /api/my/changes/seen '{"all":true}' >/dev/null; call w2 POST /api/my/changes/seen '{"all":true}' >/dev/null; pass
# R3: quiete per persona: i cambi di altri non trattengono la notifica di chi è pronto
N3=$(np)
O10=$(call pl POST /api/orders "{\"title\":\"Quiete A\",\"site_id\":\"$S1\",\"assigned_group\":\"$G1\",\"scheduled_start\":\"$(at 4 08:00)\",\"scheduled_end\":\"$(at 4 09:00)\"}" | py "d['id']")
sleep 4
O11=$(call pl POST /api/orders "{\"title\":\"Quiete B\",\"site_id\":\"$S1\",\"assigned_user\":\"$W3\",\"scheduled_start\":\"$(at 4 10:00)\",\"scheduled_end\":\"$(at 4 11:00)\"}" | py "d['id']")
pass 3
[ "$(np)" = $((N3+1)) ] && [ "$(sqlv "SELECT push_state FROM app.work_order_changes WHERE work_order_id='$O10'")" = fatto ] \
  && [ "$(sqlv "SELECT push_state FROM app.work_order_changes WHERE work_order_id='$O11'")" = attesa ] \
  && ok "quiete per persona: Marco notificato, il cambio recente di Luca aspetta" || no "quiete per persona" "$(np) $(sqlv "SELECT string_agg(push_state,',') FROM app.work_order_changes WHERE work_order_id IN ('$O10','$O11')")"
pass
# R4: due passaggi insieme (due core): una sola notifica
call w1 POST /api/my/changes/seen '{"all":true}' >/dev/null; pass; N4=$(np)
call pl POST /api/orders "{\"title\":\"Doppio\",\"site_id\":\"$S1\",\"assigned_group\":\"$G1\",\"scheduled_start\":\"$(at 5 08:00)\",\"scheduled_end\":\"$(at 5 09:00)\"}" >/dev/null
pass & P1=$!; pass & P2=$!; pass & P3=$!; wait $P1 $P2 $P3
[ "$(np)" = $((N4+1)) ] && ok "tre passaggi in parallelo: una sola notifica" || no "doppio invio" "$(($(np)-N4))"
# R5: «Visto alle» e notifiche dei colleghi solo per chi pianifica
[ "$(code w1 GET "/api/orders/$O4/changes")" = 403 ] && [ "$(code pl GET "/api/orders/$O4/changes")" = 200 ] \
  && ok "console: un operaio della squadra non legge «visto» e notifiche dei colleghi" || no "people acl" "$(code w1 GET "/api/orders/$O4/changes")"
# R6: destinatari di un'assegnazione solo nel proprio tenant (anche chiamando la funzione da app_rt)
XR=$(docker exec -e PGPASSWORD=app_rt_pw ywdb psql -h localhost -U app_rt -d youworkforce -tAc "SELECT set_config('app.current_tenant','$TID2',false); SELECT cardinality(app.yw_order_rcpt('$TID',NULL,'$G1'))" | tail -1 | tr -d '[:space:]')
[ "$XR" = 0 ] && ok "funzione dei destinatari: un altro tenant non vede i membri della squadra" || no "yw_order_rcpt cross-tenant" "$XR"
# R7: «La mia giornata» si apre anche se il calcolo dei cambi fallisce
sqlq "REVOKE SELECT ON app.work_order_change_seen FROM app_rt"
DC=$(code w1 GET /api/my/day)
sqlq "GRANT SELECT ON app.work_order_change_seen TO app_rt"
[ "$DC" = 200 ] && ok "«La mia giornata» funziona anche se i cambi non si leggono" || no "my/day degrada" "$DC"
# R8: export GDPR (art. 15) con i cambi visti dalla persona
call A GET "/api/gdpr/export/$W1" | py "len(d['altri_dati']['cambi_visti'])>0" | grep -q True && ok "export GDPR: «cambi visti» della persona" || no "gdpr export" "-"

echo
echo "RISULTATO field-changes: $PASS passati, $FAIL falliti"
[ "$FAIL" = 0 ]
