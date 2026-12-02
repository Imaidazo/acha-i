#!/usr/bin/env python3
"""Lists every text the code marks as translatable (the Swift compiler finds them) and checks
that Resources/Localization/en.lproj/Localizable.strings translates each one.

Usage: scripts/conferir-traducoes.py        (exit 1 if something is missing)
"""
import glob, json, os, re, subprocess, sys, tempfile

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
out = tempfile.mkdtemp()
for f in glob.glob(os.path.join(root, "Sources/*/*.swift")):
    os.utime(f)  # forces the compiler to visit every file
subprocess.run(["swift", "build", "-Xswiftc", "-emit-localized-strings",
                "-Xswiftc", "-emit-localized-strings-path", "-Xswiftc", out],
               cwd=root, check=True, stdout=subprocess.DEVNULL)
keys = set()
for f in glob.glob(os.path.join(out, "*.stringsdata")):
    for entries in json.load(open(f)).get("tables", {}).values():
        keys.update(e["key"] for e in entries)

strings = open(os.path.join(root, "Resources/Localization/en.lproj/Localizable.strings"), encoding="utf-8").read()
translated = {json.loads('"' + k + '"') for k in re.findall(r'^"((?:[^"\\]|\\.)*)"\s*=', strings, re.M)}
missing = sorted(keys - translated)
unused = sorted(translated - keys)
print(f"{len(keys)} textos no código · {len(translated)} traduzidos para o inglês")
for k in missing: print("FALTA:", repr(k))
for k in unused: print("sobra (não está mais no código):", repr(k))
sys.exit(1 if missing else 0)
