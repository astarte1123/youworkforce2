//! Parametri di funzionamento gestiti da UI (Fase P del collaudo, 29/11/2026).
//!
//! Regola di prodotto: ogni parametro che un'azienda o il gestore della piattaforma può voler
//! cambiare si imposta dalla console e sta nel DB, non in variabili d'ambiente o costanti.
//! Il REGISTRO qui sotto è l'unica fonte di nome leggibile, spiegazione, limiti e valore
//! predefinito; i valori scelti stanno in `app.tenant_settings` / `app.platform_settings`
//! (migrazione 0174). Un parametro senza valore salvato vale il predefinito.
//!
//! Restano fuori, per scelta, le invarianti di sicurezza (es. tetti dell'escalation salva-vita):
//! non sono «preferenze» e nessuno deve poterle allentare da una pagina.

use axum::{extract::State, http::{HeaderMap, StatusCode}, Json};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::Row;
use std::collections::HashMap;
use std::sync::{OnceLock, RwLock};
use uuid::Uuid;
use crate::state::AppState;
use crate::api::{R, require_tenant, require_super, require_cap, ise, err, audit, module_active};

#[derive(Clone, Copy, PartialEq)]
pub enum Scope { Tenant, Platform }

#[derive(Clone, Copy)]
pub enum Kind {
    /// numero intero tra min e max (inclusi); `zero_off` = 0 ammesso e significa «disattivato»
    Int { min: i64, max: i64, zero_off: bool },
    /// testo libero corto (max caratteri)
    Text { max: usize },
    /// indirizzo web http(s)
    Url,
    /// nome di dominio (es. avvisi.azienda.it)
    Domain,
    /// elenco di indirizzi IP separati da virgole (vuoto = nessuno)
    IpList,
    /// UI-06: indirizzo https di un servizio esterno con i segnaposto `need` (es. {z}/{x}/{y});
    /// server senza segnaposto né credenziali (diventa una fonte ammessa nella CSP della console)
    Template { need: &'static [&'static str], example: &'static str },
    /// SG-4 (04/12/2026): una voce da un elenco chiuso; la pagina mostra solo i nomi leggibili
    /// (valore salvato, nome a schermo)
    Choice { options: &'static [(&'static str, &'static str)] },
}

pub struct Param {
    pub key: &'static str,
    pub scope: Scope,
    /// modulo che deve essere attivo perché il parametro abbia senso (None = sempre)
    pub module: Option<&'static str>,
    /// sezione della pagina
    pub section: &'static str,
    pub label: &'static str,
    pub help: &'static str,
    pub unit: &'static str,
    pub kind: Kind,
    /// predefinito: numero per Int, testo per gli altri ("" = non impostato)
    pub default_int: i64,
    pub default_text: &'static str,
    /// variabile d'ambiente di installazione usata SOLO se nel DB non c'è un valore (compatibilità
    /// con le installazioni esistenti; solo parametri di piattaforma)
    pub env_fallback: Option<&'static str>,
}

pub const PARAMS: &[Param] = &[
    // ---------------- azienda ----------------
    Param { key: "cantieri.presence_radius_m", scope: Scope::Tenant, module: Some("cantieri"), section: "Cantieri",
        label: "Distanza massima dalla sede per la timbratura",
        help: "Quando una persona timbra l'entrata col telefono, se è più lontana di così dalla sede della commessa la presenza vale ma viene segnata «fuori area», da verificare.",
        unit: "metri", kind: Kind::Int { min: 50, max: 5000, zero_off: false }, default_int: 500, default_text: "", env_fallback: None },
    Param { key: "cantieri.presence_autoclose_h", scope: Scope::Tenant, module: Some("cantieri"), section: "Cantieri",
        label: "Chiusura d'ufficio delle presenze dimenticate",
        help: "Se una persona non timbra l'uscita, dopo queste ore la presenza viene chiusa d'ufficio a durata zero e segnata «da verificare»: le ore vanno poi corrette a mano.",
        unit: "ore", kind: Kind::Int { min: 4, max: 48, zero_off: false }, default_int: 16, default_text: "", env_fallback: None },
    // UI-17 (audit 30/11/2026): scadenziario di patentini (Qualifiche) e mezzi, prima cablato a 60/30 giorni
    Param { key: "scadenze.orizzonte_giorni", scope: Scope::Tenant, module: None, section: "Scadenze",
        label: "Scadenze mostrate in anticipo",
        help: "Il riquadro Scadenze del cruscotto elenca i patentini delle persone e le scadenze dei mezzi che scadono entro questi giorni (più quelle già scadute). Per rinnovi lunghi (es. formazione D.Lgs 81/08) alza il valore.",
        unit: "giorni", kind: Kind::Int { min: 7, max: 365, zero_off: false }, default_int: 60, default_text: "", env_fallback: None },
    Param { key: "scadenze.preavviso_giorni", scope: Scope::Tenant, module: None, section: "Scadenze",
        label: "Preavviso in evidenza",
        help: "Una scadenza entro questi giorni compare in arancione nel cruscotto e nella scheda del mezzo; scaduta compare in rosso.",
        unit: "giorni", kind: Kind::Int { min: 1, max: 365, zero_off: false }, default_int: 30, default_text: "", env_fallback: None },
    // Decisioni PO 30/11/2026 (SL-04, SL-13)
    Param { key: "sicurezza.sos_unione_s", scope: Scope::Tenant, module: None, section: "Sicurezza del lavoratore",
        label: "Pressioni ripetute dell'SOS unite nello stesso allarme",
        help: "Se lo stesso badge manda di nuovo SOS o uomo a terra entro questi secondi dalla pressione precedente, la nuova pressione si aggiunge all'allarme già aperto (chi è nel panico preme più volte). Dopo questo tempo, o se l'allarme è già stato preso in carico o la sequenza di avvisi è finita, ogni nuova pressione apre un NUOVO allarme, con avviso in Centrale e nuova escalation.",
        unit: "secondi", kind: Kind::Int { min: 5, max: 600, zero_off: false }, default_int: 60, default_text: "", env_fallback: None },
    Param { key: "sicurezza.push_stai_bene", scope: Scope::Tenant, module: None, section: "Sicurezza del lavoratore",
        label: "Notifica push del «Stai bene?» (immobilità)",
        help: "Acceso (1, consigliato): prima dell'allarme di immobilità il telefono del lavoratore riceve anche una notifica push, che si vede a schermo bloccato. La notifica passa dal servizio push del browser (Google, Apple o Mozilla) e contiene solo il testo «Stai bene?», nessun nome né posizione. Il lavoratore deve aver consentito le notifiche nell'app. Spento (0): il «Stai bene?» compare solo ad app aperta.",
        unit: "", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 1, default_text: "", env_fallback: None },
    // UI-11 (decisione PO 30/11/2026): suono ripetuto in console finché il salva-vita non è preso in carico
    Param { key: "sicurezza.allarme_ripeti_s", scope: Scope::Tenant, module: None, section: "Sicurezza del lavoratore",
        label: "Suono dell'allarme salva-vita in console: ripetizione",
        help: "Quando arriva un SOS, un uomo a terra, un'immobilità, un check-in mancato o una perdita di contatto, la console suona di nuovo ogni tot secondi finché qualcuno (da qualsiasi postazione, dall'app o rispondendo all'avviso) non prende in carico l'allarme. Gli altri allarmi suonano una volta sola. Il suono non si può spegnere: si ferma solo con la presa in carico.",
        unit: "secondi", kind: Kind::Int { min: 3, max: 60, zero_off: false }, default_int: 10, default_text: "", env_fallback: None },
    // Lotto 2 AI «Centrale» (P1-3, 01/12/2026): periodo proposto dal «Passaggio di consegne»
    Param { key: "centrale.consegne_ore", scope: Scope::Tenant, module: None, section: "Sicurezza del lavoratore",
        label: "Passaggio di consegne: periodo proposto",
        help: "Il «Passaggio di consegne» della Centrale riassume gli allarmi chiusi, i check-in scaduti e le anomalie della catena di avviso di queste ultime ore, più gli allarmi ancora aperti (sempre tutti i salva-vita; degli altri i più gravi e recenti, con il totale). Chi lo prepara può cambiare il periodo ogni volta, da 1 a 72 ore.",
        unit: "ore", kind: Kind::Int { min: 1, max: 72, zero_off: false }, default_int: 8, default_text: "", env_fallback: None },
    Param { key: "privacy.retention_days", scope: Scope::Tenant, module: None, section: "Privacy",
        label: "Conservazione dei dati",
        help: "Dopo quanti giorni si cancellano automaticamente allarmi chiusi, segnalazioni dei dispositivi non collegate ad allarmi, misure dei sensori IoT, alert IoT chiusi, comandi ai dispositivi già conclusi e report generati con l'AI. 0 = non cancellare mai. Il registro attività si conserva comunque almeno 365 giorni.",
        unit: "giorni", kind: Kind::Int { min: 30, max: 3650, zero_off: true }, default_int: 0, default_text: "", env_fallback: None },
    // SG-4 (decisione PO 04/12/2026): lingua dei documenti scelta per l'azienda, non da chi li genera
    Param { key: "documenti.lingua", scope: Scope::Tenant, module: None, section: "Documenti",
        label: "Lingua del piè di pagina e del timbro dei documenti",
        help: "Lingua del piè di pagina (data, pagina, codice di verifica), del timbro «Privacy e sicurezza verificate» e del foglio «Verifica» di PDF, stampe, Excel e Markdown. Vale per tutti i documenti dell'azienda, qualunque sia la lingua della console di chi li genera, così chi li riceve li trova sempre uguali. Il contenuto del documento resta nella lingua di chi lo genera.",
        unit: "", kind: Kind::Choice { options: &[("it", "Italiano"), ("en", "English")] }, default_int: 0, default_text: "it", env_fallback: None },
    Param { key: "ronde.abbandono_margine_min", scope: Scope::Tenant, module: Some("giri"), section: "Ronde",
        label: "Ronda abbandonata: attesa oltre la durata massima",
        help: "Una ronda avviata e mai chiusa viene chiusa d'ufficio e apre l'allarme «Ronda abbandonata» in Centrale quando supera la durata massima del percorso più questi minuti. La guardia potrebbe essere in difficoltà: un valore basso avvisa prima.",
        unit: "minuti", kind: Kind::Int { min: 5, max: 240, zero_off: false }, default_int: 60, default_text: "", env_fallback: None },
    Param { key: "ronde.abbandono_senza_durata_h", scope: Scope::Tenant, module: Some("giri"), section: "Ronde",
        label: "Ronda abbandonata: percorsi senza durata massima",
        help: "Per i percorsi senza durata massima la ronda mai chiusa è considerata abbandonata dopo queste ore. Meglio impostare la durata massima su ogni percorso: l'allarme arriva molto prima.",
        unit: "ore", kind: Kind::Int { min: 1, max: 24, zero_off: false }, default_int: 8, default_text: "", env_fallback: None },
    // CA-17 (decisione PO 30/11/2026): prima 6 ore fisse nel codice
    Param { key: "ronde.mancata_recupero_ore", scope: Scope::Tenant, module: Some("giri"), section: "Ronde",
        label: "Ronda mancata: finestra di recupero dopo un fermo del sistema",
        help: "Una ronda non svolta apre l'allarme «Ronda mancata» se la sua scadenza è al massimo questo numero di ore fa. Se il sistema resta fermo più a lungo (aggiornamento, guasto, notte), le ronde scadute prima di questa finestra non aprono un allarme ciascuna: al riavvio arriva UN solo allarme «N ronde non verificate durante il fermo del sistema», da controllare con le guardie. Così nessuna ronda saltata resta silenziosa e non arriva una raffica di allarmi vecchi.",
        unit: "ore", kind: Kind::Int { min: 1, max: 48, zero_off: false }, default_int: 6, default_text: "", env_fallback: None },
    Param { key: "interventi.manutenzione_ora", scope: Scope::Tenant, module: Some("interventi"), section: "Interventi",
        label: "Ora predefinita delle manutenzioni generate",
        help: "Gli interventi creati da un piano di manutenzione hanno l'appuntamento a quest'ora (ora locale dell'azienda), salvo i piani che hanno un'ora propria. Esempio: 7 per un servizio che inizia alle 7:00.",
        unit: "ora del giorno (0-23)", kind: Kind::Int { min: 0, max: 23, zero_off: false }, default_int: 9, default_text: "", env_fallback: None },
    // App operaio M3 (decisione PO 05/12/2026): notifica «Il tuo programma è cambiato»
    Param { key: "campo.push_cambi", scope: Scope::Tenant, module: Some("interventi"), section: "Interventi",
        label: "Notifica sul telefono quando cambia il programma",
        help: "Acceso (1, consigliato): quando un intervento di un operaio o della sua squadra cambia (giorno, orario, sede, istruzioni, attività, chi lo fa, annullamento) il suo telefono riceve la notifica «Il tuo programma è cambiato», anche ad app chiusa. Più cambi ravvicinati danno una sola notifica. La notifica passa dal servizio push del browser (Google, Apple, Mozilla o Microsoft) e contiene solo quella frase: nessun nome, sede né orario, che si leggono aprendo l'app. L'operaio deve aver consentito le notifiche nell'app. Spento (0): i cambi si vedono solo aprendo l'app.",
        unit: "", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 1, default_text: "", env_fallback: None },
    Param { key: "campo.silenzio_dalle", scope: Scope::Tenant, module: Some("interventi"), section: "Interventi",
        label: "Notifiche dei cambi: silenzio dalle",
        help: "Da quest'ora (ora locale dell'azienda) la notifica dei cambi di programma aspetta la fine del silenzio; se nel frattempo l'operaio ha già visto i cambi nell'app, non arriva. Con lo stesso valore in «dalle» e «alle» non c'è silenzio. Non riguarda allarmi e «Stai bene?».",
        unit: "ora del giorno (0-23)", kind: Kind::Int { min: 0, max: 23, zero_off: false }, default_int: 21, default_text: "", env_fallback: None },
    Param { key: "campo.silenzio_alle", scope: Scope::Tenant, module: Some("interventi"), section: "Interventi",
        label: "Notifiche dei cambi: silenzio fino alle",
        help: "A quest'ora (ora locale dell'azienda) finisce il silenzio e partono le notifiche dei cambi rimaste in attesa.",
        unit: "ora del giorno (0-23)", kind: Kind::Int { min: 0, max: 23, zero_off: false }, default_int: 7, default_text: "", env_fallback: None },
    // App operaio M4 (decisione PO 05/12/2026): predefinito «Come oggi», nessuna azienda cambia finché l'admin non sceglie
    Param { key: "campo.modo_squadre", scope: Scope::Tenant, module: Some("interventi"), section: "Interventi",
        label: "Come lavorano le squadre",
        help: "Vale per gli interventi assegnati a una squadra. Quelli assegnati a una persona non cambiano: fa tutto lei. «Come oggi»: chiunque della squadra registra arrivo, avvio e chiusura. Nessun caposquadra e nessuna presenza personale. «Un telefono per squadra»: il caposquadra registra arrivo, avvio, chiusura e chi c'era, con l'entrata e l'uscita di ognuno. Gli altri vedono la giornata; SOS e «Stai bene?» restano a tutti. «Ognuno il suo telefono»: ognuno segna la propria entrata e uscita. Il caposquadra avvia e chiude l'intervento e corregge le presenze di chi se ne dimentica. Caposquadra e vice si indicano in Squadre. Se il caposquadra è assente guida il vice; se mancano tutti e due, chiunque della squadra può avviare e chiudere. Le presenze danno a ognuno le sue ore anche sugli interventi di squadra (registro ore e consuntivi).",
        unit: "", kind: Kind::Choice { options: &[("come_oggi", "Come oggi"), ("telefono_squadra", "Un telefono per squadra"), ("ognuno", "Ognuno il suo telefono")] },
        default_int: 0, default_text: "come_oggi", env_fallback: None },
    Param { key: "accesso.console_ore", scope: Scope::Tenant, module: None, section: "Accesso",
        label: "Durata dell'accesso alla console",
        help: "Dopo queste ore dall'accesso la console chiede di nuovo la password, anche se è in uso. Per una centrale operativa con turni lunghi conviene un valore pari alla durata del turno. Vale dal prossimo accesso.",
        unit: "ore", kind: Kind::Int { min: 1, max: 24, zero_off: false }, default_int: 12, default_text: "", env_fallback: None },
    Param { key: "accesso.app_giorni", scope: Scope::Tenant, module: None, section: "Accesso",
        label: "Accesso all'app del lavoratore: scadenza per non utilizzo",
        help: "L'app del lavoratore resta collegata mentre è in uso, anche per turni lunghi, e chiede di nuovo la password solo dopo questi giorni senza utilizzo. Così un SOS non trova mai l'app scollegata a metà turno. Non vale per chi ha permessi di amministrazione: dall'app riceve la durata della console. Vale dal prossimo accesso.",
        unit: "giorni", kind: Kind::Int { min: 1, max: 90, zero_off: false }, default_int: 30, default_text: "", env_fallback: None },
    // ---------------- azienda: IoT (audit 30/11/2026, IO-35 / IO-33; prima valori fissi nel codice) ----
    Param { key: "iot.silenzio_predefinito_min", scope: Scope::Tenant, module: Some("iot"), section: "Sensori IoT",
        label: "Sensore silenzioso: dopo quanto avvisare se il sensore non ha una sua soglia",
        help: "Un sensore IoT che non manda dati da più di questi minuti risulta «Offline» nel Monitoraggio IoT e apre l'alert «Dispositivo offline». Vale per i sensori senza una soglia di silenzio propria (quelli attivati da un profilo di lavoro ce l'hanno già). Vale anche per un sensore attivato e mai collegato. 0 = per questi sensori nessun avviso.",
        unit: "minuti", kind: Kind::Int { min: 5, max: 10080, zero_off: true }, default_int: 60, default_text: "", env_fallback: None },
    Param { key: "iot.comandi_scadenza_min", scope: Scope::Tenant, module: Some("iot"), section: "Sensori IoT",
        label: "Scadenza dei comandi ai sensori",
        help: "Un comando inviato a un sensore spento o scollegato resta in coda al massimo per questi minuti. Dopo risulta «Scaduto» e non viene più consegnato: così un attuatore (es. un'aerazione o un'uscita) non scatta ore o giorni dopo, quando nessuno se lo aspetta. Se serve ancora, va inviato di nuovo.",
        unit: "minuti", kind: Kind::Int { min: 1, max: 10080, zero_off: false }, default_int: 60, default_text: "", env_fallback: None },
    // IO-39 (decisione PO 30/11/2026): rientro automatico degli alert di soglia
    Param { key: "iot.rientro_campioni", scope: Scope::Tenant, module: Some("iot"), section: "Sensori IoT",
        label: "Alert di soglia rientrato: dopo quante misure nella norma",
        help: "Quando un sensore che aveva superato una soglia manda questo numero di misure consecutive di nuovo nella norma, l'alert passa a «Rientrato»: lo chiude il sistema e lo scrive nella cronologia dell'alert. Se poi la soglia viene superata di nuovo si apre un alert NUOVO, con avviso in tempo reale. 0 = gli alert di soglia restano aperti finché qualcuno non li chiude.",
        unit: "misure", kind: Kind::Int { min: 1, max: 1000, zero_off: true }, default_int: 3, default_text: "", env_fallback: None },
    // ---------------- azienda: pianificazione, analisi, meteo, integrazioni (audit 30/11/2026, PL-12 / PL-09 / PL-04;
    // prima valori fissi nel codice: i predefiniti sono quelli di allora) ----
    Param { key: "pianificazione.tempo_calcolo_s", scope: Scope::Tenant, module: Some("pianificazione"), section: "Pianificazione automatica",
        label: "Tempo massimo di calcolo di una proposta",
        help: "Per quanti secondi al massimo il motore di base cerca la proposta migliore. Con molti interventi un tempo più lungo può dare una proposta migliore. Allo scadere il motore consegna quello che ha trovato e gli interventi non ancora sistemati risultano «non pianificati» col motivo. Il calcolo gira a parte e non rallenta mai gli allarmi.",
        unit: "secondi", kind: Kind::Int { min: 5, max: 60, zero_off: false }, default_int: 20, default_text: "", env_fallback: None },
    Param { key: "pianificazione.passaggi_miglioramento", scope: Scope::Tenant, module: Some("pianificazione"), section: "Pianificazione automatica",
        label: "Passaggi di miglioramento della proposta",
        help: "Dopo la prima sistemazione il motore riprova a spostare ogni intervento dove costa meno, per al massimo questi passaggi (e sempre entro il tempo massimo di calcolo). Con 0 nessun miglioramento: proposta più veloce.",
        unit: "passaggi", kind: Kind::Int { min: 0, max: 20, zero_off: true }, default_int: 6, default_text: "", env_fallback: None },
    Param { key: "pianificazione.interventi_max", scope: Scope::Tenant, module: Some("pianificazione"), section: "Pianificazione automatica",
        label: "Interventi aperti considerati al massimo",
        help: "Quanti interventi aperti il motore legge al massimo per una proposta. Se ce ne sono di più, la proposta dice quanti sono rimasti fuori: riduci il periodo o le squadre, oppure alza questo limite.",
        unit: "interventi", kind: Kind::Int { min: 100, max: 10000, zero_off: false }, default_int: 3000, default_text: "", env_fallback: None },
    Param { key: "analisi.storico_mesi", scope: Scope::Tenant, module: Some("analisi"), section: "Analisi e stime",
        label: "Storico usato per le stime",
        help: "Le stime dallo storico e la loro precisione usano gli interventi chiusi in questi ultimi mesi. Gli interventi più vecchi non contano: così le stime seguono il modo di lavorare di oggi.",
        unit: "mesi", kind: Kind::Int { min: 1, max: 120, zero_off: false }, default_int: 24, default_text: "", env_fallback: None },
    Param { key: "analisi.storico_max", scope: Scope::Tenant, module: Some("analisi"), section: "Analisi e stime",
        label: "Interventi chiusi letti al massimo per le stime",
        help: "Limite di sicurezza sul calcolo: se nel periodo ci sono più interventi chiusi, si usano i più recenti.",
        unit: "interventi", kind: Kind::Int { min: 1000, max: 500000, zero_off: false }, default_int: 50000, default_text: "", env_fallback: None },
    Param { key: "analisi.minimo_sede", scope: Scope::Tenant, module: Some("analisi"), section: "Analisi e stime",
        label: "Stima per sede: interventi simili richiesti",
        help: "La stima usa lo storico della stessa sede solo se ci sono almeno questi interventi chiusi dello stesso tipo in quella sede, altrimenti passa alla squadra, poi a tutte le sedi.",
        unit: "interventi", kind: Kind::Int { min: 1, max: 50, zero_off: false }, default_int: 3, default_text: "", env_fallback: None },
    Param { key: "analisi.minimo_squadra", scope: Scope::Tenant, module: Some("analisi"), section: "Analisi e stime",
        label: "Stima per squadra: interventi simili richiesti",
        help: "La stima usa lo storico della stessa squadra solo se ci sono almeno questi interventi chiusi dello stesso tipo fatti da quella squadra.",
        unit: "interventi", kind: Kind::Int { min: 1, max: 50, zero_off: false }, default_int: 5, default_text: "", env_fallback: None },
    Param { key: "analisi.minimo_tipo", scope: Scope::Tenant, module: Some("analisi"), section: "Analisi e stime",
        label: "Stima per tipo di attività: interventi simili richiesti",
        help: "Sotto questo numero di interventi chiusi dello stesso tipo non si stima dallo storico: si usa la durata standard del tipo di attività.",
        unit: "interventi", kind: Kind::Int { min: 1, max: 50, zero_off: false }, default_int: 5, default_text: "", env_fallback: None },
    Param { key: "analisi.scala_quantita_pct", scope: Scope::Tenant, module: Some("analisi"), section: "Analisi e stime",
        label: "Stima sulla quantità: correzione massima",
        help: "Quando l'intervento ha una quantità (es. metri quadri), la durata tipica si scala sul rapporto con la quantità abituale, ma al massimo fino a questa percentuale in più o in meno. Con 200 al massimo il doppio o la metà.",
        unit: "%", kind: Kind::Int { min: 100, max: 500, zero_off: false }, default_int: 200, default_text: "", env_fallback: None },
    Param { key: "analisi.ricorrenza_ritardo_pct", scope: Scope::Tenant, module: Some("analisi"), section: "Analisi e stime",
        label: "Manutenzione «in ritardo»: oltre quale parte della frequenza",
        help: "Un piano di manutenzione è «in ritardo» quando dall'ultimo intervento è passato più di questa percentuale della frequenza a contratto. Con 150 una volta e mezza (es. 45 giorni per un piano ogni 30).",
        unit: "%", kind: Kind::Int { min: 100, max: 500, zero_off: false }, default_int: 150, default_text: "", env_fallback: None },
    Param { key: "analisi.ricorrenza_rada_pct", scope: Scope::Tenant, module: Some("analisi"), section: "Analisi e stime",
        label: "Manutenzione «meno frequente del contratto»: soglia",
        help: "Il piano risulta meno frequente del contratto quando l'intervallo medio reale supera questa percentuale della frequenza a contratto.",
        unit: "%", kind: Kind::Int { min: 101, max: 300, zero_off: false }, default_int: 125, default_text: "", env_fallback: None },
    Param { key: "analisi.ricorrenza_fitta_pct", scope: Scope::Tenant, module: Some("analisi"), section: "Analisi e stime",
        label: "Manutenzione «più frequente del contratto»: soglia",
        help: "Il piano risulta più frequente del contratto quando l'intervallo medio reale è sotto questa percentuale della frequenza a contratto.",
        unit: "%", kind: Kind::Int { min: 10, max: 99, zero_off: false }, default_int: 75, default_text: "", env_fallback: None },
    Param { key: "meteo.copertura_min_pct", scope: Scope::Tenant, module: Some("meteo"), section: "Meteo",
        label: "Copertura della previsione per proporre un giorno",
        help: "Un giorno alternativo per un intervento a rischio meteo si propone solo se la previsione copre almeno questa parte dell'orario dell'intervento. Oltre la previsione non si propone nulla.",
        unit: "%", kind: Kind::Int { min: 50, max: 100, zero_off: false }, default_int: 90, default_text: "", env_fallback: None },
    Param { key: "meteo.asciutto_pioggia_decimi", scope: Scope::Tenant, module: Some("meteo"), section: "Meteo",
        label: "Pioggia che interrompe il «tempo asciutto dopo»",
        help: "Per i tipi di attività che richiedono ore asciutte dopo il lavoro (es. trattamenti), si avvisa se nelle ore successive è prevista almeno questa pioggia. In decimi di millimetro: 5 vale 0,5 mm.",
        unit: "decimi di mm", kind: Kind::Int { min: 1, max: 50, zero_off: false }, default_int: 5, default_text: "", env_fallback: None },
    Param { key: "meteo.giorno_buono_giorni", scope: Scope::Tenant, module: Some("meteo"), section: "Meteo",
        label: "Ricerca del primo giorno buono: giorni in avanti",
        help: "Per un intervento a rischio meteo si cerca il primo giorno lavorativo buono, allo stesso orario, entro questi giorni. I giorni lavorativi sono quelli impostati in Pianificazione.",
        unit: "giorni", kind: Kind::Int { min: 1, max: 14, zero_off: false }, default_int: 7, default_text: "", env_fallback: None },
    // PL-17 (decisione PO 30/11/2026): limiti meteo di sicurezza, vincolo duro forzabile solo con nota
    Param { key: "meteo.sicurezza_vento_kmh", scope: Scope::Tenant, module: Some("meteo"), section: "Meteo",
        label: "Limite di sicurezza: vento (lavori in quota)",
        help: "Per i tipi di attività con «limiti meteo di sicurezza» (lavori in quota, piattaforma, potature con motosega) un vento o raffiche oltre questa velocità impediscono di pianificare l'intervento in quell'orario. Si può forzare solo scrivendo il motivo, che resta nel registro attività. Un tipo di attività può avere una soglia propria. Riferimento comune per le piattaforme di lavoro elevabili: 45 km/h (12,5 m/s).",
        unit: "km/h", kind: Kind::Int { min: 20, max: 150, zero_off: false }, default_int: 45, default_text: "", env_fallback: None },
    Param { key: "meteo.sicurezza_caldo_c", scope: Scope::Tenant, module: Some("meteo"), section: "Meteo",
        label: "Limite di sicurezza: caldo",
        help: "Per i tipi di attività con «limiti meteo di sicurezza» una temperatura prevista oltre questo valore impedisce di pianificare l'intervento in quell'orario (rischio di stress termico, D.Lgs 81/08). Si può forzare solo scrivendo il motivo, che resta nel registro attività. Un tipo di attività può avere una soglia propria. Il temporale si valuta sempre, anche con poca pioggia.",
        unit: "°C", kind: Kind::Int { min: 25, max: 45, zero_off: false }, default_int: 35, default_text: "", env_fallback: None },
    // PL-18 (decisione PO 30/11/2026): chiavi di integrazione con scadenza obbligatoria
    Param { key: "integrazione.chiave_durata_max_giorni", scope: Scope::Tenant, module: None, section: "Integrazioni",
        label: "Chiavi di integrazione: durata massima",
        help: "Ogni chiave di integrazione (gestionale, software turni, agente) deve avere una scadenza, al massimo questi giorni dalla creazione. Una chiave che scade va sostituita con una nuova: così una chiave finita in mani sbagliate smette comunque di funzionare (rotazione delle credenziali, misure ACN/NIS2). Vale per le chiavi create da ora in poi.",
        unit: "giorni", kind: Kind::Int { min: 1, max: 730, zero_off: false }, default_int: 365, default_text: "", env_fallback: None },
    Param { key: "integrazione.chiave_promemoria_giorni", scope: Scope::Tenant, module: None, section: "Integrazioni",
        label: "Chiavi di integrazione: promemoria prima della scadenza",
        help: "Questi giorni prima della scadenza di una chiave, la console la segnala «da rinnovare» nella pagina Integrazioni e tra le cose da fare dell'amministratore, e il promemoria resta nel registro attività. Rinnovare = creare una nuova chiave, metterla nel gestionale, revocare la vecchia.",
        unit: "giorni", kind: Kind::Int { min: 1, max: 180, zero_off: false }, default_int: 30, default_text: "", env_fallback: None },
    Param { key: "integrazione.modifiche_margine_s", scope: Scope::Tenant, module: Some("interventi"), section: "Integrazioni",
        label: "Elenco delle modifiche per il gestionale: ritardo di sicurezza",
        help: "L'elenco delle modifiche letto dal gestionale (ERP) arriva fino a qualche secondo fa e mai oltre l'inizio di una modifica ancora in corso: così una modifica lunga confermata dopo la lettura non va persa. Questi secondi coprono le modifiche appena iniziate. Le modifiche più recenti arrivano alla lettura successiva.",
        unit: "secondi", kind: Kind::Int { min: 0, max: 600, zero_off: true }, default_int: 5, default_text: "", env_fallback: None },
    // ---------------- azienda: assistente AI (audit 30/11/2026, AI-10 / AI-15; prima valori fissi
    // nel codice: i predefiniti sono quelli di allora) ----
    Param { key: "ai.testo_max_caratteri", scope: Scope::Tenant, module: Some("assistant"), section: "Assistente AI",
        label: "Lunghezza massima di una richiesta all'AI",
        help: "Quanti caratteri può avere al massimo una domanda all'assistente, un compito per l'agente o la richiesta di un report. Una richiesta più lunga viene rifiutata con un messaggio chiaro, senza mandarla al fornitore AI.",
        unit: "caratteri", kind: Kind::Int { min: 200, max: 20000, zero_off: false }, default_int: 4000, default_text: "", env_fallback: None },
    Param { key: "ai.richieste_utente_minuto", scope: Scope::Tenant, module: Some("assistant"), section: "Assistente AI",
        label: "Richieste all'AI per persona in un minuto",
        help: "Quante richieste ai processi AI (assistente, agente, sintesi, report, trascrizioni) una persona può fare al massimo in un minuto. Ferma i cicli ripetuti che consumano il servizio AI di tutti. Con 0 nessun limite.",
        unit: "richieste", kind: Kind::Int { min: 1, max: 120, zero_off: true }, default_int: 10, default_text: "", env_fallback: None },
    Param { key: "ai.richieste_utente_giorno", scope: Scope::Tenant, module: Some("assistant"), section: "Assistente AI",
        label: "Richieste all'AI per persona nelle 24 ore",
        help: "Quante richieste ai processi AI una persona può fare al massimo nelle ultime 24 ore. Con 0 nessun limite (vale comunque il limite dell'azienda fissato dal gestore della piattaforma).",
        unit: "richieste", kind: Kind::Int { min: 1, max: 10000, zero_off: true }, default_int: 300, default_text: "", env_fallback: None },
    Param { key: "ai.agente_passi", scope: Scope::Tenant, module: Some("assistant"), section: "Assistente AI",
        label: "Passi massimi dell'agente AI per richiesta",
        help: "Quante volte al massimo l'agente può interrogare il fornitore AI per completare un compito (leggere dati, scrivere, rispondere). Con più passi l'agente svolge compiti più articolati, ma le richieste sono più lunghe e costose.",
        unit: "passi", kind: Kind::Int { min: 1, max: 12, zero_off: false }, default_int: 6, default_text: "", env_fallback: None },
    Param { key: "ai.proposta_validita_min", scope: Scope::Tenant, module: Some("assistant"), section: "Assistente AI",
        label: "Validità di un'azione proposta dall'agente",
        help: "Per quanti minuti un'azione proposta dall'agente (es. creare un intervento o attivare un dispositivo) si può confermare. Dopo va richiesta di nuovo all'agente, così non si conferma per sbaglio una proposta vecchia.",
        unit: "minuti", kind: Kind::Int { min: 5, max: 1440, zero_off: false }, default_int: 30, default_text: "", env_fallback: None },
    Param { key: "ai.anomalie_checkin_giorni", scope: Scope::Tenant, module: Some("assistant"), section: "Assistente AI",
        label: "Analisi AI dei check-in mancati: periodo esaminato",
        help: "L'analisi AI delle anomalie dei check-in guarda i check-in mancati di questi ultimi giorni.",
        unit: "giorni", kind: Kind::Int { min: 1, max: 90, zero_off: false }, default_int: 14, default_text: "", env_fallback: None },
    Param { key: "ai.report_giorni", scope: Scope::Tenant, module: Some("assistant"), section: "Assistente AI",
        label: "Report AI: periodo degli allarmi considerati",
        help: "Un report generato dall'AI usa gli allarmi aperti in questi ultimi giorni.",
        unit: "giorni", kind: Kind::Int { min: 1, max: 365, zero_off: false }, default_int: 30, default_text: "", env_fallback: None },
    // Lotto 2 AI «Centrale» (01/12/2026): storico usato da sintesi e suggerimento di smistamento
    Param { key: "ai.smistamento_storico_giorni", scope: Scope::Tenant, module: Some("assistant"), section: "Assistente AI",
        label: "Sintesi e smistamento AI: allarmi precedenti considerati",
        help: "La «Sintesi AI» e il «Suggerimento di smistamento» di un allarme guardano anche gli allarmi dello stesso lavoratore o dello stesso dispositivo in questi ultimi giorni (quanti e di che tipo). La pagina mostra il periodo usato.",
        unit: "giorni", kind: Kind::Int { min: 1, max: 365, zero_off: false }, default_int: 30, default_text: "", env_fallback: None },
    Param { key: "ai.audio_max_mb", scope: Scope::Tenant, module: Some("assistant"), section: "Assistente AI",
        label: "Nota vocale: dimensione massima",
        help: "Dimensione massima di una nota vocale da trascrivere con l'AI. Una nota più grande viene rifiutata: conviene registrare note brevi.",
        unit: "MB", kind: Kind::Int { min: 1, max: 24, zero_off: false }, default_int: 20, default_text: "", env_fallback: None },
    // ---------------- piattaforma ----------------
    Param { key: "ai.richieste_azienda_giorno", scope: Scope::Platform, module: None, section: "Assistente AI",
        label: "Richieste all'AI per azienda nelle 24 ore",
        help: "Quante richieste ai processi AI ogni azienda può fare al massimo nelle ultime 24 ore, sommando tutte le persone. Tiene sotto controllo i costi del fornitore AI e impedisce che un'azienda esaurisca la quota di tutti. I consumi di ogni azienda si vedono nella sua connessione AI.",
        unit: "richieste", kind: Kind::Int { min: 10, max: 1000000, zero_off: false }, default_int: 5000, default_text: "", env_fallback: None },
    // Lotto 1 AI (P1-6, 01/12/2026): tempi e lunghezze per classe di richiesta (prima 120 s e 800/1024/4096
    // token fissi nel codice: i modelli che ragionano consumavano il limite e la risposta restava vuota)
    Param { key: "ai.attesa_pagina_s", scope: Scope::Platform, module: None, section: "Assistente AI",
        label: "Suggerimenti AI dentro le pagine: attesa massima",
        help: "Le frasi dell'AI dentro le pagine (tecnico suggerito per un intervento, sostituti per un turno, proposta di turni) aspettano il fornitore AI al massimo questi secondi. Poi la pagina mostra subito il consiglio calcolato senza AI, con il motivo: così non resta mai bloccata.",
        unit: "secondi", kind: Kind::Int { min: 5, max: 120, zero_off: false }, default_int: 20, default_text: "", env_fallback: None },
    Param { key: "ai.token_pagina", scope: Scope::Platform, module: None, section: "Assistente AI",
        label: "Suggerimenti AI dentro le pagine: lunghezza massima della risposta",
        help: "Quanti token (pezzi di parola) può scrivere al massimo il fornitore AI per una frase dentro una pagina. I modelli che «ragionano» prima di rispondere consumano token anche per il ragionamento: con un valore troppo basso la risposta resta vuota o si interrompe, e la pagina lo segnala come errore.",
        unit: "token", kind: Kind::Int { min: 256, max: 32768, zero_off: false }, default_int: 2048, default_text: "", env_fallback: None },
    Param { key: "ai.attesa_pulsante_s", scope: Scope::Platform, module: None, section: "Assistente AI",
        label: "Pulsanti AI: attesa massima",
        help: "Quanto si aspetta il fornitore AI quando una persona preme un pulsante AI («Sintesi AI», «Brief AI», analisi, report, domanda all'assistente, «Verifica collegamento»). Oltre, la pagina mostra un errore in parole. Un server lento (es. un server interno senza scheda grafica) può richiedere un valore più alto.",
        unit: "secondi", kind: Kind::Int { min: 10, max: 600, zero_off: false }, default_int: 60, default_text: "", env_fallback: None },
    Param { key: "ai.token_pulsante", scope: Scope::Platform, module: None, section: "Assistente AI",
        label: "Pulsanti AI: lunghezza massima della risposta",
        help: "Quanti token può scrivere al massimo il fornitore AI per un pulsante AI (sintesi, brief, analisi, report). Con i modelli che ragionano serve un valore alto: con 800 token il server interno restituiva spesso risposte vuote.",
        unit: "token", kind: Kind::Int { min: 256, max: 32768, zero_off: false }, default_int: 4096, default_text: "", env_fallback: None },
    Param { key: "ai.attesa_agente_s", scope: Scope::Platform, module: None, section: "Assistente AI",
        label: "Agente AI: attesa massima di ogni passo",
        help: "Quanto si aspetta il fornitore AI a ogni passo dell'agente (ogni volta che legge dati, scrive o risponde). Vale anche il tetto complessivo qui sotto.",
        unit: "secondi", kind: Kind::Int { min: 10, max: 600, zero_off: false }, default_int: 60, default_text: "", env_fallback: None },
    Param { key: "ai.attesa_agente_totale_s", scope: Scope::Platform, module: None, section: "Assistente AI",
        label: "Agente AI: tempo massimo complessivo",
        help: "Tempo massimo di un'intera richiesta all'agente, sommando tutti i passi. Allo scadere l'agente si ferma e la pagina mostra le azioni già fatte e il motivo.",
        unit: "secondi", kind: Kind::Int { min: 30, max: 1800, zero_off: false }, default_int: 180, default_text: "", env_fallback: None },
    // Lotto 4 AI (02/12/2026): memoria breve dell'assistente e dell'agente
    Param { key: "ai.memoria_turni", scope: Scope::Platform, module: None, section: "Assistente AI",
        label: "Assistente e agente AI: domande ricordate nella conversazione",
        help: "Quante domande e risposte precedenti della stessa sessione l'assistente e l'agente ricordano, per capire una domanda che continua la precedente («e domani?»). I testi ricordati sono senza email, telefoni e posizioni, valgono solo per la persona e la sessione e si cancellano all'uscita. Con 0 nessuna memoria.",
        unit: "domande", kind: Kind::Int { min: 0, max: 20, zero_off: true }, default_int: 6, default_text: "", env_fallback: None },
    Param { key: "ai.token_agente", scope: Scope::Platform, module: None, section: "Assistente AI",
        label: "Agente AI: lunghezza massima di ogni risposta",
        help: "Quanti token può scrivere al massimo il fornitore AI a ogni passo dell'agente. Con un valore troppo basso la risposta finale resta vuota o si interrompe, e l'agente lo segnala come errore.",
        unit: "token", kind: Kind::Int { min: 256, max: 32768, zero_off: false }, default_int: 4096, default_text: "", env_fallback: None },
    Param { key: "platform.public_base", scope: Scope::Platform, module: None, section: "Indirizzi",
        label: "Indirizzo pubblico della piattaforma",
        help: "L'indirizzo con cui persone e dispositivi raggiungono YouWorkforce da fuori (es. https://yw.azienda.it). Serve per i link negli SMS e nelle email, negli inviti e per le risposte alle chiamate vocali.",
        unit: "", kind: Kind::Url, default_int: 0, default_text: "", env_fallback: Some("YW_ESC_PUBLIC_BASE") },
    Param { key: "platform.email_domain", scope: Scope::Platform, module: None, section: "Indirizzi",
        label: "Dominio delle email di allarme",
        help: "Dominio usato come mittente e per le risposte alle email di allarme (es. avvisi.azienda.it).",
        unit: "", kind: Kind::Domain, default_int: 0, default_text: "alerts.youworkforce.local", env_fallback: Some("YW_EMAIL_DOMAIN") },
    Param { key: "platform.metno_contact", scope: Scope::Platform, module: None, section: "Meteo",
        label: "Contatto per il servizio meteo MET Norway",
        help: "MET Norway chiede a chi usa le sue previsioni un contatto (email o sito) nell'identificazione delle richieste. Senza contatto le richieste possono essere rifiutate.",
        unit: "", kind: Kind::Text { max: 120 }, default_int: 0, default_text: "", env_fallback: Some("YW_METNO_CONTACT") },
    Param { key: "platform.metno_ciclo_min", scope: Scope::Platform, module: None, section: "Meteo",
        label: "Controllo delle previsioni MET Norway da aggiornare",
        help: "Ogni quanti minuti YouWorkforce controlla quali zone meteo hanno la previsione scaduta e la scarica di nuovo. Le zone non scadute non vengono richieste, come chiede MET Norway.",
        unit: "minuti", kind: Kind::Int { min: 1, max: 60, zero_off: false }, default_int: 5, default_text: "", env_fallback: None },
    // UI-06 (decisione PO 30/11/2026): mappe e ricerca indirizzi, predefinito «nessun servizio esterno»
    Param { key: "mappe.sfondo_url", scope: Scope::Platform, module: None, section: "Mappe e indirizzi",
        label: "Servizio delle mappe (sfondo con strade ed edifici)",
        help: "Indirizzo https delle tessere della mappa, con {z}, {x} e {y} al loro posto, per esempio https://mappe.azienda.it/{z}/{x}/{y}.png. Vuoto (predefinito) = nessun servizio esterno: le mappe di console e app mostrano posizioni, aree e percorsi su uno sfondo neutro senza strade. Con un servizio impostato, ogni browser che apre una mappa scarica le tessere da quel server, che vede l'indirizzo IP e la zona guardata: va indicato nell'informativa privacy. Una chiave d'accesso scritta nell'indirizzo la vede chiunque usi le mappe (è il suo browser a chiamare il servizio): usa una chiave limitata al dominio della console. Le pagine già aperte vanno ricaricate.",
        unit: "", kind: Kind::Template { need: &["{z}", "{x}", "{y}"], example: "https://mappe.azienda.it/{z}/{x}/{y}.png" }, default_int: 0, default_text: "", env_fallback: None },
    Param { key: "mappe.sfondo_crediti", scope: Scope::Platform, module: None, section: "Mappe e indirizzi",
        label: "Crediti dello sfondo delle mappe",
        help: "Testo mostrato in basso a destra sulle mappe, come chiede la licenza del servizio delle mappe (es. «© OpenStreetMap contributors»).",
        unit: "", kind: Kind::Text { max: 200 }, default_int: 0, default_text: "", env_fallback: None },
    Param { key: "mappe.indirizzi_url", scope: Scope::Platform, module: None, section: "Mappe e indirizzi",
        label: "Servizio di ricerca degli indirizzi",
        help: "Indirizzo https di un servizio compatibile con Nominatim (es. https://indirizzi.azienda.it), usato da «Trova sulla mappa dall'indirizzo» (sedi e cantieri) e da «Mostra indirizzo» (ultima posizione di un dispositivo). Vuoto (predefinito) = nessun servizio esterno: questi pulsanti non sono attivi e la posizione si imposta con il segnaposto o con le coordinate. Con un servizio impostato, il browser invia a quel server l'indirizzo cercato o le coordinate del dispositivo: va indicato nell'informativa privacy. Una chiave d'accesso scritta nell'indirizzo la vede chiunque usi la console: usa una chiave limitata al dominio della console.",
        unit: "", kind: Kind::Template { need: &[], example: "https://indirizzi.azienda.it" }, default_int: 0, default_text: "", env_fallback: None },
    Param { key: "mappe.link_esterno", scope: Scope::Platform, module: None, section: "Mappe e indirizzi",
        label: "Pulsante «Apri in mappa»",
        help: "Indirizzo di una mappa esterna con {lat} e {lon} al loro posto, aperto in una nuova scheda solo quando l'operatore preme «Apri in mappa» su un allarme o un dispositivo (es. https://mappe.azienda.it/?mlat={lat}&mlon={lon}). Vuoto (predefinito) = il pulsante non c'è e si usa «Copia coordinate».",
        unit: "", kind: Kind::Template { need: &["{lat}", "{lon}"], example: "https://mappe.azienda.it/?mlat={lat}&mlon={lon}" }, default_int: 0, default_text: "", env_fallback: None },
    // review D5: anche la navigazione dell'app del lavoratore è un servizio esterno, quindi un parametro
    Param { key: "mappe.navigazione_url", scope: Scope::Platform, module: None, section: "Mappe e indirizzi",
        label: "Pulsante «Naviga» dell'app del lavoratore",
        help: "Indirizzo del navigatore aperto quando il lavoratore preme «Naviga» su un intervento, con {lat} e {lon} al posto della destinazione (es. https://navigatore.azienda.it/?dest={lat},{lon}). Vuoto (predefinito) = nessun servizio esterno: il pulsante non c'è e la scheda mostra indirizzo e coordinate del luogo. Con un servizio impostato, il telefono del lavoratore invia a quel server la posizione del luogo di lavoro: va indicato nell'informativa privacy. Vale per i luoghi con coordinate.",
        unit: "", kind: Kind::Template { need: &["{lat}", "{lon}"], example: "https://navigatore.azienda.it/?dest={lat},{lon}" }, default_int: 0, default_text: "", env_fallback: None },
    Param { key: "mappe.percorso_url", scope: Scope::Platform, module: None, section: "Mappe e indirizzi",
        label: "Percorso della giornata nell'app del lavoratore",
        help: "Indirizzo del navigatore per il giro della giornata (deposito, tappe, ritorno al deposito), con {tappe} al posto dell'elenco delle tappe, scritte come lat,lon e separate da «/» (es. https://navigatore.azienda.it/percorso/{tappe}). Vuoto (predefinito) = nessun servizio esterno: il pulsante «Apri il percorso della giornata» non c'è. Con un servizio impostato, il telefono del lavoratore invia a quel server i luoghi della giornata: va indicato nell'informativa privacy.",
        unit: "", kind: Kind::Template { need: &["{tappe}"], example: "https://navigatore.azienda.it/percorso/{tappe}" }, default_int: 0, default_text: "", env_fallback: None },
    // ---------------- piattaforma: sicurezza dell'accesso (Fase P, 29/11/2026; prima valori fissi) ----
    Param { key: "sicurezza.accesso_tentativi_indirizzo", scope: Scope::Platform, module: None, section: "Sicurezza dell'accesso",
        label: "Tentativi sbagliati dallo stesso indirizzo",
        help: "Dopo questi tentativi di accesso sbagliati per la stessa persona dallo stesso indirizzo di rete, quell'indirizzo viene bloccato per i minuti indicati sotto. Rallenta chi prova a indovinare la password.",
        unit: "tentativi", kind: Kind::Int { min: 3, max: 20, zero_off: false }, default_int: 5, default_text: "", env_fallback: None },
    Param { key: "sicurezza.accesso_tentativi_utenza", scope: Scope::Platform, module: None, section: "Sicurezza dell'accesso",
        label: "Tentativi sbagliati sulla stessa persona, da qualsiasi indirizzo",
        help: "Dopo questi tentativi sbagliati sulla stessa persona, anche da indirizzi diversi, le sue password sbagliate vengono segnalate nel registro, respinte e rallentate per i minuti indicati sotto; con la password giusta entra sempre (anche per mandare un SOS). Da solo non limita chi cambia indirizzo a ogni tentativo: per quello vale il limite dallo stesso indirizzo su qualsiasi persona, qui sotto. Conviene che sia più alto del limite per indirizzo.",
        unit: "tentativi", kind: Kind::Int { min: 5, max: 100, zero_off: false }, default_int: 20, default_text: "", env_fallback: None },
    Param { key: "sicurezza.accesso_tentativi_rete", scope: Scope::Platform, module: None, section: "Sicurezza dell'accesso",
        label: "Tentativi sbagliati dallo stesso indirizzo, su qualsiasi persona",
        help: "Dopo questi tentativi sbagliati da uno stesso indirizzo di rete, su qualsiasi persona e azienda, quell'indirizzo viene bloccato del tutto per i minuti indicati sotto. Ferma chi prova password su molte persone. Gli indirizzi IPv6 contano per gruppo (/64), così cambiare indirizzo nella stessa rete non dà nuovi tentativi. Non vale per la macchina stessa. Tienilo alto se molti lavoratori escono su Internet con lo stesso indirizzo (rete aziendale, cantiere).",
        unit: "tentativi", kind: Kind::Int { min: 10, max: 1000, zero_off: false }, default_int: 50, default_text: "", env_fallback: None },
    Param { key: "sicurezza.accesso_blocco_min", scope: Scope::Platform, module: None, section: "Sicurezza dell'accesso",
        label: "Durata del blocco dopo troppi tentativi",
        help: "Per quanti minuti l'accesso resta bloccato. È anche il periodo in cui si contano i tentativi sbagliati. Vale per console, app e superadmin.",
        unit: "minuti", kind: Kind::Int { min: 1, max: 60, zero_off: false }, default_int: 5, default_text: "", env_fallback: None },
    Param { key: "sicurezza.password_min", scope: Scope::Platform, module: None, section: "Sicurezza dell'accesso",
        label: "Lunghezza minima della password scelta dalla persona",
        help: "Quando una persona sceglie o cambia la propria password (dal link di invito o dal suo profilo). Le password già in uso restano valide: la regola vale dal prossimo cambio.",
        unit: "caratteri", kind: Kind::Int { min: 8, max: 64, zero_off: false }, default_int: 10, default_text: "", env_fallback: None },
    Param { key: "sicurezza.password_iniziale_min", scope: Scope::Platform, module: None, section: "Sicurezza dell'accesso",
        label: "Lunghezza minima della password iniziale data da un amministratore",
        help: "Quando un amministratore imposta lui la password di una persona (o dell'amministratore di una nuova azienda) invece di mandare l'invito. Meglio l'invito: così nessuno conosce la password degli altri.",
        unit: "caratteri", kind: Kind::Int { min: 8, max: 64, zero_off: false }, default_int: 8, default_text: "", env_fallback: None },
    Param { key: "sicurezza.password_superadmin_min", scope: Scope::Platform, module: None, section: "Sicurezza dell'accesso",
        label: "Lunghezza minima della password dei superadmin",
        help: "Per gli account superadmin, che vedono tutte le aziende. Non scende sotto 12.",
        unit: "caratteri", kind: Kind::Int { min: 12, max: 64, zero_off: false }, default_int: 12, default_text: "", env_fallback: None },
    Param { key: "sicurezza.invito_giorni", scope: Scope::Platform, module: None, section: "Sicurezza dell'accesso",
        label: "Validità del link di invito",
        help: "Per quanti giorni vale il link con cui una persona sceglie la sua password (invito o nuova password). Si usa una volta sola. Vale per i link creati da ora in poi.",
        unit: "giorni", kind: Kind::Int { min: 1, max: 30, zero_off: false }, default_int: 7, default_text: "", env_fallback: None },
    Param { key: "rete.cookie_sicuri", scope: Scope::Platform, module: None, section: "Rete",
        label: "Cookie di accesso solo su connessione cifrata (HTTPS)",
        help: "Acceso (1, consigliato): il browser manda il cookie di accesso solo su HTTPS, così nessuno lo legge in rete. Fanno eccezione le prove in HTTP su localhost o su un indirizzo IP. Spegnilo (0) solo per provare la console in HTTP con un nome di dominio: in produzione deve restare acceso.",
        unit: "", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 1, default_text: "", env_fallback: None },
    Param { key: "backup.ore_massime", scope: Scope::Platform, module: None, section: "Sigillo privacy e sicurezza",
        label: "Backup: ore massime dall'ultimo riuscito",
        help: "Lo script di backup notturno manda l'esito a YouWorkforce con la chiave creata in Sistema › Sigillo privacy e sicurezza. Se l'ultimo backup riuscito è più vecchio di queste ore (o l'ultimo è fallito), il controllo «Backup della notte riuscito» diventa rosso e il sigillo sparisce. 26 = un backup ogni notte con due ore di margine.",
        unit: "ore", kind: Kind::Int { min: 1, max: 168, zero_off: false }, default_int: 26, default_text: "", env_fallback: None },
    Param { key: "sigillo.richiesto_registro", scope: Scope::Platform, module: None, section: "Sigillo privacy e sicurezza",
        label: "Richiesto per il sigillo: Registro attività integro (catena di impronte)",
        help: "Controllo: il registro attività della piattaforma e di ogni azienda non ha righe modificate o mancanti. Acceso (1, consigliato): se il controllo non è superato il sigillo «Privacy e sicurezza verificate» sparisce. Spento (0): il controllo non toglie il sigillo, ma il suo esito vero resta scritto come «non richiesto» nella finestra «Cosa verifichiamo», qui e nei documenti. Ogni cambio finisce nel registro attività della piattaforma.",
        unit: "1 = richiesto, 0 = non richiesto", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 1, default_text: "", env_fallback: None },
    Param { key: "sigillo.richiesto_conservazione", scope: Scope::Platform, module: None, section: "Sigillo privacy e sicurezza",
        label: "Richiesto per il sigillo: Conservazione dei dati impostata",
        help: "Controllo: ogni azienda ha scelto dopo quanti giorni cancellare i dati (Parametri › Privacy), entro il massimo qui sotto. Acceso (1, consigliato): se il controllo non è superato il sigillo «Privacy e sicurezza verificate» sparisce. Spento (0): il controllo non toglie il sigillo, ma il suo esito vero resta scritto come «non richiesto» nella finestra «Cosa verifichiamo», qui e nei documenti. Ogni cambio finisce nel registro attività della piattaforma.",
        unit: "1 = richiesto, 0 = non richiesto", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 1, default_text: "", env_fallback: None },
    Param { key: "sigillo.richiesto_mfa", scope: Scope::Platform, module: None, section: "Sigillo privacy e sicurezza",
        label: "Richiesto per il sigillo: Secondo fattore per chi amministra",
        help: "Controllo: i superadmin entrano con password e codice dell'app; gli amministratori delle aziende con Autentika. Acceso (1, consigliato): se il controllo non è superato il sigillo «Privacy e sicurezza verificate» sparisce. Spento (0): il controllo non toglie il sigillo, ma il suo esito vero resta scritto come «non richiesto» nella finestra «Cosa verifichiamo», qui e nei documenti. Ogni cambio finisce nel registro attività della piattaforma.",
        unit: "1 = richiesto, 0 = non richiesto", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 1, default_text: "", env_fallback: None },
    Param { key: "sigillo.richiesto_https", scope: Scope::Platform, module: None, section: "Sigillo privacy e sicurezza",
        label: "Richiesto per il sigillo: Collegamento cifrato e cookie sicuri",
        help: "Controllo: l'indirizzo pubblico dell'installazione è in https e i cookie di accesso viaggiano solo cifrati. Acceso (1, consigliato): se il controllo non è superato il sigillo «Privacy e sicurezza verificate» sparisce. Spento (0): il controllo non toglie il sigillo, ma il suo esito vero resta scritto come «non richiesto» nella finestra «Cosa verifichiamo», qui e nei documenti. Ogni cambio finisce nel registro attività della piattaforma.",
        unit: "1 = richiesto, 0 = non richiesto", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 1, default_text: "", env_fallback: None },
    Param { key: "sigillo.richiesto_prova", scope: Scope::Platform, module: None, section: "Sigillo privacy e sicurezza",
        label: "Richiesto per il sigillo: Nessuna modalità di prova attiva",
        help: "Controllo: niente orologio di prova, dati dimostrativi o ricevitore di prova degli allarmi. Acceso (1, consigliato): se il controllo non è superato il sigillo «Privacy e sicurezza verificate» sparisce. Spento (0): il controllo non toglie il sigillo, ma il suo esito vero resta scritto come «non richiesto» nella finestra «Cosa verifichiamo», qui e nei documenti. Ogni cambio finisce nel registro attività della piattaforma.",
        unit: "1 = richiesto, 0 = non richiesto", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 1, default_text: "", env_fallback: None },
    Param { key: "sigillo.richiesto_backup", scope: Scope::Platform, module: None, section: "Sigillo privacy e sicurezza",
        label: "Richiesto per il sigillo: Backup della notte riuscito",
        help: "Controllo: lo script di backup ha inviato un esito riuscito entro le ore indicate sotto. Acceso (1, consigliato): se il controllo non è superato il sigillo «Privacy e sicurezza verificate» sparisce. Spento (0): il controllo non toglie il sigillo, ma il suo esito vero resta scritto come «non richiesto» nella finestra «Cosa verifichiamo», qui e nei documenti. Ogni cambio finisce nel registro attività della piattaforma.",
        unit: "1 = richiesto, 0 = non richiesto", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 1, default_text: "", env_fallback: None },
    Param { key: "sigillo.richiesto_ai_sanitari", scope: Scope::Platform, module: None, section: "Sigillo privacy e sicurezza",
        label: "Richiesto per il sigillo: Dati sanitari all'AI solo su server interno",
        help: "Controllo: se un'azienda usa un server AI dichiarato interno, il suo indirizzo è davvero nella rete interna. Acceso (1, consigliato): se il controllo non è superato il sigillo «Privacy e sicurezza verificate» sparisce. Spento (0): il controllo non toglie il sigillo, ma il suo esito vero resta scritto come «non richiesto» nella finestra «Cosa verifichiamo», qui e nei documenti. Ogni cambio finisce nel registro attività della piattaforma.",
        unit: "1 = richiesto, 0 = non richiesto", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 1, default_text: "", env_fallback: None },
    Param { key: "sigillo.richiesto_canali", scope: Scope::Platform, module: None, section: "Sigillo privacy e sicurezza",
        label: "Richiesto per il sigillo: Nessun canale in chiaro (dispositivi, AI)",
        help: "Controllo: nessuna porta in chiaro per sensori e badge, AI solo su https. Acceso (1, consigliato): se il controllo non è superato il sigillo «Privacy e sicurezza verificate» sparisce. Spento (0): il controllo non toglie il sigillo, ma il suo esito vero resta scritto come «non richiesto» nella finestra «Cosa verifichiamo», qui e nei documenti. Ogni cambio finisce nel registro attività della piattaforma.",
        unit: "1 = richiesto, 0 = non richiesto", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 1, default_text: "", env_fallback: None },
    Param { key: "sigillo.richiesto_prove", scope: Scope::Platform, module: None, section: "Sigillo privacy e sicurezza",
        label: "Richiesto per il sigillo: Prove di privacy e sicurezza della versione superate",
        help: "Controllo: la versione installata ha superato tutte le prove automatiche di privacy e sicurezza. Acceso (1, consigliato): se il controllo non è superato il sigillo «Privacy e sicurezza verificate» sparisce. Spento (0): il controllo non toglie il sigillo, ma il suo esito vero resta scritto come «non richiesto» nella finestra «Cosa verifichiamo», qui e nei documenti. Ogni cambio finisce nel registro attività della piattaforma.",
        unit: "1 = richiesto, 0 = non richiesto", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 1, default_text: "", env_fallback: None },
    Param { key: "sigillo.conservazione_max_giorni", scope: Scope::Platform, module: None, section: "Sigillo privacy e sicurezza",
        label: "Conservazione dei dati: massimo ammesso per il sigillo",
        help: "Il controllo «Conservazione dei dati impostata» è superato solo se l'azienda cancella i dati entro questi giorni. Abbassalo se la tua politica di conservazione è più stretta (es. 730 = due anni).",
        unit: "giorni", kind: Kind::Int { min: 30, max: 3650, zero_off: false }, default_int: 3650, default_text: "", env_fallback: None },
    Param { key: "privacy.conservazione_predefinita_giorni", scope: Scope::Platform, module: None, section: "Privacy",
        label: "Conservazione dei dati proposta alle aziende nuove",
        help: "Quando crei un'azienda, la sua «Conservazione dei dati» (Parametri › Privacy) parte da questo valore: allarmi chiusi, segnalazioni, misure dei sensori e report più vecchi si cancellano da soli. L'azienda può cambiarlo quando vuole. Non tocca le aziende già create. 0 = nessuna proposta (i dati restano finché l'azienda non sceglie).",
        unit: "giorni", kind: Kind::Int { min: 30, max: 3650, zero_off: true }, default_int: 1825, default_text: "", env_fallback: None },
    Param { key: "rete.proxy_fidati", scope: Scope::Platform, module: None, section: "Rete",
        label: "Proxy fidati davanti a YouWorkforce",
        help: "Indirizzi IP dei proxy o bilanciatori dell'installazione, separati da virgole. Solo da questi YouWorkforce accetta l'indirizzo del client che il proxy indica: serve al limite dei tentativi di accesso. Lascia vuoto se non c'è un proxy. Non mettere indirizzi che non controlli: potrebbero fingere qualsiasi indirizzo.",
        unit: "", kind: Kind::IpList, default_int: 0, default_text: "", env_fallback: Some("YW_TRUSTED_PROXIES") },
    // AC-23 (decisione PO 30/11/2026): prima le righe restavano per sempre
    Param { key: "privacy.registro_azienda_eliminata_giorni", scope: Scope::Platform, module: None, section: "Privacy",
        label: "Conservazione del registro attività di un'azienda eliminata",
        help: "Quando un'azienda viene eliminata, il suo registro attività (chi ha fatto cosa, con email delle persone) resta per questi giorni come prova, poi la conservazione automatica lo cancella del tutto. Resta solo l'impronta finale della sua catena di integrità, senza dati personali.",
        unit: "giorni", kind: Kind::Int { min: 30, max: 3650, zero_off: false }, default_int: 365, default_text: "", env_fallback: None },
    Param { key: "dispositivi.tentativi_giorni", scope: Scope::Platform, module: None, section: "Dispositivi",
        label: "Conservazione dei tentativi di collegamento rifiutati",
        help: "Dopo quanti giorni senza nuovi tentativi si cancella un dispositivo sconosciuto o non autorizzato dall'elenco «Tentativi di collegamento».",
        unit: "giorni", kind: Kind::Int { min: 1, max: 365, zero_off: false }, default_int: 30, default_text: "", env_fallback: None },
    Param { key: "dispositivi.orologio_anticipo_s", scope: Scope::Platform, module: None, section: "Dispositivi",
        label: "Tolleranza sull'orologio dei dispositivi",
        help: "Se un dispositivo (sensore o badge) dichiara un orario della misura più avanti di così rispetto all'ora del server, il suo orologio è sbagliato: si usa l'ora di arrivo del dato. Evita che un dispositivo risulti sempre in linea o che le serie si sfalsino.",
        unit: "secondi", kind: Kind::Int { min: 10, max: 3600, zero_off: false }, default_int: 120, default_text: "", env_fallback: None },
    Param { key: "teltonika.connessioni_max", scope: Scope::Platform, module: None, section: "Dispositivi",
        label: "Collegamenti contemporanei dei badge GPS Teltonika",
        help: "Quanti badge o localizzatori Teltonika possono restare collegati insieme. Oltre questo numero i nuovi collegamenti vengono rifiutati, così chi apre collegamenti a vuoto non esaurisce il server. Vale per i nuovi collegamenti.",
        unit: "collegamenti", kind: Kind::Int { min: 10, max: 100000, zero_off: false }, default_int: 5000, default_text: "", env_fallback: Some("YW_TELTONIKA_MAX_CONN") },
    // SG-1 (decisione PO 04/12/2026): ricevitore Teltonika anche cifrato; la porta in chiaro si spegne da qui
    Param { key: "teltonika.chiaro_attivo", scope: Scope::Platform, module: None, section: "Dispositivi",
        label: "Badge GPS Teltonika: porta in chiaro (senza cifratura)",
        help: "1 = i badge Teltonika possono collegarsi anche sulla porta NON cifrata (5027): posizioni, SOS e uomo a terra viaggiano leggibili in rete. 0 = solo la porta cifrata (TLS, 5028), come chiedono le misure ACN e il sigillo «Privacy e sicurezza». PRIMA di spegnerla configura tutti i badge sulla porta cifrata (Teltonika Configurator › GPRS › TLS): spegnendola, i badge collegati in chiaro vengono scollegati entro pochi secondi e quelli non riconfigurati non riescono più a mandare allarmi. Se la porta cifrata non è attiva (manca il certificato del server) non spegnerla.",
        unit: "0 = spenta, 1 = accesa", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 1, default_text: "", env_fallback: None },
    // SG-2 (decisione PO 04/12/2026): verifica in due passaggi confermata dal token di Autentika
    Param { key: "autentika.secondo_fattore", scope: Scope::Platform, module: None, section: "Autentika",
        label: "Valori del token che confermano la verifica in due passaggi",
        help: "Con Autentika attivo, chi amministra un'azienda amministra solo se il token di Autentika conferma la verifica in due passaggi: il campo «amr» contiene uno di questi metodi (RFC 8176: mfa, otp, hwk…) oppure il campo «acr» è uno di questi valori. Senza conferma entra lo stesso ma solo per la gestione degli allarmi, con l'avviso di attivare la verifica sul suo account Autentika. Separati da virgole.",
        unit: "", kind: Kind::Text { max: 300 }, default_int: 0, default_text: "mfa,otp,hwk,swk,sms,tel,fpt,face,iris,retina,sc,vbm", env_fallback: None },
    Param { key: "autentika.acr_richiesto", scope: Scope::Platform, module: None, section: "Autentika",
        label: "Livello di accesso chiesto ad Autentika (acr_values)",
        help: "Se impostato, all'avvio dell'accesso YouWorkforce chiede ad Autentika questo livello (parametro OIDC «acr_values»), per esempio quello con la verifica in due passaggi obbligatoria. Vuoto = nessuna richiesta: decide la configurazione di Autentika. Se il valore che Autentika rimanda nel campo «acr» conferma la verifica, aggiungilo anche ai valori qui sopra.",
        unit: "", kind: Kind::Text { max: 200 }, default_int: 0, default_text: "", env_fallback: None },
    // ---------------- piattaforma: broker MQTT (IO-24 / IO-35, audit 30/11/2026) ----------------
    Param { key: "mqtt.connessioni_max", scope: Scope::Platform, module: None, section: "Broker MQTT dei sensori",
        label: "Collegamenti MQTT contemporanei, in totale",
        help: "Quanti sensori possono restare collegati insieme al broker MQTT, sommando tutte le aziende. Oltre questo numero i nuovi collegamenti vengono rifiutati.",
        unit: "collegamenti", kind: Kind::Int { min: 10, max: 100000, zero_off: false }, default_int: 500, default_text: "", env_fallback: Some("YW_MQTT_MAX_CONN") },
    Param { key: "mqtt.connessioni_per_azienda", scope: Scope::Platform, module: None, section: "Broker MQTT dei sensori",
        label: "Collegamenti MQTT contemporanei per azienda",
        help: "Quanti sensori di una stessa azienda possono restare collegati insieme. Impedisce che un'azienda con molti sensori (o con un sensore difettoso che si ricollega di continuo) occupi i posti di tutte le altre.",
        unit: "collegamenti", kind: Kind::Int { min: 10, max: 100000, zero_off: false }, default_int: 400, default_text: "", env_fallback: None },
    Param { key: "mqtt.attesa_max", scope: Scope::Platform, module: None, section: "Broker MQTT dei sensori",
        label: "Collegamenti MQTT non ancora autenticati",
        help: "Quanti collegamenti possono essere aperti insieme senza aver ancora presentato la credenziale. Un limite basso impedisce a chi apre collegamenti a vuoto di bloccare i sensori veri, che si autenticano subito.",
        unit: "collegamenti", kind: Kind::Int { min: 5, max: 5000, zero_off: false }, default_int: 50, default_text: "", env_fallback: None },
    Param { key: "mqtt.attesa_per_indirizzo", scope: Scope::Platform, module: None, section: "Broker MQTT dei sensori",
        label: "Collegamenti MQTT non autenticati dallo stesso indirizzo",
        help: "Quanti collegamenti senza credenziale può avere aperti insieme uno stesso indirizzo di rete. I sensori autenticati non contano: molti sensori dietro lo stesso router restano ammessi.",
        unit: "collegamenti", kind: Kind::Int { min: 1, max: 1000, zero_off: false }, default_int: 10, default_text: "", env_fallback: None },
    Param { key: "mqtt.attesa_credenziale_s", scope: Scope::Platform, module: None, section: "Broker MQTT dei sensori",
        label: "Tempo per presentare la credenziale",
        help: "Entro quanti secondi dall'apertura un collegamento MQTT deve completare la cifratura (se attiva) e presentare la credenziale. Dopo viene chiuso.",
        unit: "secondi", kind: Kind::Int { min: 1, max: 30, zero_off: false }, default_int: 5, default_text: "", env_fallback: None },
    Param { key: "mqtt.inattivita_s", scope: Scope::Platform, module: None, section: "Broker MQTT dei sensori",
        label: "Chiusura per inattività (sensori senza keepalive)",
        help: "Un sensore che non dichiara un intervallo di keepalive viene scollegato dopo questi secondi senza traffico. Chi lo dichiara viene scollegato dopo una volta e mezza il suo intervallo, come prevede MQTT.",
        unit: "secondi", kind: Kind::Int { min: 60, max: 86400, zero_off: false }, default_int: 600, default_text: "", env_fallback: None },
    Param { key: "mqtt.ricontrollo_credenziale_s", scope: Scope::Platform, module: None, section: "Broker MQTT dei sensori",
        label: "Ricontrollo della credenziale dei sensori collegati",
        help: "Ogni quanti secondi il broker ricontrolla la credenziale di un sensore già collegato. Se è stata revocata o è scaduta, se l'azienda è sospesa o il modulo dispositivi è spento, il collegamento viene chiuso entro questo tempo.",
        unit: "secondi", kind: Kind::Int { min: 10, max: 600, zero_off: false }, default_int: 30, default_text: "", env_fallback: None },
    // GP-20 (decisione PO 30/11/2026): in produzione il broker MQTT accetta solo collegamenti cifrati
    Param { key: "mqtt.chiaro_attivo", scope: Scope::Platform, module: None, section: "Broker MQTT dei sensori",
        label: "Porta MQTT in chiaro (senza cifratura)",
        help: "1 = il broker accetta anche collegamenti NON cifrati sulla porta 1883: la credenziale del sensore viaggia leggibile sulla rete e chi la intercetta può mandare dati falsi. Usalo solo per installazioni di prova o su una rete privata. 0 = solo collegamenti cifrati (TLS, porta 8883), come chiedono le misure ACN. Il cambio vale entro pochi secondi; spegnendola, i sensori collegati in chiaro vengono scollegati.",
        unit: "0 = spenta, 1 = accesa", kind: Kind::Int { min: 0, max: 1, zero_off: true }, default_int: 0, default_text: "", env_fallback: Some("YW_MQTT_PLAIN") },
];

pub fn param(key: &str) -> Option<&'static Param> { PARAMS.iter().find(|p| p.key == key) }

// ---------------- valori della piattaforma: in memoria (letti in punti caldi, es. escalation) ----
static PLATFORM: OnceLock<RwLock<HashMap<String, Value>>> = OnceLock::new();
fn platform() -> &'static RwLock<HashMap<String, Value>> { PLATFORM.get_or_init(|| RwLock::new(HashMap::new())) }

/// Carica i valori della piattaforma: all'avvio, dopo ogni modifica e ogni minuto (altre istanze).
pub async fn load_platform(st: &AppState) {
    let rows = match sqlx::query("SELECT key,value FROM app.platform_settings").fetch_all(&st.owner_pool).await { Ok(r) => r, Err(_) => return };
    let m: HashMap<String, Value> = rows.iter().map(|r| (r.get::<String,_>("key"), r.get::<Value,_>("value"))).collect();
    if let Ok(mut w) = platform().write() { *w = m; }
}

/// Testo di un parametro della piattaforma: DB, poi variabile di installazione, poi predefinito.
/// Vuoto = non impostato.
pub fn platform_text(key: &str) -> String {
    let p = match param(key) { Some(p) => p, None => return String::new() };
    if let Some(v) = platform().read().ok().and_then(|m| m.get(key).and_then(|v| v.as_str().map(String::from))) {
        if !v.trim().is_empty() { return v; }
    }
    if let Some(e) = p.env_fallback { if let Ok(v) = std::env::var(e) { if !v.trim().is_empty() { return v; } } }
    p.default_text.to_string()
}
/// Numero di un parametro della piattaforma: DB, poi variabile di installazione, poi predefinito.
/// Il valore è sempre riportato nei limiti del registro (anche se scritto a mano nel DB).
pub fn platform_int(key: &str) -> i64 {
    let p = match param(key) { Some(p) => p, None => return 0 };
    let v = platform().read().ok().and_then(|m| m.get(key).and_then(|v| v.as_i64()))
        .or_else(|| p.env_fallback.and_then(|e| std::env::var(e).ok()).and_then(|v| env_int(&v)))
        .unwrap_or(p.default_int);
    match p.kind { Kind::Int { min, max, .. } => v.clamp(min, max), _ => v }
}
/// Valore numerico di una variabile d'installazione: numero, oppure on/off (sì/no) per gli interruttori
/// (GP-20: `YW_MQTT_PLAIN=on|off` resta valido come ripiego del parametro «mqtt.chiaro_attivo»).
fn env_int(v: &str) -> Option<i64> {
    let t = v.trim().to_lowercase();
    match t.as_str() { "on" | "si" | "sì" | "true" | "yes" => Some(1), "off" | "no" | "false" => Some(0), _ => t.parse::<i64>().ok() }
}
/// Indirizzi IP di un parametro elenco (voci non valide ignorate).
pub fn platform_ips(key: &str) -> Vec<std::net::IpAddr> {
    platform_text(key).split(',').filter_map(|s| s.trim().parse().ok()).collect()
}
fn platform_source(key: &str) -> &'static str {
    let p = match param(key) { Some(p) => p, None => return "predefinito" };
    if platform().read().ok().map(|m| m.contains_key(key)).unwrap_or(false) { return "piattaforma"; }
    if let Some(e) = p.env_fallback { if std::env::var(e).ok().filter(|v| !v.trim().is_empty()).is_some() { return "installazione"; } }
    "predefinito"
}

