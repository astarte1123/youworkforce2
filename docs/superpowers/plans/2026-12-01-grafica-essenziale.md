# Grafica «Essenziale» (direzione B) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Portare console, superadmin e app del lavoratore allo stile B «Essenziale» approvato, senza cambiare funzioni, dati o API.

**Architecture:** Si cambiano prima i token e i componenti comuni in `console/static/app.css` (tutte le pagine passano allo stile B insieme), poi si rifanno tre schermate sulle tavole B: Centrale (+ Assegnati a me), Panoramica, app del lavoratore. Ogni passo visibile termina con un checkpoint in cui l'utente vede schermate reali e dice sì prima di proseguire. Lavoro in un worktree separato, un'unica unione al ramo principale alla fine.

**Tech Stack:** HTML/CSS/JS senza framework (SPA in `app.html`, helper in `app.js`), console Go (`console/main.go`, nessuna modifica prevista), controlli statici in `qa/*.sh` (bash + node), e2e bash contro il core su `:8080`.

**Spec:** `docs/superpowers/specs/2026-12-01-grafica-essenziale-design.md` (tavole di riferimento: https://claude.ai/artifact/2ox2gHt8ZTCcTaHNJVnXvT riga B; sorgenti `B-Centrale`, `B-Panoramica`, `B-App` nel canvas https://claude.ai/artifact/U7WsXAW4oGn85Z9Xz8GSML).

## Global Constraints

- Nessun cambio di menu, voci, flussi, permessi, core Rust, API, database.
- Nessun servizio esterno: font **Inter** da `/vendor/inter/4.1/` (già presente); numeri in evidenza con `ui-monospace` e `font-variant-numeric: tabular-nums`.
- Colori solo come token in `app.css`; nessun esadecimale nuovo nel markup; `qa/ui-drift-check.sh` non deve salire.
- Bottoni mai del rosso del marchio; il marchio (`--brand`, anche quello dell'azienda via `applyBranding`) solo logo e segno della voce attiva.
- Contrasto ≥ 4,5:1 per ogni testo (anche grigio piccolo); bersagli ≥ 44 px su telefono, ≥ 48 px nell'app del lavoratore.
- Rosso solo per pericolo; un allarme critico non preso in carico resta l'elemento più evidente di ogni schermata, in chiaro e in scuro.
- Ogni testo nuovo con traduzione inglese (`console/tools/i18n/en.json` → `build.py`).
- Restano verdi: `console-syntax`, `state-tones-check`, `ui-drift-check`, `glossary-check`, `i18n-gate`, `handler-guards`, `owner-pool-audit`, `sri-check`; e2e `loneworker`, `sos-status`, `home-tasks`, `dashboard-caps`, `consuntivi-correttezza`, `state-guards`.
- Nessuna unione nel ramo `feat/worker-safety-perimeter` prima del sì finale dell'utente (Task 6).

## Review Focus

1. Allarme critico non preso in carico in tema **scuro** e accanto a schede bianche: deve restare la cosa più visibile → test di contrasto in Task 1, schermate scure al checkpoint 1 e 2.
2. Nomi e indirizzi lunghi (es. «Mariagrazia Bonaventura-Rossi · Via Alessandro Manzoni 128, Cinisello Balsamo») nelle schede allarme a 375 px: vanno a capo, nessun scorrimento orizzontale → passo di verifica in Task 3.
3. Azienda con colore marchio personalizzato (`applyBranding`): i bottoni restano inchiostro → asserzione in `qa/look-b-check.sh` (Task 1).
4. Stati vuoti: nessun allarme; azienda senza modulo Sicurezza (solo Campo) in Panoramica → asserzioni su `dashHero` in Task 4.
5. Interfaccia in inglese: i testi nuovi tradotti → `i18n-gate` in ogni task che aggiunge testi.

---

### Task 1: Token B (chiaro e scuro) e controllo automatico

**Files:**
- Create: `qa/look-b-check.sh`
- Modify: `console/static/app.css` (blocchi `:root`, `:root[data-theme="dark"],:root.dark`, `@media (prefers-color-scheme:dark)`)
- Modify: `qa/run-all.sh` (lista `CORE`, dopo `ui-drift-check.sh`)

**Interfaces:**
- Produces (token, usati da tutti i task): `--bg --surface --surface2 --line --line-soft --fg --mut --ink --ink-fg --bad --bad-ink --bad-soft --warn --warn-soft --ok --ok-soft --info --info-soft --r-sm --r --r-lg --r-pill --sh --sh-lg`.

- [ ] **Step 0: Preparare il worktree e la console di prova**

Run (dalla radice `D:\youworkeforce2`): `git worktree add .claude/worktrees/ux-b -b feat/ux-essenziale` ; poi nel worktree `cd console && YW_CONSOLE_BIND=127.0.0.1:8091 YW_CORE_URL=http://localhost:8080 /d/youworkeforce2/console/console.exe` in background.
Expected: `http://localhost:8091/app.html` risponde 200 e serve i file del worktree.

- [ ] **Step 1: Scrivere `qa/look-b-check.sh` (node, statico) con le asserzioni**

Legge `console/static/app.css` e verifica i valori del tema chiaro sul `:root` e del tema scuro in **entrambi** i blocchi scuri:

| token | chiaro | scuro |
|---|---|---|
| `--bg` | `#F6F6F7` | `#0E1015` |
| `--surface` | `#FFFFFF` | `#171A21` |
| `--surface2` | `#F0F1F4` | `#1F232C` |
| `--line` | `#E6E7EB` | `#2A2F3A` |
| `--line-soft` | `#ECEDF0` | `#232833` |
| `--fg` | `#111318` | `#ECEEF2` |
| `--mut` | `#646979` | `#A3A9B6` |
| `--ink` / `--ink-fg` | `#111318` / `#FFFFFF` | `#ECEEF2` / `#111318` |
| `--bad` / `--bad-ink` / `--bad-soft` | `#D92D3F` / `#C2203A` / `#FDECEE` | `#FF6B78` / `#FF6B78` / `#3A1A20` |
| `--warn` / `--warn-soft` | `#8A4B00` / `#FEF4E6` | `#F2B866` / `#3A2A12` |
| `--ok` / `--ok-soft` | `#0F7B4F` / `#E7F6EE` | `#4FCF9C` / `#11301F` |
| `--info` / `--info-soft` | `#2459D6` / `#EAF0FD` | `#7FA6F5` / `#152647` |
| `--r-sm` `--r` `--r-lg` `--r-pill` | `10px` `16px` `20px` `999px` | uguali |

Inoltre: calcola il contrasto (formula WCAG) e fallisce se una di queste coppie è < 4,5: `--mut` su `--surface`, `--bg`, `--surface2`; `--bad-ink` su `--surface` e `--bad-soft`; bianco su `--bad` (solo chiaro; in scuro il rosso è chiaro, quindi testo `#1A0B0E` su `--bad` — scelta del costruttore, la spec fissa solo il rosso); `--warn` su `--warn-soft`; `--ok` su `--ok-soft`; `--info` su `--info-soft`; `--ink-fg` su `--ink`; `--fg` su `--surface`. Infine verifica che la regola `.btn{` usi `var(--ink)` e che `var(--brand)` compaia in `app.css` solo nei selettori `.side nav a.active` e `.logo`/brand.
Output: `OK  look-b: N controlli` oppure `FAIL  …` con il token o la coppia.

- [ ] **Step 2: Eseguire il controllo e vederlo fallire**

Run: `bash qa/look-b-check.sh`
Expected: FAIL (i token attuali hanno altri valori, es. `--bg #f5f7fb`).

- [ ] **Step 3: Aggiornare i token in `app.css` ai valori della tabella**

Sostituire i valori nei tre blocchi; aggiungere `--line-soft`, `--bad-ink`, `--r-pill`; `--sh: 0 1px 2px rgba(16,24,40,.05), 0 0 0 1px var(--line-soft)` e `--sh-lg: 0 12px 32px rgba(16,24,40,.08)` (in scuro `0 1px 2px rgba(0,0,0,.4), 0 0 0 1px var(--line-soft)` e `0 16px 40px rgba(0,0,0,.45)`). Dove oggi un testo rosso usa `--bad`, usare `--bad-ink`.

- [ ] **Step 4: Rieseguire i controlli**

Run: `bash qa/look-b-check.sh && bash qa/state-tones-check.sh && bash qa/ui-drift-check.sh && bash qa/console-syntax.sh`
Expected: tutti OK.

- [ ] **Step 5: Commit nel worktree**

```bash
git add qa/look-b-check.sh qa/run-all.sh console/static/app.css
git commit -m "feat(ux-b): token della grafica Essenziale e controllo look-b"
```

---

### Task 2: Componenti comuni in stile B, menu con icona e nome — Checkpoint 1

**Files:**
- Modify: `console/static/app.css` (sezioni buttons, form, surfaces, kpi, chips, table, seg, side/topbar, drawer, dialog, toast)
- Modify: `console/static/app.html` (`renderShell()` per il pulsante «Riduci menu»; `navHtml()` invariata)
- Modify: `console/static/app.js` (solo se serve un helper per il menu ridotto)
- Modify: `qa/look-b-check.sh` (asserzioni sui componenti)

**Interfaces:**
- Consumes: token del Task 1.
- Produces: classe `body.nav-mini` (menu a sole icone) e chiave `localStorage['yw_nav_mini']` (`'1'` ridotto); funzione `toggleNavMini(): void` in `app.html`.

- [ ] **Step 1: Aggiungere a `look-b-check.sh` le asserzioni sui componenti**

`.btn` raggio `12px`, altezza minima `40px`; `.btn.lg` minimo `48px`; `.seg` e `.seg-btn` a pillola (`--r-pill`) con stato `.on` su `--ink`/`--ink-fg`; `.chip` a pillola; `.card` raggio `var(--r)` e `box-shadow: var(--sh)` senza `border` grigio pieno; `.table th` 12px maiuscolo colore `--mut`, `.table td` padding verticale ≥ 12px; `input,select,textarea` raggio `var(--r-sm)` e altezza minima `40px`; `.side` larga `232px` con `body.nav-mini .side` larga `72px` e `.side nav a span.lbl` nascosto in `nav-mini`.
Run: `bash qa/look-b-check.sh` → Expected: FAIL sulle nuove asserzioni.

- [ ] **Step 2: Restyling dei componenti in `app.css` secondo le asserzioni e la tavola B**

Riferimenti visivi: `B-Centrale.dc.html` (filtri a pillola, schede, pannello dettaglio), `B-Panoramica.dc.html` (schede KPI). Topbar: fondo `--surface`, nessun bordo spesso. Pannello laterale (drawer) e finestre: raggio `--r-lg` sul lato visibile. Toast: raggio `14px`, ombra `--sh-lg`. Barra laterale: fondo `--surface`, voci `--mut`, voce attiva `--surface2` + segno `--brand` 3 px, intestazioni di gruppo 11px grigie.

- [ ] **Step 3: Menu riducibile**

In `renderShell()` (app.html) aggiungere in fondo alla barra laterale un pulsante con `aria-label="Riduci il menu"` / `"Espandi il menu"` che chiama `toggleNavMini()`; avvolgere il testo di ogni voce in `<span class="lbl">` dentro `navHtml()`; `toggleNavMini()` alterna `body.nav-mini` e salva `yw_nav_mini`; all'avvio si applica il valore salvato. In `nav-mini` ogni voce ha `title` = nome (tooltip).

- [ ] **Step 4: Controlli**

Run: `bash qa/look-b-check.sh && bash qa/console-syntax.sh && bash qa/ui-drift-check.sh && bash qa/i18n-gate.sh`
Expected: tutti OK (aggiungere in `en.json` «Riduci il menu» → "Collapse menu", «Espandi il menu» → "Expand menu", poi `build.py`).

- [ ] **Step 5: CHECKPOINT 1 — schermate all'utente**

Con la console di prova `:8091` (utente demo admin, 1440×900): Panoramica, Interventi (lista), un modulo nel pannello laterale (es. «Nuovo intervento»), Impostazioni → Persone e permessi, la stessa Panoramica in tema scuro, il menu ridotto. Inviarle all'utente e chiedere se procedere. **Non proseguire senza un sì.** Correzioni richieste → rifarle qui e ripresentare.

- [ ] **Step 6: Commit nel worktree** (`feat(ux-b): componenti comuni in stile Essenziale e menu riducibile`)

---

### Task 3: Centrale allarmi e «Assegnati a me» come schede — Checkpoint 2

**Files:**
- Modify: `console/static/app.html` (`vCentrale`, `cenRender`, `vMieiAllarmi`, `openIncident`, `incPanel`)
- Modify: `console/static/app.css` (sezione «UX fase 3: Centrale…»: sostituire `#incTable` con le classi delle schede; regole mobili `body[data-page="centrale"]`)

**Interfaces:**
- Consumes: `sevBadge(v,label)`, `chip(state)`, `sinceTxt(ts)`, `escTxt(i)`, `incDirUrl(i)`, `cenFiltered()`, `registerExport('centrale-allarmi', fn)` (invariati).
- Produces: `incCard(i: object, selected: boolean): string` (HTML di una scheda allarme); `ETYPE_ICON: {[etype: string]: string}` (chiave `ICON`; predefinita `'alert'`; `sos`→`'alert'`, `man_down`→`'activity'`, `mancato_checkin`→`'clock'`, `geofence*`→`'pin'`, `perdita_contatto`→`'phone'`, `immobilita`→`'activity'`).

- [ ] **Step 1: Coda come schede**

`cenRender()` scrive in `#incList` (al posto di `#incBody`/`#incTable`) una scheda `incCard(i, CEN.sel===i.id)` per allarme: quadrato 40 px con icona del tipo (tinta `--bad-soft`/`--warn-soft`/`--info-soft` secondo `sevLevel(i.priority)`), tipo + lavoratore in grassetto, luogo (`incLoc(i)`) in grigio, `sevBadge`, tempo `data-since` (rosso `--bad-ink` se `aperto`). La scheda selezionata ha l'anello inchiostro 2 px; le schede «preso in carico» sono su `--surface2`. Click/Invio su scheda → `openIncident(id)`; la scheda è un `<button>` o ha `role="button" tabindex="0"`.
Viste «Tutti gli allarmi» / «Assegnati a me» / «Allarmi IoT», ricerca, filtro Aperti/Chiusi/Tutti (pillole), paginazione 25, azioni in blocco, reperibili di turno, check-in: invariati. Export: barra `exportBar('#incList','centrale-allarmi')` inserita sopra la lista (la lista non è più una `<table>`, quindi `decorateExports` non la trova da sola).

- [ ] **Step 2: Dettaglio come tavola B**

`incPanel` / `openIncident`: pannello bianco raggio `--r-lg`; in testa nome del lavoratore 22px/600 e sotto «SOS premuto dall'app · ora»; timer a destra; mappa/posizione; pulsanti: «Prendo in carico» pieno a tutta larghezza, sotto «Chiama …» e «Indicazioni» affiancati (solo se presenti); riquadro grigio `--surface2` «Catena di avviso» con tre segmenti (fatto = `--ink`, in corso = `--bad`, da fare = `--line`) quando `escTxt(i)` non è vuoto. Il resto del contenuto attuale (dati, reperibili, assegna, nota, AI, cronologia) resta, con stile B.

- [ ] **Step 3: «Assegnati a me»**

`vMieiAllarmi`: la scheda grande dell'allarme più urgente usa lo stile B (scheda bianca con anello `--bad` 2 px come in `B-Panoramica`, non più fondo rosso pieno); le altre usano `incCard`.

- [ ] **Step 4: Controlli automatici**

Run: `bash qa/console-syntax.sh && bash qa/look-b-check.sh && bash qa/ui-drift-check.sh && bash qa/i18n-gate.sh && BASE=http://localhost:8080 bash qa/loneworker-e2e.sh && BASE=http://localhost:8080 bash qa/sos-status-e2e.sh`
Expected: tutti OK.

- [ ] **Step 5: Verifica nel browser (Review Focus 2)**

Su `:8091` come operatore, a 1440 px e a 375 px: lista, selezione, presa in carico di un allarme di prova chiuso subito dopo con esito «prova grafica B». A 375 px, nome e luogo lunghi del Review Focus: nel browser, dopo il caricamento, cambiare il testo di nome e luogo della prima scheda con `javascript_tool` (solo nella pagina, nessuna scrittura nel database) e controllare `document.documentElement.scrollWidth <= innerWidth` e che il testo vada a capo.

- [ ] **Step 6: CHECKPOINT 2** — schermate (desktop chiaro, desktop scuro, telefono, «Assegnati a me») all'utente; proseguire solo con il sì.

- [ ] **Step 7: Commit nel worktree** (`feat(ux-b): Centrale e Assegnati a me in stile Essenziale`)

---

### Task 4: Panoramica — Checkpoint 3

**Files:**
- Modify: `console/static/app.html` (`vDashboard`, `tasksHtml` → sostituita da `dashHero`, `DASH_CARD`, render dei riquadri)
- Modify: `console/static/app.css` (classi `.dash-*`)
- Create: `qa/dash-hero-check.sh` (node: carica `app.js` e la funzione `dashHero` estratta da `app.html` in un contesto `vm` con `ME`, `esc`, `kpiTile`, `sevBadge` finti)

**Interfaces:**
- Consumes: `/home-tasks` (`items[]` con `title, detail, link, tone, n`), `/incidents` (lista), `kpiTile`, `sevBadge`, `sinceTxt`.
- Produces: `dashHero(items: Array, incidents: Array|null, me: object): string`; `alarmSentence(items: Array): string`.

- [ ] **Step 1: Scrivere `qa/dash-hero-check.sh` con i casi**

- `alarmSentence([])` → contiene «Nessuna azione urgente».
- `alarmSentence([{tone:'bad',n:3,title:'Allarmi da prendere in carico'},{tone:'bad',n:1,title:'Allarmi critici'}])` → contiene «3 allarmi da gestire» e «uno critico».
- `alarmSentence([{tone:'warn',n:7,title:'Consuntivi da approvare'}])` → non contiene «allarm» e contiene «7».
- `dashHero(items, [], {email:'giulia.verdi@x'})` → contiene «Giulia»; nessuna scheda allarme in evidenza se non c'è un allarme `aperto`.
- `dashHero(items, [{id:'1',state:'aperto',priority:4,etype:'sos',worker:'Mario Rossi',opened_at:'…'}], me)` → contiene «Mario Rossi» e la classe dell'anello critico.
- Con `incidents === null` (azienda senza Sicurezza) → nessuna scheda allarme, nessuna frase sugli allarmi, nessun errore.
- In nessun caso l'HTML contiene «Presa in carico media», «Lavoratori protetti», «Squadre sul campo» (dati che oggi non esistono: la spec li esclude).
Run: `bash qa/dash-hero-check.sh` → Expected: FAIL («dashHero non definita»).

- [ ] **Step 2: Implementare `alarmSentence` e `dashHero` in `app.html`**

Saluto per ora del giorno + nome (da `ME.full_name`, altrimenti prima parte dell'email con iniziale maiuscola); frase da `alarmSentence`; scheda dell'allarme più urgente (stesso ordine della Centrale) con «Apri» → `#/centrale` e `CEN.sel`; fila di `kpiTile` dalle voci `items` (rosso solo `tone:'bad'`). `vDashboard` chiama `/incidents` solo se la voce `centrale` è visibile (`visibleNav()`), altrimenti passa `null`. Grafico 14 giorni: solo se i chiusi nella lista sono meno di 300 (lista non troncata); barre arrotondate, oggi in `--bad`, il massimo in `--info`. «Organizza» e i riquadri restano sotto, come schede B (`DASH_CARD` → classe `.dash-card` con `--r`, `--sh`).

- [ ] **Step 3: Controlli**

Run: `bash qa/dash-hero-check.sh && bash qa/console-syntax.sh && bash qa/ui-drift-check.sh && bash qa/i18n-gate.sh && BASE=http://localhost:8080 bash qa/home-tasks-e2e.sh && BASE=http://localhost:8080 bash qa/dashboard-caps-e2e.sh`
Expected: tutti OK.

- [ ] **Step 4: CHECKPOINT 3** — Panoramica come admin, operatore, pianificatore (senza allarmi), chiaro e scuro; proseguire solo con il sì.

- [ ] **Step 5: Commit nel worktree** (`feat(ux-b): Panoramica in stile Essenziale`)

---

### Task 5: App del lavoratore — Checkpoint 4

**Files:**
- Modify: `console/static/worker/index.html` (`<style>`, `app()` header e schermata Oggi, `renderProt`, `renderCheckin`, card «Adesso», `.tabbar`)

**Interfaces:**
- Consumes: token Task 1; funzioni esistenti `sos()`, `renderProt()`, `renderCheckin()`, `startCI()`, `appTabs()`.
- Produces: nessuna nuova interfaccia pubblica.

- [ ] **Step 1: Restyling secondo `B-App.dc.html`**

Testata: data piccola grigia + «Ciao, <nome>» 24/600, avatar a destra. Barra «Sei protetto»: scheda bianca con cerchio verde (o arancio/rosso se incompleta), riga con GPS/rete/batteria, orario check-in a destra. Scheda «Adesso»: fondo `--ink` testo `--ink-fg`, «Sono arrivato» bianco pieno, «Naviga» contorno. Check-in: 4 pulsanti a pillola (attivo pieno inchiostro), «Avvia check-in» su `--surface2`. Barra in basso **flottante**: margine 16 px, raggio 26 px, ombra `--sh-lg`, SOS 60 px rosso `--bad` al centro. **Il pulsante SOS grande della schermata Oggi resta** (nessun cambio di flusso), con raggio `--r-lg` e altezza ≥ 72 px.

- [ ] **Step 2: Controlli**

Run: `bash qa/console-syntax.sh && bash qa/look-b-check.sh && bash qa/ui-drift-check.sh && bash qa/i18n-gate.sh && BASE=http://localhost:8080 bash qa/sos-status-e2e.sh`
Expected: tutti OK.

- [ ] **Step 3: Verifica nel browser**

`:8091/worker/` a 390×844 come `mario@acme.loneworker.eu` (credenziali demo del progetto): Oggi, SOS dalla barra **annullato** entro 3 s, scelta check-in, tema scuro; ogni bersaglio nuovo ≥ 48 px (`getBoundingClientRect`).

- [ ] **Step 4: CHECKPOINT 4** — schermate chiaro/scuro all'utente; proseguire solo con il sì.

- [ ] **Step 5: Commit nel worktree** (`feat(ux-b): app del lavoratore in stile Essenziale`)

---

### Task 6: Superadmin, rifiniture, documentazione, unione

**Files:**
- Modify: `console/static/superadmin.html` (`<style>` locale: tabs, kpi, card, chip in linea con i token B)
- Modify: `docs/console-ui-manuale.md` (nuova §17 «Grafica Essenziale»), `docs/manuale-utente.md` (solo dove cambia ciò che si vede: Centrale a schede, Panoramica, app)
- Modify: `qa/ui-drift-baseline.json` (`bash qa/ui-drift-check.sh --update` solo se i numeri sono scesi)

- [ ] **Step 1: Superadmin** allineato ai componenti B (nessuna regola locale che ridefinisca colori o raggi già nei token). Verifica nel browser della scheda Panoramica del superadmin.
- [ ] **Step 2: Documentazione** (§17 con token, componenti, menu riducibile, schermate; manuale utente).
- [ ] **Step 3: Tutti i controlli**

Run: i controlli statici delle Global Constraints + e2e `loneworker`, `sos-status`, `home-tasks`, `dashboard-caps`, `consuntivi-correttezza`, `state-guards` contro `:8080`.
Expected: tutti verdi.

- [ ] **Step 4: Sì finale dell'utente** sul complesso (link alle schermate dei quattro checkpoint aggiornate).
- [ ] **Step 5: Unione** nel ramo `feat/worker-safety-perimeter` (`git merge --no-ff feat/ux-essenziale`), risoluzione conflitti con il lavoro degli altri processi, rieseguire i controlli statici, commit dell'unione. Riavvio della console non necessario (file statici); ricordare all'utente un Ctrl+Shift+R solo se il browser mostra ancora file vecchi.
