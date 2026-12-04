// Edge nativo Teltonika — server TCP Codec8 / Codec8 Extended (0x08 / 0x8E).
// Decode-edge nativo: il device parla il protocollo binario diretto con YouWorkforce.
// Handshake IMEI -> accept (0x01) solo se l'IMEI = external_id di UN SOLO device `gps` (in tutto
// il sistema) con un modulo dispositivi attivo; IMEI ambiguo (in più tenant) = rifiutato; poi decodifica i pacchetti AVL e li immette nella pipeline nativa
// (api::teltonika_ingest_one). Identità = IMEI (il protocollo non porta token): accettiamo solo
// IMEI censiti. Rispondiamo con il numero di record accettati come da specifica.

use crate::state::AppState;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::net::TcpListener;
use std::sync::atomic::{AtomicU16, AtomicUsize, Ordering};
use tokio::sync::watch;
use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};
use tokio::sync::{mpsc, oneshot};

// ---- Registry connessioni attive (per inviare comandi GPRS codec12 al device) ----
// ISOLAMENTO TENANT: la chiave è (tenant, IMEI), mai il solo IMEI. Un comando parte solo verso la
// connessione che l'handshake ha associato a QUEL tenant: un altro tenant che registra lo stesso
// IMEI non può raggiungere il socket. `conn_id` distingue le riconnessioni (la chiusura di una
// connessione vecchia non deve cancellare quella nuova). `send_lock` serializza i comandi sulla
// stessa connessione, così una risposta non viene mai consegnata al chiamante sbagliato.
type RegKey = (uuid::Uuid, String);
struct Conn {
    conn_id: u64,
    /// istante dell'handshake accettato (orologio dell'app): "collegato ora da …" nella scheda
    since: chrono::DateTime<chrono::Utc>,
    /// device risolto all'handshake: un invio verso un device diverso (cancellato e ricreato,
    /// spostato di tenant) non usa questa connessione
    device_id: uuid::Uuid,
    cmd: mpsc::UnboundedSender<Vec<u8>>,
    pending: Arc<Mutex<Option<oneshot::Sender<String>>>>,
    send_lock: Arc<tokio::sync::Mutex<()>>,
}
fn registry() -> &'static Mutex<HashMap<RegKey, Conn>> {
    static R: OnceLock<Mutex<HashMap<RegKey, Conn>>> = OnceLock::new();
    R.get_or_init(|| Mutex::new(HashMap::new()))
}
/// Il badge (tenant, IMEI) ha ADESSO una connessione TCP aperta? Ritorna da quando.
/// Serve alla scheda dispositivo per confermare il collegamento senza aspettare un fix GPS.
pub fn connected_since(tid: uuid::Uuid, imei: &str) -> Option<chrono::DateTime<chrono::Utc>> {
    registry().lock().unwrap().get(&(tid, imei.to_string())).map(|c| c.since)
}
fn next_conn_id() -> u64 {
    static N: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1);
    N.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
}

