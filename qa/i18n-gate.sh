#!/usr/bin/env bash
# UI-16 (audit 30/11/2026): inglese completo. Estrae i testi italiani delle pagine e del core
# (strings.json, non versionato) e fallisce se una FRASE vera non ha traduzione in en.json.
# I frammenti noti (pezzi di frase, dati di prova, log) sono in console/tools/i18n/missing-ok.txt. Statico.
cd "$(dirname "$0")/.." && python -I -X utf8 console/tools/i18n/extract.py >/dev/null && python -I -X utf8 console/tools/i18n/build.py --gate
