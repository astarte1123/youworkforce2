#!/usr/bin/env bash
# AC-10 + UI-06 (audit 30/11/2026, decisione PO A): le pagine della console, del superadmin e
# dell'app caricano le librerie SOLO dal server YouWorkforce (/vendor), mai da un CDN, e ogni
# libreria ha integrity= (SRI) che corrisponde al file servito. Nessun servizio di mappe o di
# indirizzi né navigatore (es. Google Maps) cablato nel codice (si impostano in Parametri della
# piattaforma). Esce 1 al primo difetto.
cd "$(dirname "$0")/.." || exit 1
bad=0
pages=(console/static/*.html console/static/worker/*.html)
for f in "${pages[@]}"; do
  # 1) nessuno <script>/<link> verso un altro server
  while IFS= read -r line; do echo "LIBRERIA ESTERNA: $f: $line"; bad=1
  done < <(grep -oE '<(script|link)[^>]+(src|href)="(https?:)?//[^"]+"[^>]*>' "$f")
  # 2) ogni libreria in /vendor ha integrity uguale all'hash del file
  while IFS= read -r tag; do
    path=$(sed -E 's/.*(src|href)="([^"]+)".*/\2/' <<<"$tag")
    want=$(grep -oE 'integrity="sha384-[^"]+"' <<<"$tag" | sed -E 's/integrity="sha384-(.*)"/\1/')
    file="console/static${path}"
    if [ -z "$want" ]; then echo "SENZA SRI: $f: $path"; bad=1; continue; fi
    if [ ! -f "$file" ]; then echo "FILE MANCANTE: $f: $path"; bad=1; continue; fi
    got=$(openssl dgst -sha384 -binary "$file" | openssl base64 -A)
    [ "$got" = "$want" ] || { echo "HASH DIVERSO: $path (pagina $want, file $got)"; bad=1; }
  done < <(grep -oE '<(script|link)[^>]+(src|href)="/vendor/[^"]+"[^>]*>' "$f")
done
# 3) nessun CDN né servizio di mappe/indirizzi cablato nel codice (worker pdf.js compreso)
hits=$(grep -nE 'cdnjs\.cloudflare\.com|cdn\.jsdelivr\.net|unpkg\.com|tile\.openstreetmap\.org|nominatim\.openstreetmap\.org|google\.[a-z.]+/maps|maps\.google\.|maps\.apple\.com' \
  console/static/*.html console/static/*.js console/static/worker/*.html console/static/worker/*.js 2>/dev/null \
  | grep -vE '^console/static/i18n(-en)?\.js:')
[ -n "$hits" ] && { echo "SERVIZIO ESTERNO CABLATO:"; echo "$hits" | cut -c1-200; bad=1; }
grep -q "workerSrc='/vendor/pdf.js/" console/static/app.html || { echo "worker pdf.js non servito da /vendor"; bad=1; }
[ -f console/static/vendor/pdf.js/3.11.174/pdf.worker.min.js ] || { echo "worker pdf.js mancante"; bad=1; }
# 4) le immagini di Leaflet richiamate dal suo CSS ci sono
for i in layers.png layers-2x.png marker-icon.png marker-icon-2x.png marker-shadow.png; do
  [ -f "console/static/vendor/leaflet/1.9.4/images/$i" ] || { echo "IMMAGINE LEAFLET MANCANTE: $i"; bad=1; }
done
[ $bad = 0 ] && echo "PASS  librerie: tutte dal server (/vendor) con SRI verificato, nessun CDN né servizio di mappe cablato" || exit 1
