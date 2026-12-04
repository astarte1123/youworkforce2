"""Genera console/static/i18n-en.js dal dizionario console/tools/i18n/en.json.

Uso (dalla radice del repo):
    python -I -X utf8 console/tools/i18n/extract.py          # elenca i testi italiani delle pagine
    python -I -X utf8 console/tools/i18n/build.py            # rigenera i18n-en.js
    python -I -X utf8 console/tools/i18n/build.py --missing  # testi senza traduzione (da aggiungere a en.json)

en.json: {"phrases": {"testo italiano": "English"}, "templates": {"Testo con {0}": "Text with {0}"}}
"""
import json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..', '..'))
SRC = os.path.join(HERE, 'en.json')
OUT = os.path.join(ROOT, 'console', 'static', 'i18n-en.js')
STRINGS = os.path.join(HERE, 'strings.json')
MISSING_OK = os.path.join(HERE, 'missing-ok.txt')


def real_phrase(k):
    """Una frase mostrabile: almeno due parole, senza segni di codice e senza iniziare con punteggiatura."""
    k2 = re.sub(r'\{\d+\}', '', k)
    # 04/12/2026: le parentesi tonde sono testo normale («Allarmi (DVR)»): prima ogni frase che ne aveva
    # una era scartata e ~100 frasi mostrate restavano senza inglese. Codice = parentesi attaccata a
    # una parola («fn(x)», «COALESCE(…)»).
    if re.search(r"[{}\[\]<>|\\`+$&]|(?<! )=|=(?! )|;(?!$|[\s»”])|\w\(|=>|\b(Some|None|bind|replace)\b", k2): return False
    if not re.match(r"^[A-Za-zÀ-ÖØ-öø-ÿ«“(0-9⚠✓✦•·🔎📞]", k2.strip()): return False
    return bool(re.search(r"[A-Za-zÀ-ÿ]{3,}\s+\S*[A-Za-zÀ-ÿ]{2,}", k2))


def main():
    d = json.load(open(SRC, encoding='utf-8'))
    ph, tpl = d.get('phrases', {}), d.get('templates', {})
    bad = [k for k, v in tpl.items() if sorted(re.findall(r'\{\d+\}', k)) != sorted(re.findall(r'\{\d+\}', v))]
    if bad:
        sys.exit('segnaposto diversi tra italiano e inglese: %r' % bad[:5])
    if '--missing' in sys.argv or '--gate' in sys.argv:
        s = json.load(open(STRINGS, encoding='utf-8'))
        miss = [k for k in s['phrases'] if k not in ph] + [k for k in s['templates'] if k not in tpl]
        if '--gate' in sys.argv:
            # UI-16 (audit 30/11/2026): controllo per qa/run-all.sh. Contano solo le FRASI vere
            # (niente pezzi di codice, chiavi o simboli); i frammenti noti stanno in missing-ok.txt.
            ok = set()
            if os.path.exists(MISSING_OK):
                ok = {l.rstrip('\n') for l in open(MISSING_OK, encoding='utf-8') if l.strip() and not l.startswith('#')}
            miss = [k for k in miss if real_phrase(k) and k not in ok]
            for k in miss: print('SENZA TRADUZIONE  ' + k)
            print('i18n-gate: %d frasi senza traduzione inglese (aggiungile a en.json, poi build.py)' % len(miss))
            sys.exit(1 if miss else 0)
        print('\n'.join(miss)); print('-- %d senza traduzione' % len(miss), file=sys.stderr); return
    # una parola o etichetta in minuscolo compare spesso con l'iniziale maiuscola (stati, pulsanti)
    for k, v in list(ph.items()):
        if k[:1].islower() and v[:1].islower():
            ph.setdefault(k[:1].upper() + k[1:], v[:1].upper() + v[1:])
    # i modelli più lunghi (più specifici) prima
    tl = sorted(([k, v] for k, v in tpl.items() if k != v), key=lambda kv: -len(kv[0]))
    body = {'phrases': {k: v for k, v in sorted(ph.items()) if k != v}, 'templates': tl}
    js = ('/* GENERATO da console/tools/i18n/build.py — non modificare a mano: modifica en.json. */\n'
          'window.YW_I18N_EN=' + json.dumps(body, ensure_ascii=False, separators=(',', ':')) + ';\n')
    open(OUT, 'w', encoding='utf-8', newline='\n').write(js)
    print('%s: %d frasi, %d modelli, %d KB' % (os.path.relpath(OUT, ROOT), len(body['phrases']), len(tl), len(js.encode()) // 1024))


if __name__ == '__main__':
    main()
