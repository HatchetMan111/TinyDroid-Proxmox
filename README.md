# Tinydroid – Proxmox-LXC

Android-11-Apps im Browser – als schlanker, unprivilegierter Proxmox-LXC. Der
Installer holt das offizielle Linux-Release von
[zhinea/tinydroid](https://github.com/zhinea/tinydroid) („ein ganzer
Android-Emulator in 50 MB RAM“, ohne VM und ohne KVM), prüft die SHA256-Summe,
richtet einen systemd-Service ein und stellt den Web-Screen über nginx mit
HTTP-Basic-Auth im LAN bereit.

Tinydroid ist eine Kompatibilitätsschicht wie Wine – nur für Android: keine
virtuelle Maschine, kein Gast-Kernel, ein Prozess, ARM64-Bibliotheken werden
zur Laufzeit nach x86-64 übersetzt, das AOSP-11-Framework läuft auf einer
eigenen VM mit JIT.

![Vorschaubild der Web-UI von Tinydroid](docs/preview.png)

> [!IMPORTANT]
> **Lizenz:** Tinydroid steht unter der **PolyForm Noncommercial License 1.0.0**
> – frei für persönliche und nichtkommerzielle Nutzung. **Gewerbliche Nutzung
> braucht eine kostenpflichtige Lizenz** beim Upstream (fadla@biome.id, siehe
> [LICENSE](https://github.com/zhinea/tinydroid/blob/main/LICENSE)). Der
> Installer in diesem Repo (MIT) lädt ausschließlich das offizielle Release und
> verändert es nicht. Details unter [Rechtliches](#rechtliches).

## Der Einzeiler

Auf dem Proxmox-VE-Host als `root`:

```bash
bash -c "$(wget --no-cache --no-cookies -qLO - https://raw.githubusercontent.com/HatchetMan111/TinyDroid-Proxmox/main/install/tinydroid.sh)"
```

Mit Optionen direkt hinter dem schließenden Anführungszeichen:

```bash
bash -c "$(wget --no-cache --no-cookies -qLO - https://raw.githubusercontent.com/HatchetMan111/TinyDroid-Proxmox/main/install/tinydroid.sh)" -- --id 150 --port 8080 --admin-password 'MeinSicheresPasswort123'
```

Das Script **legt einen unprivilegierten Debian-13-LXC an** (Fallback Debian
12), wählt automatisch Storage (Thin-Pool mit Reserve, sonst `dir`/`lvm`) und
Template (Arch-Filter), lädt das offizielle Tinydroid-Release samt
`SHA256SUMS` von GitHub, prüft die Checksumme und installiert:

- `/opt/tinydroid/tinydroid` + `image/` (Android-11-Image, ~98 MB) + `LICENSE`/`NOTICE`
- `/var/lib/tinydroid` – Apps, Einstellungen, Downloads (bleibt bei `--update` erhalten)
- systemd-Service `tinydroid.service` (User `tinydroid`, `--serve 8090 --net --no-stats`)
- nginx auf Port **8080**: HTTP-Basic-Auth (`admin` + gewähltes Passwort),
  WebSocket-Proxy, Umweg für Tinydroids `Host`/`Origin`-Prüfung, PWA-Bausteine
- Verifikation: Service aktiv, Tinydroid intern 200, `/healthz` 200, ohne Login
  401, Login 200, PWA-Dateien 200

### Voraussetzungen & Ressourcen

| | |
|---|---|
| Host | Proxmox VE (getestet 9.1.1), **x86-64 (`amd64`)** – das Linux-Release gibt es nur dafür |
| Template | Debian 13 (Fallback 12) |
| Default-Ressourcen | **2 vCPU, 2048 MB RAM, 8 GB Disk** (`--cores/--memory/--rootfs`) |

| Lastprofil | vCPU | RAM | Disk |
|---|---|---|---|
| Leerlauf/1 App (Upstream: 6–25 MB RSS) | 1–2 | 1024–2048 MB | 8 GB |
| Mehrere Apps / ARM64-lastige Apps (JIT) | 2 | 2048 MB | 8–12 GB |
| Viele Apps/Medien/Downloads | 2–4 | 2048–4096 MB | 12–16 GB+ |

Der Speicherbedarf von Tinydroid selbst ist klein (Home-Screen 5–6 MB, Apps im
Schnitt ~25 MB laut Upstream-Messungen); die 2 GB RAM geben Puffer für JIT und
große Apps. Ohne GPU zeichnet Tinydroid OpenGL ES selbst auf der CPU (2D okay,
schwere 3D-Spiele ruckeln).

## Was passiert nach dem Paste

1. Prüft Root, `pct` und Host-Architektur (`amd64`).
2. Ermittelt die neueste Tinydroid-Version über die GitHub-Release-API
   (`--version X.Y.Z` pinnt; `TINYDROID_VERSION=…` alternativ).
3. Wählt Storage (Thin-Pool nur mit 25 %/min. 5 GB Reserve) und Debian-Template.
4. Fragt (interaktiv) CT-ID, CPU,RAM, Disk, unprivileged, optionale statische IP,
   Root-Passwort und **Admin-Passwort für die Web-UI** (verdeckt, min. 12 Zeichen;
   leer = generieren). Non-interactive: `CTID`, `ADMIN_PASSWORD`, … als Env.
5. Legt den LXC an (`--unprivileged 1`, `nesting=1,keyctl=1`, `onboot: 1`).
6. Lädt und verifiziert das Release im CT, installiert Programm/Image, PWA-Dateien,
   nginx-Konfiguration, htpasswd (apr1), systemd-Unit und startet die Dienste.
7. Verifiziert von außen (Service, HTTP, Login, PWA) und zeigt URL, Login,
   Passwort, CTID und Update-/Status-Kommandos.

Danach im Browser öffnen: `http://<CT-IP>:8080` → Login `admin` + Admin-Passwort.
APK in das Browser-Fenster ziehen installiert die App (auch `.xapk/.apks/.apkm`).

## Optionen

| Option | Bedeutung | Default |
|---|---|---|
| `--id N` / `--ctid N` | Container-ID | nächste freie |
| `--hostname NAME` | CT-Hostname | `tinydroid` |
| `--port N` | Web-Port über nginx | `8080` (intern fix `8090`) |
| `--storage NAME` | Storage für rootfs | automatisch (Thin-Pool bevorzugt) |
| `--rootfs GB` | Disk-Größe | `8` |
| `--cores N` | vCPUs | `2` |
| `--memory MB` | RAM | `2048` |
| `--swap MB` | Swap | = RAM |
| `--bridge BR` | Netzwerk-Bridge | `vmbr0` |
| `--ip CIDR` / `--gateway GW` | statische IP statt DHCP | DHCP |
| `--password PW` | Root-Passwort des CTs | verdeckt fragen / generieren |
| `--admin-password PW` | Login-Passwort der Web-UI (User `admin`) | verdeckt fragen / generieren |
| `--version V` | Tinydroid-Version pinnen (z. B. `0.11.5`) | neueste |
| `--offline` | Apps haben kein Netz (`--net` weglassen) | Apps mit Netz (`--net`) |
| `--net` | Apps dürfen ins Netz (Default; für `--update` zum Wiederaktivieren) | an |
| `--adb` | `adb` in der Laufzeit auf `127.0.0.1:5555` im CT | aus |
| `--force` | vorhandenen CT gleichen Hostnamens neu anlegen | – |
| `--update` | Release aktualisieren; Daten + Passwort bleiben | – |
| `--status` | Container-/Service-/HTTP-/Login-Status | – |
| `--uninstall` | Container inkl. Daten löschen (mit `--yes` ohne Rückfrage) | – |
| `--yes`, `-y` | Rückfragen automatisch ja | – |
| `--non-interactive` | keine Rückfragen (Env-Variablen) | – |
| `--debug`, `-x` | `bash -x`-Trace | – |

Env-Variablen: `CTID CPU RAM DISK SWAP UNPRIV BRIDGE STATIC_IP GATEWAY STORAGE
TEMPLATE_STORAGE CT_PASSWORD ADMIN_PASSWORD TINYDROID_VERSION PORT CT_HOSTNAME`.

## Architektur

```
Browser ──HTTP/Basic Auth──▶ nginx :8080 ──▶ Tinydroid :8090 (nur 127.0.0.1)
   │  (GET /, WebSocket /ws)      │ Host/Origin → 127.0.0.1:8090
   │                              ├─ PWA-Dateien /manifest.webmanifest, /sw.js, /icons/*
   │                              └─ /healthz (ohne Login)
   └── statische PWA-Dateien: /opt/tinydroid/web (aus dem Installer)
```

- **Warum LXC?** Tinydroid braucht keine Virtualisierung („Virtualization: not
  needed“), keine Kernel-Module und keine GPU – ein unprivilegierter Container
  reicht. Ein eigener Kernel/VM wäre nur Ballast.
- **Warum nginx davor?** Tinydroid bindet `--serve` ausschließlich an
  `127.0.0.1` und akzeptiert nur `Host`/`Origin` von `localhost` (Schutz vor
  fremden Webseiten, die den Bildschirm fernsteuern). nginx setzt `Host` und
  `Origin` auf `127.0.0.1:8090` um, proxyt den WebSocket und verlangt Basic Auth.
- **„One device per computer“:** Tinydroid sperrt sich über `flock`+`fcntl` auf
  `/dev/full`. Proxmox-LXCs bind-mounten `/dev/full` vom Host-devtmpfs (Standard
  bei LXC, im unprivilegierten CT verifiziert) – deshalb läuft **pro PVE-Host nur
  ein Tinydroid** (auch kein zweites im gleichen oder einem anderen Container).
  Ein privilegierter CT oder ein Container mit eigenem `/dev`-tmpfs scheitert an
  der Prüfung; der Installer empfiehlt daher unprivilegiert.
- **Ports:** `8080` = nginx (LAN), `8090` = Tinydroid intern. Mit `--adb`
  zusätzlich `127.0.0.1:5555` im CT (nur lokal; Zugriff per SSH-Tunnel).
- **Telemetrie:** Upstream sendet standardmäßig einmal täglich PostHog-Statistik.
  Der Dienst läuft dauerhaft mit `--no-stats` – es wird nichts gesendet.
- **Datenhaltung:** `/var/lib/tinydroid` (storage: `/data/app`, `/storage/emulated/0`,
  `data/system/prefs`, Log). `/opt/tinydroid` enthält Programm + Image und wird
  bei `--update` ersetzt; das Image kann sich Tinydroid selbst reparieren
  (`ReadWritePaths`).

## Nutzung im Browser

- **APK installieren:** Datei in das Fenster ziehen (`.apk`, `.xapk`, `.apks`,
  `.apkm`, `.zip`) oder per `adb install` (mit `--adb`). F-Droid funktioniert als
  App-Store innerhalb des Geräts.
- **Bedienung:** Klick/Touch = Finger, Mausrad = Scrollen, Esc/Rechte Maustaste =
  Zurück, Tastatur schreibt in fokussierte Felder, F11 = Vollbild, Ctrl+R =
  drehen; unter dem Bild: Back, Home, Keyboard, Rotate, Full screen und FPS.
- **Dateien:** Drag & Drop landet im Download-Ordner des Geräts; `--share` ist
  nicht vorkonfiguriert (bei Bedarf `TINYDROID_EXTRA_ARGS` in
  `/etc/tinydroid/tinydroid.env` ergänzen und `systemctl restart tinydroid`).
- **WebView:** Seiten in Apps brauchen Chromium im Container (nicht
  mitinstalliert): `pct exec <CTID> -- apt-get install -y chromium`. Ohne Browser
  bietet die App einen Knopf zum Öffnen im Browser.
- **adb (optional):** `--adb` aktivieren, dann vom eigenen Rechner:
  `ssh -N -L 5555:127.0.0.1:5555 root@<CT-IP>` und `adb connect localhost:5555`.
  Der Port ist im CT nur an `127.0.0.1` gebunden und ohne ADB-Key offen.
- **Grenzen von Tinydroid (Upstream):** Android 11 (API 30); native Libraries nur
  für `arm64-v8a`; kein Google Play/Play Services, kein Root, keine Kamera,
  Mikrofon, Sensoren, Bluetooth, NFC, Telefonie; eine App zur Zeit (kein
  Hintergrundbetrieb); kein JDWP-Debugger; schwere 3D-Spiele langsam ohne GPU;
  Apps, die ein zertifiziertes Gerät erzwingen, laufen nicht. Details:
  [docs/usage.md](https://github.com/zhinea/tinydroid/blob/main/docs/usage.md),
  [docs/apps.md](https://github.com/zhinea/tinydroid/blob/main/docs/apps.md).

## PWA, Mobil, Desktop & Offline

- **Mobil (320–430 px) & Desktop (1024–1920 px):** Die Tinydroid-Seite ist eine
  Telefon-Canvas (max. 960 px hoch, zentriert) mit responsivem Layout. Der
  Installer injiziert per nginx `overflow-x: clip`, `overscroll-behavior-x: none`,
  ≥ 40 px Touch-Ziele für Select/Buttons und `viewport-fit=cover` ist im
  Upstream-HTML vorhanden. Geprüft mit Playwright über 320/360/375/390/414/430 px
  und 768/1024/1280/1440/1920 px (kein horizontales Scrollen, Touch-Ziele ≥ 40 px,
  sichtbare Fokus-Ringe).
- **PWA-Bausteine (von nginx ausgeliefert, Manifest per `sub_filter` in die
  Seite injiziert):** `/manifest.webmanifest` (`name`, `short_name`, `start_url`,
  `display: standalone`, `theme_color`/`background_color` `#0b2a6f`), Icons
  192/512/maskable-512, `apple-touch-icon` 180, Favicon, `theme-color`,
  Apple-Metas, Service Worker `/sw.js`.
- **Offline-Verhalten: online-only.** Die UI ist ein Live-WebSocket-Stream vom
  Server; Apps und Daten liegen im Container. Der Service Worker cached **nur**
  die statischen PWA-Dateien und die Offline-Seite `/offline.html` (klare
  Meldung „Keine Verbindung“ + „Erneut versuchen“) – niemals `/`, `/ws`, Auth-
  oder App-Daten. Offline gibt es also keine weiße Seite und keine Fake-Daten.
- **Secure Context:** `http://<CT-IP>:8080` ist kein Secure Context → Manifest,
  Icons und iOS-„Zum Home-Bildschirm“ (Web-Clip) funktionieren, **Service
  Worker und Chrome-Install-Prompt aber nur über HTTPS oder `localhost`**. Test
  über SSH-Tunnel: `ssh -N -L 8080:<CT-IP>:8080 root@10.120.1.11` → im Browser
  `http://localhost:8080` (dort greift der Service Worker, offline zeigt die
  Fehlerseite). Für echte PWA-Installation auf dem Handy einen HTTPS-Reverse-
  Proxy (Caddy/nginx mit interner CA oder Tailscale) davorsetzen.

## Produktiv nutzen – Schritt für Schritt

1. **Vorbereiten & sichern:** Snapshot/Backup des Proxmox-Hosts bzw. der
   bestehenden CTs/VMs (`vzdump`), Storage-Platz prüfen (`pvesm status`), freie
   CT-ID und feste IP/DHCP-Reservierung planen. Kein Tinydroid auf dem Host
   parallel betreiben (One-Device-Sperre über `/dev/full`).
2. **Installieren:** One-Liner auf dem Host ausführen; Abfragen beantworten
   (CT-ID, CPU/RAM/Disk, ggf. statische IP, Root- und Admin-Passwort) und
   URL/CTID/Passwort notieren. Bei Automation `ADMIN_PASSWORD` und `CT_PASSWORD`
   setzen statt Zufallswerte zu erzeugen.
3. **Erster Login:** `http://<CT-IP>:8080` öffnen, `admin` + Admin-Passwort
   eingeben. Passwort ändern: Installer erneut mit `--update --admin-password
   'NeuesPasswort…'` ausführen (schreibt nur die htpasswd-Datei neu; Daten und
   Apps bleiben).
4. **Netzwerk & Absicherung:** Port 8080 nur im LAN/VPN erreichbar lassen; keine
   Portfreigabe ins Internet (Basic Auth über HTTP ist Klartext im LAN). Für
   HTTPS/TLS einen Reverse Proxy mit Zertifikat davor setzen. CT-Firewall/PVE-
   Firewall-Regeln prüfen. Root-Passwort des CTs ist nur für `pct enter`
   relevant.
5. **App konfigurieren:** APKs per Drag & Drop installieren; Einstellungen und
   Apps liegen in `/var/lib/tinydroid`. Zeitzone/Sprache des Geräts folgen dem
   Container (`Europe/Berlin` im CT setzen: `timedatectl set-timezone
   Europe/Berlin`). Laufzeitoptionen (z. B. `--adb`, `--offline`, `--share
   /pfad`) stehen in `/etc/tinydroid/tinydroid.env` → danach `systemctl restart
   tinydroid`.
6. **Backup einrichten & testen:** Sichern muss nur **`/var/lib/tinydroid`**
   (Apps, Daten, Einstellungen; `tinydroid.log`). Nächtlicher `vzdump`-Job des
   CTs auf ein zweites Ziel genügt. **Einmal Wiederherstellung proben** (z. B.
   `vzdump` → Test-CT restoren → Login/Apps prüfen). 3-2-1-Regel beachten.
7. **Updates:** Regelmäßig `--update` über denselben veröffentlichten One-Liner
   ausführen (lädt das neueste offizielle Release, prüft SHA256, ersetzt
   Programm + Image, behält `/var/lib/tinydroid`, Passwort und Env). Vorher
   Backup; danach `--status` und Login prüfen. Upstream empfiehlt, nicht mit
   demselben Datenordner auf 0.11.0 zurückzugehen.
8. **Betrieb & Monitoring:** `--status` (Container, Service, `/healthz`, 401 ohne
   Login, 200 mit Login, Manifest), `pct status <id>`, `systemctl status
   tinydroid`, `journalctl -u tinydroid -n 100`. `onboot: 1` ist gesetzt; einmal
   `pct reboot <id>` testen. `/healthz` eignet sich für Uptime-Checks.
9. **Sicherheit regelmäßig prüfen:** starkes individuelles Admin-Passwort,
   OS-Updates im CT (`apt update && apt upgrade`), Updates des Installers,
   Zugriff nur im LAN, Backups gegen Verlust/Ransomware schützen. Upstream-
   Telemetrie ist aus (`--no-stats`), Apps selbst können aber natürlich mit
   `--net` nach außen kommunizieren – mit `--offline` (bzw. `--update --offline`)
   abschaltbar.
10. **Deinstallation / Datenlöschung:** `--uninstall --yes` entfernt Container
    inkl. `/var/lib/tinydroid` und `/opt/tinydroid`; eigene Backups/Kopien
    separat löschen. Danach `pvesm status` prüfen.
11. **Rechtliches & Grenzen:** Lizenz beachten (keine gewerbliche Nutzung ohne
    Upstream-Lizenz), Datenschutz-Kurzfassung unten lesen; öffentliche oder
    gewerbliche Bereitstellung nur nach rechtlicher Prüfung (Impressum,
    Datenschutzerklärung, AVV) – liegt in der Verantwortung des Betreibers.

## Update, Status, Deinstall

```bash
# Update (Daten + Passwort bleiben erhalten; Sentinel-Check + Verifikation)
bash -c "$(wget --no-cache --no-cookies -qLO - https://raw.githubusercontent.com/HatchetMan111/TinyDroid-Proxmox/main/install/tinydroid.sh)" -- --update

# Status (Container, Service, Version, HTTP/Login, Manifest)
bash -c "$(wget --no-cache --no-cookies -qLO - https://raw.githubusercontent.com/HatchetMan111/TinyDroid-Proxmox/main/install/tinydroid.sh)" -- --status --admin-password 'MeinSicheresPasswort123'

# Deinstallieren (Container + Daten)
bash -c "$(wget --no-cache --no-cookies -qLO - https://raw.githubusercontent.com/HatchetMan111/TinyDroid-Proxmox/main/install/tinydroid.sh)" -- --uninstall --yes

# Passwort ändern / Laufzeitoptionen neu setzen
bash -c "$(wget --no-cache --no-cookies -qLO - https://raw.githubusercontent.com/HatchetMan111/TinyDroid-Proxmox/main/install/tinydroid.sh)" -- --update --admin-password 'NeuesPasswort1234'
bash -c "$(wget --no-cache --no-cookies -qLO - https://raw.githubusercontent.com/HatchetMan111/TinyDroid-Proxmox/main/install/tinydroid.sh)" -- --update --offline     # Apps ohne Netz
bash -c "$(wget --no-cache --no-cookies -qLO - https://raw.githubusercontent.com/HatchetMan111/TinyDroid-Proxmox/main/install/tinydroid.sh)" -- --update --adb         # adb im CT (127.0.0.1:5555)
```

## Passwort & Zugang

Die Web-UI selbst hat keinen Login. Der Installer fragt das Admin-Passwort
verdeckt ab (Wiederholung, min. 12 Zeichen; leer = generieren) oder nimmt
`--admin-password` / `ADMIN_PASSWORD`. Gespeichert wird nur der apr1-Hash in
`/etc/nginx/.htpasswd-tinydroid` (0640 `root:www-data`); die Übergabe in den
Container erfolgt base64-kodiert in einer 0600-Datei, die das Setup-Script
sofort löscht – nie in Logs oder Prozessargumenten. Das Passwort steht einmal in
der Zusammenfassung.

## Bekannte Stolpersteine

- **Nur x86-64:** Das Linux-Release existiert nur für `amd64`; der Installer
  bricht auf arm64-Hosts ab.
- **Nur ein Tinydroid pro Host:** Die `/dev/full`-Sperre gilt hostweit (devtmpfs
  ist geteilt). Ein zweiter CT/Docker-Container mit Tinydroid beendet sich mit
  Exit-Code 3; nach 5 Fehlversuchen stoppt systemd die Neustart-Schleife. Ein
  privilegierter CT hat ein eigenes `/dev` und scheitert mit „can't make sure
  that it is the only one on this computer“ – unprivilegiert lassen.
- **Kein Google Play:** Apps mit Play-Services-Anmeldung, Maps, In-App-Käufen
  oder Push funktionieren nicht oder nur teilweise. F-Droid installieren
  (APK von f-droid.org in den Browser ziehen) und Apps von dort nutzen.
- **Native Code nur arm64-v8a:** Apps mit x86/x86_64-Libraries laufen nicht.
- **WebView braucht Chromium** im Container (optional nachinstallieren, siehe
  oben).
- **Basic Auth über HTTP** ist im LAN unverschlüsselt; nicht ins Internet
  freigeben, für TLS einen HTTPS-Proxy davorsetzen.
- **PWA-Offline/Install-Prompt** nur mit HTTPS oder `localhost` (SSH-Tunnel),
  nicht auf `http://<CT-IP>:8080` (kein Secure Context).
- **Kein Debugger:** Android Studio „Run“ geht (mit `--adb`), „Debug“ (JDWP)
  fehlt Upstream noch.
- **Android-Trademark:** „Android“ ist eine Marke von Google LLC; Tinydroid ist
  unabhängig und nicht mit Google verbunden.

## Rechtliches

- **Lizenz dieses Repos:** MIT – siehe [LICENSE](LICENSE). Gilt nur für
  Installer-Skript, PWA-Assets, Icons, Docs und Tests.
- **Upstream:** Tinydroid (`zhinea/tinydroid`) steht unter der **PolyForm
  Noncommercial License 1.0.0** – kostenlos für persönliche/nichtkommerzielle
  Nutzung; **Business-Nutzung braucht eine kostenpflichtige Lizenz** beim
  Upstream (`fadla@biome.id`). Das Release enthält `LICENSE` + `NOTICE`
  (Required Notices) und wird unverändert installiert. Das im Release
  enthaltene Android-11-Image besteht aus Komponenten unter eigenen Lizenzen
  (Apache-2.0, GPL-2.0 mit Classpath-Exception für OpenJDK-Klassen, ICU/Unicode,
  BSD, ISC, OFL, MPL-2.0 u. a.) – vollständig in `/opt/tinydroid/NOTICE` und
  `/opt/tinydroid/image/NOTICE.txt`. Quellcode der OpenJDK-Klassen:
  `openjdk-classes-src.tar.gz` im Upstream-Release.
- **Drittkomponenten:** siehe [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)
  (Tinydroid, AOSP-Image, nginx, OpenSSL, curl, xz-utils).
- **Datenschutz:** Der Container läuft vollständig lokal. Der Installer lädt nur
  von GitHub (Release + SHA256SUMS) und Debian (Pakete). Keine Tracker,
  Analytics oder externen CDNs in der Oberfläche. Die Upstream-Telemetrie
  (PostHog, täglich) ist durch `--no-stats` in der systemd-Unit **deaktiviert**;
  Apps können mit `--net` selbstständig Netzwerk nutzen (abschaltbar via
  `--offline`). Gespeicherte Daten: `/var/lib/tinydroid` (Apps, App-Daten,
  Einstellungen, Log), Passwort-Hash in `/etc/nginx/.htpasswd-tinydroid`.
  Löschung über `--uninstall`; Backups separat löschen.
- **Betrieb:** Nur im eigenen Netz/VPN betreiben (Basic Auth über HTTP ist nicht
  verschlüsselt). Öffentliche oder gewerbliche Bereitstellung (Impressum,
  Datenschutzerklärung, AVV, TOM) und die Upstream-Lizenzpflicht liegen in der
  Verantwortung des Betreibers. Keine Rechtsberatung.
- **Haftung:** Software wird ohne Gewähr bereitgestellt; Nutzung auf eigene
  Verantwortung.

## Tests & Verifikation

- **Mock-PVE-Harness:** `bash harness/run.sh` – testet Installer, Storage-/
  Template-Auswahl, ID-Kollisionen, One-Liner-Formen, Update (Sentinel, Env,
  Version), Status, Uninstall, `--force`, Fehlerkette, Port-/Passwortregeln und
  die eingebettete Payload gegen `deploy/` + `web/` (Ergebnis: 118/118 Assertions
  grün, Stand 2026-12-29).
- **Inner-Script:** `bash -n` (auch mit minimalem PATH), `shellcheck`, Payload-
  Vergleich gegen `deploy/` + `web/`.
- **UI-/PWA-Check:** `python3 harness/ui_check.py --base http://<CT-IP>:8080 --password '<Admin-PW>' [--save-previews]`
  (Playwright/Chromium: Login, Canvas/WebSocket, Mobile 320–430 px, Desktop
  768–1920 px, PWA-Manifest/Icons/Service Worker, Offline-Seite).
### Live-Test auf Proxmox VE

**Real auf Proxmox VE 9.1.1 getestet (2026-12-29, ProxSmartHome `10.120.1.11`, Kernel 6.17.2-2-pve):**

- Getesteter Installer-Stand: Commit `3e73962` (`install/tinydroid.sh` SHA-256
  `70bc69e4401208e030aa3c10d6670067090bc4557a49cde9ee87176e81fe7dc7`), Aufruf
  exakt über den veröffentlichten One-Liner
  (`raw.githubusercontent.com/HatchetMan111/TinyDroid-Proxmox/main/install/tinydroid.sh`)
  → Exit 0. Frisch-Install und alle Updates liefen über diesen Raw-Weg.
- Storage-Auswahl: `local-lvm` (Thin-Pool) hatte nur 18,2 GB frei bei 157,5 GB
  Gesamtgröße (Reserve 39,4 GB) → automatisch `local` (21,7 GB frei) gewählt.
- **CT 117 `tinydroid` @ `10.120.1.18:8080`**, `unprivileged: 1`, `onboot: 1`,
  `features: nesting=1,keyctl=1`, Storage `local`, 2 vCPU / 2048 MB RAM / 8 GB
  Disk, Template `debian-13-standard_13.6-1_amd64.tar.zst`.
- Release `v0.11.5` von GitHub geladen, SHA256 `ea4dda0a…07730` gegen
  `SHA256SUMS` geprüft; Dienst mit `--no-stats`; Laufzeit-RSS ~5–9 MB;
  `systemctl is-active tinydroid nginx` = `active`; `/healthz` 200, ohne Login
  401, Login `admin` + Admin-Passwort 200; `onboot: 1` explizit gesetzt und in
  `pct config` bestätigt.
- **Erster Lauf / Fixes:** Beim ersten Live-Lauf fehlte im Inner-Script
  `INSTALL_DIR` (Commit `4b54630`), CT 117 wurde verworfen und über denselben
  One-Liner frisch installiert → Exit 0. Zweiter Fund: `pct stop --timeout`
  gibt es auf PVE 9 nicht (Commit `2dc613d`). Beide Fixes sind gepusht und
  erneut live verifiziert.
- **Reboot-Test** (`pct reboot 117`): nach ~2 s wieder `active`, `/healthz` 200,
  Login 200, IP unverändert `10.120.1.18`, `onboot: 1`.
- **Update-Test** (`--update` über denselben One-Liner, ohne Passwort): Exit 0,
  Daten-Sentinel in `/var/lib/tinydroid` unverändert (Dateien 8 → 8, später
  11 → 11), Admin-Passwort nicht zurückgesetzt (Login mit altem Passwort 200).
  Update mit `--admin-password` schreibt die htpasswd neu und verifiziert den
  Login; `--update --adb` → `127.0.0.1:5555` lauscht nur im CT; `--update --net`
  → Env zurück auf `TINYDROID_EXTRA_ARGS="--net"`, Port 5555 wieder zu.
- **One-Device-Sperre live:** zweite Instanz im selben CT → `Tinydroid is
  already running on this computer. … process 93`, Exit-Code 3; `/dev/full` ist
  im unprivilegierten LXC als Bind-Mount vom Host-devtmpfs sichtbar
  (`devtmpfs udev … /full /dev/full`).
- **UI-Check** (`harness/ui_check.py`, Playwright/Chromium) gegen die
  Live-Instanz: **99/99 grün** – Basic Auth (ohne/falsch 401, richtig 200),
  WebSocket `/ws` verbunden, Home-Screen gezeichnet (Canvas 720×1280), Mobile
  320/360/375/390/414/430 px ohne horizontales Scrollen, Inputs ≥ 16 px,
  Touch-Ziele ≥ 40 px, Desktop 768/1024/1280/1440/1920 px mit sichtbarem
  `:focus-visible`, PWA-Manifest/Icons (192/512/maskable/180, `naturalWidth`
  geprüft), Service Worker + Offline-Test über SSH-Tunnel auf `localhost`
  (`ssh -N -L 18080:10.120.1.18:8080 root@10.120.1.11`): `set_offline(True)` →
  Offline-Seite „Keine Verbindung“, kein weißer Bildschirm, keine JS-Fehler,
  Cache enthält nur PWA-Shell-Dateien (kein `/`, `/ws`, `/api`), nach Online
  lädt die App wieder.
- **PWA/Offline-Status:** Manifest, Icons, Apple-Metas, `/sw.js` und
  `/offline.html` vorhanden; im LAN-HTTP (`http://10.120.1.18:8080`) kein
  Secure Context → Service Worker/Install-Prompt nur per HTTPS oder `localhost`
  (dokumentiert, per Tunnel getestet). Online-only-App: offline klare Meldung,
  Apps/Daten laufen im Container weiter.
- **Vorschaubilder:** `docs/preview.png` (1440×900) + `docs/preview-mobile.png`
  (390×844) direkt von der Live-UI aufgenommen (echter Home-Screen, keine
  sensiblen Daten).
- **Hinweis:** CT 117 bleibt als Live-Instanz laufen; entfernen mit
  `--uninstall --yes`.

## Vorschaubilder

![Vorschaubild der Web-UI von Tinydroid](docs/preview.png)

<details>
<summary>Mobile Ansicht (390×844)</summary>

![Mobile Ansicht der Tinydroid-Web-UI](docs/preview-mobile.png)

</details>
