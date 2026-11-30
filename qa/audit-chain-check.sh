#!/usr/bin/env bash
# AC-06 (decisione PO 30/11/2026): controllo d'integrità del registro attività. Ricalcola TUTTE le
# catene di impronte (una per azienda, più quella della piattaforma) con app.yw_audit_verify, la
# stessa funzione della verifica superadmin (Sistema → Integrità del registro attività).
# Fallisce se una catena ha righe mancanti, impronte diverse, righe cambiate fuori da
# un'anonimizzazione GDPR registrata o righe fuori catena. In run-all gira per ultimo: dopo tutte le
# suite il registro deve essere ancora integro. Uso: bash qa/audit-chain-check.sh
set -uo pipefail
OUT=$(MSYS_NO_PATHCONV=1 docker exec -i ywdb psql -U postgres -d youworkforce -tAc \
  "SELECT count(*) FILTER (WHERE (v->>'ok')::boolean), count(*) FILTER (WHERE NOT (v->>'ok')::boolean),
          coalesce(sum((v->>'rows')::bigint),0), coalesce(sum((v->>'anonymized_rows')::bigint),0)
     FROM app.yw_audit_verify(NULL) v" 2>&1 | tr -d '\r' | head -1)
IFS='|' read -r OK BAD ROWS ANON <<<"$OUT"
case "$OK" in ''|*[!0-9]*) echo "FAIL  verifica non eseguita: $OUT"; exit 1;; esac
if [ "$BAD" = "0" ]; then
  echo "PASS  registro attività integro: $OK catene, $ROWS righe ($ANON anonimizzate per il GDPR)"
  exit 0
fi
echo "FAIL  $BAD catene del registro attività non integre su $((OK+BAD)):"
MSYS_NO_PATHCONV=1 docker exec -i ywdb psql -U postgres -d youworkforce -tAc \
  "SELECT v->>'chain', v->>'problem', v->>'broken_at_seq', v->>'altered_rows' FROM app.yw_audit_verify(NULL) v WHERE NOT (v->>'ok')::boolean LIMIT 20" | tr -d '\r'
exit 1
