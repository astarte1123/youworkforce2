#!/usr/bin/env bash
# Edge nativo Teltonika — server TCP Codec8/8E. Prova: IMEI sconosciuto rifiutato; IMEI censito
# accettato; pacchetto Codec8 con posizione -> ultima posizione aggiornata; Codec8 Extended ->
# idem; event IO mappato -> allarme/incidente. Decode-edge nativo.
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"; TPORT="${TPORT:-5027}"; SLUG="globex"; ADMIN="admin@globex.loneworker.eu"
PASS=0; FAIL=0
ok(){ echo "PASS  $1"; PASS=$((PASS+1)); }
no(){ echo "FAIL  $1  ($2)"; FAIL=$((FAIL+1)); }
sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -tAc "$1"; }
one(){ sql "$1" | head -1 | tr -d '[:space:]'; }

TID=$(one "SELECT id FROM app.tenants WHERE slug='$SLUG'")
# stato moduli PRIMA (per ripristino: evita di inquinare altre suite, es. modularity assume moduli spenti)
TR_PREV=$(one "SELECT COALESCE((SELECT state FROM app.tenant_modules WHERE tenant_id='$TID' AND module_code='gps'),'non_abilitato')")
LW_PREV=$(one "SELECT COALESCE((SELECT state FROM app.tenant_modules WHERE tenant_id='$TID' AND module_code='loneworker'),'non_abilitato')")
sql "INSERT INTO app.tenant_modules(tenant_id,module_code,state) VALUES('$TID','gps','attivo') ON CONFLICT (tenant_id,module_code) DO UPDATE SET state='attivo'" >/dev/null
sql "INSERT INTO app.tenant_modules(tenant_id,module_code,state) VALUES('$TID','loneworker','attivo') ON CONFLICT (tenant_id,module_code) DO UPDATE SET state='attivo'" >/dev/null
R=$RANDOM; IMEI=$(python -c "import random;print('356'+str(random.randint(10**11,10**12-1)))")  # 15 cifre uniche: niente collisioni su acme ri-usato
# device con source=gps (decode-edge) e external_id=IMEI
DID=$(one "INSERT INTO app.devices(tenant_id,external_id,label,source) VALUES('$TID','$IMEI','GH5200 $R','gps') RETURNING id")
# event IO 1 => sos via mappa di DEFAULT built-in (nessuna config necessaria)
export TPORT IMEI

# 1) IMEI sconosciuto -> reject (0x00)
UNK=$(python - <<'PY'
import socket,struct,os
imei=b"999999999999999"
s=socket.create_connection(("127.0.0.1",int(os.environ["TPORT"])),timeout=5)
s.sendall(struct.pack(">H",len(imei))+imei)
r=s.recv(1); print(r.hex() if r else "none"); s.close()
PY
)
[ "$UNK" = "00" ] && ok "IMEI sconosciuto rifiutato (0x00)" || no "reject ko" "$UNK"

# 2) IMEI censito -> accept (0x01) + pacchetto Codec8 posizione -> ack 1
ACKPOS=$(python - <<'PY'
def crc16(d):
 c=0
 for b in d:
  c^=b
  for _ in range(8): c=(c>>1)^0xA001 if c&1 else c>>1
 return c
import socket,struct,os,time
imei=os.environ["IMEI"].encode()
s=socket.create_connection(("127.0.0.1",int(os.environ["TPORT"])),timeout=5)
s.sendall(struct.pack(">H",len(imei))+imei)
a=s.recv(1)
assert a==b"\x01", "not accepted: %r"%a
# un record Codec8: lat 45.4642 lon 9.1900, event IO 0 (no alarm)
ts=int(time.time()*1000)
lon=int(9.1900*1e7); lat=int(45.4642*1e7)
rec=struct.pack(">Q",ts)+b"\x00"            # timestamp + priority
rec+=struct.pack(">ii",lon,lat)             # lon,lat (signed)
rec+=struct.pack(">HHBH",100,90,8,0)        # altitude,angle,sat,speed
rec+=b"\x00"                                 # event io id = 0
rec+=b"\x00"                                 # total io
rec+=b"\x00\x00\x00\x00"                     # N1,N2,N4,N8 = 0
data=b"\x08"+b"\x01"+rec+b"\x01"            # codec8, count1, rec, count1
pkt=b"\x00\x00\x00\x00"+struct.pack(">I",len(data))+data+struct.pack(">I",crc16(data))
s.sendall(pkt)
ack=s.recv(4); print(struct.unpack(">I",ack)[0] if len(ack)==4 else -1); s.close()
PY
)
[ "$ACKPOS" = "1" ] && ok "IMEI censito accettato + ack 1 record (Codec8)" || no "codec8 ack ko" "$ACKPOS"
sleep 1
# ultima posizione aggiornata sul device
LP=$(one "SELECT round(lat::numeric,3)||','||round(lon::numeric,3) FROM app.device_positions WHERE device_id='$DID' ORDER BY received_at DESC LIMIT 1" 2>/dev/null)
[ -z "$LP" ] && LP=$(one "SELECT round(last_lat::numeric,3)||','||round(last_lon::numeric,3) FROM app.devices WHERE id='$DID'" 2>/dev/null)
echo "$LP" | grep -q "45.464" && ok "posizione ingerita (last pos ~45.464,9.190)" || no "pos ko" "$LP"

