#!/usr/bin/env bash
# SG-1 (decisione PO 04/12/2026): ricevitore Teltonika anche CIFRATO (TLS) e porta in chiaro spegnibile
# dal superadmin (parametro «teltonika.chiaro_attivo»).
#  - porta cifrata (YW_TELTONIKA_TLS_PORT, 5028): IMEI sconosciuto rifiutato, IMEI censito accettato,
#    Codec8 con ACK e posizione salvata, SOS -> allarme; un client senza TLS non viene accettato
#  - porta in chiaro spenta: un badge già collegato in chiaro viene scollegato, i nuovi collegamenti in
#    chiaro sono rifiutati, la porta cifrata continua; il sigillo non segnala più Teltonika in chiaro
#  - porta in chiaro riaccesa: torna ad accettare; ogni cambio nel registro della piattaforma
# Richiede il core con un certificato (YW_TELTONIKA_TLS_CERT/KEY o quello MQTT): senza, SKIP.
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"; TPORT="${TPORT:-5027}"; TLSPORT="${TLSPORT:-5028}"; SLUG=globex
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib/sa.sh"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  (${2:-})"; FAIL=$((FAIL+1)); }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1"; }
one(){ sql "$1" | head -1 | tr -d '[:space:]'; }
export TPORT TLSPORT

up(){ python - "$1" <<'PY'
import socket,sys
try: socket.create_connection(("127.0.0.1",int(sys.argv[1])),timeout=3).close(); print("up")
except Exception: print("down")
PY
}
[ "$(up "$TLSPORT")" = "up" ] || { echo "SKIP: porta cifrata Teltonika $TLSPORT non attiva (core senza certificato)"; exit 0; }

J=$(mktemp -d)
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
SC=$(awk '$6=="yw_csrf"{print $7}' "$J/sa" | tail -1)
SA(){ curl -s -b "$J/sa" -H "x-csrf-token: $SC" -H 'content-type: application/json' -X "$1" "$BASE$2" ${3:+-d "$3"}; }
TID=$(one "SELECT id FROM app.tenants WHERE slug='$SLUG'")
prev(){ one "SELECT COALESCE((SELECT state FROM app.tenant_modules WHERE tenant_id='$TID' AND module_code='$1'),'non_abilitato')"; }
setm(){ sql "INSERT INTO app.tenant_modules(tenant_id,module_code,state) VALUES('$TID','$1','$2') ON CONFLICT (tenant_id,module_code) DO UPDATE SET state='$2'" >/dev/null; }
P_GPS=$(prev gps); P_LW=$(prev loneworker); setm gps attivo; setm loneworker attivo
P_PLAIN=$(one "SELECT value::text FROM app.platform_settings WHERE key='teltonika.chiaro_attivo'")
IMEI=$(python -c "import random;print('357'+str(random.randint(10**11,10**12-1)))"); export IMEI
DID=$(one "INSERT INTO app.devices(tenant_id,external_id,label,source) VALUES('$TID','$IMEI','TLS e2e','gps') RETURNING id")
cleanup(){
  if [ -n "$P_PLAIN" ]; then SA POST /api/superadmin/params "{\"key\":\"teltonika.chiaro_attivo\",\"value\":$P_PLAIN}" >/dev/null
  else SA POST /api/superadmin/params '{"key":"teltonika.chiaro_attivo","value":null}' >/dev/null; fi
  sql "DELETE FROM app.incidents WHERE event_id IN (SELECT id FROM app.events WHERE device_id='$DID')" >/dev/null 2>&1
  sql "DELETE FROM app.devices WHERE id='$DID'" >/dev/null 2>&1
  setm gps "$P_GPS"; setm loneworker "$P_LW"; rm -rf "$J"; }
trap cleanup EXIT INT TERM

# client Teltonika: tls=1 per la porta cifrata. Stampa l'esito di ogni passo.
tclient(){ python - "$@" <<'PY'
import socket,ssl,struct,os,sys,time
def crc16(d):
  c=0
  for b in d:
    c^=b
    for _ in range(8): c=(c>>1)^0xA001 if c&1 else c>>1
  return c
mode,port,imei=sys.argv[1],int(sys.argv[2]),sys.argv[3].encode()
event=int(sys.argv[4]) if len(sys.argv)>4 else 0
try:
  s=socket.create_connection(("127.0.0.1",port),timeout=5)
  if mode=="tls":
    ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT); ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE
    s=ctx.wrap_socket(s,server_hostname="localhost"); print("tls:"+s.version())
  s.sendall(struct.pack(">H",len(imei))+imei)
  a=s.recv(1)
  print("hs:"+(a.hex() if a else "none"))
  if a!=b"\x01": sys.exit(0)
  ts=int(time.time()*1000)
  rec=struct.pack(">Q",ts)+b"\x00"+struct.pack(">ii",int(9.2*1e7),int(45.47*1e7))+struct.pack(">HHBH",100,90,8,0)
  if event: rec+=bytes([event])+b"\x01"+b"\x01"+bytes([event,1])+b"\x00\x00\x00"
  else: rec+=b"\x00\x00"+b"\x00\x00\x00\x00"
  data=b"\x08\x01"+rec+b"\x01"
  s.sendall(b"\x00\x00\x00\x00"+struct.pack(">I",len(data))+data+struct.pack(">I",crc16(data)))
  ack=s.recv(4); print("ack:"+(str(struct.unpack(">I",ack)[0]) if len(ack)==4 else "none"))
  if mode.endswith("hold"):
    # resta collegato: dice se il server chiude entro 20 s
    s.settimeout(20)
    try: r=s.recv(1); print("closed" if r==b"" else "data")
    except socket.timeout: print("open")
  s.close()