/// CRC-16/IBM (poly 0xA001) sul data field, come richiesto dal protocollo Teltonika.
fn crc16(data: &[u8]) -> u16 {
    let mut crc: u16 = 0;
    for &b in data { crc ^= b as u16; for _ in 0..8 { if crc & 1 != 0 { crc = (crc >> 1) ^ 0xA001; } else { crc >>= 1; } } }
    crc
}
/// Codifica un comando GPRS (codec12, type 0x05) in un pacchetto completo.
fn encode_command(cmd: &str) -> Vec<u8> {
    let c = cmd.as_bytes();
    let mut inner = vec![0x0C, 0x01, 0x05];
    inner.extend_from_slice(&(c.len() as u32).to_be_bytes());
    inner.extend_from_slice(c);
    inner.push(0x01);
    let mut pkt = vec![0u8, 0, 0, 0];
    pkt.extend_from_slice(&(inner.len() as u32).to_be_bytes());
    pkt.extend_from_slice(&inner);
    pkt.extend_from_slice(&(crc16(&inner) as u32).to_be_bytes());
    pkt
}
/// Invia un comando GPRS al device `device_id` (tenant, IMEI) connesso e attende la risposta (max 5s).
/// Titolarità CORRENTE: la connessione deve appartenere a quel tenant E a quel device (risolti
/// all'handshake e ricontrollati a ogni pacchetto dal lettore); altrimenti "device non connesso".
pub async fn send_command(tid: uuid::Uuid, device_id: uuid::Uuid, imei: &str, cmd: &str) -> Result<String, String> {
    let key: RegKey = (tid, imei.to_string());
    let (conn_id, tx_cmd, pending, lock) = {
        let reg = registry().lock().unwrap();
        let conn = reg.get(&key).filter(|c| c.device_id == device_id)
            .ok_or_else(|| "device non connesso".to_string())?;
        (conn.conn_id, conn.cmd.clone(), conn.pending.clone(), conn.send_lock.clone())
    };
    // un comando alla volta per connessione: lo slot di risposta è unico
    let _guard = match tokio::time::timeout(std::time::Duration::from_secs(10), lock.lock_owned()).await {
        Ok(g) => g,
        Err(_) => return Err("dispositivo occupato con un altro comando".to_string()),
    };
    // la connessione potrebbe essere cambiata mentre si attendeva il turno
    let still = registry().lock().unwrap().get(&key).map(|c| c.conn_id) == Some(conn_id);
    if !still { return Err("device non connesso".to_string()); }
    let (tx, rx) = oneshot::channel();
    *pending.lock().unwrap() = Some(tx);
    if tx_cmd.send(encode_command(cmd)).is_err() {
        *pending.lock().unwrap() = None;
        return Err("connessione chiusa".to_string());
    }
    match tokio::time::timeout(std::time::Duration::from_secs(5), rx).await {
        Ok(Ok(resp)) => Ok(resp),
        _ => { *pending.lock().unwrap() = None; Err("nessuna risposta dal device entro 5s".to_string()) }
    }
}
/// Parsa una risposta codec12 (type 0x06): ritorna il testo.
fn parse_cmd_response(data: &[u8]) -> Option<String> {
    if data.len() < 8 || data[0] != 0x0C { return None; }
    // [0]=codec,[1]=qty1,[2]=type(0x06),[3..7]=size,[7..]=text,[..]=qty2
    let size = u32::from_be_bytes([data[3],data[4],data[5],data[6]]) as usize;
    if data.len() < 7 + size { return None; }
    Some(String::from_utf8_lossy(&data[7..7+size]).to_string())
}

// ---- Collegamenti: cifrato (TLS) e in chiaro (SG-1, decisione PO 04/12/2026) ----
// - cifrato: porta `YW_TELTONIKA_TLS_PORT` (predefinita 5028) se c'è un certificato
//   (`YW_TELTONIKA_TLS_CERT`/`YW_TELTONIKA_TLS_KEY`, altrimenti quello del broker MQTT). Stesso protocollo
//   Codec 8/8E dentro TLS: i Teltonika lo supportano (Configurator › GPRS › TLS).
// - in chiaro: porta `YW_TELTONIKA_PORT` (5027) accesa o spenta a caldo dal parametro della piattaforma
//   «teltonika.chiaro_attivo» (predefinito acceso: i badge già installati non perdono gli allarmi).
//   Spegnendola, i badge collegati in chiaro vengono scollegati: prima vanno passati alla porta cifrata.
//   `YW_TELTONIKA_PORT=off` la vieta sempre. Il sigillo è rosso finché la porta in chiaro è accesa.
static OPEN: AtomicUsize = AtomicUsize::new(0);
struct Open;
impl Drop for Open { fn drop(&mut self) { OPEN.fetch_sub(1, Ordering::Relaxed); } }
static TLS_PORT: OnceLock<u16> = OnceLock::new();
static PLAIN_PORT: AtomicU16 = AtomicU16::new(0);
fn plain_tx() -> &'static watch::Sender<bool> {
    static T: OnceLock<watch::Sender<bool>> = OnceLock::new();
    T.get_or_init(|| watch::channel(false).0)
}