# 2b) record con IO (telemetria): movement(240)=1 [1B], temp1(72)=235 [2B] -> attributes
ACKIO=$(python - <<'PY'
def crc16(d):
 c=0
 for b in d:
  c^=b
  for _ in range(8): c=(c>>1)^0xA001 if c&1 else c>>1
 return c
import socket,struct,os,time
imei=os.environ["IMEI"].encode()
s=socket.create_connection(("127.0.0.1",int(os.environ["TPORT"])),timeout=5)
s.sendall(struct.pack(">H",len(imei))+imei); assert s.recv(1)==b"\x01"
ts=int(time.time()*1000); lon=int(9.1900*1e7); lat=int(45.4647*1e7)  # ~55m dalla pos prec: supera min_move, sotto max_jump
rec=struct.pack(">Q",ts)+b"\x00"+struct.pack(">ii",lon,lat)+struct.pack(">HHBH",0,0,8,0)
rec+=b"\x00"          # event io id 0
rec+=b"\x02"          # total io = 2
rec+=b"\x01"+bytes([240,1])          # N1=1: id240=1 (movement)
rec+=b"\x01"+struct.pack(">B",72)+struct.pack(">H",235)  # N2=1: id72=235 (temp1)
rec+=b"\x00\x00"      # N4=0,N8=0
data=b"\x08"+b"\x01"+rec+b"\x01"
pkt=b"\x00\x00\x00\x00"+struct.pack(">I",len(data))+data+struct.pack(">I",crc16(data))
s.sendall(pkt); ack=s.recv(4); print(struct.unpack(">I",ack)[0] if len(ack)==4 else -1); s.close()
PY
)
[ "$ACKIO" = "1" ] && ok "record con IO ack" || no "io ack ko" "$ACKIO"
sleep 1
ATTR=$(one "SELECT attributes->'io'->>'240' || '|' || COALESCE(attributes->>'movement','') || '|' || (attributes->'io'->>'72') FROM app.device_positions WHERE device_id='$DID' ORDER BY received_at DESC LIMIT 1")
echo "$ATTR" | grep -q "^1|1|235$" && ok "IO decodificati in attributes (movement=1, temp1=235, raw io)" || no "io attr ko" "$ATTR"

# 3) Codec8 Extended con event IO 1 -> allarme -> incidente
ACKE=$(python - <<'PY'
def crc16(d):
 c=0
 for b in d:
  c^=b
  for _ in range(8): c=(c>>1)^0xA001 if c&1 else c>>1
 return c
import socket,struct,os,time
imei=os.environ["IMEI"].encode()
s=socket.create_connection(("127.0.0.1",int(os.environ["TPORT"])),timeout=5)
s.sendall(struct.pack(">H",len(imei))+imei); assert s.recv(1)==b"\x01"
ts=int(time.time()*1000); lon=int(9.19*1e7); lat=int(45.47*1e7)
rec=struct.pack(">Q",ts)+b"\x01"
rec+=struct.pack(">ii",lon,lat)+struct.pack(">HHBH",0,0,7,0)
rec+=struct.pack(">H",1)      # event io id = 1 (ext = 2 byte)
rec+=struct.pack(">H",0)      # total io = 0
rec+=struct.pack(">H",0)*4    # N1..N8 = 0 (2-byte each in ext)
rec+=struct.pack(">H",0)      # NX = 0
data=b"\x8e"+b"\x01"+rec+b"\x01"
pkt=b"\x00\x00\x00\x00"+struct.pack(">I",len(data))+data+struct.pack(">I",crc16(data))
s.sendall(pkt); ack=s.recv(4); print(struct.unpack(">I",ack)[0] if len(ack)==4 else -1); s.close()
PY
)
[ "$ACKE" = "1" ] && ok "Codec8 Extended ack 1 record" || no "codec8e ack ko" "$ACKE"
sleep 1
INC=$(one "SELECT count(*) FROM app.incidents WHERE tenant_id='$TID' AND correlation LIKE 'telt-%'")
[ "${INC:-0}" -ge 1 ] && ok "event IO mappato -> incidente (sos)" || no "alarm ko" "inc=$INC"

