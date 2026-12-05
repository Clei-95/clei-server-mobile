"""Confere as traduções do app.

Todo texto dentro de tr('...') em app/lib precisa estar em cada
app/assets/i18n/<idioma>.json (mesmo que a tradução seja igual, como "Docker").

    python scripts/check_i18n.py            -> lista o que falta; sai com erro se faltar algo
    python scripts/check_i18n.py --unused   -> também lista traduções que ninguém usa

Checks the app translations: every tr('...') text in app/lib must exist in each
app/assets/i18n/<language>.json. Exits with an error when something is missing.
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIB = os.path.join(ROOT, 'app', 'lib')
I18N = os.path.join(ROOT, 'app', 'assets', 'i18n')


def scan(src):
    """Strings de nível superior: lista de (início, fim, partes, raw, triple)."""
    toks, i, n = [], 0, len(src)

    def read(i):
        raw = src[i] in 'rR'
        if raw:
            i += 1
        q = src[i]
        triple = src[i:i + 3] == q * 3
        ql = 3 if triple else 1
        j, parts, buf = i + ql, [], ''
        while j < n:
            if src.startswith(q * ql, j):
                if buf:
                    parts.append(('t', buf))
                return j + ql, parts, raw, triple
            c = src[j]
            if not raw and c == '\\':
                buf += src[j:j + 2]
                j += 2
                continue
            if not raw and src.startswith('${', j):
                if buf:
                    parts.append(('t', buf))
                    buf = ''
                k, d = j + 2, 1
                while k < n and d:
                    ch = src[k]
                    if ch in '\'"':
                        k = read(k)[0]
                        continue
                    if ch == '{':
                        d += 1
                    elif ch == '}':
                        d -= 1
                    k += 1
                parts.append(('i', src[j + 2:k - 1]))
                j = k
                continue
            if not raw and c == '$' and re.match(r'[A-Za-z_]', src[j + 1:j + 2]):
                if buf:
                    parts.append(('t', buf))
                    buf = ''
                m = re.match(r'[A-Za-z_][A-Za-z0-9_]*', src[j + 1:])
                parts.append(('i', m.group(0)))
                j += 1 + len(m.group(0))
                continue
            buf += c
            j += 1
        raise ValueError('string sem fim')

    while i < n:
        if src.startswith('//', i):
            i = src.find('\n', i)
            if i < 0:
                break
            continue
        if src.startswith('/*', i):
            i = src.find('*/', i) + 2
            continue
        c = src[i]
        if c in '\'"' or (c in 'rR' and src[i + 1:i + 2] in ('"', "'") and not (src[i - 1:i].isalnum() or src[i - 1:i] == '_')):
            end, parts, raw, triple = read(i)
            toks.append((i, end, parts, raw, triple))
            i = end
            continue
        i += 1
    return toks


def unescape(s):
    out, i = '', 0
    while i < len(s):
        if s[i] == '\\' and i + 1 < len(s):
            c = s[i + 1]
            if c == 'n':
                out += '\n'
            elif c == 't':
                out += '\t'
            elif c == 'u':
                m = re.match(r'u\{([0-9a-fA-F]+)\}|u([0-9a-fA-F]{4})', s[i + 1:])
                out += chr(int(m.group(1) or m.group(2), 16))
                i += 1 + len(m.group(0))
                continue
            else:
                out += c
            i += 2
            continue
        out += s[i]
        i += 1
    return out


def keys_in(src):
    """Chaves de tr('...') (strings adjacentes juntas, como o Dart faz)."""
    toks = scan(src)
    out, k = [], 0
    # tr() dentro de ${...} de outra string (ex.: comandos com mensagem de erro).
    for t in toks:
        for kind, v in t[2]:
            if kind == 'i' and 'tr(' in v:
                out.extend(keys_in(v))
    while k < len(toks):
        start = toks[k][0]
        if src[max(0, start - 3):start] != 'tr(':
            k += 1
            continue
        group = [toks[k]]
        while k + 1 < len(toks) and re.fullmatch(r'\s*', re.sub(r'//[^\n]*', '', src[group[-1][1]:toks[k + 1][0]])):
            k += 1
            group.append(toks[k])
        k += 1
        if any(t[3] or t[4] for t in group) or any(p[0] == 'i' for t in group for p in t[2]):
            continue  # tr com variável no texto: use {0} em vez de $x
        out.append(unescape(''.join(p[1] for t in group for p in t[2])))
    return out


def all_keys():
    keys = {}
    for root, _, files in os.walk(LIB):
        for f in sorted(files):
            if not f.endswith('.dart'):
                continue
            p = os.path.join(root, f)
            src = open(p, encoding='utf-8').read()
            for key in keys_in(src):
                keys.setdefault(key, os.path.relpath(p, ROOT).replace(os.sep, '/'))
            # Textos traduzidos por getter (TermKey.desc, fontes do terminal).
            if f == 'terminal_keys.dart':
                for m in re.finditer(r"TermKey\((['\"]).*?\1, '((?:[^'\\]|\\.)*)'", src):
                    keys.setdefault(unescape(m.group(2)), 'app/lib/terminal_keys.dart')
            m = re.search(r'const terminalFonts = <String, String>\{(.*?)\};', src, re.S)
            if m:
                for v in re.findall(r":\s*'([^']*)'", m.group(1)):
                    keys.setdefault(v, 'app/lib/screens/terminal_screen.dart')
    return keys


def main():
    keys = all_keys()
    failed = False
    for f in sorted(os.listdir(I18N)):
        if not f.endswith('.json'):
            continue
        tr = json.load(open(os.path.join(I18N, f), encoding='utf-8'))
        missing = [k for k in keys if k not in tr]
        print(f'{f}: {len(keys)} textos, {len(missing)} sem tradução')
        for k in missing:
            print(f'  FALTA  {keys[k]}: {json.dumps(k, ensure_ascii=False)}')
        if '--unused' in sys.argv:
            for k in tr:
                if k not in keys:
                    print(f'  SOBRA  {json.dumps(k, ensure_ascii=False)}')
        failed |= bool(missing)
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
