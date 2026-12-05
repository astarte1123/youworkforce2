-- Revisione finale M3 (05/12/2026): la funzione dei destinatari di un'assegnazione non scavalca più
-- l'isolamento fra aziende. Prima era SECURITY DEFINER e chiunque potesse chiamarla (app_rt) leggeva
-- i membri della squadra di un'altra azienda passando quell'azienda come argomento. Ora gira con i
-- diritti di chi chiama: dal trigger del registro (SECURITY DEFINER, proprietario) vede tutto come
-- prima; dal core (app_rt, con RLS) vede solo le squadre dell'azienda della transazione.
ALTER FUNCTION app.yw_order_rcpt(uuid, uuid, uuid) SECURITY INVOKER;