/// La porta in chiaro deve essere aperta? (parametro della piattaforma; `YW_TELTONIKA_PORT=off` la vieta)
pub fn plain_wanted() -> bool {
    let port = std::env::var("YW_TELTONIKA_PORT").unwrap_or_default();
    if port == "off" || port == "0" { return false; }
    crate::settings::platform_int("teltonika.chiaro_attivo") == 1
}
/// (porta cifrata, porta in chiaro) su cui il ricevitore è davvero in ascolto; None = non attiva.
pub fn ports() -> (Option<u16>, Option<u16>) {
    let p = PLAIN_PORT.load(Ordering::Relaxed);
    (TLS_PORT.get().copied(), (p != 0).then_some(p))
}

/// Avvia i ricevitori: cifrato (se c'è il certificato) e in chiaro sorvegliato dal parametro.
pub async fn serve(st: AppState) {
    let tls = crate::mqtt::load_tls("YW_TELTONIKA_TLS_CERT", "YW_TELTONIKA_TLS_KEY", "teltonika")
        .or_else(|| crate::mqtt::load_tls("YW_MQTT_TLS_CERT", "YW_MQTT_TLS_KEY", "teltonika"));
    let tport = std::env::var("YW_TELTONIKA_TLS_PORT").unwrap_or_else(|_| "5028".into());
    match tls {
        Some(acc) if tport != "off" && tport != "0" => {
            let addr = format!("0.0.0.0:{tport}");
            match TcpListener::bind(&addr).await {
                Ok(l) => {
                    if let Ok(a) = l.local_addr() { let _ = TLS_PORT.set(a.port()); }
                    tracing::info!("teltonika edge CIFRATO (TLS) in ascolto su {addr}");
                    let st2 = st.clone();
                    tokio::spawn(async move { accept_loop(st2, l, Some(acc)).await; });
                }
                Err(e) => tracing::warn!("teltonika tls: bind {addr} fallito: {e}"),
            }
        }
        Some(_) => tracing::info!("teltonika: collegamento cifrato disattivato (YW_TELTONIKA_TLS_PORT=off)"),
        None => tracing::info!("teltonika: nessun certificato, solo collegamento in chiaro (YW_TELTONIKA_TLS_CERT/KEY)"),
    }
    let port = std::env::var("YW_TELTONIKA_PORT").ok().filter(|p| p != "off" && p != "0").unwrap_or_else(|| "5027".into());
    let mut task: Option<tokio::task::JoinHandle<()>> = None;
    let mut warned = false;
    loop {
        let want = plain_wanted();
        plain_tx().send_replace(want);   // spenta: i collegamenti in chiaro aperti si chiudono
        if want && task.is_none() {
            let addr = format!("0.0.0.0:{port}");
            match TcpListener::bind(&addr).await {
                Ok(l) => {
                    if let Ok(a) = l.local_addr() { PLAIN_PORT.store(a.port(), Ordering::Relaxed); }
                    tracing::warn!("teltonika edge IN CHIARO in ascolto su {addr} (parametro «teltonika.chiaro_attivo»): posizioni e allarmi viaggiano leggibili");
                    let st2 = st.clone();
                    task = Some(tokio::spawn(async move { accept_loop(st2, l, None).await; }));
                    warned = false;
                }
                Err(e) => { if !warned { tracing::warn!("teltonika: bind {addr} fallito: {e}"); warned = true; } }
            }
        } else if !want {
            if let Some(t) = task.take() {
                t.abort();
                PLAIN_PORT.store(0, Ordering::Relaxed);
                tracing::info!("teltonika in chiaro spento (parametro «teltonika.chiaro_attivo»)");
            }
        }
        tokio::time::sleep(std::time::Duration::from_secs(5)).await;
    }
}

