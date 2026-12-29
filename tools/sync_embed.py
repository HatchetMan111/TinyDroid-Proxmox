#!/usr/bin/env python3
"""Bettet deploy/* und web/** deterministisch als base64-Tar in install/tinydroid.sh ein.

Aufruf: python3 tools/sync_embed.py [--check]
  ohne --check : schreibt den PAYLOAD-Block im Installer neu
  --check      : prüft nur, ob der Block aktuell ist (Exit 1 bei Abweichung)

Der Block liegt zwischen:
  # >>> BEGIN EMBEDDED PAYLOAD
  # >>> END EMBEDDED PAYLOAD
und enthält ein gzip-tar mit:
  tinydroid.service, nginx-tinydroid.conf, tinydroid.env, web/<...>
"""
from __future__ import annotations

import base64
import gzip
import io
import sys
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
INSTALLER = ROOT / "install" / "tinydroid.sh"
BEGIN = "# >>> BEGIN EMBEDDED PAYLOAD"
END = "# >>> END EMBEDDED PAYLOAD"
FILES = [
    ("deploy/tinydroid.service", "tinydroid.service", 0o644),
    ("deploy/nginx-tinydroid.conf", "nginx-tinydroid.conf", 0o644),
    ("deploy/tinydroid.env", "tinydroid.env", 0o644),
]


def build_payload() -> str:
    entries: list[tuple[str, bytes, int]] = []
    for src, arc, mode in FILES:
        entries.append((arc, (ROOT / src).read_bytes(), mode))
    web = ROOT / "web"
    for p in sorted(web.rglob("*")):
        if p.is_file() and not p.name.startswith("."):
            entries.append((str(p.relative_to(ROOT)), p.read_bytes(), 0o644))

    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w") as tf:
        for arc, data, mode in entries:
            ti = tarfile.TarInfo(arc)
            ti.size = len(data)
            ti.mtime = 0
            ti.mode = mode
            ti.uid = ti.gid = 0
            ti.uname = ti.gname = ""
            tf.addfile(ti, io.BytesIO(data))
    gz = gzip.compress(raw.getvalue(), mtime=0, compresslevel=9)
    # Eine Zeile (base64 enthaelt keine Sonderzeichen -> printf %q bleibt unveraendert)
    lines = [base64.b64encode(gz).decode("ascii")]

    block = [
        BEGIN,
        "# Deterministisches tar.gz (deploy/* + web/**) als base64.",
        "# Generiert von tools/sync_embed.py – nicht von Hand ändern.",
        "TINYDROID_PAYLOAD_B64=$(cat <<'PAYLOAD_EOF'",
        *lines,
        "PAYLOAD_EOF",
        ")",
        END,
    ]
    return "\n".join(block)


def main() -> int:
    check = "--check" in sys.argv[1:]
    text = INSTALLER.read_text()
    if BEGIN not in text or END not in text:
        print(f"Marker fehlt in {INSTALLER}")
        return 1
    start = text.index(BEGIN)
    end = text.index(END) + len(END)
    block = build_payload()
    new = text[:start] + block + text[end:]
    if check:
        if text == new:
            print("PAYLOAD aktuell")
            return 0
        print("PAYLOAD veraltet – tools/sync_embed.py ausführen")
        return 1
    if new != text:
        INSTALLER.write_text(new)
        print(f"PAYLOAD aktualisiert ({len(block)} Zeichen)")
    else:
        print("PAYLOAD unverändert")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
