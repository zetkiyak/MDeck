#!/usr/bin/env python3
"""Localization/*.json dosyalarından Swift tablosu üretir; eksik, fazla ya da bozuk çeviri varsa durur.
Kullanım: make_strings.py <çıktı.swift>"""
import glob, json, os, re, sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
keys, used = set(), re.compile(r'(?<![A-Za-z0-9_.])t\("((?:[^"\\]|\\.)*)"')
for path in glob.glob(root + "/Sources/*.swift") + glob.glob(root + "/Shared/*.swift") + glob.glob(root + "/Widget/*.swift"):
    keys |= set(used.findall(open(path).read()))
errors, tables = [], {}
for path in sorted(glob.glob(root + "/Localization/*.json")):
    name = os.path.basename(path)[:-5]
    table = json.load(open(path))
    errors += [f"{name}: eksik: {k}" for k in sorted(keys - set(table))]
    errors += [f"{name}: kullanılmıyor: {k}" for k in sorted(set(table) - keys)]
    for key, text in table.items():
        wanted = set(re.findall(r"\{(\d)\}", key))
        got = re.findall(r"\{(\d)(?::(?:e|de))?\}", text)
        if wanted != set(got) or len(re.findall(r"[{}]", text)) != 2 * len(got):
            errors.append(f"{name}: yer tutucu tutmuyor: {key} → {text}")
        if not text.strip() or (key[0] == " ") != (text[0] == " "):
            errors.append(f"{name}: boş ya da baştaki boşluk farklı: {key!r}")
    tables[name] = table
if errors:
    sys.exit("\n".join(errors))
with open(sys.argv[1], "w") as out:
    out.write("// Scripts/make_strings.py üretti; elle değiştirme.\nenum Translations {\n    static let tables: [String: [String: String]] = [\n")
    out.write("".join(f"        {json.dumps(n)}: {n.replace('-', '_')},\n" for n in tables) + "    ]\n")
    for name, table in tables.items():
        out.write(f"    private static let {name.replace('-', '_')}: [String: String] = [\n")
        out.write("".join(f"        {json.dumps(k, ensure_ascii=False)}: {json.dumps(v, ensure_ascii=False)},\n" for k, v in sorted(table.items())))
        out.write("    ]\n")
    out.write("}\n")
print(f"Çeviri: {len(keys)} metin, İngilizce + {len(tables)} dil")
