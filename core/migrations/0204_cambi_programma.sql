-- App dell'operaio M3 (decisione PO 05/12/2026, spec docs/superpowers/specs/2026-12-05-app-operaio-m3-design.md):
-- cambi di programma. Ogni cambio che conta di un intervento (giorno/orario, sede, istruzioni, attività
-- o quantità, persona o squadra assegnata, annullamento) viene registrato da un trigger, così vale per
-- OGNI via di modifica (console, assegnazioni, pianificazione automatica, piani di manutenzione,
-- integrazioni, conversione delle richieste e quelle future). I destinatari (persona assegnata + membri
-- dei gruppi assegnati) si calcolano AL MOMENTO del cambio, prima e dopo.
-- Non conta: avanzamento dell'operaio, rapporto, foto, titolo, priorità, blocco del piano.
-- Le riscritture tecniche (anonimizzazione GDPR) impostano yw.change_kind='sistema' e non registrano.
-- Chi ha cambiato: yw.actor impostato dal core (assente = lavoro automatico).

CREATE TABLE IF NOT EXISTS app.work_order_changes (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id      uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
    work_order_id  uuid NOT NULL REFERENCES app.work_orders(id) ON DELETE CASCADE,
    at             timestamptz NOT NULL DEFAULT clock_timestamp(),
    changed_by     uuid,
    old_start timestamptz, new_start timestamptz, old_end timestamptz, new_end timestamptz,
    old_site uuid, new_site uuid, old_user uuid, new_user uuid, old_group uuid, new_group uuid,
    old_activity uuid, new_activity uuid, old_qty numeric, new_qty numeric,
    old_state text, new_state text, old_instr text, new_instr text,   -- md5 delle istruzioni
    old_rcpt uuid[] NOT NULL DEFAULT '{}', new_rcpt uuid[] NOT NULL DEFAULT '{}',
    push_state     text NOT NULL DEFAULT 'attesa' CHECK (push_state IN ('attesa','fatto','nessuna','scartato'))
);
CREATE INDEX IF NOT EXISTS work_order_changes_order_idx ON app.work_order_changes(tenant_id, work_order_id, at);
CREATE INDEX IF NOT EXISTS work_order_changes_push_idx ON app.work_order_changes(tenant_id, push_state);
CREATE INDEX IF NOT EXISTS work_order_changes_old_rcpt_idx ON app.work_order_changes USING gin(old_rcpt);
CREATE INDEX IF NOT EXISTS work_order_changes_new_rcpt_idx ON app.work_order_changes USING gin(new_rcpt);

CREATE TABLE IF NOT EXISTS app.work_order_change_seen (
    tenant_id  uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
    user_id    uuid NOT NULL REFERENCES app.users(id) ON DELETE CASCADE,
    change_id  uuid NOT NULL REFERENCES app.work_order_changes(id) ON DELETE CASCADE,
    seen_at    timestamptz NOT NULL,
    PRIMARY KEY (user_id, change_id)
);
CREATE INDEX IF NOT EXISTS work_order_change_seen_change_idx ON app.work_order_change_seen(change_id);