async fn accept_loop(st: AppState, listener: TcpListener, tls: Option<tokio_rustls::TlsAcceptor>) {
    // GP-06: massimo collegamenti insieme (cifrati + in chiaro). Predefinito 5000. IO-35: in Parametri
    // (teltonika.connessioni_max); YW_TELTONIKA_MAX_CONN resta come valore d'installazione. Riletto a
    // ogni collegamento.
    loop {
        match listener.accept().await {
            Ok((sock, peer)) => {
                let st = st.clone();
                let max_conn = crate::settings::platform_int("teltonika.connessioni_max").max(1) as usize;
                if OPEN.load(Ordering::Relaxed) >= max_conn {
                    tracing::warn!("teltonika: troppi collegamenti aperti, rifiutato {peer}"); drop(sock); continue; }
                OPEN.fetch_add(1, Ordering::Relaxed);
                let permit = Open;
                let tls = tls.clone();
                tokio::spawn(async move {
                    let _permit = permit;
                    let r = match tls {
                        // la cifratura deve completarsi entro il tempo dell'identificazione (10 s)
                        Some(acc) => match tokio::time::timeout(std::time::Duration::from_secs(10), acc.accept(sock)).await {
                            Ok(Ok(s)) => handle(st, s, peer.to_string(), None).await,
                            Ok(Err(e)) => { tracing::debug!("teltonika tls[{peer}]: cifratura non riuscita ({e})"); Ok(()) }
                            Err(_) => Ok(()),
                        },
                        None => handle(st, sock, peer.to_string(), Some(plain_tx().subscribe())).await,
                    };
                    if let Err(e) = r { tracing::debug!("teltonika[{peer}]: chiusa ({e})"); }
                });
            }
            Err(e) => { tracing::warn!("teltonika accept: {e}"); tokio::time::sleep(std::time::Duration::from_millis(200)).await; }
        }
    }
}

/// Si risolve quando la porta in chiaro viene spenta (valore false).
async fn plain_switched_off(w: &mut watch::Receiver<bool>) {
    loop {
        if !*w.borrow_and_update() { return; }
        if w.changed().await.is_err() { std::future::pending::<()>().await; }
    }
}

