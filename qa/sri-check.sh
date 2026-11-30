#!/usr/bin/env bash
# AC-10 (audit 30/11/2026): ogni <script>/<link> caricato da un CDN nelle pagine della console e
# dell'app deve avere integrity= (SRI) e crossorigin. Esce 1 se ne manca anche uno solo.
cd "$(dirname "$0")/.." || exit 1
bad=0
for f in console/static/*.html console/static/worker/*.html; do
  while IFS= read -r line; do
    case "$line" in *integrity=\"sha384-*crossorigin=*) ;; *) echo "SENZA SRI: $f: $line"; bad=1;; esac
  done < <(grep -oE '<(script|link)[^>]+(src|href)="https://[^"]+"[^>]*>' "$f" | grep -E 'cdnjs|jsdelivr|unpkg')
done
[ $bad = 0 ] && echo "PASS  SRI: tutte le librerie da CDN hanno integrity e crossorigin" || exit 1
