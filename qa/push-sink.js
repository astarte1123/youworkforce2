// SL-13 e2e: finto servizio push (come il sink degli SMS). Ascolta su 127.0.0.1:<porta>, crea le
// chiavi di un'iscrizione di prova e, per ogni POST ricevuto, controlla intestazioni Web Push,
// firma VAPID (ES256) e decifra il corpo aes128gcm (RFC 8291) con la chiave privata dell'iscrizione.
// Uso: node qa/push-sink.js <porta> <file-iscrizione.json> <file-log.jsonl>
const http = require('http'), crypto = require('crypto'), fs = require('fs');
const [port, subFile, logFile] = process.argv.slice(2);
const b64u = b => Buffer.from(b).toString('base64url');
const ecdh = crypto.createECDH('prime256v1'); ecdh.generateKeys();
const uaPub = ecdh.getPublicKey(); const auth = crypto.randomBytes(16);
fs.writeFileSync(subFile, JSON.stringify({ endpoint: `http://127.0.0.1:${port}/push/e2e-${Date.now()}`, keys: { p256dh: b64u(uaPub), auth: b64u(auth) } }));
const hkdf = (salt, ikm, info, len) => Buffer.from(crypto.hkdfSync('sha256', ikm, salt, info, len));
function decrypt(body) {
  const salt = body.subarray(0, 16), rs = body.readUInt32BE(16), idlen = body[20], asPub = body.subarray(21, 21 + idlen);
  const ct = body.subarray(21 + idlen);
  const secret = ecdh.computeSecret(asPub);
  // RFC 8291 §3.4: HKDF-Extract(auth, ecdh) + Expand(key_info, 32) = una hkdf con salt=auth
  const ikm = hkdf(auth, secret, Buffer.concat([Buffer.from('WebPush: info\0'), uaPub, asPub]), 32);
  const cek = hkdf(salt, ikm, Buffer.from('Content-Encoding: aes128gcm\0'), 16);
  const nonce = hkdf(salt, ikm, Buffer.from('Content-Encoding: nonce\0'), 12);
  const d = crypto.createDecipheriv('aes-128-gcm', cek, nonce);
  d.setAuthTag(ct.subarray(ct.length - 16));
  const pt = Buffer.concat([d.update(ct.subarray(0, ct.length - 16)), d.final()]);
  if (pt[pt.length - 1] !== 2) throw new Error('delimitatore mancante');
  return { rs, text: pt.subarray(0, pt.length - 1).toString('utf8') };
}
function checkVapid(h, origin) {
  const m = /^vapid t=([^,\s]+),\s*k=([A-Za-z0-9_-]+)$/.exec(h || ''); if (!m) return 'intestazione Authorization non VAPID';
  const [hh, cc, ss] = m[1].split('.');
  const head = JSON.parse(Buffer.from(hh, 'base64url')), claims = JSON.parse(Buffer.from(cc, 'base64url'));
  if (head.alg !== 'ES256' || head.typ !== 'JWT') return 'header JWT errato';
  if (claims.aud !== origin) return 'aud errato ' + claims.aud;
  if (!(claims.exp > Date.now() / 1000) || claims.exp > Date.now() / 1000 + 86400) return 'exp errato';
  if (!/^(mailto:|https:)/.test(claims.sub || '')) return 'sub errato';
  const k = Buffer.from(m[2], 'base64url');
  const key = crypto.createPublicKey({ key: { kty: 'EC', crv: 'P-256', x: b64u(k.subarray(1, 33)), y: b64u(k.subarray(33, 65)) }, format: 'jwk' });
  const ok = crypto.verify('sha256', Buffer.from(hh + '.' + cc), { key, dsaEncoding: 'ieee-p1363' }, Buffer.from(ss, 'base64url'));
  return ok ? null : 'firma VAPID non valida';
}
http.createServer((req, res) => {
  const chunks = []; req.on('data', c => chunks.push(c)); req.on('end', () => {
    const body = Buffer.concat(chunks); const out = { at: new Date().toISOString(), path: req.url,
      ttl: req.headers['ttl'], enc: req.headers['content-encoding'], urgency: req.headers['urgency'] };
    try {
      out.vapid_error = checkVapid(req.headers['authorization'], `http://127.0.0.1:${port}`);
      const d = decrypt(body); out.payload = d.text; out.rs = d.rs;
    } catch (e) { out.error = String(e.message || e); }
    fs.appendFileSync(logFile, JSON.stringify(out) + '\n');
    res.writeHead(201); res.end();
  });
}).listen(+port, '127.0.0.1');
