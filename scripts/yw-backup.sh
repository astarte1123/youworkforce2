#!/usr/bin/env bash
# Backup notturno del database di YouWorkforce + esito mandato al core (03/12/2026).
# L'esito alimenta il controllo «Backup della notte riuscito» del sigillo «Privacy e sicurezza verificate»:
# senza un backup riuscito nelle ultime ore (Parametri della piattaforma › Backup, predefinito 26) il
# sigillo sparisce da accesso, console e documenti. Vedi docs/sigillo-privacy-sicurezza.md.
#
# Variabili (in un file leggibile solo da root, es. /etc/yw-backup.env, caricato da cron):
#   YW_URL                indirizzo del core, es. https://yw.example.it
#   YW_BACKUP_REPORT_KEY  chiave «ywb_…» creata dal superadmin in Sistema › Sigillo privacy e sicurezza
#   YW_BACKUP_DIR         cartella dei backup (meglio su un altro disco o montata da un altro server)
#   YW_BACKUP_DB_URL      postgres://utente@host:5432/youworkforce (password in ~/.pgpass o PGPASSWORD;
#                         se è nell'indirizzo lo script la toglie e la passa a pg_dump per variabile)  oppure
#   YW_BACKUP_DOCKER      nome del container Postgres (pg_dump eseguito dentro il container)
#   YW_BACKUP_KEEP_DAYS   giorni di backup da tenere (predefinito 14)
# cron:  30 2 * * *  set -a; . /etc/yw-backup.env; set +a; /opt/yw/scripts/yw-backup.sh >> /var/log/yw-backup.log 2>&1
# Uscita: 0 riuscito e registrato · 1 backup fallito (registrato) · 2 esito NON registrato dal core.
set -uo pipefail
umask 077   # i dump contengono tutto il database (anche dati sanitari): leggibili solo dal proprietario
: "${YW_URL:?manca YW_URL}"; : "${YW_BACKUP_REPORT_KEY:?manca YW_BACKUP_REPORT_KEY}"; : "${YW_BACKUP_DIR:?manca YW_BACKUP_DIR}"
KEEP="${YW_BACKUP_KEEP_DAYS:-14}"
mkdir -p "$YW_BACKUP_DIR" || exit 1
F="$YW_BACKUP_DIR/youworkforce-$(date -u +%Y%m%dT%H%M%SZ).dump"

# Esito al core. Il dettaglio diventa testo semplice (lettere, cifre e punteggiatura innocua: niente
# virgolette, barre rovesciate, caratteri di controllo o accentati spezzati), così il JSON è sempre valido.
# Un esito non accettato dal core (codice diverso da 200) è un errore: lo script esce con 2 e cron lo segnala.
report(){ # $1=true|false  $2=dimensione  $3=dettaglio. La chiave passa da stdin (non compare tra i processi).
  local det body code
  det=$(printf '%s' "$3" | LC_ALL=C tr -c 'A-Za-z0-9 .,:;_/()=+-' ' ' | LC_ALL=C cut -c1-400)
  body=$(printf '{"ok":%s,"size_bytes":%s,"detail":"%s"}' "$1" "${2:-null}" "$det")
  code=$(printf 'header = "authorization: Bearer %s"\n' "$YW_BACKUP_REPORT_KEY" \
    | curl -sS -K - -m 30 -o /dev/null -w '%{http_code}' -X POST "$YW_URL/api/system/backup-report" \
        -H 'content-type: application/json' -d "$body")
  if [ "$code" != "200" ]; then echo "$(date -Is) esito NON registrato dal core (HTTP ${code:-nessuna risposta})" >&2; return 1; fi
  echo "$(date -Is) esito registrato dal core"
}

if [ -n "${YW_BACKUP_DOCKER:-}" ]; then
  docker exec "$YW_BACKUP_DOCKER" pg_dump -U postgres -d youworkforce -Fc > "$F" 2> "$F.err"; rc=$?
else
  : "${YW_BACKUP_DB_URL:?manca YW_BACKUP_DB_URL (o YW_BACKUP_DOCKER)}"
  # password fuori dalla riga di comando (visibile con ps): dall'indirizzo a PGPASSWORD
  DBURL="$YW_BACKUP_DB_URL"
  if printf '%s' "$DBURL" | grep -Eq '^postgres(ql)?://[^/@:]+:[^@]*@'; then
    PGPASSWORD="$(printf '%s' "$DBURL" | sed -E 's#^postgres(ql)?://[^/@:]+:([^@]*)@.*#\2#')"; export PGPASSWORD
    DBURL="$(printf '%s' "$DBURL" | sed -E 's#^(postgres(ql)?://[^/@:]+):[^@]*@#\1@#')"
  fi
  pg_dump -d "$DBURL" -Fc -f "$F" 2> "$F.err"; rc=$?
fi
if [ $rc -ne 0 ] || [ ! -s "$F" ]; then
  echo "$(date -Is) backup FALLITO: $(head -c 300 "$F.err")"
  report false null "pg_dump non riuscito: $(head -c 300 "$F.err")" || exit 2
  rm -f "$F"; exit 1
fi
# il file si rilegge davvero: un archivio troncato o illeggibile non è un backup
if [ -n "${YW_BACKUP_DOCKER:-}" ]; then
  docker exec -i "$YW_BACKUP_DOCKER" pg_restore --list < "$F" > /dev/null 2>> "$F.err"; rc=$?
else pg_restore --list "$F" > /dev/null 2>> "$F.err"; rc=$?; fi
SIZE=$(wc -c < "$F" | tr -d ' ')
if [ $rc -ne 0 ]; then
  echo "$(date -Is) backup ILLEGGIBILE"
  report false "$SIZE" "archivio non rileggibile con pg_restore: $(head -c 300 "$F.err")" || exit 2
  exit 1
fi
rm -f "$F.err"
find "$YW_BACKUP_DIR" -name 'youworkforce-*.dump' -mtime +"$KEEP" -delete
echo "$(date -Is) backup riuscito: $F ($SIZE byte)"
report true "$SIZE" "pg_dump $(basename "$F"), rilettura con pg_restore riuscita" || exit 2