/// Numero di un parametro dell'azienda (valore salvato o predefinito del registro).
pub async fn tenant_int(st: &AppState, tid: Uuid, key: &str) -> i64 {
    let def = param(key).map(|p| p.default_int).unwrap_or(0);
    let v: Option<Value> = sqlx::query_scalar("SELECT value FROM app.tenant_settings WHERE tenant_id=$1 AND key=$2")
        .bind(tid).bind(key).fetch_optional(&st.owner_pool).await.ok().flatten();
    v.and_then(|v| v.as_i64()).unwrap_or(def)
}

/// Testo di un parametro dell'azienda (valore salvato o predefinito del registro). Per le scelte, un
/// valore salvato che non è più nell'elenco vale il predefinito.
pub async fn tenant_text(st: &AppState, tid: Uuid, key: &str) -> String {
    let p = match param(key) { Some(p) => p, None => return String::new() };
    let v: Option<Value> = sqlx::query_scalar("SELECT value FROM app.tenant_settings WHERE tenant_id=$1 AND key=$2")
        .bind(tid).bind(key).fetch_optional(&st.owner_pool).await.ok().flatten();
    let v = v.and_then(|v| v.as_str().map(String::from)).filter(|v| !v.trim().is_empty());
    match (p.kind, v) {
        (Kind::Choice { options }, Some(v)) if options.iter().any(|(k, _)| *k == v) => v,
        (Kind::Choice { .. }, _) => p.default_text.to_string(),
        (_, Some(v)) => v,
        (_, None) => p.default_text.to_string(),
    }
}