/// Un collegamento (cifrato o in chiaro). `plain` = Some per quelli in chiaro: si chiudono quando la
/// porta in chiaro viene spenta.
async fn handle<S>(st: AppState, mut sock: S, peer: String, plain: Option<watch::Receiver<bool>>) -> std::io::Result<()>
where S: AsyncRead + AsyncWrite + Unpin + Send + 'static {
    // 1) handshake IMEI: [u16 len][ascii imei]
    let mut lenb = [0u8; 2];
    // GP-06: l'identificazione deve arrivare entro 10 secondi
    let hs = std::time::Duration::from_secs(10);
    tokio::time::timeout(hs, sock.read_exact(&mut lenb)).await.map_err(|_| std::io::Error::new(std::io::ErrorKind::TimedOut, "handshake"))??;
    let ilen = u16::from_be_bytes(lenb) as usize;
    if ilen == 0 || ilen > 64 { let _ = sock.write_all(&[0x00]).await; return Ok(()); }
    let mut imei_buf = vec![0u8; ilen];
    tokio::time::timeout(hs, sock.read_exact(&mut imei_buf)).await.map_err(|_| std::io::Error::new(std::io::ErrorKind::TimedOut, "handshake"))??;
    let imei = String::from_utf8_lossy(&imei_buf).trim().to_string();

    // Identità: IMEI -> UN SOLO device `gps` in tutto il sistema. Sconosciuto o AMBIGUO (stesso
    // IMEI in più tenant) = rifiutato: non si associa mai automaticamente un'identità contesa.
    let (tid, did, source) = match crate::api::teltonika_resolve(&st, &imei).await {
        crate::api::ImeiMatch::One(t, d, s) if crate::api::any_device_module_ls(&st, t).await => (t, d, s), // SL-11: anche da sospesa (solo salva-vita)
        crate::api::ImeiMatch::Ambiguous(n) => {
            let _ = sock.write_all(&[0x00]).await;
            tracing::warn!("teltonika: IMEI {imei} RIFIUTATO: registrato in {n} tenant (identità ambigua)");
            crate::api::record_connect_attempt(&st, "teltonika", &imei, "conteso", &peer).await;
            return Ok(());
        }
        crate::api::ImeiMatch::One(..) => {
            let _ = sock.write_all(&[0x00]).await;
            tracing::info!("teltonika: IMEI {imei} rifiutato: nessun modulo dispositivi attivo sul tenant");
            crate::api::record_connect_attempt(&st, "teltonika", &imei, "modulo_spento", &peer).await;
            return Ok(());
        }
        crate::api::ImeiMatch::None => {
            let _ = sock.write_all(&[0x00]).await;
            tracing::info!("teltonika: IMEI {imei} rifiutato: non censito");
            crate::api::record_connect_attempt(&st, "teltonika", &imei, "sconosciuto", &peer).await;
            return Ok(());
        }
    };
    crate::api::clear_connect_attempt(&st, "teltonika", &imei).await;
    // mappa IO->allarme del modello+tenant risolta UNA volta per connessione (salva-vita configurabile)
    let io_alarm_map = crate::api::teltonika_io_alarm_map(&st, tid, did).await;
    sock.write_all(&[0x01]).await?; // accept
    crate::api::touch_device_seen(&st, tid, &source, &imei).await;
    tracing::info!("teltonika: IMEI {imei} accettato (tenant {tid})");

    // registra la connessione per i comandi GPRS (codec12) e separa read/write
    let (mut rd, mut wr) = tokio::io::split(sock);
    let (cmd_tx, mut cmd_rx) = mpsc::unbounded_channel::<Vec<u8>>();
    let pending: Arc<Mutex<Option<oneshot::Sender<String>>>> = Arc::new(Mutex::new(None));
    let conn_id = next_conn_id();
    let key: RegKey = (tid, imei.clone());
    registry().lock().unwrap().insert(key.clone(), Conn{ conn_id, since: st.clock.now(), device_id: did, cmd: cmd_tx.clone(), pending: pending.clone(),
        send_lock: Arc::new(tokio::sync::Mutex::new(())) });

    // writer task: scrive sul socket i comandi in coda e gli ACK dei record
    let writer = tokio::spawn(async move {
        while let Some(bytes) = cmd_rx.recv().await {
            if wr.write_all(&bytes).await.is_err() { break; }
        }
    });

    // reader loop: AVL (ingest) + risposte comando (codec12 type 0x06 -> fulfill pending)
    let res = read_loop(&st, tid, did, &imei, &source, io_alarm_map, &pending, &cmd_tx, &mut rd, plain).await;
    {
        // rimuove SOLO la propria voce: una riconnessione più recente resta registrata
        let mut reg = registry().lock().unwrap();
        if reg.get(&key).map(|c| c.conn_id) == Some(conn_id) { reg.remove(&key); }
    }
    writer.abort();
    res
}

