#!/usr/bin/env bash
# Runner di TUTTE le suite e2e contro lo stack in esecuzione, raggruppate per
# dipendenza. Usato in locale e in CI (dopo l'avvio dei servizi).
#   MODE=core|all -> tutte le suite: richiedono solo core + Postgres (YouWorkforce è self-contained,
#                    nessun motore esterno da avviare). MODE resta per compatibilità con la CI.
# Uscita != 0 se almeno una suite eseguita fallisce. Ogni suite gira su globex/throwaway, MAI acme.
set -u
BASE=${BASE:-http://localhost:8080}
MODE=${MODE:-all}
PASS=0; FAIL=0; SKIP=0; FAILED_LIST=""

up(){ curl -s -o /dev/null -m 3 -w "%{http_code}" "$1" 2>/dev/null; }
# Orologio di prova (TEST_CLOCK) riportato all'ora reale prima di ogni suite: alcune suite lo spostano
# avanti di ore o giorni e lo spostamento restava per le successive, che vicino a mezzanotte vedevano
# un altro giorno rispetto all'ora reale del database (myday, ui-guards, ai-strumenti in CI il 04/12).
# Ogni suite parte così come se girasse da sola. Con TEST_CLOCK spento il punto risponde 403: nulla da fare.
clock_reset(){
  local now; now=$(curl -s -m 5 -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d '{"seconds":0}' 2>/dev/null     | python -c "import sys,json,datetime as t;print(int(t.datetime.fromisoformat(json.load(sys.stdin)['now'].replace('Z','+00:00')).timestamp()))" 2>/dev/null) || return 0
  [ -n "$now" ] || return 0
  local off=$(( now - $(date -u +%s) ))
  [ "$off" -gt 5 ] || [ "$off" -lt -5 ] || return 0
  curl -s -o /dev/null -m 5 -X POST "$BASE/api/_test/advance" -H 'content-type: application/json' -d "{\"seconds\":$(( -off ))}"
}
run(){ local s=$1
  [ -f "qa/$s" ] || { echo "MISS  $s"; return; }
  clock_reset
  if bash "qa/$s" >/tmp/ra_$s.log 2>&1; then
    # la suite si è dichiarata saltata (ambiente non adatto, es. core senza TEST_CLOCK): non è un PASS
    if grep -q "^SKIP:" /tmp/ra_$s.log; then skip "$s" "$(grep -m1 "^SKIP:" /tmp/ra_$s.log | cut -c7- | tr -d '\r' | cut -c1-80)";
    else echo "PASS  $s"; PASS=$((PASS+1)); fi
  else echo "FAIL  $s   (tail: $(tail -1 /tmp/ra_$s.log | tr -d '\r' | cut -c1-80))"; FAIL=$((FAIL+1)); FAILED_LIST="$FAILED_LIST $s"
    # i primi controlli falliti, per la diagnosi senza il log completo (in CI finiscono nell'annotazione)
    grep -E "^ *(FAIL|ERRORE)|rror" /tmp/ra_$s.log | grep -v "^FAIL  *$s" | head -3 | tr -d '\r' | cut -c1-200 | sed 's/^ */   · /'; fi
}
skip(){ echo "SKIP  $1   ($2)"; SKIP=$((SKIP+1)); }

# ---- liste per tier ----
CORE="console-syntax.sh handler-guards.sh glossary-check.sh i18n-gate.sh state-tones-check.sh ui-drift-check.sh touch-targets-check.sh look-b-check.sh dash-hero-check.sh owner-pool-audit.sh secret-columns-check.sh real-superadmin-check.sh smoke.sh loneworker-e2e.sh checkin-sos-attribution-e2e.sh sos-status-e2e.sh immobility-e2e.sh acl-e2e.sh \
 auth-hardening.sh csrf-hardening.sh ratelimit-hardening.sh session-hardening.sh \
 module-gating-e2e.sh modularity-e2e.sh module-config-e2e.sh config-consumers-e2e.sh \
 geofence-e2e.sh floorplans-e2e.sh uploads-security-e2e.sh alarms-indoor-e2e.sh geofence-alarm-e2e.sh geocode-e2e.sh posfilter-e2e.sh \
 device-attrs-e2e.sh device-onboarding-e2e.sh device-onboarding-kit-e2e.sh sensor-rules-e2e.sh sensor-rule-scope-e2e.sh iot-thresholds-e2e.sh iot-guards-e2e.sh gps-presence-guards-e2e.sh field-guards-e2e.sh planning-guards-e2e.sh access-guards-e2e.sh ai-guards-e2e.sh ai-foundations-e2e.sh ai-centrale-e2e.sh ai-documenti-e2e.sh ai-strumenti-e2e.sh ai-campo-e2e.sh ui-guards-e2e.sh po-safety-e2e.sh console-po-e2e.sh access-compliance-e2e.sh devices-iot-po-e2e.sh field-po-e2e.sh scenario-catalog-e2e.sh users-privacy-e2e.sh cross-tenant-refs-e2e.sh secret-key-e2e.sh presence-checks-e2e.sh feature-gating-e2e.sh delivery-channels-e2e.sh superadmin-mfa-e2e.sh listino-qualifica-e2e.sh work-hours-e2e.sh user-invite-e2e.sh member-sources-e2e.sh catalogs-e2e.sh diary-maintenance-e2e.sh scenario-pipeline-e2e.sh dashboard-caps-e2e.sh escalation-personal-delay-e2e.sh field-local-time-e2e.sh patrol-schedule-suspend-e2e.sh hardening-audit-devices-e2e.sh scenarios-e2e.sh \
 ai-e2e.sh ai-agent-e2e.sh ai-onboard-guard-e2e.sh reports-e2e.sh workforce-e2e.sh interventi-e2e.sh \
 iot-mgmt-e2e.sh mgmt-e2e.sh prompt8-e2e.sh sse-scale.sh \
 field-intervention-e2e.sh field-intervention-slice1-e2e.sh patrols-e2e.sh field-integrity-e2e.sh patrol-missed-e2e.sh orders-filters-e2e.sh field-constraints-e2e.sh integrations-e2e.sh integration-changes-cursor-e2e.sh analytics-e2e.sh weather-e2e.sh metno-e2e.sh planning-e2e.sh pilot-e2e.sh planning-params-e2e.sh platform-security-e2e.sh autentika-login-e2e.sh myday-e2e.sh \
 user-groups-e2e.sh capabilities-e2e.sh custom-roles-e2e.sh iam-guardrails-e2e.sh security-hardening2-e2e.sh capabilities-granular-e2e.sh capabilities-admin-split-e2e.sh gdpr-audit-e2e.sh gdpr-anonymize-full-e2e.sh field-group-e2e.sh field-permissions-e2e.sh timesheet-corrections-e2e.sh state-guards-e2e.sh stale-open-e2e.sh module-autonomy-e2e.sh dashboard-layout-e2e.sh teltonika-e2e.sh teltonika-tls-e2e.sh teltonika-gprs-e2e.sh device-attempts-e2e.sh silence-shift-e2e.sh gh5200-lifesafety-e2e.sh telt-retransmit-e2e.sh gps-native-e2e.sh gps-isolation-e2e.sh gps-service-watchdog-e2e.sh gps-standalone-e2e.sh gps-battery-policy-e2e.sh osmand-ingest-e2e.sh crypto-e2e.sh setup-status-e2e.sh settings-params-e2e.sh alarm-priority-e2e.sh session-duration-e2e.sh patrol-rules-e2e.sh home-tasks-e2e.sh \
 cantieri-e2e.sh cantieri-squadre-e2e.sh cantieri-cronoprogramma-e2e.sh cantieri-costi-e2e.sh cantieri-giornale-fatture-e2e.sh cronoprogramma-deps-e2e.sh \
 clients-e2e.sh listino-e2e.sh dispatch-e2e.sh richieste-e2e.sh field-issues-e2e.sh field-changes-e2e.sh team-presence-e2e.sh contratti-e2e.sh anagrafiche-e2e.sh commessa-allegati-e2e.sh tenant-invite-e2e.sh tenant-lifecycle-e2e.sh tenant-suspension-e2e.sh superadmin-hardening-e2e.sh delivery-status-e2e.sh license-advisory-e2e.sh system-monitoring-e2e.sh \
 vigilanza-e2e.sh vigilanza-piani-e2e.sh vigilanza-autopunch-e2e.sh \
 escalation-decouple-e2e.sh escalation-fallback-e2e.sh escalation-delivery-guards-e2e.sh escalation-isolation-e2e.sh life-safety-guards-e2e.sh miei-allarmi-e2e.sh live-stream-acl-e2e.sh sms-ack-e2e.sh escalation-setactive-e2e.sh escalation-rest-e2e.sh escalation-schedules-e2e.sh \
 escalation-policy-e2e.sh escalation-policy-targets-e2e.sh escalation-profile-e2e.sh escalation-services-e2e.sh escalation-schedule-minors-e2e.sh ywalert-delivery-e2e.sh \
 iot-telemetry-e2e.sh iot-attr-cmd-e2e.sh iot-threshold-e2e.sh iot-normalize-e2e.sh iot-blueprint-e2e.sh iot-mqtt-e2e.sh iot-alerts-e2e.sh iot-monitor-e2e.sh iot-catalog-e2e.sh compliance-seal-e2e.sh ci-yaml-check.sh audit-chain-check.sh"
# NB: motore di escalation YWAlert = NATIVO (nessun connettore esterno). Le suite 'escalation-*' +
# 'ywalert-delivery' coprono la parità; le vecchie suite 'goalert-*' (prodotto esterno) sono rimosse.
[ "$(up "$BASE/health")" = "200" ] || { echo "core down ($BASE) — abort"; exit 2; }

# Sink webhook condiviso per la prova di recapito reale YWAlert (ywalert-delivery-e2e). Se core è
# avviato con YW_ESC_SINK_URL, TUTTE le consegne lo colpiscono: dev'essere raggiungibile o le suite
# di escalation vedrebbero consegne 'failed'. Se non c'è già un receiver, ne avviamo uno effimero.
RECV_PID=""
if [ -n "${YW_ESC_SINK_URL:-}" ] && [ "$(up "${YW_ESC_SINK_URL}")" = "000" ]; then
  export YW_ESC_SINK_LOG="${YW_ESC_SINK_LOG:-/tmp/yw_sink_shared.log}"
  : > "$YW_ESC_SINK_LOG"
  python3 - "$YW_ESC_SINK_LOG" <<'PY' &
import http.server,sys
f=open(sys.argv[1],"ab")
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        n=int(self.headers.get("content-length",0)); b=self.rfile.read(n)
        f.write(b+b"\n"); f.flush()
        self.send_response(200); self.end_headers(); self.wfile.write(b"ok")
    def log_message(self,*a): pass
http.server.HTTPServer(("127.0.0.1",18099),H).serve_forever()
PY
  RECV_PID=$!
  for i in 1 2 3 4 5; do [ "$(up "${YW_ESC_SINK_URL}")" != "000" ] && break; sleep 1; done
  echo "sink receiver avviato (pid $RECV_PID, log $YW_ESC_SINK_LOG)"
fi
trap '[ -n "$RECV_PID" ] && kill "$RECV_PID" 2>/dev/null || true' EXIT

if [ "$MODE" = "core" ] || [ "$MODE" = "all" ]; then
  echo "== CORE =="; for s in $CORE; do run "$s"; done
fi

echo "=============================================="
echo "RUN-ALL [$MODE]: $PASS passed, $FAIL failed, $SKIP skipped"
[ "$FAIL" = "0" ] || echo "FALLITE:$FAILED_LIST"
[ "$FAIL" = "0" ]
