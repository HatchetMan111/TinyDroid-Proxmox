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
    pct stop "$CTID" --timeout 60 || true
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
        if container_running; then pct stop "$CTID" --timeout 60 || true; fi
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
