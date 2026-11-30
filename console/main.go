// YouWorkforce console (Go). Server-rendered + static PWA, reverse-proxies /api
// to the Rust core so the browser stays same-origin (session cookies + SSE work).
package main

import (
	"log"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"strings"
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
//   - script solo dalla console stessa e dai due CDN delle librerie (con integrity SRI nelle pagine);
//   - niente plugin, niente <base> esterni, form solo verso la console;
//   - nosniff; Referrer-Policy: la console non manda percorsi e query (es. token d'invito) ad altri siti;
//   - HSTS quando la richiesta arriva in HTTPS (diretta o dal proxy con X-Forwarded-Proto).
const consoleCSP = "default-src 'self'; " +
	"script-src 'self' 'unsafe-inline' https://cdnjs.cloudflare.com https://cdn.jsdelivr.net; " +
	"style-src 'self' 'unsafe-inline' https://cdnjs.cloudflare.com https://cdn.jsdelivr.net; " +
	"img-src 'self' data: blob: https:; font-src 'self' data: https://cdnjs.cloudflare.com https://cdn.jsdelivr.net; " +
	"connect-src 'self' https://cdnjs.cloudflare.com https://cdn.jsdelivr.net; worker-src 'self' blob: https://cdnjs.cloudflare.com; " +
	"media-src 'self' data: blob:; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'"

func securityHeaders(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hd := w.Header()
		https := r.TLS != nil || strings.EqualFold(strings.TrimSpace(strings.Split(r.Header.Get("X-Forwarded-Proto"), ",")[0]), "https")
		if r.TLS != nil && r.Header.Get("X-Forwarded-Proto") == "" {
			r.Header.Set("X-Forwarded-Proto", "https") // il core decide il cookie Secure da qui
		}
		if !strings.HasPrefix(r.URL.Path, "/api/") { // le risposte del core hanno già le proprie
			hd.Set("Content-Security-Policy", consoleCSP)
			hd.Set("X-Frame-Options", "DENY")
			hd.Set("X-Content-Type-Options", "nosniff")
			if r.URL.Path == "/invite.html" {
				hd.Set("Referrer-Policy", "no-referrer") // il link contiene il token d'invito
			} else {
				// le tessere della mappa (OpenStreetMap) chiedono l'origine; mai percorso e query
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
func noCacheHTML(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasSuffix(r.URL.Path, ".html") || r.URL.Path == "/" {
			w.Header().Set("Cache-Control", "no-store")
		}
		h.ServeHTTP(w, r)
	})
}
