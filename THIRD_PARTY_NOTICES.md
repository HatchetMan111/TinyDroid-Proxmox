# Drittkomponenten & Lizenzen

Dieses Repository (`HatchetMan111/TinyDroid-Proxmox`) enthält selbst **keine**
Upstream-Binaries. Der Installer lädt das offizielle Linux-Release von
<https://github.com/zhinea/tinydroid/releases> (HTTPS, SHA256-Prüfung gegen die
mitgelieferte `SHA256SUMS`) und installiert es im LXC-Container.

## Im Container installierte Software

| Komponente | Herkunft | Lizenz | Hinweis |
|---|---|---|---|
| **Tinydroid** (Programm + Android-11-Image) | <https://github.com/zhinea/tinydroid> (Release `v0.11.5`) | **PolyForm Noncommercial License 1.0.0** | Kostenlos für persönliche/nichtkommerzielle Nutzung. **Gewerbliche Nutzung braucht eine kostenpflichtige Lizenz** beim Upstream (fadla@biome.id). Required Notice + vollständiger Lizenztext liegen im Release (`LICENSE`, `NOTICE`) und werden mitinstalliert. |
| Android-11-Systemimage (AOSP 11, Framework, ICU, Fonts, Bionic, Conscrypt, …) | im Tinydroid-Release enthalten | Apache-2.0, GPL-2.0 with Classpath Exception (core-oj/OpenJDK), Unicode, BSD, ISC, OFL, MPL-2.0 u. a. | Vollständige Liste im mitinstallierten `/opt/tinydroid/NOTICE` bzw. `/opt/tinydroid/image/NOTICE.txt` (ca. 189 KB / 3,8 MB). Quellcode-Angebot für OpenJDK-Klassen: `openjdk-classes-src.tar.gz` im Upstream-Release. |
| nginx | Debian-Paket `nginx` | BSD-2-Clause | Reverse Proxy mit Basic Auth (Paket aus Debian 13) |
| OpenSSL | Debian-Paket `openssl` | Apache-2.0 | nur `openssl passwd -apr1` für die htpasswd-Datei |
| curl, ca-certificates, xz-utils | Debian-Pakete | MIT / MPL-2.0 / GPL u. a. | Download, TLS-Vertrauen, Entpacken |

## Eigene Bestandteile dieses Repos (MIT, siehe LICENSE)

- `install/tinydroid.sh` – Proxmox-LXC-Installer
- `deploy/*` – systemd-Unit, nginx-Konfiguration, Env-Vorlage
- `web/*` – Web-App-Manifest, Service Worker, Offline-Seite, PWA-/Favicon-Icons
  (eigenständig mit `tools/make_icons.py` gezeichnet; keine Upstream-Logos oder
  fremden Marken)
- `harness/*`, `tools/*`, `docs/*`, `README.md`

## Marken

„Android“ ist eine Marke von Google LLC. Tinydroid ist ein unabhängiges
Projekt ohne Verbindung zu Google. Dieses Repo ist ein unabhängiger
Proxmox-Installer und steht in keiner Verbindung zu den Tinydroid-Autoren.