# 4) GP-15 (audit 30/11): pacchetto con CRC sbagliato -> ACK 0 (il badge ritrasmette), niente salvato
# 5) GP-05: record a priorità «panico» (2) senza IO di allarme -> SOS (su un secondo badge)
IMEI2=$(python -c "import random;print('357'+str(random.randint(10**11,10**12-1)))")
DID2=$(one "INSERT INTO app.devices(tenant_id,external_id,label,source) VALUES('$TID','$IMEI2','FMB panico $R','gps') RETURNING id")
NPOS=$(one "SELECT count(*) FROM app.device_positions WHERE device_id='$DID'")
OUT=$(IMEI2=$IMEI2 python - <<'PY'
def crc16(d):
 c=0
 for b in d:
  c^=b
  for _ in range(8): c=(c>>1)^0xA001 if c&1 else c>>1
 return c
import socket,struct,os,time
def rec8(prio):
  ts=int(time.time()*1000); r=struct.pack(">Q",ts)+bytes([prio])+struct.pack(">ii",int(9.2*1e7),int(45.5*1e7))+struct.pack(">HHBH",0,0,8,0)
  return r+b"\x00"+b"\x00"+b"\x00\x00\x00\x00"   # event io 0, total 0, N1..N8 = 0
def send(imei,data,good=True):
  s=socket.create_connection(("127.0.0.1",int(os.environ["TPORT"])),timeout=5)
  s.sendall(struct.pack(">H",len(imei))+imei); assert s.recv(1)==b"\x01"
  crc=crc16(data) if good else (crc16(data)^0x1234)
  s.sendall(b"\x00"*4+struct.pack(">I",len(data))+data+struct.pack(">I",crc)); a=s.recv(4); s.close()
  return struct.unpack(">I",a)[0] if len(a)==4 else -1
bad=send(os.environ["IMEI"].encode(), b"\x08\x01"+rec8(0)+b"\x01", good=False)
pan=send(os.environ["IMEI2"].encode(), b"\x08\x01"+rec8(2)+b"\x01")
print(bad,pan)
PY
)
sleep 1
[ "${OUT% *}" = "0" ] && ok "GP-15 CRC sbagliato: ACK 0, il badge ritrasmette" || no "crc" "$OUT"
[ "$(one "SELECT count(*) FROM app.device_positions WHERE device_id='$DID'")" = "$NPOS" ] && ok "GP-15 pacchetto corrotto non salvato" || no "crc salvato" "-"
[ "${OUT#* }" = "1" ] && [ "$(one "SELECT count(*) FROM app.incidents i JOIN app.events e ON e.id=i.event_id WHERE e.device_id='$DID2' AND i.etype='sos'")" -ge 1 ] \
  && ok "GP-05 priorità panico senza IO di allarme -> SOS" || no "panico" "$OUT"
sql "DELETE FROM app.incidents WHERE event_id IN (SELECT id FROM app.events WHERE device_id='$DID2')" >/dev/null 2>&1
sql "DELETE FROM app.devices WHERE id='$DID2'" >/dev/null 2>&1

# teardown + rigore: il device deve essere eliminabile COMPLETAMENTE anche con
# eventi/incidenti collegati (0109: events.device_id ON DELETE SET NULL; le altre
# dipendenti sono CASCADE). Nessun dispositivo "fantasma" non rimovibile.
sql "DELETE FROM app.incidents WHERE tenant_id='$TID' AND correlation LIKE 'telt-%'" >/dev/null 2>&1 || true
DELRC=$(sql "DELETE FROM app.devices WHERE id='$DID'; SELECT count(*) FROM app.devices WHERE id='$DID'")
[ "$(echo "$DELRC" | tr -d '\r' | tail -1)" = "0" ] && ok "device eliminabile del tutto (no fantasma)" || no "device non eliminato" "$DELRC"
# ripristino stato moduli
sql "UPDATE app.tenant_modules SET state='$TR_PREV' WHERE tenant_id='$TID' AND module_code='gps'" >/dev/null
sql "UPDATE app.tenant_modules SET state='$LW_PREV' WHERE tenant_id='$TID' AND module_code='loneworker'" >/dev/null
echo "== $PASS passed, $FAIL failed =="
[ "$FAIL" = 0 ]