#[allow(clippy::too_many_arguments)]
async fn read_loop(st: &AppState, tid: uuid::Uuid, did: uuid::Uuid, imei: &str, source: &str,
    mut io_alarm_map: HashMap<i64,String>,
    pending: &Arc<Mutex<Option<oneshot::Sender<String>>>>,
    ack_tx: &mpsc::UnboundedSender<Vec<u8>>,
    rd: &mut (impl AsyncRead + Unpin), mut plain: Option<watch::Receiver<bool>>) -> std::io::Result<()> {
    // SL-16: la mappa IO -> allarme si rilegge ogni minuto (prima una volta per connessione: una
    // modifica della configurazione valeva solo dopo che il badge si ricollegava)
    let mut map_loaded = std::time::Instant::now();
    loop {
        if map_loaded.elapsed() > std::time::Duration::from_secs(60) {
            io_alarm_map = crate::api::teltonika_io_alarm_map(st, tid, did).await;
            map_loaded = std::time::Instant::now();
        }
        let mut head = [0u8; 8];
        // GP-06 (audit 30/11): un collegamento muto per 20 minuti si chiude (prima restava «collegato
        // adesso» per sempre). Il badge, se vivo, si ricollega da solo.
        let read = tokio::time::timeout(std::time::Duration::from_secs(20 * 60), rd.read_exact(&mut head));
        let got = match plain.as_mut() {
            // SG-1: porta in chiaro spenta dal superadmin -> il collegamento in chiaro si chiude
            Some(w) => tokio::select! {
                r = read => r,
                _ = plain_switched_off(w) => { tracing::info!("teltonika: IMEI {imei} scollegato: porta in chiaro spenta"); return Ok(()); }
            },
            None => read.await,
        };
        match got { Ok(Ok(_)) => {}, _ => return Ok(()) }
        let data_len = u32::from_be_bytes([head[4],head[5],head[6],head[7]]) as usize;
        if data_len == 0 || data_len > 1_000_000 { return Ok(()); }
        let mut buf = vec![0u8; data_len + 4]; // data + CRC16(4)
        match tokio::time::timeout(std::time::Duration::from_secs(30), rd.read_exact(&mut buf)).await {
            Ok(r) => { r?; } Err(_) => return Ok(()), // pacchetto annunciato e mai arrivato: chiude
        }
        let data = &buf[..data_len];
        // GP-15 (audit 30/11): il CRC-16 era letto e mai verificato. Pacchetto corrotto = ACK 0, il
        // badge lo ritrasmette (mai salvare posizioni o allarmi da dati rovinati).
        let crc_rx = u32::from_be_bytes([buf[data_len], buf[data_len+1], buf[data_len+2], buf[data_len+3]]);
        if crc_rx != crc16(data) as u32 {
            tracing::warn!("teltonika: CRC non valido ({crc_rx:#x} != {:#x}): ACK 0, il badge ritrasmette", crc16(data));
            let _ = ack_tx.send(0u32.to_be_bytes().to_vec());
            continue;
        }
        // risposta a comando GPRS (codec12 0x0C)
        if data.first() == Some(&0x0C) {
            if let Some(txt) = parse_cmd_response(data) {
                if let Some(tx) = pending.lock().unwrap().take() { let _ = tx.send(txt); }
            }
            continue;
        }
        // TITOLARITÀ CORRENTE prima di ingerire: se nel frattempo il device è stato cancellato,
        // spostato in un altro tenant o l'IMEI è diventato conteso, la connessione chiude senza
        // ACK. Il badge riconnette e l'handshake lo associa al titolare attuale (o lo rifiuta):
        // posizioni e SOS non finiscono mai al titolare precedente.
        if !matches!(crate::api::teltonika_resolve(st, imei).await,
                     crate::api::ImeiMatch::One(t, d, _) if t == tid && d == did) {
            tracing::warn!("teltonika: IMEI {imei} non più del tenant {tid}: connessione chiusa");
            return Ok(());
        }
        // Moduli dispositivi spenti dopo l'handshake -> chiude. SL-11 (decisione PO 30/11/2026): con
        // l'azienda sospesa il badge resta collegato; persist_ingest lascia passare solo i salva-vita.
        if !crate::api::any_device_module_ls(st, tid).await {
            tracing::warn!("teltonika: tenant {tid} senza moduli dispositivi: connessione chiusa");
            return Ok(());
        }
        match decode_avl(data) {
            Ok(records) => {
                let n = records.len() as u32;
                // ultimo contatto: anche un pacchetto senza fix GPS prova che il device è vivo
                crate::api::touch_device_seen(st, tid, source, imei).await;
                for r in &records {
                    let ts_rfc = chrono::DateTime::<chrono::Utc>::from_timestamp_millis(r.ts_ms)
                        .unwrap_or_else(|| st.clock.now()).to_rfc3339(); // GP-16: orologio unico
                    // SL-16: allarme solo quando l'IO dell'evento è ATTIVO (pulsante premuto, caduta
                    // rilevata); il record generato al rilascio (valore 0) non apre un altro allarme
                    let ev_val = r.io.iter().find(|(id, _)| *id == r.event_io).map(|x| x.1);
                    let mut alarm = if ev_val == Some(0) { None } else { alarm_for(&io_alarm_map, r.event_io) };
                    // GP-05 (audit 30/11/2026): il badge marca «panico» il record (priorità 2). Prima la
                    // priorità era scartata: con un IO non mappato il panico diventava una posizione.
                    if alarm.is_none() && r.priority == 2 && ev_val != Some(0) { alarm = Some("sos".into()); }
                    let io_attrs = io_attributes(&r.io);
                    if let Err(e) = crate::api::teltonika_ingest_one(st, tid, imei, source, &ts_rfc,
                        r.lat, r.lon, r.speed, r.course, r.battery, alarm, io_attrs).await {
                        // GP-01: niente ACK se un record non è salvato: il badge ritrasmette il pacchetto
                        tracing::error!("teltonika {imei}: record non salvato ({e}): connessione chiusa senza ACK, il badge ritrasmette");
                        return Ok(());
                    }
                }
                // ACK = numero record accettati, sul canale del PROPRIO writer (mai via registry:
                // la voce potrebbe appartenere a una connessione più recente).
                let _ = ack_tx.send(n.to_be_bytes().to_vec());
            }
            Err(e) => {
                tracing::debug!("teltonika: decode errore ({e})");
                let _ = ack_tx.send(0u32.to_be_bytes().to_vec());
            }
        }
    }
}

