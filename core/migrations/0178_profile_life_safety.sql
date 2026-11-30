-- Audit 30/11/2026 (SL-01, GP-02): un profilo di protezione non può spegnere gli allarmi salva-vita.
-- Il core li ignora già nel controllo; qui si riallineano i profili salvati, così la pagina mostra
-- il vero comportamento. Solo gli allarmi di area (geofence) restano spegnibili.
UPDATE app.protection_profiles
   SET triggers = triggers || '{"sos":true,"man_down":true,"immobilita":true,"mancato_checkin":true}'::jsonb,
       updated_at = now()
 WHERE NOT (triggers @> '{"sos":true,"man_down":true,"immobilita":true,"mancato_checkin":true}'::jsonb);
