# Bug 02/12/2026: superadmin dei test automatici. Le suite NON entrano mai con l'account superadmin vero
# dello sviluppo (admin@loneworker.eu): quando il suo titolare ha attivato la verifica in due passaggi i
# test si sono rotti e la sua MFA è stata azzerata. Si usa l'account di QA, creato dal core SOLO con
# YW_SEED_DEMO=1 (core/src/main.rs, qa_superadmin_bootstrap) e riportato a ogni avvio a uno stato noto:
# attivo, password di sviluppo, senza MFA (dalla macchina stessa in sviluppo basta la password).
#   . "$(dirname "$0")/lib/sa.sh"
#   curl ... -X POST "$BASE/api/superadmin/login" -H 'content-type: application/json' -d "$SA_LOGIN_JSON"
# Controllo statico: qa/real-superadmin-check.sh (nessuna suite usa l'account vero).
SA_EMAIL="${SA_EMAIL:-qa-superadmin@loneworker.local}"
SA_PASS="${SA_PASS:-qa-superadmin-dev}"
SA_LOGIN_JSON="{\"email\":\"$SA_EMAIL\",\"password\":\"$SA_PASS\"}"