GRANT SELECT, INSERT, UPDATE, DELETE ON app.work_order_changes, app.work_order_change_seen TO app_rt;
ALTER TABLE app.work_order_changes ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.work_order_change_seen ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.work_order_changes
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.work_order_change_seen
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- destinatari di un'assegnazione: persona + membri del gruppo (stesso tenant)
CREATE OR REPLACE FUNCTION app.yw_order_rcpt(t uuid, u uuid, g uuid) RETURNS uuid[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = app, pg_temp AS $$
  SELECT COALESCE(array_agg(DISTINCT x), '{}') FROM (
    SELECT u AS x WHERE u IS NOT NULL
    UNION SELECT m.user_id FROM app.user_group_members m JOIN app.user_groups gr ON gr.id = m.group_id
           WHERE g IS NOT NULL AND m.group_id = g AND gr.tenant_id = t) s
$$;

-- SECURITY DEFINER: il registro si scrive qualunque sia il ruolo della transazione (rt con RLS,
-- owner dei lavori automatici); il tenant è sempre quello della riga dell'intervento.
CREATE OR REPLACE FUNCTION app.yw_order_change() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = app, pg_temp AS $$
DECLARE actor uuid;
BEGIN
  IF COALESCE(current_setting('yw.change_kind', true), '') = 'sistema' THEN RETURN NULL; END IF;
  BEGIN actor := NULLIF(current_setting('yw.actor', true), '')::uuid; EXCEPTION WHEN others THEN actor := NULL; END;
  IF TG_OP = 'INSERT' THEN
    IF NEW.scheduled_start IS NULL OR NEW.state = 'annullato' OR (NEW.assigned_user IS NULL AND NEW.assigned_group IS NULL) THEN RETURN NULL; END IF;
    INSERT INTO app.work_order_changes(tenant_id, work_order_id, changed_by, new_start, new_end, new_site, new_user, new_group,
        new_activity, new_qty, new_state, new_instr, new_rcpt)
    VALUES (NEW.tenant_id, NEW.id, actor, NEW.scheduled_start, NEW.scheduled_end, NEW.site_id, NEW.assigned_user, NEW.assigned_group,
        NEW.activity_type_id, NEW.quantity, NEW.state, md5(COALESCE(NEW.instructions, '')),
        app.yw_order_rcpt(NEW.tenant_id, NEW.assigned_user, NEW.assigned_group));
    RETURN NULL;
  END IF;
  IF NEW.scheduled_start IS NOT DISTINCT FROM OLD.scheduled_start AND NEW.scheduled_end IS NOT DISTINCT FROM OLD.scheduled_end
     AND NEW.site_id IS NOT DISTINCT FROM OLD.site_id AND NEW.assigned_user IS NOT DISTINCT FROM OLD.assigned_user
     AND NEW.assigned_group IS NOT DISTINCT FROM OLD.assigned_group AND NEW.activity_type_id IS NOT DISTINCT FROM OLD.activity_type_id
     AND NEW.quantity IS NOT DISTINCT FROM OLD.quantity
     AND md5(COALESCE(NEW.instructions, '')) = md5(COALESCE(OLD.instructions, ''))
     AND NOT (NEW.state = 'annullato' AND OLD.state <> 'annullato') THEN RETURN NULL; END IF;
  -- mai in programma (né prima né dopo): niente da dire a nessuno
  IF OLD.scheduled_start IS NULL AND NEW.scheduled_start IS NULL THEN RETURN NULL; END IF;
  IF OLD.state = 'annullato' AND NEW.state = 'annullato' THEN RETURN NULL; END IF;
  INSERT INTO app.work_order_changes(tenant_id, work_order_id, changed_by,
      old_start, new_start, old_end, new_end, old_site, new_site, old_user, new_user, old_group, new_group,
      old_activity, new_activity, old_qty, new_qty, old_state, new_state, old_instr, new_instr, old_rcpt, new_rcpt)
  VALUES (NEW.tenant_id, NEW.id, actor,
      OLD.scheduled_start, NEW.scheduled_start, OLD.scheduled_end, NEW.scheduled_end, OLD.site_id, NEW.site_id,
      OLD.assigned_user, NEW.assigned_user, OLD.assigned_group, NEW.assigned_group,
      OLD.activity_type_id, NEW.activity_type_id, OLD.quantity, NEW.quantity, OLD.state, NEW.state,
      md5(COALESCE(OLD.instructions, '')), md5(COALESCE(NEW.instructions, '')),
      app.yw_order_rcpt(OLD.tenant_id, OLD.assigned_user, OLD.assigned_group),
      app.yw_order_rcpt(NEW.tenant_id, NEW.assigned_user, NEW.assigned_group));
  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS yw_order_change ON app.work_orders;
CREATE TRIGGER yw_order_change AFTER INSERT OR UPDATE ON app.work_orders
  FOR EACH ROW EXECUTE FUNCTION app.yw_order_change();