except ssl.SSLError as e: print("sslerr")
except ConnectionRefusedError: print("refused")
except Exception as e: print("err:"+type(e).__name__)
PY
}

echo "== Porta cifrata (TLS) =="
O=$(tclient tls "$TLSPORT" 999999999999998 | tr '\n' ' ')
echo "$O" | grep -q "tls:TLS" && echo "$O" | grep -q "hs:00" && ok "TLS: collegamento cifrato ($(echo "$O" | grep -o 'TLSv[0-9.]*')), IMEI sconosciuto rifiutato" || no "tls sconosciuto" "$O"
O=$(tclient tls "$TLSPORT" "$IMEI" | tr '\n' ' ')
echo "$O" | grep -q "hs:01" && echo "$O" | grep -q "ack:1" && ok "TLS: IMEI censito accettato, record Codec8 con ACK 1" || no "tls accettato" "$O"
sleep 1
LP=$(one "SELECT round(last_lat::numeric,2)||','||round(last_lon::numeric,2) FROM app.devices WHERE id='$DID'")
[ "$LP" = "45.47,9.20" ] && ok "TLS: posizione salvata ($LP)" || no "tls posizione" "$LP"
O=$(tclient tls "$TLSPORT" "$IMEI" 1 | tr '\n' ' ')
sleep 1
NI=$(one "SELECT count(*) FROM app.incidents i JOIN app.events e ON e.id=i.event_id WHERE e.device_id='$DID'")
echo "$O" | grep -q "ack:1" && [ "${NI:-0}" -ge 1 ] && ok "TLS: SOS (IO 1) -> allarme aperto" || no "tls sos" "$O inc=$NI"
O=$(tclient plain "$TLSPORT" "$IMEI" | tr '\n' ' ')
echo "$O" | grep -q "hs:01" && no "client senza TLS sulla porta cifrata" "$O" || ok "client senza cifratura sulla porta cifrata: non accettato"

echo "== Porta in chiaro spenta dal superadmin =="
tclient plainhold "$TPORT" "$IMEI" > "$J/hold.out" 2>&1 &
HOLD=$!; sleep 2
SA POST /api/superadmin/params '{"key":"teltonika.chiaro_attivo","value":0}' >/dev/null
wait $HOLD; O=$(tr '\n' ' ' < "$J/hold.out")
echo "$O" | grep -q "hs:01" && echo "$O" | grep -q "closed" && ok "badge collegato in chiaro: scollegato quando la porta viene spenta" || no "scollegamento" "$O"
sleep 1
O=$(tclient plain "$TPORT" "$IMEI" | tr '\n' ' ')
echo "$O" | grep -Eq "refused|hs:none|err:" && ok "porta in chiaro spenta: nuovi collegamenti rifiutati" || no "chiaro rifiutato" "$O"
O=$(tclient tls "$TLSPORT" "$IMEI" | tr '\n' ' ')
echo "$O" | grep -q "ack:1" && ok "porta cifrata: continua a ricevere" || no "tls dopo" "$O"
S=$(SA GET /api/superadmin/seal)
echo "$S" | python -c "import sys,json;d=json.load(sys.stdin);c=[x for x in d['checks'] if x['key']=='canali'][0];print('Teltonika' not in c['detail'])" | grep -q True \
  && ok "sigillo: «Nessun canale in chiaro» non segnala più Teltonika" || no "sigillo canali" "$(echo "$S" | head -c 300)"
[ "$(one "SELECT detail->>'value' FROM app.audit_log WHERE tenant_id IS NULL AND action='platform_setting_set' AND detail->>'key'='teltonika.chiaro_attivo' ORDER BY at DESC LIMIT 1")" = "0" ] \
  && ok "spegnimento nel registro della piattaforma" || no "audit" "-"

echo "== Porta in chiaro riaccesa =="
SA POST /api/superadmin/params '{"key":"teltonika.chiaro_attivo","value":1}' >/dev/null
for i in 1 2 3 4 5 6 7 8; do [ "$(up "$TPORT")" = "up" ] && break; sleep 1; done
O=$(tclient plain "$TPORT" "$IMEI" | tr '\n' ' ')
echo "$O" | grep -q "ack:1" && ok "riaccesa: il badge in chiaro torna a collegarsi" || no "chiaro riacceso" "$O"
S=$(SA GET /api/superadmin/seal)
echo "$S" | python -c "import sys,json;d=json.load(sys.stdin);c=[x for x in d['checks'] if x['key']=='canali'][0];print('Teltonika' in c['detail'] and not c['ok'])" | grep -q True \
  && ok "sigillo: Teltonika in chiaro di nuovo segnalato" || no "sigillo canali rosso" "-"

echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" = 0 ]
