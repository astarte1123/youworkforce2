#!/usr/bin/env python3
"""Inventario unico delle colonne cifrate (bug 01/12/2026).

La rotazione della chiave dei segreti ricifra, la pulizia elimina le chiavi vecchie e l'azzeramento
svuota i segreti persi SOLO per le colonne di `crypto::SECRET_COLUMNS` (core/src/crypto.rs). Una
colonna cifrata che manca dall'elenco resta con la chiave vecchia e, 5 minuti dopo la rotazione,
diventa illeggibile per sempre (così si erano perse la chiave VAPID del «Stai bene?», il segreto del
client Autentika e l'id_token delle sessioni).

Controlli (statici, non serve il core):
 1. ogni `secrets.encrypt(` in core/src (fuori dai test) ha, sulla riga o nelle 2 sopra, il
    marcatore `// segreto: app.<tabella>.<colonna>` (oppure `// segreto: inventario` nel solo
    crypto_migrate, che ricifra l'elenco stesso);
 2. la colonna del marcatore è nell'inventario;
 3. l'SQL subito dopo la cifratura (10 righe) nomina davvero quella tabella e quella colonna
    (un marcatore sbagliato non passa);
 4. ogni colonna dell'inventario esiste nelle migrazioni.
Uso: python -I qa/secret_columns_check.py   (exit 1 se qualcosa non torna)
"""
import os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, 'core', 'src'); MIG = os.path.join(ROOT, 'core', 'migrations')

crypto = open(os.path.join(SRC, 'crypto.rs'), encoding='utf-8').read()
m = re.search(r'pub const SECRET_COLUMNS: &\[SecretColumn\] = &\[(.*?)\n\];', crypto, re.S)
if not m: sys.exit('FAIL  SECRET_COLUMNS non trovato in core/src/crypto.rs')
inv = set(re.findall(r'table:\s*"([a-z_]+)".*?col:\s*"([a-z_]+)"', m.group(1), re.S))
if not inv: sys.exit('FAIL  inventario vuoto')

bad = []; sites = 0
for fn in sorted(os.listdir(SRC)):
    if not fn.endswith('.rs'): continue
    lines = open(os.path.join(SRC, fn), encoding='utf-8').read().split('\n')
    # il modulo dei test (in fondo al file) non scrive nel DB
    end = next((i for i, l in enumerate(lines) if l.startswith('#[cfg(test)]')), len(lines))
    for i in range(end):
        if 'secrets.encrypt(' not in lines[i] or lines[i].lstrip().startswith('//'): continue
        sites += 1
        where = f'core/src/{fn}:{i + 1}'
        ctx = '\n'.join(lines[max(0, i - 2):i + 1])
        mk = re.search(r'//\s*segreto:\s*(app\.([a-z_]+)\.([a-z_]+)|inventario)\b', ctx)
        if not mk:
            bad.append(f'{where}: cifratura senza marcatore «// segreto: app.<tabella>.<colonna>» '
                       f'(aggiungi la colonna a crypto::SECRET_COLUMNS e il marcatore)'); continue
        if mk.group(1) == 'inventario':
            if fn != 'main.rs': bad.append(f'{where}: «segreto: inventario» è ammesso solo in crypto_migrate (main.rs)')
            continue
        t, c = mk.group(2), mk.group(3)
        if (t, c) not in inv:
            bad.append(f'{where}: app.{t}.{c} cifrata ma NON in crypto::SECRET_COLUMNS: la rotazione la perderebbe'); continue
        after = '\n'.join(lines[i:i + 10])
        if not re.search(rf'app\.{t}\b', after) or not re.search(rf'\b{c}\b', after):
            bad.append(f'{where}: il marcatore dice app.{t}.{c} ma l\'SQL che segue non scrive lì')

migs = '\n'.join(open(os.path.join(MIG, f), encoding='utf-8').read() for f in sorted(os.listdir(MIG)) if f.endswith('.sql'))
for t, c in sorted(inv):
    if not re.search(rf'CREATE TABLE(?: IF NOT EXISTS)?\s+(?:app\.)?{t}\b', migs, re.I):
        bad.append(f'inventario: tabella app.{t} non trovata nelle migrazioni')
    elif not re.search(rf'\b{c}\b', migs):
        bad.append(f'inventario: colonna {t}.{c} non trovata nelle migrazioni')

for b in bad: print('FAIL ', b)
print(f'secret-columns-check: {sites} cifrature nel codice, {len(inv)} colonne nell\'inventario, {len(bad)} problemi')
sys.exit(1 if bad else 0)
