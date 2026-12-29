#!/usr/bin/env bash
# =============================================================================
#  Tinydroid – Proxmox VE One-Liner Installer
#  Repo:    https://github.com/HatchetMan111/TinyDroid-Proxmox
#  Upstream: https://github.com/zhinea/tinydroid (PolyForm Noncommercial 1.0.0)
#
#  Erstellt einen unprivilegierten LXC-Container (Debian 13) und installiert
#  Tinydroid – eine Android-11-Kompatibilitaetsschicht („Emulator in 50 MB
#  RAM", kein KVM) – als systemd-Service. Der Web-Screen wird ueber nginx
#  mit HTTP-Basic-Auth im LAN bereitgestellt (Tinydroid selbst bindet nur
#  an 127.0.0.1 und prueft Host/Origin).
#
#  Aufruf auf dem Proxmox-Host (als root):
#    bash -c "$(wget --no-cache --no-cookies -qLO - https://raw.githubusercontent.com/HatchetMan111/TinyDroid-Proxmox/main/install/tinydroid.sh)"
#
#  Optionen (hinter dem schliessenden Anfuehrungszeichen):
#    --id 150 --port 8080 --memory 2048 --rootfs 8 --version 0.11.5 ...
#    --update | --status | --uninstall | --force | --debug | --non-interactive
# =============================================================================
set -Eeuo pipefail

INSTALLER_VERSION="1.0.0"

# ── Metadaten ───────────────────────────────────────────────────────────────
APP_NAME="Tinydroid"
APP_SLUG="tinydroid"
APP_PORT="${PORT:-8080}"          # extern: nginx (Basic Auth + WebSocket)
TINY_PORT="8090"                  # intern: Tinydroid --serve (nur 127.0.0.1)
REPO_OWNER="HatchetMan111"
REPO_NAME="TinyDroid-Proxmox"
REPO_URL="https://github.com/${REPO_OWNER}/${REPO_NAME}"
REPO_BRANCH="main"
RAW_URL="https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${REPO_BRANCH}/install/tinydroid.sh"
GH_OWNER="zhinea"                 # Upstream-Release-Abfrage
GH_REPO="tinydroid"
SERVICE_NAME="tinydroid"

# ── Defaults (per Umgebungsvariable ueberschreibbar) ────────────────────────
DEFAULT_CPU=2                     # vCPU (ARM64->x86-64-Übersetzung + JIT)
DEFAULT_RAM=2048                  # MB
DEFAULT_DISK=8                    # GB (Debian + ~120 MB Tinydroid + Apps/Daten)
DEFAULT_BRIDGE="vmbr0"
DEFAULT_OS="debian"
DEFAULT_OS_VERSION="13"           # Fallback 12
DEFAULT_TINY_VERSION="0.11.5"     # nur Fallback-Hinweis; sonst GitHub /releases/latest

# ── Zustand ─────────────────────────────────────────────────────────────────
CTID="${CTID:-}"
CT_HOSTNAME="${CT_HOSTNAME:-$APP_SLUG}"
CPU="${CPU:-$DEFAULT_CPU}"
RAM="${RAM:-$DEFAULT_RAM}"
DISK="${DISK:-$DEFAULT_DISK}"
SWAP="${SWAP:-$RAM}"
UNPRIV="${UNPRIV:-1}"
BRIDGE="${BRIDGE:-$DEFAULT_BRIDGE}"
STATIC_IP="${STATIC_IP:-}"        # z. B. 192.168.1.50/24, leer = DHCP
GATEWAY="${GATEWAY:-}"
CT_PASSWORD="${CT_PASSWORD:-}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-${APP_PASSWORD:-}}"
STORAGE="${STORAGE:-}"
TEMPLATE_STORAGE="${TEMPLATE_STORAGE:-local}"
TINY_VERSION="${TINYDROID_VERSION:-}"   # leer = neueste Upstream-Version
APP_NET="${APP_NET:-1}"                 # --net fuer Apps (Default an)
APP_ADB="${APP_ADB:-0}"                 # --adb 5555 im Container (optional)
EXTRA_FLAGS_SET=0                 # ob --offline/--adb explizit gesetzt wurden
FORCE=0
ACTION="install"
ASSUME_YES=0
NON_INTERACTIVE=0
CURRENT_STAGE="Initialisierung"
TEMPLATE_VOLID=""
CT_IP=""
TINY_VERSION_NUM=""               # z. B. 0.11.5 (ohne v)
WEB_PASSWORD_KNOWN=0              # 1 = Admin-Passwort in diesem Lauf bekannt
TMP_DIR=$(mktemp -d /tmp/tinydroid-install.XXXXXX)

# >>> BEGIN EMBEDDED PAYLOAD
# Deterministisches tar.gz (deploy/* + web/**) als base64.
# Generiert von tools/sync_embed.py – nicht von Hand ändern.
TINYDROID_PAYLOAD_B64=$(cat <<'PAYLOAD_EOF'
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
PAYLOAD_EOF
)
# >>> END EMBEDDED PAYLOAD

# ── Ausgabe ─────────────────────────────────────────────────────────────────
if [[ -t 1 ]]; then
  GN=$'\033[1;32m'; YW=$'\033[1;33m'; RD=$'\033[1;31m'
  BL=$'\033[1;34m'; CL=$'\033[0m'
else
  GN=""; YW=""; RD=""; BL=""; CL=""
fi
msg_info() { printf '%s[INFO]%s %s\n' "$BL" "$CL" "$*"; }
msg_ok()   { printf '%s[ OK ]%s %s\n' "$GN" "$CL" "$*"; }
msg_warn() { printf '%s[WARN]%s %s\n' "$YW" "$CL" "$*" >&2; }
msg_err()  { printf '%s[FAIL]%s %s\n' "$RD" "$CL" "$*" >&2; }

cleanup() { rm -rf "$TMP_DIR" 2>/dev/null || true; }
trap cleanup EXIT

on_error() {
  local exit_code=$1 line=$2 cmd=$3
  trap - ERR
  {
    printf '\n==================== FEHLER ====================\n'
    printf 'Exit-Code : %s\n' "$exit_code"
    printf 'Zeile     : %s\n' "$line"
    printf 'Befehl    : %s\n' "$cmd"
    printf 'Phase     : %s\n' "$CURRENT_STAGE"
    printf 'CTID      : %s\n' "${CTID:-<noch nicht gesetzt>}"
    printf '================================================\n'
    printf 'Logdatei im Container: /var/log/tinydroid-setup.log\n'
    printf 'Vollständiger Trace: erneut mit --debug starten.\n'
  } >&2
}
trap 'on_error "$?" "$LINENO" "$BASH_COMMAND"' ERR