/// Aziende che hanno un valore diverso da zero per un parametro (es. conservazione dei dati).
pub async fn tenants_with_int(st: &AppState, key: &str) -> Vec<(Uuid, i64)> {
    let rows = sqlx::query("SELECT tenant_id, value FROM app.tenant_settings WHERE key=$1")
        .bind(key).fetch_all(&st.owner_pool).await.unwrap_or_default();
    rows.iter().filter_map(|r| {
        let v = r.get::<Value,_>("value").as_i64()?;
        if v > 0 { Some((r.get::<Uuid,_>("tenant_id"), v)) } else { None }
    }).collect()
}

/// Valida e normalizza un valore inviato dalla UI. Errori in parole, con i limiti.
fn validate(p: &Param, v: &Value) -> Result<Value, String> {
    match p.kind {
        Kind::Int { min, max, zero_off } => {
            let n = v.as_i64().or_else(|| v.as_str().and_then(|s| s.trim().parse::<i64>().ok()))
                .ok_or_else(|| format!("«{}»: serve un numero intero", p.label))?;
            if zero_off && n == 0 { return Ok(json!(0)); }
            if n < min || n > max {
                let extra = if zero_off { " (oppure 0 per disattivare)" } else { "" };
                return Err(format!("«{}»: il valore deve essere tra {min} e {max} {}{extra}", p.label, p.unit));
            }
            Ok(json!(n))
        }
        Kind::Text { max } => {
            let s = v.as_str().ok_or_else(|| format!("«{}»: serve un testo", p.label))?.trim().to_string();
            if s.chars().count() > max { return Err(format!("«{}»: al massimo {max} caratteri", p.label)); }
            if s.chars().any(|c| c.is_control()) { return Err(format!("«{}»: contiene caratteri non ammessi", p.label)); }
            Ok(json!(s))
        }
        Kind::Url => {
            let s = v.as_str().ok_or_else(|| format!("«{}»: serve un indirizzo", p.label))?.trim().trim_end_matches('/').to_string();
            let ok = (s.starts_with("https://") || s.starts_with("http://")) && s.len() <= 200
                && !s.contains(char::is_whitespace) && s.split("://").nth(1).map(|h| !h.is_empty()).unwrap_or(false);
            if !ok { return Err(format!("«{}»: indirizzo non valido, es. https://yw.azienda.it", p.label)); }
            Ok(json!(s))
        }
        Kind::IpList => {
            let s = v.as_str().ok_or_else(|| format!("«{}»: serve un elenco di indirizzi", p.label))?;
            let mut out = vec![];
            for x in s.split(',').map(|x| x.trim()).filter(|x| !x.is_empty()) {
                let ip: std::net::IpAddr = x.parse().map_err(|_| format!("«{}»: «{x}» non è un indirizzo IP, es. 10.0.0.5, 10.0.0.6", p.label))?;
                if ip.is_unspecified() { return Err(format!("«{}»: «{x}» non è ammesso", p.label)); }
                out.push(ip.to_string());
            }
            if out.len() > 20 { return Err(format!("«{}»: al massimo 20 indirizzi", p.label)); }
            Ok(json!(out.join(", ")))
        }
        Kind::Template { need, example } => {
            let s = v.as_str().ok_or_else(|| format!("«{}»: serve un indirizzo", p.label))?.trim().trim_end_matches('/').to_string();
            let bad = || format!("«{}»: indirizzo non valido, es. {example}", p.label);
            if s.len() > 300 || s.chars().any(|c| c.is_whitespace() || c.is_control() || "\"'<>\\`".contains(c)) { return Err(bad()); }
            if !s.starts_with("https://") { return Err(format!("«{}»: serve un indirizzo https (cifrato), es. {example}", p.label)); }
            if service_origin(&s).is_none() { return Err(bad()); }
            if let Some(m) = need.iter().find(|n| !s.contains(**n)) { return Err(format!("«{}»: manca {m}, es. {example}", p.label)); }
            Ok(json!(s))
        }
        Kind::Domain => {
            let s = v.as_str().ok_or_else(|| format!("«{}»: serve un dominio", p.label))?.trim().to_lowercase();
            let ok = s.len() <= 120 && s.contains('.') && !s.starts_with('.') && !s.ends_with('.')
                && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-');
            if !ok { return Err(format!("«{}»: dominio non valido, es. avvisi.azienda.it", p.label)); }
            Ok(json!(s))
        }
        Kind::Choice { options } => {
            let s = v.as_str().ok_or_else(|| format!("«{}»: scegli una voce dall'elenco", p.label))?.trim();
            if !options.iter().any(|(k, _)| *k == s) {
                let names: Vec<&str> = options.iter().map(|(_, l)| *l).collect();
                return Err(format!("«{}»: scegli una di queste voci: {}", p.label, names.join(", ")));
            }
            Ok(json!(s))
        }
    }
}

