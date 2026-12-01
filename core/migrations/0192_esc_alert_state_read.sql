-- 01/12/2026: l'elenco allarmi della Centrale (merge del ramo ux, fase 3) legge lo stato di
-- escalation di ogni incidente (app.esc_alert_state) col ruolo applicativo app_rt, che su quella
-- tabella non aveva alcun permesso: GET /api/incidents andava in errore e la Centrale non vedeva
-- gli allarmi. Solo lettura; l'isolamento per azienda resta garantito dalla policy RLS
-- tenant_isolation già presente (mig 0116). Le scritture restano del motore (owner_pool).
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_rt') THEN
    GRANT SELECT ON app.esc_alert_state TO app_rt;
  END IF;
END $$;