usage() {
  cat <<EOF
${APP_NAME}-Installer für Proxmox VE (v${INSTALLER_VERSION})

  bash tinydroid.sh [Optionen]

  Aktion:
    --update                 Vorhandene Installation aktualisieren (Daten/Passwort bleiben)
    --status                 Container-, Service- und Web-Status anzeigen
    --uninstall              Container inkl. Daten entfernen (mit --yes ohne Rückfrage)
    --force                  Vorhandenen Container gleichen Hostnamens neu anlegen

  Container:
    --id N | --ctid N        CT-ID (Default: nächste freie)
    --hostname NAME          CT-Hostname (Default: ${APP_SLUG})
    --port N                 Web-Port über nginx (Default: ${APP_PORT}; intern ${TINY_PORT})
    --storage NAME           Storage für rootfs (Default: automatisch, Thin-Pool bevorzugt)
    --rootfs GB              Disk-Größe (Default: ${DEFAULT_DISK})
    --cores N                vCPUs (Default: ${DEFAULT_CPU})
    --memory MB              RAM (Default: ${DEFAULT_RAM})
    --swap MB                Swap (Default: = RAM)
    --bridge BR              Netzwerk-Bridge (Default: ${DEFAULT_BRIDGE})
    --ip CIDR                statische IP statt DHCP (z. B. 192.168.1.50/24)
    --gateway GW             Gateway (nur bei statischer IP)
    --password PW            Root-Passwort des CTs (Default: verdeckt fragen/erzeugen)

  App:
    --version V              Tinydroid-Version pinnen (z. B. 0.11.5; Default: neueste)
    --admin-password PW      Login-Passwort für die Web-UI (User: admin)
    --offline                Apps haben kein Netz (kein --net)
    --net                    Apps dürfen ins Netz (Default; für --update zum Wiederaktivieren)
    --adb                    adb im Container auf 127.0.0.1:5555 aktivieren
    --non-interactive        Keine Rückfragen (Defaults + Umgebungsvariablen)
    --yes, -y                Rückfragen automatisch mit ja beantworten
    --debug, -x              Bash-Trace (set -x)
    -h, --help               Diese Hilfe

  Umgebungsvariablen:
    CTID CPU RAM DISK SWAP UNPRIV BRIDGE STATIC_IP GATEWAY STORAGE
    TEMPLATE_STORAGE CT_PASSWORD ADMIN_PASSWORD TINYDROID_VERSION PORT CT_HOSTNAME

  Hinweis: Tinydroid ist für nichtkommerzielle Nutzung frei (PolyForm
  Noncommercial 1.0.0); gewerbliche Nutzung braucht eine Upstream-Lizenz.
  Telemetrie ist im Dienst dauerhaft aus (--no-stats).
EOF
}

# ── Argumente ───────────────────────────────────────────────────────────────
# `bash -c "$(wget …)" --id 150` setzt $0 auf "--id" (und $1 auf "150") –
# `bash -c "$(wget …)" -- --update` setzt $0 auf "--" und $1 auf "--update".
parse_args() {
  local -a args=("$@")
  if [[ "$0" == -* && "$0" != "--" ]]; then
    args=("$0" "${args[@]}")
  fi
  local i=0 arg
  while (( i < ${#args[@]} )); do
    arg="${args[$i]}"
    i=$((i + 1))
    case "$arg" in
      ""|"--"|"\""|"'")  continue ;;
      --update)          ACTION="update" ;;
      --status)          ACTION="status" ;;
      --uninstall)       ACTION="uninstall" ;;
      --force)           FORCE=1 ;;
      --yes|-y)          ASSUME_YES=1 ;;
      --debug|-x)        set -x ;;
      --non-interactive) NON_INTERACTIVE=1 ;;
      --offline)         EXTRA_FLAGS_SET=1; APP_NET=0 ;;
      --net)             EXTRA_FLAGS_SET=1; APP_NET=1 ;;
      --adb)             EXTRA_FLAGS_SET=1; APP_ADB=1 ;;
      --id|--ctid)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        CTID="${args[$i]}"; i=$((i + 1)) ;;
      --hostname)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        CT_HOSTNAME="${args[$i]}"; i=$((i + 1)) ;;
      --port)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        APP_PORT="${args[$i]}"; i=$((i + 1)) ;;
      --storage)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        STORAGE="${args[$i]}"; i=$((i + 1)) ;;
      --rootfs|--disk)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        DISK="${args[$i]}"; i=$((i + 1)) ;;
      --cores)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        CPU="${args[$i]}"; i=$((i + 1)) ;;
      --memory)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        RAM="${args[$i]}"; i=$((i + 1)) ;;
      --swap)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        SWAP="${args[$i]}"; i=$((i + 1)) ;;
      --bridge)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        BRIDGE="${args[$i]}"; i=$((i + 1)) ;;
      --ip)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        STATIC_IP="${args[$i]}"; i=$((i + 1)) ;;
      --gateway)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        GATEWAY="${args[$i]}"; i=$((i + 1)) ;;
      --password)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        CT_PASSWORD="${args[$i]}"; i=$((i + 1)) ;;
      --admin-password)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        ADMIN_PASSWORD="${args[$i]}"; i=$((i + 1)) ;;
      --version)
        (( i < ${#args[@]} )) || { msg_err "Wert fehlt für $arg"; exit 1; }
        TINY_VERSION="${args[$i]}"; i=$((i + 1)) ;;
      -h|--help)         usage; exit 0 ;;
      *)                 msg_err "Unbekannte Option: $arg"; usage; exit 1 ;;
    esac
  done
}

# ── Root-/Host-Checks ───────────────────────────────────────────────────────
require_root() {
  [[ ${EUID:-$(id -u)} -eq 0 ]] || {
    msg_err "Bitte als root ausführen (Proxmox-Shell oder sudo -i)."
    exit 1
  }
  command -v pct >/dev/null || {
    msg_err "pct nicht gefunden – läuft das auf einem Proxmox-VE-Host?"
    exit 1
  }
}

# Tinydroid-Linux-Release ist nur x86-64 (amd64) – vor dem Bau abbrechen.
require_amd64() {
  local arch
  arch=$(dpkg --print-architecture 2>/dev/null || echo amd64)
  [[ "$arch" == "amd64" ]] || {
    msg_err "Tinydroid-Linux-Release gibt es nur für x86-64 (amd64), dieses System ist '${arch}'."
    exit 1
  }
}

# ── Interaktion ─────────────────────────────────────────────────────────────
ask() { # <prompt> <default> <zielvariable>
  local prompt=$1 default=$2 __var=$3 answer=""
  if ((NON_INTERACTIVE)); then
    printf -v "$__var" '%s' "$default"
    return
  fi
  if [[ -n "$default" ]]; then
    read -erp "${prompt} [${default}]: " answer
  else
    read -erp "${prompt}: " answer
  fi
  printf -v "$__var" '%s' "${answer:-$default}"
}

ask_yes_no() { # <prompt> <default: y|n>
  local prompt=$1 default=${2:-n} answer=""
  if ((NON_INTERACTIVE)); then
    [[ "$default" == "y" ]]
    return
  fi
  read -r -p "${prompt} [j/N]: " answer
  answer=${answer:-$default}
  [[ "$answer" =~ ^[jJyY]$ ]]
}

gen_password() {
  openssl rand -hex 12 2>/dev/null || printf '%s%s' "$(date +%s%N)" "$RANDOM" | sha256sum | cut -c1-24
}