fn kind_json(k: &Kind) -> Value {
    match *k {
        Kind::Int { min, max, zero_off } => json!({"type":"int","min":min,"max":max,"zero_off":zero_off}),
        Kind::Text { max } => json!({"type":"text","max":max}),
        Kind::Url => json!({"type":"url"}),
        Kind::Domain => json!({"type":"domain"}),
        Kind::IpList => json!({"type":"iplist"}),
        Kind::Template { example, .. } => json!({"type":"template","example":example,"empty":"nessun servizio esterno"}),
        Kind::Choice { options } => json!({"type":"choice","options": options.iter().map(|(v, l)| json!({"value":v,"label":l})).collect::<Vec<_>>()}),
    }
}
fn default_json(p: &Param) -> Value {
    match p.kind { Kind::Int { .. } => json!(p.default_int), _ => json!(p.default_text) }
}

// ---------------- API azienda ----------------
pub async fn tenant_settings_get(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "settings.manage")?;
    let tid = s.tenant_id.unwrap();
    let rows = sqlx::query("SELECT key,value,updated_by,updated_at FROM app.tenant_settings WHERE tenant_id=$1")
        .bind(tid).fetch_all(&st.owner_pool).await.map_err(ise)?;
    let saved: HashMap<String, (Value, Option<String>, chrono::DateTime<chrono::Utc>)> = rows.iter()
        .map(|r| (r.get("key"), (r.get("value"), r.get("updated_by"), r.get("updated_at")))).collect();
    let mut out = vec![];
    for p in PARAMS.iter().filter(|p| p.scope == Scope::Tenant) {
        if let Some(m) = p.module { if !module_active(&st, tid, m).await { continue; } }
        let sv = saved.get(p.key);
        out.push(json!({"key":p.key,"section":p.section,"label":p.label,"help":p.help,"unit":p.unit,
            "kind":kind_json(&p.kind),"default":default_json(p),
            "value": sv.map(|x| x.0.clone()).unwrap_or_else(|| default_json(p)),
            "custom": sv.is_some(), "updated_by": sv.and_then(|x| x.1.clone()), "updated_at": sv.map(|x| x.2)}));
    }
    Ok(Json(json!({"params": out})))
}

