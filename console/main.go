// YouWorkforce console (Go). Server-rendered + static PWA, reverse-proxies /api
// to the Rust core so the browser stays same-origin (session cookies + SSE work).
package main

import (
	"encoding/json"
	"io"
	"log"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"regexp"
	"strings"
	"sync"
	"time"
)

func env(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}

func main() {
	coreURL := env("YW_CORE_URL", "http://localhost:8080")
	bind := env("YW_CONSOLE_BIND", "0.0.0.0:8081")

	target, err := url.Parse(coreURL)
	if err != nil {
		log.Fatalf("bad core url: %v", err)
	}
	proxy := httputil.NewSingleHostReverseProxy(target)
	// SSE needs flushing + no response buffering
	proxy.FlushInterval = 100 * time.Millisecond

	watchMapOrigins(coreURL) // UI-06: server di mappe/indirizzi ammessi nella CSP

	mux := http.NewServeMux()

	// /api/* -> core (cookies and headers pass through unchanged)
	mux.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) {
		proxy.ServeHTTP(w, r)
	})

	mux.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Write([]byte(`{"ok":true,"service":"console"}`))
	})

	// static files (console pages + worker PWA)
	fs := http.FileServer(http.Dir("static"))
	mux.Handle("/", noCacheHTML(fs))

	log.Printf("console listening on %s -> core %s", bind, coreURL)
	// AC-09 (audit 30/11/2026): timeout sulle intestazioni e sulle connessioni inattive (Slowloris).
	// Niente WriteTimeout/ReadTimeout globali: lo stream in tempo reale (SSE) e gli upload durano a lungo.
	srv := &http.Server{Addr: bind, Handler: securityHeaders(mux),
		ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 120 * time.Second, MaxHeaderBytes: 1 << 20}
	log.Fatal(srv.ListenAndServe())
}

// AC-08 (audit 30/11/2026): intestazioni di sicurezza su tutte le pagine della console.
//   - nessuna pagina si può incorniciare da altri siti (clickjacking): frame-ancestors 'none' + X-Frame-Options;
//   - UI-06 (decisione PO 30/11/2026): script, fogli di stile e worker SOLO dalla console stessa
//     (librerie in /vendor, nessun CDN); immagini e connessioni verso terzi solo per i servizi di
//     mappe e indirizzi impostati dal superadmin (Parametri della piattaforma; predefinito nessuno);
//   - niente plugin, niente <base> esterni, form solo verso la console;
//   - nosniff; Referrer-Policy: la console non manda percorsi e query (es. token d'invito) ad altri siti;
//   - HSTS quando la richiesta arriva in HTTPS (diretta o dal proxy con X-Forwarded-Proto).
func consoleCSP(m mapOrigins) string {
	img := "'self' data: blob:"
	for _, o := range m.Img {
		img += " " + o
	}
	conn := "'self'"
	for _, o := range m.Connect {
		conn += " " + o
	}
	return "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; " +
		"img-src " + img + "; font-src 'self' data:; connect-src " + conn + "; worker-src 'self' blob:; " +
		"media-src 'self' data: blob:; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'"
}

// mapOrigins: server dei servizi di mappe/indirizzi ammessi nella CSP, letti dal core
// (GET /api/map-services, pubblico). Aggiornati ogni 10 s in background: un cambio fatto dal
// superadmin vale al prossimo caricamento delle pagine. Core irraggiungibile = si tiene l'ultimo
// valore letto (all'avvio: nessun servizio esterno).
type mapOrigins struct {
	Img     []string `json:"img"`
	Connect []string `json:"connect"`
}

var (
	mapMu  sync.RWMutex
	mapCur mapOrigins
	// solo origini semplici https://server[:porta]: niente spazi, ';' o parole chiave CSP
	originRe = regexp.MustCompile(`^https://[a-z0-9.-]+(:[0-9]{1,5})?$`)
)

func cleanOrigins(in []string) []string {
	out := []string{}
	for _, o := range in {
		if originRe.MatchString(o) && len(out) < 4 {
			out = append(out, o)
		}
	}
	return out
}

func refreshMapOrigins(coreURL string) {
	c := &http.Client{Timeout: 3 * time.Second}
	r, err := c.Get(strings.TrimRight(coreURL, "/") + "/api/map-services")
	if err != nil {
		return
	}
	defer r.Body.Close()
	if r.StatusCode != http.StatusOK {
		return
	}
	var v struct {
		CSP mapOrigins `json:"csp"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 64<<10)).Decode(&v); err != nil {
		return
	}
	n := mapOrigins{Img: cleanOrigins(v.CSP.Img), Connect: cleanOrigins(v.CSP.Connect)}
	mapMu.Lock()
	mapCur = n
	mapMu.Unlock()
}

func watchMapOrigins(coreURL string) {
	refreshMapOrigins(coreURL)
	go func() {
		for range time.Tick(10 * time.Second) {
			refreshMapOrigins(coreURL)
		}
	}()
}

func currentMapOrigins() mapOrigins {
	mapMu.RLock()
	defer mapMu.RUnlock()
	return mapCur
}

func securityHeaders(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hd := w.Header()
		https := r.TLS != nil || strings.EqualFold(strings.TrimSpace(strings.Split(r.Header.Get("X-Forwarded-Proto"), ",")[0]), "https")
		if r.TLS != nil && r.Header.Get("X-Forwarded-Proto") == "" {
			r.Header.Set("X-Forwarded-Proto", "https") // il core decide il cookie Secure da qui
		}
		if !strings.HasPrefix(r.URL.Path, "/api/") { // le risposte del core hanno già le proprie
			hd.Set("Content-Security-Policy", consoleCSP(currentMapOrigins()))
			hd.Set("X-Frame-Options", "DENY")
			hd.Set("X-Content-Type-Options", "nosniff")
			if r.URL.Path == "/invite.html" {
				hd.Set("Referrer-Policy", "no-referrer") // il link contiene il token d'invito
			} else {
				// le tessere della mappa (se un servizio è impostato) ricevono al più l'origine; mai percorso e query
				hd.Set("Referrer-Policy", "strict-origin-when-cross-origin")
			}
			hd.Set("Permissions-Policy", "geolocation=(self), camera=(self), microphone=(self), payment=()")
			if https {
				hd.Set("Strict-Transport-Security", "max-age=31536000; includeSubDomains")
			}
		}
		h.ServeHTTP(w, r)
	})
}

// Avoid caching HTML during the pilot so UI changes show immediately.
// UX (01/12/2026): prima solo l'HTML aveva un'indicazione di cache; per app.css/app.js il browser
// usava una copia vecchia anche per ore (cache «euristica») e dopo un aggiornamento mostrava la
// vecchia interfaccia. Ora:
//   - pagine HTML: no-store (mai in cache);
//   - /vendor/: cartelle con il numero di versione → in cache a lungo, immutabili;
//   - tutto il resto (app.css, app.js, i18n, sw.js, icone): no-cache = il browser chiede sempre se
//     il file è cambiato (risposta 304 se uguale, quindi costo minimo).
func noCacheHTML(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		p := r.URL.Path
		switch {
		case strings.HasSuffix(p, ".html") || p == "/" || strings.HasSuffix(p, "/"):
			w.Header().Set("Cache-Control", "no-store")
		case strings.HasPrefix(p, "/vendor/"):
			w.Header().Set("Cache-Control", "public, max-age=31536000, immutable")
		default:
			w.Header().Set("Cache-Control", "no-cache")
		}
		h.ServeHTTP(w, r)
	})
}