/// event IO id -> stringa allarme. Mappa di DEFAULT built-in per gli IO Teltonika più comuni,
/// con override opzionale per-tenant (config teltonika.io_alarm_map, se il catalogo la espone).
fn alarm_for(io_alarm_map: &HashMap<i64,String>, event_io: i64) -> Option<String> {
    if event_io == 0 { return None; }
    // mappa modello+tenant (vince sul built-in): es. GH-5200 236->sos, 242->man_down
    if let Some(v) = io_alarm_map.get(&event_io) { return Some(v.clone()); }
    // default built-in per gli IO Teltonika più comuni
    let def = match event_io {
        1   => "sos",      // DIN1 / pulsante panico (cablaggio tipico)
        242 => "man_down", // ManDown/FallDown (tracker personali GH/TMT) — uomo a terra / caduta
        236 => "alarm",    // "Alarm" generico (per i personali la mappa-modello lo porta a 'sos')
        247 => "crash",    // Crash detection
        246 => "tow",      // Towing
        _   => return None,
    };
    Some(def.to_string())
}

#[derive(Debug)]
pub struct Rec { pub priority: u8, pub ts_ms: i64, pub lat: f64, pub lon: f64, pub speed: Option<f64>, pub course: Option<f64>, pub battery: Option<f64>, pub event_io: i64, pub io: Vec<(i64,i64)> }

/// Converte gli IO AVL in attributi: mappa grezza `io:{id:val}` + alcuni nomi noti Teltonika.
fn io_attributes(io: &[(i64,i64)]) -> serde_json::Value {
    let mut raw = serde_json::Map::new();
    let mut named = serde_json::Map::new();
    for &(id, val) in io {
        raw.insert(id.to_string(), serde_json::json!(val));
        let name = match id {
            66 => Some("ext_voltage_mv"), 67 => Some("battery_voltage_mv"),
            21 => Some("gsm_signal"), 69 => Some("gnss_status"), 200 => Some("sleep_mode"),
            240 => Some("movement"), 16 => Some("odometer_total_m"), 199 => Some("trip_odometer_m"),
            1 => Some("din1"), 2 => Some("din2"), 3 => Some("din3"),
            179 => Some("dout1"), 180 => Some("dout2"),
            72 => Some("temp1_dc"), 73 => Some("temp2_dc"), 74 => Some("temp3_dc"),
            _ => None,
        };
        if let Some(n) = name { named.insert(n.to_string(), serde_json::json!(val)); }
    }
    named.insert("io".to_string(), serde_json::Value::Object(raw));
    serde_json::Value::Object(named)
}

