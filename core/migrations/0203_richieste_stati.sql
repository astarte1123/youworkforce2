-- App operaio M2, revisione finale (04/12/2026): lo stato di una richiesta è uno dei quattro previsti.
-- «convertita» la scrive solo la conversione in intervento; a mano: nuova, presa, chiusa.
ALTER TABLE app.service_requests
  ADD CONSTRAINT service_requests_status_chk CHECK (status IN ('nuova','presa','convertita','chiusa'));