#[derive(Deserialize)] pub struct SetReq { pub key: String, #[serde(default)] pub value: Option<Value> }

pub async fn tenant_settings_set(State(st): State<AppState>, h: HeaderMap, Json(b): Json<SetReq>) -> R {
    let s = require_tenant(&st, &h).await?; require_cap(&s, "settings.manage")?;
    let tid = s.tenant_id.unwrap();
    let p = param(&b.key).filter(|p| p.scope == Scope::Tenant).ok_or_else(|| err(StatusCode::BAD_REQUEST, "parametro sconosciuto"))?;
    if let Some(m) = p.module { if !module_active(&st, tid, m).await { return Err(err(StatusCode::FORBIDDEN, "il modulo di questo parametro non è attivo")); } }
    match b.value.as_ref().filter(|v| !v.is_null()) {
        None => {
            sqlx::query("DELETE FROM app.tenant_settings WHERE tenant_id=$1 AND key=$2").bind(tid).bind(p.key)
                .execute(&st.owner_pool).await.map_err(ise)?;
            audit(&st, tid, &s.email, "setting_reset", json!({"key":p.key})).await;
        }
        Some(v) => {
            let val = validate(p, v).map_err(|e| err(StatusCode::BAD_REQUEST, &e))?;
            sqlx::query("INSERT INTO app.tenant_settings(tenant_id,key,value,updated_by) VALUES($1,$2,$3,$4)
                    ON CONFLICT (tenant_id,key) DO UPDATE SET value=EXCLUDED.value, updated_by=EXCLUDED.updated_by, updated_at=now()")
                .bind(tid).bind(p.key).bind(&val).bind(&s.email).execute(&st.owner_pool).await.map_err(ise)?;
            audit(&st, tid, &s.email, "setting_set", json!({"key":p.key,"value":val})).await;
        }
    }
    // la conservazione è un controllo del sigillo: l'esito si aggiorna subito
    if p.key == "privacy.retention_days" { Box::pin(crate::compliance::recompute_tenant(&st, tid)).await; }
    tenant_settings_get(State(st), h).await
}

// ---------------- API piattaforma (superadmin) ----------------
pub async fn platform_settings_get(State(st): State<AppState>, h: HeaderMap) -> R {
    require_super(&st, &h).await?;
    let rows = sqlx::query("SELECT key,updated_by,updated_at FROM app.platform_settings").fetch_all(&st.owner_pool).await.map_err(ise)?;
    let meta: HashMap<String, (Option<String>, chrono::DateTime<chrono::Utc>)> = rows.iter()
        .map(|r| (r.get("key"), (r.get("updated_by"), r.get("updated_at")))).collect();
    let out: Vec<Value> = PARAMS.iter().filter(|p| p.scope == Scope::Platform).map(|p| {
        let m = meta.get(p.key);
        json!({"key":p.key,"section":p.section,"label":p.label,"help":p.help,"unit":p.unit,
            "kind":kind_json(&p.kind),"default":default_json(p),
            "value": match p.kind { Kind::Int { .. } => json!(platform_int(p.key)), _ => json!(platform_text(p.key)) },
            "source":platform_source(p.key),"custom":m.is_some(),
            "updated_by":m.and_then(|x| x.0.clone()),"updated_at":m.map(|x| x.1)})
    }).collect();
    Ok(Json(json!({"params": out})))
}

pub async fn platform_settings_set(State(st): State<AppState>, h: HeaderMap, Json(b): Json<SetReq>) -> R {
    let sa = require_super(&st, &h).await?;
    let p = param(&b.key).filter(|p| p.scope == Scope::Platform).ok_or_else(|| err(StatusCode::BAD_REQUEST, "parametro sconosciuto"))?;
    let actor = format!("superadmin:{}", sa.email);
    let empty = b.value.as_ref().map(|v| v.is_null() || v.as_str().map(|s| s.trim().is_empty()).unwrap_or(false)).unwrap_or(true);
    if empty {
        sqlx::query("DELETE FROM app.platform_settings WHERE key=$1").bind(p.key).execute(&st.owner_pool).await.map_err(ise)?;
    } else {
        let val = validate(p, b.value.as_ref().unwrap()).map_err(|e| err(StatusCode::BAD_REQUEST, &e))?;
        sqlx::query("INSERT INTO app.platform_settings(key,value,updated_by) VALUES($1,$2,$3)
                ON CONFLICT (key) DO UPDATE SET value=EXCLUDED.value, updated_by=EXCLUDED.updated_by, updated_at=now()")
            .bind(p.key).bind(&val).bind(&actor).execute(&st.owner_pool).await.map_err(ise)?;
    }
    // i numeri si scrivono nel registro (regole del sigillo, limiti); i testi no: un indirizzo di
    // servizio può contenere una chiave d'accesso
    let mut det = json!({"key":p.key,"set":!empty});
    if let (Kind::Int { .. }, false) = (p.kind, empty) { det["value"] = validate(p, b.value.as_ref().unwrap()).unwrap_or(Value::Null); }
    let _ = sqlx::query("INSERT INTO app.audit_log(tenant_id,actor,action,detail) VALUES(NULL,$1,'platform_setting_set',$2)")
        .bind(&actor).bind(det).execute(&st.owner_pool).await;
    load_platform(&st).await;
    if crate::compliance::affects_seal(p.key) {
        Box::pin(crate::compliance::recompute_platform(&st)).await;
        if p.key == "sigillo.conservazione_max_giorni" {
            let st2 = st.clone();
            tokio::spawn(async move { Box::pin(crate::compliance::recompute_tenants(&st2)).await; });
        }
    }
    platform_settings_get(State(st), h).await
}

/// GET /api/policy — pubblico (anche senza accesso: pagina di invito): le regole che le pagine
/// devono mostrare, così i testi «almeno N caratteri» e «vale N giorni» non sono scritti a mano.
pub async fn public_policy() -> R {
    Ok(Json(json!({
        "password_min": platform_int("sicurezza.password_min"),
        "password_initial_min": platform_int("sicurezza.password_iniziale_min"),
        "password_superadmin_min": platform_int("sicurezza.password_superadmin_min"),
        "invite_days": platform_int("sicurezza.invito_giorni"),
    })))
}

/// UI-06: origine (https://server[:porta]) di un indirizzo di servizio; None se il server non è un
/// nome/indirizzo semplice (segnaposto come {s}, credenziali, caratteri strani): così l'origine si può
/// mettere tale e quale nella Content-Security-Policy della console.
pub fn service_origin(url: &str) -> Option<String> {
    let rest = url.strip_prefix("https://")?;
    let host = rest.split(['/', '?', '#']).next().unwrap_or("");
    let (name, port) = match host.rsplit_once(':') { Some((n, p)) => (n, Some(p)), None => (host, None) };
    let name_ok = !name.is_empty() && name.len() <= 253 && !name.starts_with('.') && !name.ends_with('.') && !name.starts_with('-')
        && name.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-');
    let port_ok = port.map(|p| !p.is_empty() && p.len() <= 5 && p.chars().all(|c| c.is_ascii_digit())
        && p.parse::<u32>().map(|n| n > 0 && n < 65536).unwrap_or(false)).unwrap_or(true);
    if name_ok && port_ok { Some(format!("https://{}", host.to_ascii_lowercase())) } else { None }
}

/// Indirizzo di un servizio impostato, solo se valido (origine https semplice); altrimenti None.
pub fn service_url(key: &str) -> Option<String> {
    let v = platform_text(key);
    service_origin(&v).map(|_| v)
}
fn map_csp() -> Value {
    let t_or = service_url("mappe.sfondo_url").and_then(|u| service_origin(&u));
    let g_or = service_url("mappe.indirizzi_url").and_then(|u| service_origin(&u));
    let img: Vec<String> = t_or.iter().cloned().collect();
    let mut connect: Vec<String> = g_or.iter().cloned().collect();
    if let Some(t) = &t_or { if !connect.contains(t) { connect.push(t.clone()); } }
    json!({"img": img, "connect": connect})
}

/// GET /api/map-services — pubblico: lo legge il server della console per la sua CSP. Solo le
/// ORIGINI dei server ammessi (https://server[:porta]), mai gli indirizzi completi: una chiave
/// d'accesso scritta nell'indirizzo del servizio non deve essere leggibile da chiunque (review D5).
pub async fn map_services() -> R {
    Ok(Json(json!({"csp": map_csp()})))
}

/// GET /api/map-services/config — con accesso (persona di un'azienda o superadmin): gli indirizzi
/// completi dei servizi di mappe e indirizzi impostati dal superadmin, che il browser usa per
/// sfondo, ricerca indirizzi, «Apri in mappa» e «Naviga». Predefinito: nessuno (UI-06).
pub async fn map_services_config(State(st): State<AppState>, h: HeaderMap) -> R {
    let s = crate::api::session_of(&st, &h).await.ok_or_else(|| err(StatusCode::UNAUTHORIZED, "no session"))?;
    if !(s.is_super || s.tenant_id.is_some()) { return Err(err(StatusCode::FORBIDDEN, "accesso richiesto")); }
    let tiles_v = match service_url("mappe.sfondo_url") {
        Some(u) => json!({"url": u, "attribution": platform_text("mappe.sfondo_crediti")}), None => Value::Null };
    let geo_v = match service_url("mappe.indirizzi_url") { Some(u) => json!({"url": u}), None => Value::Null };
    Ok(Json(json!({"tiles": tiles_v, "geocoding": geo_v, "link": service_url("mappe.link_esterno"),
        "nav": service_url("mappe.navigazione_url"), "csp": map_csp()})))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn registry_keys_unique_and_well_formed() {
        let mut seen = std::collections::HashSet::new();
        for p in PARAMS {
            assert!(seen.insert(p.key), "chiave duplicata {}", p.key);
            let ok = p.key.split_once('.').map(|(a, b)| !a.is_empty() && !b.is_empty()
                && p.key.chars().all(|c| c.is_ascii_lowercase() || c == '_' || c == '.')
                && !b.contains('.')).unwrap_or(false);  // un solo punto: vincolo del DB su platform_settings
            assert!(ok, "chiave non valida {}", p.key);
            if let Kind::Int { min, max, zero_off } = p.kind {
                assert!(min <= max);
                assert!((p.default_int >= min && p.default_int <= max) || (zero_off && p.default_int == 0), "predefinito fuori limiti {}", p.key);
            }
            if let Kind::Choice { options } = p.kind {
                assert!(options.iter().any(|(k, _)| *k == p.default_text), "predefinito non tra le voci {}", p.key);
            }
            assert!(p.env_fallback.is_none() || p.scope == Scope::Platform, "fallback env solo per la piattaforma: {}", p.key);
        }
    }
    #[test]
    fn validation_in_words() {
        let r = param("cantieri.presence_radius_m").unwrap();
        assert_eq!(validate(r, &json!(800)).unwrap(), json!(800));
        assert!(validate(r, &json!(10)).unwrap_err().contains("tra 50 e 5000"));
        assert!(validate(r, &json!(0)).is_err());
        let ret = param("privacy.retention_days").unwrap();
        assert_eq!(validate(ret, &json!(0)).unwrap(), json!(0));
        assert!(validate(ret, &json!(5)).unwrap_err().contains("oppure 0"));
        let u = param("platform.public_base").unwrap();
        assert_eq!(validate(u, &json!("https://yw.azienda.it/")).unwrap(), json!("https://yw.azienda.it"));
        assert!(validate(u, &json!("yw.azienda.it")).is_err());
        let d = param("platform.email_domain").unwrap();
        assert!(validate(d, &json!("avvisi.azienda.it")).is_ok());
        assert!(validate(d, &json!("bad domain")).is_err());
        let ips = param("rete.proxy_fidati").unwrap();
        assert_eq!(validate(ips, &json!(" 10.0.0.5,10.0.0.6 ")).unwrap(), json!("10.0.0.5, 10.0.0.6"));
        assert!(validate(ips, &json!("10.0.0.5, proxy.local")).unwrap_err().contains("non è un indirizzo IP"));
        assert!(validate(ips, &json!("0.0.0.0")).is_err());
        // GP-20: interruttore 0/1 e variabile d'installazione on/off
        let pl = param("mqtt.chiaro_attivo").unwrap();
        assert_eq!(pl.default_int, 0, "MQTT in chiaro spento di base");
        assert_eq!(validate(pl, &json!(1)).unwrap(), json!(1));
        assert!(validate(pl, &json!(2)).is_err());
        assert_eq!(env_int("on"), Some(1)); assert_eq!(env_int("OFF"), Some(0)); assert_eq!(env_int("1"), Some(1)); assert_eq!(env_int("boh"), None);
        assert_eq!(param("iot.rientro_campioni").unwrap().default_int, 3);
        // SG-4: lingua dei documenti, solo voci dell'elenco
        let dl = param("documenti.lingua").unwrap();
        assert_eq!(validate(dl, &json!("en")).unwrap(), json!("en"));
        assert!(validate(dl, &json!("fr")).unwrap_err().contains("Italiano, English"));
        assert!(validate(dl, &json!(1)).is_err());
        // M4: come lavorano le squadre, predefinito «Come oggi»
        let ms = param("campo.modo_squadre").unwrap();
        assert_eq!(ms.default_text, "come_oggi");
        assert_eq!(validate(ms, &json!("ognuno")).unwrap(), json!("ognuno"));
        assert!(validate(ms, &json!("tutti")).unwrap_err().contains("Un telefono per squadra"));
        // superadmin: mai sotto 12
        assert!(validate(param("sicurezza.password_superadmin_min").unwrap(), &json!(8)).is_err());
        // UI-06: servizi di mappe e indirizzi, predefinito nessuno, solo https con server semplice
        let t = param("mappe.sfondo_url").unwrap();
        assert_eq!(t.default_text, "");
        assert_eq!(validate(t, &json!("https://mappe.azienda.it/{z}/{x}/{y}.png")).unwrap(), json!("https://mappe.azienda.it/{z}/{x}/{y}.png"));
        assert!(validate(t, &json!("http://mappe.azienda.it/{z}/{x}/{y}.png")).unwrap_err().contains("https"));
        assert!(validate(t, &json!("https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png")).is_err());
        assert!(validate(t, &json!("https://mappe.azienda.it/{z}/{x}.png")).unwrap_err().contains("{y}"));
        assert!(validate(t, &json!("https://user:pw@mappe.azienda.it/{z}/{x}/{y}.png")).is_err());
        assert_eq!(service_origin("https://mappe.azienda.it/{z}/{x}/{y}.png;script-src").as_deref(), Some("https://mappe.azienda.it"), "nella CSP va solo l'origine");
        assert!(validate(t, &json!("https://mappe.azienda.it/{z}/{x}/{y}.png 'unsafe-eval'")).is_err());
        let g = param("mappe.indirizzi_url").unwrap();
        assert_eq!(validate(g, &json!("https://indirizzi.azienda.it/")).unwrap(), json!("https://indirizzi.azienda.it"));
        assert!(validate(param("mappe.link_esterno").unwrap(), &json!("https://m.it/?a={lat}")).unwrap_err().contains("{lon}"));
        assert_eq!(service_origin("https://Mappe.Azienda.it:8443/{z}/{x}/{y}.png").as_deref(), Some("https://mappe.azienda.it:8443"));
        // review D5: navigazione e percorso dell'app sono parametri, predefinito nessun servizio
        let n = param("mappe.navigazione_url").unwrap();
        assert!(n.scope == Scope::Platform && n.default_text.is_empty());
        assert!(validate(n, &json!("https://nav.azienda.it/?d={lat}")).unwrap_err().contains("{lon}"));
        let pr = param("mappe.percorso_url").unwrap();
        assert!(pr.scope == Scope::Platform && pr.default_text.is_empty());
        assert!(validate(pr, &json!("https://nav.azienda.it/percorso")).unwrap_err().contains("{tappe}"));
        assert!(validate(pr, &json!("https://nav.azienda.it/percorso/{tappe}")).is_ok());
        assert_eq!(service_origin("https://a.it?x=1").as_deref(), Some("https://a.it"));
        assert!(service_origin("https://a.it:99999/x").is_none());
        assert!(service_origin("http://a.it/x").is_none());
        assert!(service_origin("").is_none());
        let r = param("sicurezza.allarme_ripeti_s").unwrap();
        assert_eq!(r.default_int, 10);
        assert!(validate(r, &json!(0)).is_err(), "il suono ripetuto non si spegne");
    }
}