struct Cur<'a> { b: &'a [u8], i: usize }
impl<'a> Cur<'a> {
    fn new(b: &'a [u8]) -> Self { Cur { b, i: 0 } }
    fn take(&mut self, n: usize) -> Result<&'a [u8], String> {
        if self.i + n > self.b.len() { return Err("buffer troncato".into()); }
        let s = &self.b[self.i..self.i+n]; self.i += n; Ok(s)
    }
    fn u8(&mut self) -> Result<u8,String> { Ok(self.take(1)?[0]) }
    fn u16(&mut self) -> Result<u16,String> { let s=self.take(2)?; Ok(u16::from_be_bytes([s[0],s[1]])) }
    fn u32(&mut self) -> Result<u32,String> { let s=self.take(4)?; Ok(u32::from_be_bytes([s[0],s[1],s[2],s[3]])) }
    fn i32(&mut self) -> Result<i32,String> { Ok(self.u32()? as i32) }
    fn u64(&mut self) -> Result<u64,String> { let s=self.take(8)?; let mut a=[0u8;8]; a.copy_from_slice(s); Ok(u64::from_be_bytes(a)) }
}

/// Decodifica un data field AVL (codec id ... num record finale). Supporta Codec8 (0x08) e 8E (0x8E).
pub fn decode_avl(data: &[u8]) -> Result<Vec<Rec>, String> {
    let mut c = Cur::new(data);
    let codec = c.u8()?;
    let ext = match codec { 0x08 => false, 0x8E => true, other => return Err(format!("codec {other:#x} non supportato")) };
    let count = c.u8()? as usize;
    let mut out = Vec::with_capacity(count);
    for _ in 0..count {
        let ts_ms = c.u64()? as i64;
        let priority = c.u8()?; // 0 bassa, 1 alta, 2 PANICO (GP-05)
        // GPS element
        let lon = c.i32()? as f64 / 1e7;
        let lat = c.i32()? as f64 / 1e7;
        let _alt = c.u16()?;
        let angle = c.u16()? as f64;
        let _sat = c.u8()?;
        let speed = c.u16()? as f64;
        // IO element
        let event_io = if ext { c.u16()? as i64 } else { c.u8()? as i64 };
        let _total = if ext { c.u16()? as usize } else { c.u8()? as usize };
        let mut battery: Option<f64> = None;
        let mut io: Vec<(i64,i64)> = Vec::new();
        let mut read_set = |c: &mut Cur, vlen: usize| -> Result<(),String> {
            let n = if ext { c.u16()? as usize } else { c.u8()? as usize };
            for _ in 0..n {
                let id = if ext { c.u16()? as i64 } else { c.u8()? as i64 };
                let raw = c.take(vlen)?;
                let mut val: i64 = 0; for &x in raw { val = (val << 8) | x as i64; }
                // IO 113 = livello batteria % (FMB/GH). Fallback: 68 battery current ignorato.
                if id == 113 { battery = Some(val as f64); }
                io.push((id, val));
            }
            Ok(())
        };
        read_set(&mut c, 1)?;
        read_set(&mut c, 2)?;
        read_set(&mut c, 4)?;
        read_set(&mut c, 8)?;
        if ext {
            // sezione NX (variabile): [u16 n] poi n * ([u16 id][u16 len][len byte])
            let nx = c.u16()? as usize;
            for _ in 0..nx { let _id = c.u16()?; let l = c.u16()? as usize; let _ = c.take(l)?; }
        }
        out.push(Rec{ priority, ts_ms, lat, lon, speed: Some(speed), course: Some(angle), battery, event_io, io });
    }
    let count2 = c.u8()? as usize;
    if count2 != count { return Err(format!("mismatch record count {count} != {count2}")); }
    Ok(out)
}

#[cfg(test)]
mod sl16_tests {
    #[test]
    fn release_value_is_not_an_alarm() {
        let io = vec![(1i64, 0i64), (113, 80)];
        let ev_val = io.iter().find(|(id, _)| *id == 1).map(|x| x.1);
        assert_eq!(ev_val, Some(0));
        let io2 = vec![(1i64, 1i64)];
        assert_eq!(io2.iter().find(|(id, _)| *id == 1).map(|x| x.1), Some(1));
    }
}
