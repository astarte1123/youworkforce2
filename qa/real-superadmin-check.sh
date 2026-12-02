#!/usr/bin/env bash
# Bug 02/12/2026: le suite entravano con l'account superadmin VERO dello sviluppo; quando il suo titolare
# ha attivato la verifica in due passaggi i test si sono rotti e la sua MFA è stata azzerata da un'altra
# sessione. Controllo statico (non serve il core): nessun file in qa/ usa l'account vero.
#  1) l'email dell'account vero non compare in qa/ (né per entrare, né per azzerarne l'MFA, né per
#     modificarlo con l'API o con SQL), salvo i commenti di qa/lib/sa.sh che spiegano il perché;
#  2) il superadmin dei test (qa/lib/sa.sh) non è l'account vero;
#  3) ogni UPDATE/DELETE su app.superadmins in qa/ ha un WHERE (mai su tutti gli account, vero compreso).
# I documenti (docs/) e il seed di sviluppo del core (core/src/main.rs) possono nominare l'account vero.
cd "$(dirname "$0")/.." || exit 1
REAL="admin@""loneworker.eu"; REAL_RE="admin@""loneworker[.]eu"   # spezzate: questo file non conta come uso
bad=0
while IFS= read -r hit; do
  f=${hit%%:*}; rest=${hit#*:}; line=${rest#*:}
  if [ "$f" = "qa/lib/sa.sh" ] && [[ "$line" =~ ^[[:space:]]*# ]]; then continue; fi
  echo "FAIL  account superadmin vero in un test: $(echo "$hit" | cut -c1-200)"; bad=1
done < <(grep -rniE --exclude=real-superadmin-check.sh "$REAL_RE" qa)   # (-iF insieme non va nel grep di Git per Windows)
# 2) il superadmin dei test
DEF=$(grep -E '^SA_EMAIL=' qa/lib/sa.sh | head -1)
[ -n "$DEF" ] || { echo "FAIL  qa/lib/sa.sh non definisce SA_EMAIL"; bad=1; }
case "$DEF" in *"$REAL"*) echo "FAIL  qa/lib/sa.sh usa l'account vero"; bad=1;; esac
# 3) modifiche agli account superadmin sempre limitate da un WHERE
while IFS= read -r hit; do
  stmt=$(echo "$hit" | grep -oiE "(UPDATE app\.superadmins|DELETE FROM app\.superadmins)[^;\"']*" | grep -viE 'WHERE')
  [ -n "$stmt" ] && { echo "FAIL  modifica di TUTTI i superadmin (vero compreso) senza WHERE: $(echo "$hit" | cut -c1-200)"; bad=1; }
done < <(grep -rniE --exclude=real-superadmin-check.sh "(UPDATE|DELETE FROM) app\.superadmins" qa)
N=$(grep -rlF 'lib/sa.sh' qa --include=*.sh | grep -vc '^qa/lib/')
[ $bad = 0 ] && echo "PASS  nessun test usa il superadmin vero ($N suite entrano con quello dei test, qa/lib/sa.sh)" || exit 1
