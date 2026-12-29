#!/usr/bin/env python3
"""UI-, Login-, Layout-, PWA- und Offline-Check für Tinydroid-Proxmox (Playwright/Chromium).

Aufruf:
    python3 harness/ui_check.py --base http://10.120.1.10:8080 \
        --password 'AdminPasswort...' [--localhost-base http://localhost:18080] \
        [--save-previews]

  --base            Externe URL (http://<CT-IP>:8080) – Login, Layout, PWA-Bausteine
  --localhost-base  Optional: gleiche Instanz über SSH-Tunnel auf localhost
                    (Secure Context) – dort werden Service Worker + Offline getestet
  --password        Admin-Passwort (oder Env TINYDROID_ADMIN_PASSWORD)
  --save-previews   docs/preview.png (1440x900) + docs/preview-mobile.png (390x844) schreiben

Prüft:
  * Basic Auth: ohne/mit falschem Passwort 401, mit Passwort 200; /healthz 200
  * App: Canvas da, WebSocket verbunden, Home-Screen gezeichnet, keine JS-Fehler
  * Mobile 320/360/375/390/414/430: kein h-Scroll, Inputs >= 16px, Touch-Ziele >= 40px
  * Desktop 768/1024/1280/1440/1920: kein h-Scroll, Canvas sichtbar, :focus-visible
  * PWA: Manifest, Icons (192/512/maskable/180), Meta-Tags, /sw.js, /offline.html
  * Offline (nur Secure Context/localhost): SW ready, set_offline(True) → klare
    Offline-Seite, kein Weiß, keine API/Auth-Daten im Cache
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[1]
MOBILE_WIDTHS = [320, 360, 375, 390, 414, 430]
DESKTOP_WIDTHS = [768, 1024, 1280, 1440, 1920]
ICONS = {
    "/icons/icon-192.png": 192,
    "/icons/icon-512.png": 512,
    "/icons/icon-maskable-512.png": 512,
    "/icons/apple-touch-icon-180.png": 180,
    "/icons/favicon-32.png": 32,
}

passed = 0
failed = 0
warned = 0
failures: list[str] = []


def check(name: str, cond: bool, detail: str = "") -> bool:
    global passed, failed
    if cond:
        passed += 1
        print(f"PASS: {name}")
        return True
    failed += 1
    failures.append(name)
    print(f"FAIL: {name}" + (f" – {detail}" if detail else ""))
    return False


def warn(name: str, detail: str = "") -> None:
    global warned
    warned += 1
    print(f"WARN: {name}" + (f" – {detail}" if detail else ""))


def http_get(url: str, *, user: str | None = None, password: str | None = None,
             timeout: int = 15) -> tuple[int, bytes, str]:
    req = urllib.request.Request(url)
    if user is not None:
        tok = base64.b64encode(f"{user}:{password}".encode()).decode()
        req.add_header("Authorization", f"Basic {tok}")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return int(r.status), r.read(), r.headers.get("Content-Type", "")
    except urllib.error.HTTPError as e:
        return int(e.code), e.read(), e.headers.get("Content-Type", "")
    except Exception as e:  # noqa: BLE001
        return 0, str(e).encode(), ""


def new_context(browser, width: int, height: int, *, mobile: bool = False,
                password: str | None = None):
    kw = dict(viewport={"width": width, "height": height},
              is_mobile=mobile, has_touch=mobile,
              device_scale_factor=3 if mobile else 1)
    if password:
        kw["http_credentials"] = {"username": "admin", "password": password}
    return browser.new_context(**kw)


def open_and_check_app(browser, base: str, password: str, *, mobile: bool = False,
                       width: int = 1440, height: int = 900, wait_ms: int = 1800) -> dict:
    ctx = new_context(browser, width, height, mobile=mobile, password=password)
    page = ctx.new_page()
    errors: list[str] = []
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: errors.append(f"console.{m.type}: {m.text}") if m.type == "error" else None)
    sockets: list = []
    page.on("websocket", lambda ws: sockets.append(ws))
    page.goto(base + "/", wait_until="domcontentloaded", timeout=30000)
    page.wait_for_selector("#c", timeout=15000)
    page.wait_for_timeout(wait_ms)
    info = page.evaluate("""() => {
        const c = document.getElementById('c');
        const g = c.getContext('2d');
        let colors = 0, w = c.width, h = c.height;
        try {
          if (w > 0 && h > 0) {
            const d = g.getImageData(0, Math.floor(h / 2), w, 1).data;
            const s = new Set();
            for (let i = 0; i < d.length; i += 4) s.add(d[i] + ',' + d[i+1] + ',' + d[i+2]);
            colors = s.size;
          }
        } catch (e) { colors = -1; }
        const m = document.getElementById('m');
        return {w, h, colors, status: m ? m.textContent : '', title: document.title};
    }""")
    return {"ctx": ctx, "page": page, "errors": errors, "sockets": sockets, **info}


def check_auth(base: str, password: str) -> None:
    code, body, _ = http_get(base + "/")
    check("Ohne Login: GET / → 401", code == 401, f"Code {code}")
    code, _, _ = http_get(base + "/", user="admin", password="falsches-passwort-xyz")
    check("Falsches Passwort: GET / → 401", code == 401, f"Code {code}")
    code, body, ctype = http_get(base + "/", user="admin", password=password)
    check("Login mit Admin-Passwort: GET / → 200", code == 200, f"Code {code}")
    check("Seite enthält Tinydroid-Canvas", b'<canvas id="c"' in body, f"{len(body)} Bytes")
    check("Seite enthält injiziertes Manifest", b'manifest.webmanifest' in body)
    check("Seite liefert HTML", "text/html" in ctype, ctype)
    code, body, _ = http_get(base + "/healthz")
    check("GET /healthz (ohne Login) → 200", code == 200 and body.strip() == b"ok", f"Code {code}")
    code, _, _ = http_get(base + "/ws")
    check("GET /ws ohne Login → 401", code in (401, 400), f"Code {code}")


def check_pwa_http(base: str) -> None:
    code, body, ctype = http_get(base + "/manifest.webmanifest")
    check("/manifest.webmanifest → 200", code == 200, f"Code {code}")
    man = {}
    try:
        man = json.loads(body.decode())
    except Exception as e:  # noqa: BLE001
        check("Manifest ist JSON", False, str(e))
    if man:
        check("Manifest: name + short_name", bool(man.get("name")) and bool(man.get("short_name")))
        check("Manifest: start_url/scope/display standalone",
              man.get("start_url") == "/" and man.get("scope") == "/" and man.get("display") == "standalone")
        check("Manifest: theme_color/background_color passend",
              man.get("theme_color") == "#0b2a6f" and man.get("background_color") == "#0b2a6f")
        icons = man.get("icons", [])
        sizes = {(i.get("sizes"), i.get("purpose", "any")) for i in icons}
        check("Manifest: Icons 192+512 any + 512 maskable",
              ("192x192", "any") in sizes and ("512x512", "any") in sizes and ("512x512", "maskable") in sizes,
              str(sorted(sizes)))
    for path, size in ICONS.items():
        code, data, ctype = http_get(base + path)
        ok = code == 200 and data[:8] == b"\x89PNG\r\n\x1a\n"
        check(f"Icon {path} → 200 PNG", ok, f"Code {code}, {len(data)} B")
    code, body, ctype = http_get(base + "/sw.js")
    check("/sw.js → 200 JavaScript", code == 200 and ("javascript" in ctype or body.startswith(b"/*")), f"{code} {ctype}")
    code, body, _ = http_get(base + "/offline.html")
    check("/offline.html → 200", code == 200 and "Keine Verbindung".encode() in body, f"Code {code}")
    code, _, _ = http_get(base + "/pwa.js")
    check("/pwa.js → 200", code == 200, f"Code {code}")


def check_dom(browser, base: str, password: str) -> None:
    ctx = new_context(browser, 1440, 900, password=password)
    page = ctx.new_page()
    page.goto(base + "/", wait_until="domcontentloaded", timeout=30000)
    page.wait_for_selector("#c", timeout=15000)
    meta = page.evaluate("""() => {
        const q = (s) => document.querySelector(s);
        const links = [...document.querySelectorAll('link')].map(l => l.rel + '=' + l.getAttribute('href'));
        const viewport = (q('meta[name=viewport]') || {}).content || '';
        return {
          manifest: !!(q('link[rel=manifest]')),
          theme: (q('meta[name=theme-color]') || {}).content || '',
          appleIcon: !!(q('link[rel=apple-touch-icon]')),
          appleCapable: (q('meta[name=apple-mobile-web-app-capable]') || {}).content || '',
          appleTitle: (q('meta[name=apple-mobile-web-app-title]') || {}).content || '',
          viewport, links,
        };
    }""")
    check("DOM: <link rel=manifest> vorhanden", meta["manifest"])
    check("DOM: theme-color #0b2a6f", meta["theme"] == "#0b2a6f", meta["theme"])
    check("DOM: apple-touch-icon + apple-mobile-web-app-*",
          meta["appleIcon"] and meta["appleCapable"] == "yes" and bool(meta["appleTitle"]))
    check("DOM: viewport-fit=cover", "viewport-fit=cover" in meta["viewport"], meta["viewport"])
    # Icon-Größen im Browser prüfen (naturalWidth)
    sizes = page.evaluate("""async (paths) => {
        const out = {};
        for (const p of paths) {
          out[p] = await new Promise((res) => {
            const im = new Image();
            im.onload = () => res([im.naturalWidth, im.naturalHeight]);
            im.onerror = () => res([0, 0]);
            im.src = p;
          });
        }
        return out;
    }""", list(ICONS.keys()))
    for path, want in ICONS.items():
        got = sizes.get(path, [0, 0])
        check(f"Icon {path} naturalWidth {want}", got == [want, want], str(got))
    ctx.close()


def check_app(browser, base: str, password: str, *, save_previews: bool = False) -> None:
    r = open_and_check_app(browser, base, password, mobile=False, width=1440, height=900, wait_ms=2200)
    page = r["page"]
    check("WebSocket /ws verbunden", len(r["sockets"]) > 0, f"{len(r['sockets'])} Sockets")
    ws_urls = [getattr(w, "url", "") for w in r["sockets"]]
    check("WebSocket-URL endet auf /ws", any(u.endswith("/ws") for u in ws_urls), str(ws_urls))
    check("Canvas hat Bildgröße", r["w"] > 0 and r["h"] > 0, f"{r['w']}x{r['h']}")
    check("Home-Screen gezeichnet (nicht einfarbig)", r["colors"] > 1, f"{r['colors']} Farben in Zeile")
    check("Statuszeile verbunden", r["status"] != "Connecting", r["status"])
    check("Keine JS-/Konsolenfehler", len(r["errors"]) == 0, "; ".join(r["errors"][:3]))
    if save_previews:
        docs = ROOT / "docs"
        docs.mkdir(exist_ok=True)
        out = docs / "preview.png"
        page.screenshot(path=str(out))
        print(f"INFO: Vorschaubild {out} ({out.stat().st_size} B)")
    r["ctx"].close()


def check_layout(browser, base: str, password: str, *, save_previews: bool = False) -> None:
    for width in MOBILE_WIDTHS:
        r = open_and_check_app(browser, base, password, mobile=True, width=width, height=844, wait_ms=1200)
        page = r["page"]
        m = page.evaluate("""() => {
            const de = document.documentElement, b = document.body;
            const over = [];
            for (const el of document.querySelectorAll('body *')) {
              if (el.id === 't') continue; // unsichtbares IME-Hilfsfeld
              const st = getComputedStyle(el);
              if (st.display === 'none' || st.visibility === 'hidden' || st.opacity === '0') continue;
              const rc = el.getBoundingClientRect();
              if (rc.width === 0 || rc.height === 0) continue;
              if (rc.right > innerWidth + 0.5 || rc.left < -0.5) over.push(`${el.tagName}#${el.id} ${Math.round(rc.left)}..${Math.round(rc.right)}`);
            }
            const inputs = [];
            for (const el of document.querySelectorAll('input,select,textarea')) {
              const st = getComputedStyle(el);
              if (st.display === 'none' || st.visibility === 'hidden' || st.opacity === '0') continue;
              inputs.push({id: el.id, tag: el.tagName, fs: parseFloat(st.fontSize)});
            }
            const small = [];
            for (const el of document.querySelectorAll('button,select,input,a,[role=button]')) {
              if (el.id === 't') continue;
              const st = getComputedStyle(el);
              if (st.display === 'none' || st.visibility === 'hidden' || el.offsetParent === null) continue;
              const rc = el.getBoundingClientRect();
              if (rc.width < 40 || rc.height < 40) small.push(`${el.tagName}#${el.id} ${Math.round(rc.width)}x${Math.round(rc.height)}`);
            }
            window.scrollTo(200, 0);
            return {sw: de.scrollWidth, bsw: b.scrollWidth, iw: innerWidth, sx: window.scrollX,
                    over, inputs, small,
                    ox: getComputedStyle(de).overflowX, obx: getComputedStyle(de).overscrollBehaviorX};
        }""")
        tag = f"Mobile {width}px"
        check(f"{tag}: kein horizontales Scrollen",
              m["sw"] <= m["iw"] and m["bsw"] <= m["iw"] and m["sx"] == 0,
              f"scrollWidth={m['sw']}/{m['bsw']} inner={m['iw']} scrollX={m['sx']}")
        check(f"{tag}: keine Überläufer", len(m["over"]) == 0, "; ".join(m["over"][:4]))
        check(f"{tag}: Inputs/Selects >= 16px", all(i["fs"] >= 16 for i in m["inputs"]),
              str(m["inputs"]))
        check(f"{tag}: Touch-Ziele >= 40px", len(m["small"]) == 0, "; ".join(m["small"][:4]))
        check(f"{tag}: overflow-x clip + overscroll none",
              m["ox"] == "clip" and m["obx"] == "none", f"{m['ox']} / {m['obx']}")
        check(f"{tag}: keine JS-Fehler", len(r["errors"]) == 0, "; ".join(r["errors"][:2]))
        if save_previews and width == 390:
            docs = ROOT / "docs"
            docs.mkdir(exist_ok=True)
            out = docs / "preview-mobile.png"
            page.screenshot(path=str(out))
            print(f"INFO: Mobile Vorschaubild {out} ({out.stat().st_size} B)")
        r["ctx"].close()

    for width in DESKTOP_WIDTHS:
        height = 900 if width >= 1024 else 800
        r = open_and_check_app(browser, base, password, mobile=False, width=width, height=height, wait_ms=1200)
        page = r["page"]
        m = page.evaluate("""() => {
            const de = document.documentElement;
            const c = document.getElementById('c').getBoundingClientRect();
            return {sw: de.scrollWidth, iw: innerWidth, cw: c.width, ch: c.height,
                    top: c.top, bottom: c.bottom, ih: innerHeight};
        }""")
        tag = f"Desktop {width}px"
        check(f"{tag}: kein horizontales Scrollen", m["sw"] <= m["iw"], f"{m['sw']} > {m['iw']}")
        check(f"{tag}: Canvas sichtbar", m["cw"] > 100 and m["ch"] > 100 and m["top"] >= 0 and m["bottom"] <= m["ih"] + 1,
              str(m))
        page.keyboard.press("Tab")
        page.wait_for_timeout(120)
        fv = page.evaluate("""() => {
            const el = document.activeElement;
            if (!el) return {ok: false};
            const st = getComputedStyle(el);
            return {ok: el.matches(':focus-visible') && st.outlineStyle !== 'none' && parseFloat(st.outlineWidth) >= 2,
                    tag: el.tagName, id: el.id, outline: st.outlineStyle + ' ' + st.outlineWidth};
        }""")
        check(f"{tag}: :focus-visible sichtbar (Tab)", fv.get("ok", False), str(fv))
        check(f"{tag}: keine JS-Fehler", len(r["errors"]) == 0, "; ".join(r["errors"][:2]))
        r["ctx"].close()


def check_sw_offline(browser, local_base: str, password: str) -> None:
    ctx = new_context(browser, 1280, 800, password=password)
    page = ctx.new_page()
    errs: list[str] = []
    page.on("pageerror", lambda e: errs.append(str(e)))
    page.goto(local_base + "/", wait_until="domcontentloaded", timeout=30000)
    page.wait_for_selector("#c", timeout=15000)
    ready = page.evaluate("""async () => {
        if (!('serviceWorker' in navigator)) return {ok: false, why: 'kein navigator.serviceWorker'};
        const reg = await Promise.race([
          navigator.serviceWorker.ready.then((r) => ({ok: true, scope: r.scope})),
          new Promise((res) => setTimeout(() => res({ok: false, why: 'timeout'}), 10000)),
        ]);
        const keys = await caches.keys();
        return {...reg, keys};
    }""")
    check("Service Worker ready (localhost/HTTPS)", bool(ready.get("ok")), str(ready))
    check("Cache angelegt", len(ready.get("keys", [])) > 0, str(ready.get("keys")))
    page.wait_for_timeout(800)
    cached = page.evaluate("""async () => {
        const out = {};
        for (const k of await caches.keys()) {
          const c = await caches.open(k);
          out[k] = (await c.keys()).map((r) => new URL(r.url).pathname);
        }
        return out;
    }""")
    flat = [p for paths in cached.values() for p in paths]
    check("Cache enthält nur PWA-Shell-Dateien (kein /, /ws, /api)",
          all(p in ("/offline.html", "/manifest.webmanifest") or p.startswith("/icons/") for p in flat),
          str(flat))
    ctx.set_offline(True)
    try:
        page.reload(wait_until="domcontentloaded", timeout=15000)
        page.wait_for_timeout(700)
        text = page.evaluate("() => document.body ? document.body.innerText : ''")
        check("Offline-Reload: klare Meldung 'Keine Verbindung'", "Keine Verbindung" in text, text[:80])
        check("Offline-Reload: kein weißer Bildschirm (Text sichtbar)", len(text.strip()) > 20)
        check("Offline-Reload: kein Browser-Fehler", len(errs) == 0, "; ".join(errs[:2]))
    finally:
        ctx.set_offline(False)
    page.reload(wait_until="domcontentloaded", timeout=20000)
    page.wait_for_selector("#c", timeout=15000)
    page.wait_for_timeout(800)
    check("Nach Online: App lädt wieder (Canvas da)", page.locator("#c").count() == 1)
    ctx.close()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", required=True)
    ap.add_argument("--localhost-base", default="")
    ap.add_argument("--password", default=os.environ.get("TINYDROID_ADMIN_PASSWORD", ""))
    ap.add_argument("--save-previews", action="store_true")
    args = ap.parse_args()
    base = args.base.rstrip("/")
    if not args.password:
        print("FEHLER: --password oder TINYDROID_ADMIN_PASSWORD required", file=sys.stderr)
        return 2
    local_base = args.localhost_base.rstrip("/") if args.localhost_base else ""
    if not local_base and ("localhost" in base or "127.0.0.1" in base):
        local_base = base

    check_auth(base, args.password)
    check_pwa_http(base)

    with sync_playwright() as p:
        browser = p.chromium.launch(headless=True)
        try:
            check_dom(browser, base, args.password)
            check_app(browser, base, args.password, save_previews=args.save_previews)
            check_layout(browser, base, args.password, save_previews=args.save_previews)
            if local_base:
                check_sw_offline(browser, local_base, args.password)
            else:
                warn("Service Worker/Offline-Test übersprungen – braucht Secure Context (localhost/HTTPS); "
                     "mit --localhost-base via SSH-Tunnel testen")
        finally:
            browser.close()

    print()
    print(f"ERGEBNIS: {passed} bestanden, {failed} fehlgeschlagen, {warned} Hinweise")
    if failed:
        print("Fehlgeschlagen: " + ", ".join(failures))
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
