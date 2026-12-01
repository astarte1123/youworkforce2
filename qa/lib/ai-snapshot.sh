# Lotto 0 AI (01/12/2026): fotografia e ripristino ESATTO della configurazione AI di un'azienda
# (riga di app.ai_connections, chiave cifrata compresa, e tutte le righe di app.ai_features).
# Le suite che usano un'azienda demo (acme) la lasciano come l'hanno trovata, anche se falliscono:
#   . "$(dirname "$0")/lib/ai-snapshot.sh"
#   ai_snap_save acme            # prima di toccare la connessione o i processi AI
#   trap ai_snap_restore EXIT    # (o chiamata esplicita alla fine)
# Usa solo SQL sul database locale (docker ywdb); i valori viaggiano come JSON in dollar-quoting.
_AI_SNAP_DIR=""
_ai_snap_sql(){ docker exec -i ywdb psql -U postgres -d youworkforce -v ON_ERROR_STOP=1 -tA; }
ai_snap_save(){
  _AI_SNAP_SLUG="$1"; _AI_SNAP_DIR=$(mktemp -d)
  echo "SELECT coalesce((SELECT row_to_json(c)::text FROM app.ai_connections c JOIN app.tenants t ON t.id=c.tenant_id WHERE t.slug='$1'),'')" \
    | _ai_snap_sql | tr -d '\r' > "$_AI_SNAP_DIR/conn.json"
  echo "SELECT coalesce(json_agg(f)::text,'[]') FROM app.ai_features f JOIN app.tenants t ON t.id=f.tenant_id WHERE t.slug='$1'" \
    | _ai_snap_sql | tr -d '\r' > "$_AI_SNAP_DIR/feat.json"
}
# impronta confrontabile (chiave cifrata compresa) per dimostrare che nulla è cambiato
ai_snap_fingerprint(){
  echo "SELECT md5(coalesce((SELECT row_to_json(c)::text FROM app.ai_connections c JOIN app.tenants t ON t.id=c.tenant_id WHERE t.slug='$1'),'-')
      || coalesce((SELECT json_agg(f ORDER BY f.feature)::text FROM app.ai_features f JOIN app.tenants t ON t.id=f.tenant_id WHERE t.slug='$1'),'-'))" | _ai_snap_sql | tr -d '\r'
}
ai_snap_restore(){
  [ -n "$_AI_SNAP_DIR" ] && [ -f "$_AI_SNAP_DIR/conn.json" ] || return 0
  local conn feat
  conn=$(cat "$_AI_SNAP_DIR/conn.json"); feat=$(cat "$_AI_SNAP_DIR/feat.json")
  {
    echo "BEGIN;"
    echo "DELETE FROM app.ai_features WHERE tenant_id=(SELECT id FROM app.tenants WHERE slug='$_AI_SNAP_SLUG');"
    echo "DELETE FROM app.ai_connections WHERE tenant_id=(SELECT id FROM app.tenants WHERE slug='$_AI_SNAP_SLUG');"
    if [ -n "$conn" ]; then
      echo "INSERT INTO app.ai_connections SELECT * FROM jsonb_populate_record(NULL::app.ai_connections, \$ywsnap\$${conn}\$ywsnap\$::jsonb);"
    fi
    echo "INSERT INTO app.ai_features SELECT * FROM jsonb_populate_recordset(NULL::app.ai_features, \$ywsnap\$${feat}\$ywsnap\$::jsonb);"
    echo "COMMIT;"
  } | _ai_snap_sql >/dev/null || echo "ATTENZIONE: ripristino della configurazione AI di $_AI_SNAP_SLUG non riuscito"
  rm -rf "$_AI_SNAP_DIR"; _AI_SNAP_DIR=""
}
