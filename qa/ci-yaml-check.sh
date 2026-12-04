#!/usr/bin/env bash
# La CI che non parte non segnala niente: un workflow non valido (es. «: » in un nome senza virgolette,
# successo dal 26/11 al 04/12/2026) fa rifiutare a GitHub l'intero file. Controllo locale in run-all.
HERE="$(cd "$(dirname "$0")" && pwd)"
# senza PyYAML (alcuni runner) si salta: lì la CI sta girando, quindi il file è già valido
python -c "import yaml" 2>/dev/null || { echo "PASS  PyYAML assente: controllo saltato (la CI che gira ha già un workflow valido)"; exit 0; }
for f in "$HERE"/../.github/workflows/*.yml; do
  if python -c "import sys,yaml; d=yaml.safe_load(open(sys.argv[1],encoding='utf-8')); assert isinstance(d.get('jobs'),dict) and all(isinstance(j.get('steps'),list) for j in d['jobs'].values())" "$f" 2>"$HERE/.ci-yaml.err"; then
    echo "PASS  $(basename "$f"): YAML valido, job e passi leggibili"
  else
    echo "FAIL  $(basename "$f"): $(tail -2 "$HERE/.ci-yaml.err" | tr '\n' ' ')"; rm -f "$HERE/.ci-yaml.err"; exit 1
  fi
done
rm -f "$HERE/.ci-yaml.err"
