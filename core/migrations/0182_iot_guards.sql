-- 0182 — Audit 30/11/2026, lotto IoT medi/bassi.
--
-- IO-33: i comandi verso i dispositivi scadono. Un comando ritirato dopo la scadenza non viene più
-- consegnato e passa a «scaduto» (un attuatore ordinato quando il dispositivo era spento non deve
-- scattare giorni dopo). La durata si imposta in Parametri (iot.comandi_scadenza_min).
ALTER TABLE app.iot_commands ADD COLUMN IF NOT EXISTS expires_at timestamptz;
ALTER TABLE app.iot_commands ADD COLUMN IF NOT EXISTS acked_at   timestamptz;
-- i comandi ancora in coda prendono la scadenza predefinita (60 minuti dalla creazione)
UPDATE app.iot_commands SET expires_at = created_at + interval '60 minutes'
 WHERE status = 'pending' AND expires_at IS NULL;

-- IO-36: il testo dell'alert si compone nella console dai dati strutturati (metrica, valore, soglia)
-- con nome e unità del catalogo, così è leggibile e traducibile. Resta salvata a parte SOLO
-- l'etichetta scelta da chi ha scritto la regola.
ALTER TABLE app.iot_alerts ADD COLUMN IF NOT EXISTS label text;
UPDATE app.iot_alerts SET label = message
 WHERE kind = 'soglia' AND label IS NULL AND message NOT LIKE '% fuori soglia%';

-- IO-34: un solo alert non chiuso per (dispositivo, tipo, metrica). Prima il controllo era una
-- SELECT seguita da una INSERT: con due campioni insieme nascevano due alert e due notifiche.
-- 1) i doppioni già presenti si fondono nel più recente (le occorrenze si sommano)...
WITH ranked AS (
    SELECT id, tenant_id, device_id, kind, COALESCE(metric, '') AS m, occurrences,
           row_number() OVER (PARTITION BY tenant_id, device_id, kind, COALESCE(metric, '')
                              ORDER BY opened_at DESC, id) AS rn
      FROM app.iot_alerts WHERE state <> 'chiuso'
), extra AS (
    SELECT tenant_id, device_id, kind, m, sum(occurrences) AS occ FROM ranked WHERE rn > 1
     GROUP BY tenant_id, device_id, kind, m
)
UPDATE app.iot_alerts a SET occurrences = a.occurrences + e.occ, updated_at = now()
  FROM ranked r JOIN extra e USING (tenant_id, device_id, kind, m)
 WHERE r.rn = 1 AND a.id = r.id;
-- 2) ...e gli altri si chiudono con un motivo leggibile
WITH ranked AS (
    SELECT id, row_number() OVER (PARTITION BY tenant_id, device_id, kind, COALESCE(metric, '')
                                  ORDER BY opened_at DESC, id) AS rn
      FROM app.iot_alerts WHERE state <> 'chiuso'
)
UPDATE app.iot_alerts a SET state = 'chiuso', closed_at = now(), closed_by = 'sistema: doppione unito', updated_at = now()
  FROM ranked r WHERE a.id = r.id AND r.rn > 1;
-- 3) il vincolo
CREATE UNIQUE INDEX IF NOT EXISTS iot_alerts_open_uniq
    ON app.iot_alerts (tenant_id, device_id, kind, (COALESCE(metric, '')))
 WHERE state <> 'chiuso';

-- IO-28: la pulizia per conservazione cancella anche telemetria, alert chiusi e comandi conclusi:
-- indici per farlo senza scorrere le tabelle intere.
CREATE INDEX IF NOT EXISTS device_telemetry_tenant_ts_idx ON app.device_telemetry (tenant_id, ts);
CREATE INDEX IF NOT EXISTS iot_alerts_tenant_closed_idx ON app.iot_alerts (tenant_id, closed_at) WHERE state = 'chiuso';