# Admin-Passwort verdeckt abfragen (leer = automatisch generieren).
# Die Web-UI hat keinen eigenen Login; nginx verlangt Basic Auth (User admin).
ask_password() { # <prompt> <zielvariable>
  local prompt=$1 __var=$2 p1="" p2=""
  if ((NON_INTERACTIVE)); then
    return 0
  fi
  while true; do
    read -rsp "${prompt} (leer = automatisch generieren): " p1; echo
    if [[ -z "$p1" ]]; then
      printf -v "$__var" ''
      return 0
    fi
    if ((${#p1} < 12)); then
      msg_warn "Mindestens 12 Zeichen."
      continue
    fi
    read -rsp "Passwort wiederholen: " p2; echo
    if [[ "$p1" == "$p2" ]]; then
      printf -v "$__var" '%s' "$p1"
      return 0
    fi
    msg_warn "Passwörter stimmen nicht überein."
  done
}

# ── Validierung ─────────────────────────────────────────────────────────────
next_free_id() {
  local id
  id=$(pvesh get /cluster/nextid --output-format json 2>/dev/null | tr -d '"' || true)
  [[ "$id" =~ ^[0-9]+$ ]] || id=100
  while pct status "$id" &>/dev/null || qm status "$id" &>/dev/null; do
    id=$((id + 1))
  done
  printf '%s\n' "$id"
}

validate_ctid() {
  local id=$1
  [[ "$id" =~ ^[0-9]+$ ]] || { msg_err "CTID muss numerisch sein."; return 1; }
  ((id >= 100 && id <= 999999999)) || {
    msg_err "CTID muss zwischen 100 und 999999999 liegen."
    return 1
  }
  if pct status "$id" &>/dev/null || qm status "$id" &>/dev/null; then
    msg_err "ID $id ist bereits belegt (CT oder VM)."
    return 1
  fi
  return 0
}

# SIGPIPE-sicher (kein `pct status | grep -q` unter pipefail).
container_running() {
  local st
  st=$(pct status "$CTID" 2>/dev/null) || return 1
  [[ "$st" == *running* ]]
}

# ── Storage: Thin-Pools zuerst, aber nur mit Reserve ────────────────────────
select_storage() {
  if [[ -n "$STORAGE" ]]; then
    pvesm status --content rootdir 2>/dev/null | awk 'NR>1 {print $1}' \
      | grep -qx "$STORAGE" || {
        msg_err "Storage '$STORAGE' existiert nicht oder unterstützt kein rootdir."
        exit 1
      }
    msg_warn "Storage '${STORAGE}' explizit vorgegeben – Platz/Reserve selbst geprüft?"
    return
  fi

  # pvesm status: Name Type Status Total Used Available %. PVE 9 druckt KiB
  # (Header enthält "KiB"), ältere Versionen Bytes – der Header verrät die Einheit.
  local -a rows=()
  mapfile -t rows < <(pvesm status --content rootdir 2>/dev/null | LC_ALL=C awk '
    NR==1 { kib = ($0 ~ /KiB/) ? 1 : 0; next }
    $3 != "active" { next }
    {
      total = $4
      avail = $(NF-1)
      div = kib ? 1048576 : 1073741824
      printf "%s %s %.1f %.1f\n", $1, $2, total / div, avail / div
    }')

  local thin_pick="" thin_pick_avail="" other_pick="" other_pick_avail=""
  local row name type total_gb avail_gb reserve_gb fits
  for row in "${rows[@]}"; do
    read -r name type total_gb avail_gb <<< "$row"
    case "$type" in
      lvmthin|zfspool|btrfs)
        # Thin-Pool nur wählen, wenn nach der Disk mind. 25 % (min. 5 GB) frei bleiben.
        reserve_gb=$(LC_ALL=C awk -v t="$total_gb" 'BEGIN { r = t + 0; r = r * 0.25; if (r < 5) r = 5; printf "%.1f", r }')
        fits=$(LC_ALL=C awk -v a="$avail_gb" -v d="$DISK" -v r="$reserve_gb" \
          'BEGIN { a += 0; d += 0; r += 0; print (a - d >= r) ? "1" : "0" }')
        ((fits)) && [[ -z "$thin_pick" ]] && { thin_pick="$name"; thin_pick_avail="$avail_gb"; }
        ;;
      dir|lvm)
        # Andere Storages brauchen mindestens die Disk-Größe frei.
        fits=$(LC_ALL=C awk -v a="$avail_gb" -v d="$DISK" 'BEGIN { a += 0; d += 0; print (a >= d) ? "1" : "0" }')
        ((fits)) && [[ -z "$other_pick" ]] && { other_pick="$name"; other_pick_avail="$avail_gb"; }
        ;;
    esac
  done

  if [[ -n "$thin_pick" ]]; then
    STORAGE="$thin_pick"
    msg_info "Storage automatisch gewählt: ${STORAGE} (Thin-Pool, ${thin_pick_avail} GB frei)"
  elif [[ -n "$other_pick" ]]; then
    STORAGE="$other_pick"
    msg_info "Storage automatisch gewählt: ${STORAGE} (${other_pick_avail} GB frei)"
    msg_info "Hinweis: Thin-Pool hatte nicht genug Platz/Reserve – daher ${STORAGE}."
  else
    msg_err "Kein Storage hat genug freien Platz für ${DISK} GB (Thin-Pool zusätzlich mit 25 %/min. 5 GB Reserve)."
    msg_info "pvesm status prüfen, aufräumen, kleineres Disk wählen oder STORAGE explizit setzen."
    exit 1
  fi
}

# ── Template (Debian 13, Fallback 12; Arch-Filter gegen arm64) ──────────────
select_template() {
  CURRENT_STAGE="Template"
  msg_info "Aktualisiere Template-Liste (pveam update)"
  pveam update >/dev/null || msg_warn "pveam update fehlgeschlagen – nutze vorhandene Liste"

  local arch ver tpl=""
  arch=$(dpkg --print-architecture 2>/dev/null || echo amd64)
  for ver in "$DEFAULT_OS_VERSION" 12; do
    tpl=$(pveam available --section system 2>/dev/null \
      | LC_ALL=C awk -v p="^${DEFAULT_OS}-${ver}-standard_" -v a="_${arch}.tar" \
          '$2 ~ p && index($2, a) {print $2}' \
      | sort -V | tail -n1)
    [[ -n "$tpl" ]] && break
  done
  [[ -n "$tpl" ]] || {
    msg_err "Kein Debian-Template (13/12) für ${arch} in 'pveam available' gefunden."
    exit 1
  }

  local tpl_storage="${TEMPLATE_STORAGE:-local}"
  msg_info "Lade Template ${tpl} nach ${tpl_storage}"
  pveam download "$tpl_storage" "$tpl" >/dev/null 2>&1 || true

  TEMPLATE_VOLID=$(pveam list "$tpl_storage" 2>/dev/null | LC_ALL=C awk -v b="$tpl" '
    {
      line = $0
      sub(/^.*\//, "", line)
      sub(/[[:space:]].*$/, "", line)
      if (line == b) { print $1; exit }
    }') || true
  [[ -n "$TEMPLATE_VOLID" ]] || {
    msg_err "Template ${tpl} wurde nicht in '${tpl_storage}' gefunden (pveam list ${tpl_storage})."
    exit 1
  }
  msg_ok "Template: ${TEMPLATE_VOLID}"
}

# ── Upstream-Version von der offiziellen GitHub-Quelle ──────────────────────
resolve_version() {
  CURRENT_STAGE="Upstream-Version"
  local v="${TINY_VERSION:-}"
  if [[ -z "$v" ]]; then
    local api="https://api.github.com/repos/${GH_OWNER}/${GH_REPO}/releases/latest"
    local json=""
    json=$(curl -fsSL --max-time 20 -H 'Accept: application/vnd.github+json' "$api" 2>/dev/null || true)
    v=$(printf '%s' "$json" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1 || true)
    if [[ -z "$v" ]]; then
      msg_err "Konnte die aktuelle Tinydroid-Version nicht von GitHub ermitteln."
      msg_info "Version manuell pinnen: --version ${DEFAULT_TINY_VERSION} (oder TINYDROID_VERSION=...)."
      exit 1
    fi
  fi
  v="${v#v}"
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
    msg_err "Ungültige Tinydroid-Version: '${v}' (erwartet z. B. 0.11.5)."
    exit 1
  }
  TINY_VERSION_NUM="$v"
  msg_ok "Tinydroid-Version: ${TINY_VERSION_NUM}"
}

# ── Container ───────────────────────────────────────────────────────────────
create_container() {
  CURRENT_STAGE="Container-Erstellung"
  local net="name=eth0,bridge=${BRIDGE}"
  if [[ -n "$STATIC_IP" ]]; then
    net+=",ip=${STATIC_IP}"
    [[ -n "$GATEWAY" ]] && net+=",gw=${GATEWAY}"
  else
    net+=",ip=dhcp"
  fi

  local -a args=(
    "$CTID" "$TEMPLATE_VOLID"
    --hostname "$CT_HOSTNAME"
    --cores "$CPU"
    --memory "$RAM"
    --swap "$SWAP"
    --rootfs "${STORAGE}:${DISK}"
    --net0 "$net"
    --unprivileged "$UNPRIV"
    --features "nesting=1,keyctl=1"
    --onboot 1
    --start 1
    --description "${APP_SLUG} - ${REPO_URL}"
  )
  [[ -n "$CT_PASSWORD" ]] && args+=(--password "$CT_PASSWORD")

  msg_info "Erstelle Container ${CTID}: ${CPU} vCPU, ${RAM} MB RAM, ${DISK} GB Disk, ${STORAGE}"
  pct create "${args[@]}"
  # PVE 9 setzt onboot nicht zuverlässig aus --onboot → explizit setzen und prüfen.
  pct set "$CTID" --onboot 1 >/dev/null
  msg_ok "Container ${CTID} erstellt und gestartet"
}

wait_for_container() {
  CURRENT_STAGE="Container-Start"
  local i
  for ((i = 1; i <= 60; i++)); do
    container_running && break
    sleep 1
  done
  container_running || {
    msg_err "Container ${CTID} läuft nach 60 s nicht."
    exit 1
  }

  for ((i = 1; i <= 90; i++)); do
    CT_IP=$(pct exec "$CTID" -- ip -4 -o addr show dev eth0 2>/dev/null \
      | awk '{print $4}' | cut -d/ -f1 | head -n1 || true)
    [[ -n "$CT_IP" ]] && break
    sleep 1
  done
  if [[ -z "$CT_IP" ]]; then
    CT_IP=$(pct exec "$CTID" -- hostname -I 2>/dev/null | tr ' ' '\n' | head -n1 || true)
  fi
  [[ -n "$CT_IP" ]] || {
    msg_err "Container ${CTID} hat keine IPv4-Adresse erhalten."
    pct exec "$CTID" -- ip addr || true
    exit 1
  }
  msg_ok "Container-IP: ${CT_IP}"
}

# ── Inner-Script (laeuft im Container) ──────────────────────────────────────
write_inner_script() {
  local out="$1"
  {
    cat <<'INNER_HEAD'
#!/usr/bin/env bash
# Tinydroid-Proxmox – Container-Setup (wird vom Host-Installer nach /root gepusht)
set -Eeuo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C.UTF-8
INNER_HEAD
    printf 'TINYDROID_PAYLOAD_B64=%q\n' "$TINYDROID_PAYLOAD_B64"
    cat <<'INNER_BODY'

INSTALL_DIR="/opt/tinydroid"
DATA_DIR="/var/lib/tinydroid"
WEB_DIR="${INSTALL_DIR}/web"
ETC_DIR="/etc/tinydroid"
SERVICE="tinydroid"

log() { printf '[tinydroid-inner] %s\n' "$*"; }
die() { printf '[tinydroid-inner] FEHLER: %s\n' "$*" >&2; exit 1; }

# Konfiguration vom Host (nur root lesbar) einlesen und sofort loeschen
[[ -f /root/tinydroid-setup.env ]] || die "Setup-Konfiguration fehlt"
# shellcheck disable=SC1091
. /root/tinydroid-setup.env
rm -f /root/tinydroid-setup.env

b64d() { printf '%s' "$1" | base64 -d; }
TINY_VERSION="$(b64d "${TINY_VERSION_B64:-}")"
WEB_PORT="$(b64d "${WEB_PORT_B64:-}")"
TINY_PORT="$(b64d "${TINY_PORT_B64:-}")"
WEB_PASSWORD="$(b64d "${WEB_PASSWORD_B64:-}")"
WRITE_ENV="$(b64d "${WRITE_ENV_B64:-}")"
EXTRA_ARGS="$(b64d "${EXTRA_ARGS_B64:-}")"
[[ -n "$TINY_VERSION" && -n "$WEB_PORT" && -n "$TINY_PORT" ]] || die "Unvollstaendige Setup-Konfiguration"
[[ "$WEB_PORT" =~ ^[0-9]+$ && "$TINY_PORT" =~ ^[0-9]+$ ]] || die "Ungueltige Ports"

WORK="$(mktemp -d /tmp/tinydroid-install.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

# ── 1. Pakete (apt-Lock-Retry) ─────────────────────────────────────────────
apt_ok=0
for attempt in 1 2 3 4 5; do
  if apt-get update -qq -o Acquire::Retries=3 \
    && apt-get install -y -qq --no-install-recommends \
         nginx curl ca-certificates openssl xz-utils; then
    apt_ok=1
    break
  fi
  echo "[tinydroid-inner] apt-Versuch ${attempt} fehlgeschlagen (Lock/Netz) – warte 10 s" >&2
  sleep 10
done
[[ "$apt_ok" -eq 1 ]] || die "apt-Installation nach 5 Versuchen fehlgeschlagen"
apt-get check >/dev/null
for tool in curl tar xz nginx openssl; do
  command -v "$tool" >/dev/null || die "Werkzeug fehlt: $tool"
done

# ── 2. Dienstbenutzer und Verzeichnisse ────────────────────────────────────
if ! id tinydroid >/dev/null 2>&1; then
  useradd --system --home-dir "$DATA_DIR" --create-home --shell /usr/sbin/nologin tinydroid
fi
install -d -m 0755 -o tinydroid -g tinydroid "$INSTALL_DIR" "$DATA_DIR"
install -d -m 0755 -o root -g root "$ETC_DIR"

# ── 3. Release-Tarball laden, SHA256 pruefen, entpacken ────────────────────
VER_NUM="${TINY_VERSION#v}"
TARBALL="tinydroid-v${VER_NUM}-linux-x86_64.tar.xz"
BASE_URL="https://github.com/zhinea/tinydroid/releases/download/v${VER_NUM}"
log "Lade ${TARBALL} (v${VER_NUM})"
curl -fsSL --retry 3 --retry-delay 2 -o "$WORK/$TARBALL" "$BASE_URL/$TARBALL"
curl -fsSL --retry 3 --retry-delay 2 -o "$WORK/SHA256SUMS" "$BASE_URL/SHA256SUMS"
EXPECTED="$(LC_ALL=C awk -v f="$TARBALL" '$2 == f || $2 == ("*" f) { print $1; exit }' "$WORK/SHA256SUMS")"
[[ "$EXPECTED" =~ ^[0-9a-f]{64}$ ]] || die "Keine SHA256 fuer ${TARBALL} in SHA256SUMS"
ACTUAL="$(sha256sum "$WORK/$TARBALL" | awk '{print $1}')"
[[ "$ACTUAL" == "$EXPECTED" ]] || die "SHA256-Mismatch fuer ${TARBALL} (erwartet ${EXPECTED}, ist ${ACTUAL})"
log "SHA256 ok: ${ACTUAL}"

NEW_DIR="${INSTALL_DIR}.new"
rm -rf "$NEW_DIR"
mkdir -p "$NEW_DIR"
tar -xJf "$WORK/$TARBALL" -C "$NEW_DIR" --strip-components=1
[[ -x "$NEW_DIR/tinydroid" ]] || die "tinydroid-Binary fehlt im Tarball"
[[ -d "$NEW_DIR/image/system" ]] || die "image/system fehlt im Tarball"

# Stop vor dem Austausch; storage liegt in DATA_DIR (/var/lib/tinydroid) und bleibt.
systemctl stop "$SERVICE" >/dev/null 2>&1 || true
find "$INSTALL_DIR" -mindepth 1 -maxdepth 1 ! -name web -exec rm -rf {} +
find "$NEW_DIR" -mindepth 1 -maxdepth 1 -exec mv -t "$INSTALL_DIR" {} +
rm -rf "$NEW_DIR"
printf '%s\n' "$VER_NUM" > "$INSTALL_DIR/VERSION"
chown -R tinydroid:tinydroid "$INSTALL_DIR" "$DATA_DIR"
chmod 0755 "$INSTALL_DIR/tinydroid"
log "Programm + Image nach ${INSTALL_DIR} installiert (v${VER_NUM})"

# ── 4. Eingebettete Deploy-/PWA-Dateien entpacken ──────────────────────────
PAYLOAD_DIR="$WORK/payload"
mkdir -p "$PAYLOAD_DIR"
printf '%s' "$TINYDROID_PAYLOAD_B64" | base64 -d | tar -xzf - -C "$PAYLOAD_DIR"
install -m 0644 "$PAYLOAD_DIR/tinydroid.service" /etc/systemd/system/tinydroid.service
rm -rf "$WEB_DIR"
mkdir -p "$WEB_DIR"
cp -a "$PAYLOAD_DIR/web/." "$WEB_DIR/"
chmod -R a+rX "$WEB_DIR"

# ── 5. nginx-Konfiguration (Ports einsetzen) + Basic-Auth-Datei ────────────
sed -e "s/__WEB_PORT__/${WEB_PORT}/g" -e "s/__TINY_PORT__/${TINY_PORT}/g" \
  "$PAYLOAD_DIR/nginx-tinydroid.conf" > /etc/nginx/sites-available/tinydroid.conf
ln -sf /etc/nginx/sites-available/tinydroid.conf /etc/nginx/sites-enabled/tinydroid.conf
rm -f /etc/nginx/sites-enabled/default
nginx -t >/dev/null

if [[ -n "$WEB_PASSWORD" ]]; then
  HASH="$(printf '%s\n' "$WEB_PASSWORD" | openssl passwd -apr1 -stdin)"
  [[ "$HASH" == \$apr1\$* ]] || die "Passwort-Hash fehlgeschlagen"
  printf 'admin:%s\n' "$HASH" > /etc/nginx/.htpasswd-tinydroid
  chown root:www-data /etc/nginx/.htpasswd-tinydroid
  chmod 0640 /etc/nginx/.htpasswd-tinydroid
  log "Basic-Auth-Passwort gesetzt (User admin)"
elif [[ ! -s /etc/nginx/.htpasswd-tinydroid ]]; then
  die "Kein Admin-Passwort vorhanden – bitte ADMIN_PASSWORD setzen oder --admin-password uebergeben."
fi

# ── 6. Laufzeit-Optionen (EnvironmentFile) ─────────────────────────────────
if [[ "$WRITE_ENV" == "1" || ! -f "$ETC_DIR/tinydroid.env" ]]; then
  {
    printf '# Tinydroid-Laufzeitoptionen (systemd EnvironmentFile; keine Secrets).\n'
    printf '# --net: Apps duerfen das Netz des Containers nutzen; --adb: adb auf 127.0.0.1:5555.\n'
    printf '# Telemetrie ist dauerhaft aus (--no-stats steht in der Unit).\n'
    printf 'TINYDROID_EXTRA_ARGS="%s"\n' "$EXTRA_ARGS"
  } > "$ETC_DIR/tinydroid.env"
  chown root:tinydroid "$ETC_DIR/tinydroid.env"
  chmod 0640 "$ETC_DIR/tinydroid.env"
fi

# ── 7. Services starten (daemon-reload + restart, nicht enable --now) ──────
systemctl daemon-reload
systemctl enable nginx >/dev/null 2>&1 || true
systemctl restart nginx
systemctl enable "$SERVICE" >/dev/null 2>&1 || true
systemctl restart "$SERVICE"

# ── 8. Selbsttest im Container ─────────────────────────────────────────────
ready=0
for _try in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
  code="$(curl -s -o /dev/null -w '%{http_code}' -H "Host: localhost:${TINY_PORT}" "http://127.0.0.1:${TINY_PORT}/" 2>/dev/null || true)"
  [[ "$code" == "200" ]] && { ready=1; break; }
  sleep 2
done
if [[ "$ready" -ne 1 ]]; then
  systemctl status "$SERVICE" --no-pager -l || true
  journalctl -u "$SERVICE" -n 80 --no-pager || true
  ss -ltnp || true
  die "Tinydroid antwortet nicht auf 127.0.0.1:${TINY_PORT}"
fi
hcode="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${WEB_PORT}/healthz" 2>/dev/null || true)"
[[ "$hcode" == "200" ]] || die "nginx /healthz liefert ${hcode} statt 200 (nginx -t / journalctl -u nginx)"
ncode="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${WEB_PORT}/" 2>/dev/null || true)"
[[ "$ncode" == "401" ]] || die "nginx / ohne Login liefert ${ncode} statt 401 (Basic Auth pruefen)"
log "Selbsttest ok: Tinydroid 127.0.0.1:${TINY_PORT}=200, nginx :${WEB_PORT} healthz=200, ohne Login=401"
INNER_BODY
  } > "$out"
  chmod 0700 "$out"
  bash -n "$out"
}

# Inner-Script + Konfiguration in den Container pushen und ausfuehren.
# Passwort wird nur base64-kodiert in einer 0600-Datei uebergeben (nie in ps/Logs).
run_inner_setup() {
  CURRENT_STAGE="App-Installation"
  local password="$1" write_env="$2"
  local inner="$TMP_DIR/inner.sh" envfile="$TMP_DIR/setup.env"
  write_inner_script "$inner"

  local extra_args=""
  if [[ "$APP_NET" == "1" ]]; then extra_args="--net"; fi
  if [[ "$APP_ADB" == "1" ]]; then extra_args="${extra_args:+${extra_args} }--adb 5555"; fi

  {
    printf "TINY_VERSION_B64='%s'\n" "$(printf '%s' "$TINY_VERSION_NUM" | base64 -w0)"
    printf "WEB_PORT_B64='%s'\n" "$(printf '%s' "$APP_PORT" | base64 -w0)"
    printf "TINY_PORT_B64='%s'\n" "$(printf '%s' "$TINY_PORT" | base64 -w0)"
    printf "WEB_PASSWORD_B64='%s'\n" "$(printf '%s' "$password" | base64 -w0)"
    printf "WRITE_ENV_B64='%s'\n" "$(printf '%s' "$write_env" | base64 -w0)"
    printf "EXTRA_ARGS_B64='%s'\n" "$(printf '%s' "$extra_args" | base64 -w0)"
  } > "$envfile"
  chmod 0600 "$envfile"

  msg_info "Übertrage Setup-Script in Container ${CTID}"
  pct push "$CTID" "$inner" /root/tinydroid-setup.sh --perms 0700 >/dev/null
  pct push "$CTID" "$envfile" /root/tinydroid-setup.env --perms 0600 >/dev/null
  rm -f "$envfile"

  msg_info "Installiere Tinydroid v${TINY_VERSION_NUM} im Container (Pakete, Release, nginx, systemd)"
  local rc=0
  pct exec "$CTID" -- bash -c 'set -o pipefail; bash /root/tinydroid-setup.sh 2>&1 | tee /var/log/tinydroid-setup.log' </dev/null || rc=$?
  if ((rc != 0)); then
    msg_err "Container-Setup fehlgeschlagen (Exit ${rc})."
    msg_info "---- Diagnose ----"
    pct exec "$CTID" -- tail -n 80 /var/log/tinydroid-setup.log 2>/dev/null || true
    pct exec "$CTID" -- systemctl status tinydroid --no-pager -l 2>/dev/null || true
    pct exec "$CTID" -- journalctl -u tinydroid -n 80 --no-pager 2>/dev/null || true
    pct exec "$CTID" -- journalctl -u nginx -n 40 --no-pager 2>/dev/null || true
    pct exec "$CTID" -- ss -ltnp 2>/dev/null || true
    exit 1
  fi
  msg_ok "Container-Setup abgeschlossen"
}

# ── HTTP-Helfer ─────────────────────────────────────────────────────────────
# Basic-Auth ueber stdin (curl -K -) → Passwort nie in ps-Argumenten.
curl_auth() { # <curl-args...>
  local esc=${ADMIN_PASSWORD//\\/\\\\}
  esc=${esc//\"/\\\"}
  printf 'user = "admin:%s"\n' "$esc" | curl -sS --max-time 15 -K - "$@"
}
http_code() { # <url>
  curl -sS --max-time 10 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null || true
}
http_code_auth() { # <url>
  curl_auth --max-time 10 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null || true
}

# ── Verifikation (vom Host aus) ─────────────────────────────────────────────
verify() {
  CURRENT_STAGE="Verifikation"
  local ok=1 i active=0 code="" body=""

  for ((i = 1; i <= 45; i++)); do
    if pct exec "$CTID" -- systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null; then
      active=1
      break
    fi
    sleep 2
  done
  if ((active)); then
    msg_ok "Service ${SERVICE_NAME} ist aktiv"
  else
    msg_err "Service ${SERVICE_NAME} ist NICHT aktiv"
    ok=0
  fi

  # Interner Check (Tinydroid direkt auf 127.0.0.1:8090, Host-Header localhost)
  local inner_ok=0
  for ((i = 1; i <= 30; i++)); do
    code=$(pct exec "$CTID" -- curl -s -o /dev/null -w '%{http_code}' -H "Host: localhost:${TINY_PORT}" "http://127.0.0.1:${TINY_PORT}/" 2>/dev/null || true)
    if [[ "$code" == "200" ]]; then inner_ok=1; break; fi
    sleep 2
  done
  if ((inner_ok)); then
    msg_ok "Tinydroid antwortet intern auf 127.0.0.1:${TINY_PORT} (HTTP 200)"
  else
    msg_err "Tinydroid antwortet intern nicht (Code: ${code:-000})"
    ok=0
  fi

  # Healthcheck ueber nginx (ohne Login)
  local h_ok=0
  for ((i = 1; i <= 20; i++)); do
    code=$(http_code "http://${CT_IP}:${APP_PORT}/healthz")
    if [[ "$code" == "200" ]]; then h_ok=1; break; fi
    sleep 1
  done
  if ((h_ok)); then
    msg_ok "nginx /healthz erreichbar (HTTP 200) auf Port ${APP_PORT}"
  else
    msg_err "nginx /healthz antwortet nicht (Code: ${code:-000})"
    ok=0
  fi

  # Ohne Login muss 401 kommen (Basic Auth aktiv)
  code=$(http_code "http://${CT_IP}:${APP_PORT}/")
  if [[ "$code" == "401" ]]; then
    msg_ok "Basic Auth aktiv (ohne Login: 401)"
  else
    msg_err "Ohne Login liefert / den Code ${code:-000} statt 401"
    ok=0
  fi

  # Mit Login: Seite + PWA-Bausteine
  if [[ "$WEB_PASSWORD_KNOWN" == "1" && -n "$ADMIN_PASSWORD" ]]; then
    local a_ok=0
    for ((i = 1; i <= 20; i++)); do
      code=$(http_code_auth "http://${CT_IP}:${APP_PORT}/")
      if [[ "$code" == "200" ]]; then a_ok=1; break; fi
      sleep 1
    done
    if ((a_ok)); then
      msg_ok "Login mit Admin-Passwort funktioniert (GET / = 200)"
    else
      msg_err "Login mit Admin-Passwort fehlgeschlagen (GET / = ${code:-000})"
      ok=0
    fi
    body=$(curl_auth --max-time 10 "http://${CT_IP}:${APP_PORT}/" 2>/dev/null || true)
    if [[ "$body" == *'<canvas id="c"'* && "$body" == *'manifest.webmanifest'* ]]; then
      msg_ok "Web-UI enthält Canvas + PWA-Manifest-Link"
    else
      msg_err "Web-UI unerwartet (Canvas oder Manifest-Link fehlt)"
      ok=0
    fi
    local path pcode
    for path in /manifest.webmanifest /sw.js /icons/icon-192.png /icons/icon-512.png /icons/icon-maskable-512.png /icons/apple-touch-icon-180.png /offline.html; do
      pcode=$(http_code "http://${CT_IP}:${APP_PORT}${path}")
      if [[ "$pcode" == "200" ]]; then
        msg_ok "PWA-Datei ${path} → HTTP 200"
      else
        msg_err "PWA-Datei ${path} → HTTP ${pcode:-000}"
        ok=0
      fi
    done
  else
    msg_info "Kein Admin-Passwort in diesem Lauf bekannt – Login-Check übersprungen (bleibt erhalten)."
  fi

  if ((!ok)); then
    msg_info "---- Diagnose ----"
    pct exec "$CTID" -- systemctl status "$SERVICE_NAME" --no-pager -l || true
    pct exec "$CTID" -- journalctl -u "$SERVICE_NAME" -n 100 --no-pager || true
    pct exec "$CTID" -- journalctl -u nginx -n 60 --no-pager || true
    pct exec "$CTID" -- ss -ltnp 2>/dev/null || true
    pct exec "$CTID" -- nginx -t 2>&1 || true
    msg_err "Installation unvollständig – siehe Ausgabe oben."
    exit 1
  fi
}

# ── Zusammenfassung ─────────────────────────────────────────────────────────
summary() {
  printf '\n'
  msg_ok "${APP_NAME} wurde erfolgreich installiert."
  printf '  URL       : %shttp://%s:%s%s\n' "$GN" "$CT_IP" "$APP_PORT" "$CL"
  printf '  Login     : admin + Admin-Passwort (HTTP Basic Auth über nginx)\n'
  if [[ "$WEB_PASSWORD_KNOWN" == "1" && -n "$ADMIN_PASSWORD" ]]; then
    printf '  Admin-PW  : %s (einmalig angezeigt – sicher speichern; ändern: --update --admin-password)\n' "$ADMIN_PASSWORD"
  else
    printf '  Admin-PW  : unverändert übernommen (nicht in diesem Lauf gesetzt)\n'
  fi
  printf '  Hostname  : %s\n' "$CT_HOSTNAME"
  printf '  CTID      : %s\n' "$CTID"
  local version="unbekannt"
  version=$(pct exec "$CTID" -- cat /opt/tinydroid/VERSION 2>/dev/null | head -n1 || true)
  printf '  Version   : Tinydroid %s\n' "${version:-unbekannt}"
  local rootfs storage_info disk_info cores_info mem_info
  rootfs=$(pct config "$CTID" 2>/dev/null | LC_ALL=C awk -F': ' '/^rootfs/ {print $2; exit}' || true)
  storage_info="${STORAGE:-}"
  [[ -z "$storage_info" && -n "$rootfs" ]] && storage_info="${rootfs%%:*}"
  disk_info=$(printf '%s\n' "$rootfs" | sed -n 's/.*size=\([^,]*\).*/\1/p')
  [[ -n "$disk_info" ]] || disk_info="${DISK}G"
  cores_info=$(pct config "$CTID" 2>/dev/null | LC_ALL=C awk -F': ' '/^cores/ {print $2; exit}' || true)
  mem_info=$(pct config "$CTID" 2>/dev/null | LC_ALL=C awk -F': ' '/^memory/ {print $2; exit}' || true)
  printf '  Ressourcen: %s vCPU, %s MB RAM, %s Disk' "${cores_info:-$CPU}" "${mem_info:-$RAM}" "$disk_info"
  [[ -n "$storage_info" ]] && printf ' (%s)' "$storage_info"
  printf '\n'
  printf '  Daten     : /var/lib/tinydroid im CT (Apps, Einstellungen, Downloads)\n'
  printf '  Hinweis   : Tinydroid ist nur für nichtkommerzielle Nutzung frei (PolyForm Noncommercial 1.0.0);\n'
  printf '              gewerbliche Nutzung braucht eine Upstream-Lizenz. Telemetrie ist aus (--no-stats).\n'
  printf '  Update    : CTID=%s bash -c "$(wget --no-cache --no-cookies -qLO - %s)" -- --update\n' "$CTID" "${RAW_URL}"
  printf '  Status    : CTID=%s bash -c "$(wget --no-cache --no-cookies -qLO - %s)" -- --status\n' "$CTID" "${RAW_URL}"
  printf '  Entfernen : CTID=%s bash -c "$(wget --no-cache --no-cookies -qLO - %s)" -- --uninstall --yes\n' "$CTID" "${RAW_URL}"
  printf '  Konsole   : pct enter %s\n' "$CTID"
}

# ── Bestehenden Container finden ────────────────────────────────────────────
resolve_existing_ctid() {
  [[ -n "$CTID" ]] && return 0
  local id=""
  id=$(pct list 2>/dev/null | LC_ALL=C awk -v n="$CT_HOSTNAME" '
    NR > 1 { for (i = 2; i <= NF; i++) if ($i == n) { print $1; exit } }') || true
  if [[ -z "$id" && "$CT_HOSTNAME" != "$APP_SLUG" ]]; then
    id=$(pct list 2>/dev/null | LC_ALL=C awk -v n="$APP_SLUG" '
      NR > 1 { for (i = 2; i <= NF; i++) if ($i == n) { print $1; exit } }') || true
  fi
  if [[ -n "$id" ]]; then
    CTID="$id"
    msg_info "Container ${CTID} (${CT_HOSTNAME}) automatisch gefunden"
    return 0
  fi
  if ((NON_INTERACTIVE)); then
    msg_err "Kein Container für '${CT_HOSTNAME}' gefunden – CTID=<id> setzen."
    exit 1
  fi
  ask "Container-ID der bestehenden Installation" "" CTID
  [[ -n "$CTID" ]] || { msg_err "Keine Container-ID angegeben."; exit 1; }
}

# ── Update ──────────────────────────────────────────────────────────────────
update_script() {
  CURRENT_STAGE="Update"
  pct status "$CTID" &>/dev/null || {
    msg_err "Container ${CTID} existiert nicht."
    exit 1
  }
  container_running || pct start "$CTID"
  wait_for_container

  local before_ver after_ver
  before_ver=$(pct exec "$CTID" -- cat /opt/tinydroid/VERSION 2>/dev/null | head -n1 || true)
  resolve_version

  # Sentinel in /var/lib/tinydroid: beweist, dass die Nutzdaten erhalten bleiben.
  local token sentinel_ok=0 files_before=""
  token="check-$(date +%s)-$$"
  pct exec "$CTID" -- sh -c 'mkdir -p /var/lib/tinydroid && printf "%s\n" "$1" > /var/lib/tinydroid/.installer-sentinel && chown -R tinydroid:tinydroid /var/lib/tinydroid && chmod 0644 /var/lib/tinydroid/.installer-sentinel' sh "$token" >/dev/null 2>&1 || true
  files_before=$(pct exec "$CTID" -- sh -c 'find /var/lib/tinydroid -type f 2>/dev/null | wc -l' 2>/dev/null | tr -d ' ' || true)

  local write_env="0"
  if [[ "$EXTRA_FLAGS_SET" == "1" ]]; then write_env="1"; fi
  if [[ -n "$ADMIN_PASSWORD" ]]; then WEB_PASSWORD_KNOWN=1; fi
  msg_info "Aktualisiere Tinydroid im Container ${CTID}: ${before_ver:-?} → ${TINY_VERSION_NUM}"
  run_inner_setup "$ADMIN_PASSWORD" "$write_env"

  after_ver=$(pct exec "$CTID" -- cat /opt/tinydroid/VERSION 2>/dev/null | head -n1 || true)
  local sentinel_back
  sentinel_back=$(pct exec "$CTID" -- cat /var/lib/tinydroid/.installer-sentinel 2>/dev/null || true)
  if [[ "$sentinel_back" == "$token" ]]; then
    sentinel_ok=1
  fi
  local files_after=""
  files_after=$(pct exec "$CTID" -- sh -c 'find /var/lib/tinydroid -type f 2>/dev/null | wc -l' 2>/dev/null | tr -d ' ' || true)
  pct exec "$CTID" -- rm -f /var/lib/tinydroid/.installer-sentinel >/dev/null 2>&1 || true

  verify
  if ((sentinel_ok)); then
    msg_ok "Daten erhalten: Sentinel unverändert, Dateien ${files_before:-?} → ${files_after:-?} in /var/lib/tinydroid"
  else
    msg_err "Daten-Sentinel in /var/lib/tinydroid fehlt nach dem Update!"
    exit 1
  fi
  msg_ok "Update abgeschlossen: v${before_ver:-?} → v${after_ver:-?}"
}

# ── Status ──────────────────────────────────────────────────────────────────
status_script() {
  CURRENT_STAGE="Status"
  resolve_existing_ctid
  pct status "$CTID" &>/dev/null || {
    msg_err "Container ${CTID} existiert nicht."
    exit 1
  }
  local state="stopped" ip="" svc="inactive" health="000" unauth="000" auth="000" manifest="000" ver="unbekannt"
  container_running && state="running"
  if [[ "$state" == "running" ]]; then
    pct exec "$CTID" -- systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null && svc="active" || true
    ip=$(pct exec "$CTID" -- hostname -I 2>/dev/null | tr ' ' '\n' | sed -n '1p') || true
    ver=$(pct exec "$CTID" -- cat /opt/tinydroid/VERSION 2>/dev/null | head -n1 || true)
    if [[ -n "$ip" ]]; then
      health=$(http_code "http://${ip}:${APP_PORT}/healthz")
      unauth=$(http_code "http://${ip}:${APP_PORT}/")
      manifest=$(http_code "http://${ip}:${APP_PORT}/manifest.webmanifest")
      if [[ -n "$ADMIN_PASSWORD" ]]; then
        auth=$(http_code_auth "http://${ip}:${APP_PORT}/")
      else
        auth="(kein Passwort angegeben)"
      fi
    fi
  fi
  printf '  Container : %s (%s)\n' "$CTID" "$CT_HOSTNAME"
  printf '  Zustand   : %s\n' "$state"
  printf '  Service   : %s (%s)\n' "$svc" "$SERVICE_NAME"
  printf '  Version   : %s\n' "${ver:-unbekannt}"
  printf '  IP        : %s\n' "${ip:-<keine>}"
  printf '  HTTP      : healthz=%s, / ohne Login=%s (401 erwartet), mit Login=%s, manifest=%s\n' "$health" "$unauth" "$auth" "$manifest"
  printf '  URL       : http://%s:%s\n' "${ip:-<ip>}" "$APP_PORT"
  [[ "$state" == "running" && "$svc" == "active" && "$health" == "200" && "$unauth" == "401" ]] || exit 1
}

# ── Uninstall ───────────────────────────────────────────────────────────────
uninstall_script() {
  CURRENT_STAGE="Uninstall"
  resolve_existing_ctid
  pct status "$CTID" &>/dev/null || {
    msg_err "Container ${CTID} existiert nicht."
    exit 1
  }
  if ((!ASSUME_YES)); then
    if ((NON_INTERACTIVE)); then
      msg_err "Uninstall im non-interactive Modus benötigt --yes."
      exit 1
    fi
    if ! ask_yes_no "Container ${CTID} (${APP_NAME}) inkl. Daten wirklich löschen?" n; then
      msg_info "Abgebrochen."
      exit 0
    fi
  fi
  if container_running; then
    pct stop "$CTID" || true
  fi
  pct destroy "$CTID" --purge
  msg_ok "Container ${CTID} (${APP_NAME}) entfernt."
}

# ── Hauptablauf ─────────────────────────────────────────────────────────────
main() {
  require_root
  require_amd64

  case "$ACTION" in
    update)
      resolve_existing_ctid
      update_script
      summary
      exit 0
      ;;
    status)
      status_script
      exit 0
      ;;
    uninstall)
      uninstall_script
      exit 0
      ;;
  esac

  if [[ -z "$CTID" ]]; then
    CTID=$(next_free_id)
  fi

  # Idempotenz: existierender Container → Update anbieten (oder --force).
  if pct status "$CTID" &>/dev/null; then
    if ((FORCE)); then
      if ((ASSUME_YES)) || ask_yes_no "Container ${CTID} wirklich löschen und neu anlegen?" n; then
        if container_running; then pct stop "$CTID" || true; fi
        pct destroy "$CTID" --purge
        msg_warn "Container ${CTID} gelöscht (--force) – lege neu an."
      else
        msg_info "Abgebrochen."
        exit 0
      fi
    else
      msg_warn "Container ${CTID} existiert bereits."
      if ask_yes_no "Update von ${APP_NAME} in ${CTID} durchführen?" y; then
        update_script
        summary
        exit 0
      fi
      msg_info "Kein Update gewünscht – beende."
      exit 0
    fi
  fi

  # Interaktive Abfragen (Defaults in Klammern).
  if ((!NON_INTERACTIVE)); then
    local input
    ask "Container-ID" "$CTID" input
    while ! validate_ctid "$input"; do
      ask "Container-ID" "$CTID" input
    done
    CTID="$input"

    ask "CPU-Kerne" "$CPU" CPU
    ask "RAM in MB" "$RAM" RAM
    ask "Disk in GB" "$DISK" DISK

    if ask_yes_no "Unprivileged Container (empfohlen)?" y; then
      UNPRIV=1
    else
      UNPRIV=0
      msg_warn "Privileged Container: mehr Rechte im Host-Kernel und die /dev/full-Sperre kann fehlschlagen."
    fi

    ask "Statische IP (CIDR, leer = DHCP)" "$STATIC_IP" STATIC_IP
    if [[ -n "$STATIC_IP" ]]; then
      ask "Gateway" "$GATEWAY" GATEWAY
    fi
    ask_password "Root-Passwort für Container ${CTID}" CT_PASSWORD
    [[ -n "$CT_PASSWORD" ]] || CT_PASSWORD=$(gen_password)

    ask_password "Admin-Passwort für die Tinydroid-Web-UI (User admin, min. 12 Zeichen)" ADMIN_PASSWORD
  fi

  # Root-Passwort (non-interactive: env/flag oder generieren)
  [[ -n "$CT_PASSWORD" ]] || CT_PASSWORD=$(gen_password)

  # Admin-Passwort: kein fester Default; leer → generieren und einmal anzeigen.
  if [[ -z "$ADMIN_PASSWORD" ]]; then
    ADMIN_PASSWORD=$(gen_password)
    msg_warn "Kein Admin-Passwort angegeben – es wurde eines generiert und wird nur in der Zusammenfassung angezeigt."
  fi
  if ((${#ADMIN_PASSWORD} < 12)); then
    msg_warn "Admin-Passwort ist kürzer als 12 Zeichen – empfohlen sind mindestens 12."
  fi
  WEB_PASSWORD_KNOWN=1

  # Port validieren
  [[ "$APP_PORT" =~ ^[0-9]+$ ]] && ((APP_PORT >= 1024 && APP_PORT <= 65535)) || {
    msg_err "Ungültiger Web-Port: ${APP_PORT} (1024–65535)."
    exit 1
  }
  [[ "$APP_PORT" != "$TINY_PORT" ]] || {
    msg_err "Port ${APP_PORT} ist für den internen Dienst reserviert – bitte anderen Web-Port wählen."
    exit 1
  }

  resolve_version
  select_storage
  select_template
  validate_ctid "$CTID" || exit 1
  create_container
  wait_for_container
  run_inner_setup "$ADMIN_PASSWORD" "1"
  verify
  summary
}

parse_args "$@"
main "$@"
