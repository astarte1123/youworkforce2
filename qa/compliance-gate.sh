#!/usr/bin/env bash
# COLLAUDO della versione per il sigillo «Privacy e sicurezza verificate» (03/12/2026).
# Esegue le prove di privacy e sicurezza richieste dal core (GET /api/superadmin/version → required_suites)
# contro il core in esecuzione e scrive compliance-gate.json con il commit PROVATO. Il controllo
# «Prove di privacy e sicurezza della versione superate» è verde solo se il file è della stessa
# versione installata e ogni prova ha zero fallimenti. Si esegue in CI (job core) o sull'ambiente di
# collaudo con lo stesso eseguibile che va in produzione; il file va accanto all'eseguibile
# (o nel percorso di YW_COMPLIANCE_GATE).
#   bash qa/compliance-gate.sh [file di uscita]   (predefinito: il percorso indicato dal core)
set -uo pipefail
BASE="${BASE:-http://localhost:8080}"
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/lib/sa.sh"
cd "$HERE/.." || exit 1
J=$(mktemp -d); trap 'rm -rf "$J"' EXIT
curl -s -o /dev/null -c "$J/sa" -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
V=$(curl -s -b "$J/sa" "$BASE/api/superadmin/version")
COMMIT=$(echo "$V" | python -c "import sys,json;print(json.load(sys.stdin).get('commit',''))" 2>/dev/null)
SUITES=$(echo "$V" | python -c "import sys,json;print(' '.join(json.load(sys.stdin).get('required_suites',[])))" 2>/dev/null)
OUT="${1:-$(echo "$V" | python -c "import sys,json;print(json.load(sys.stdin).get('gate_path',''))" 2>/dev/null)}"
if ! echo "$COMMIT" | grep -Eq '^[0-9a-f]{40}(-dirty)?$' || [ -z "$SUITES" ] || [ -z "$OUT" ]; then
  echo "collaudo: versione del core non leggibile ($V)"; exit 2; fi
case "$COMMIT" in *-dirty) echo "ATTENZIONE: core compilato con modifiche non registrate in git: le prove girano, ma il controllo del sigillo resterà rosso (versione non collaudabile)";; esac
echo "collaudo della versione $COMMIT"
: > "$J/rows"; TOT_FAIL=0
for s in $SUITES; do
  out=$(bash "qa/$s.sh" 2>&1); rc=$?
  # conteggi: «N passed, M failed», «RISULTATO: N PASS, M FAIL», oppure righe PASS/FAIL; l'uscita decide
  p=$(echo "$out" | grep -oiE '[0-9]+ (passed|pass)\b' | tail -1 | grep -oE '[0-9]+'); f=$(echo "$out" | grep -oiE '[0-9]+ (failed|fail)\b' | tail -1 | grep -oE '[0-9]+')
  [ -z "$p" ] && p=$(echo "$out" | grep -cE '^(PASS|OK|ok)\b'); [ -z "$f" ] && f=0
  if [ $rc -ne 0 ] && [ "$f" = "0" ]; then f=1; fi
  [ "$p" = "0" ] && [ $rc -eq 0 ] && p=1
  [ "$f" != "0" ] && TOT_FAIL=$((TOT_FAIL+1)) && echo "$out" | grep -E 'FAIL' | head -5 | sed "s/^/  [$s] /"
  printf '%s %s %s\n' "$s" "$p" "$f" >> "$J/rows"
  printf '%-32s %s passate, %s fallite\n' "$s" "$p" "$f"
done
python - "$OUT" "$COMMIT" "$J/rows" <<'PY'
import json,sys,datetime
out,commit,rows=sys.argv[1],sys.argv[2],sys.argv[3]
suites=[{"name":n,"passed":int(p),"failed":int(f)} for n,p,f in (l.split() for l in open(rows) if l.strip())]
json.dump({"commit":commit,"at":datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
  "passed":all(s["failed"]==0 for s in suites),"suites":suites},open(out,"w"),indent=1)
PY
echo "scritto $OUT"
[ "$TOT_FAIL" = "0" ] && echo "collaudo superato" || { echo "collaudo NON superato: $TOT_FAIL prove con fallimenti"; exit 1; }
