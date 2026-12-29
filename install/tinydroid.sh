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
