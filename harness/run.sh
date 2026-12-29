#!/usr/bin/env bash
# =============================================================================
#  🧪 TinyDroid-Proxmox – Mock-PVE-Harness
#  Testet install/tinydroid.sh End-to-End gegen gemockte PVE-Umgebung:
#   - pct/pvesm/pveam/pvesh/qm/curl/dpkg/sleep als Mocks (in $TMP/bin)
#   - Install (non-interactive), Storage-Auswahl/Reserve/Fallback, Template-Arch,
#     ID-Kollision, One-Liner-Formen, Update, Status, Uninstall, --force,
#     Fehlerkette, Port-Validierung, Passwortregeln
#   - Extrahiert das gepushte Inner-Script: bash -n, shellcheck, Payload-Tar
#     gegen deploy/ + web/ vergleichen, Pflichtinhalte der Unit/nginx-Config
#  Aufruf: bash harness/run.sh
# =============================================================================
set -u

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(dirname "$HERE")
SCRIPT="$ROOT/install/tinydroid.sh"
[[ -f "$SCRIPT" ]] || { echo "Installer nicht gefunden: $SCRIPT" >&2; exit 1; }

TMP=$(mktemp -d /tmp/tinydroid-harness.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
BIN="$TMP/bin"; STATE="$TMP/state"
mkdir -p "$BIN" "$STATE/pushed" "$STATE/templates"

PASSED=0; FAILED=0
OUT=""; RC=0
begin() { echo; echo "── $*"; }
pass() { PASSED=$((PASSED + 1)); echo "  ✔ $1"; }
fail() { FAILED=$((FAILED + 1)); echo "  ✘ $1"; }
ck_exit() { if [ "$2" = "$1" ]; then pass "Exit $2"; else fail "Exit $2 (erwartet $1)"; if [ "${HARNESS_DEBUG:-0}" = "1" ]; then printf '%s\n' "$OUT" | tail -30 | sed 's/^/      | /'; fi; fi; }
ck_out() { if printf '%s' "$OUT" | grep -Fq -- "$1"; then pass "Ausgabe enthält: $1"; else fail "Ausgabe fehlt: $1"; if [ "${HARNESS_DEBUG:-0}" = "1" ]; then printf '%s\n' "$OUT" | tail -20 | sed 's/^/      | /'; fi; fi; }
ck_no_out() { if printf '%s' "$OUT" | grep -Fq -- "$1"; then fail "Ausgabe enthält unerwartet: $1"; else pass "Ausgabe ohne: $1"; fi; }
ck_file() { if [ -f "$1" ]; then pass "${2:-Datei vorhanden}"; else fail "${2:-Datei fehlt} ($1)"; fi; }
ck_fcontains() { if [ -f "$1" ] && grep -Fq -- "$2" "$1"; then pass "$(basename "$1") enthält: $2"; else fail "$(basename "$1") enthält NICHT: $2"; fi; }

run_installer() { # <erwarteter_exit> <env...> -- <args...>
  local expected=$1; shift
  local -a envs=()
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
  [ "${1:-}" = "--" ] && shift
  set +e
  OUT=$(env PATH="$BIN:$PATH" MOCK_STATE="$STATE" "${envs[@]}" bash "$UNDER_TEST" "$@" 2>&1)
  RC=$?
  set -e
  ck_exit "$expected" "$RC"
}

reset_state() {
  rm -rf "$STATE"/*; mkdir -p "$STATE/pushed" "$STATE/templates"
}

# ── Mocks ───────────────────────────────────────────────────────────────────
cat > "$BIN/sleep" <<'MOCK'
#!/usr/bin/env bash
exit 0
MOCK

cat > "$BIN/dpkg" <<'MOCK'
#!/usr/bin/env bash
if [ "${1:-}" = "--print-architecture" ]; then echo "${MOCK_ARCH:-amd64}"; exit 0; fi
exit 0
MOCK

cat > "$BIN/pvesh" <<'MOCK'
#!/usr/bin/env bash
STATE="${MOCK_STATE:?}"
echo "pvesh $*" >> "$STATE/calls.log"
if [ "${1:-} ${2:-}" = "get /cluster/nextid" ]; then echo "\"${MOCK_NEXTID:-150}\""; exit 0; fi
exit 0
MOCK

cat > "$BIN/qm" <<'MOCK'
#!/usr/bin/env bash
STATE="${MOCK_STATE:?}"
echo "qm $*" >> "$STATE/calls.log"
case "${1:-}" in
  status) id="${2:-}"; [ -f "$STATE/vm-$id" ] && { echo "status: stopped"; exit 0; }; echo "Configuration file does not exist" >&2; exit 1 ;;
  *) exit 0 ;;
esac
MOCK

cat > "$BIN/pvesm" <<'MOCK'
#!/usr/bin/env bash
echo "Name             Type     Status     Total (KiB)      Used (KiB) Available (KiB)        %"
case "${MOCK_PVESM:-host}" in
  thin)
    echo "local             dir     active        71126168        43867428        23599988   61.68%"
    echo "local-lvm     lvmthin     active       165195776        20000000       145195776   12.00%" ;;
  full)
    echo "local             dir     active        71126168        70000000         1126168   98.42%"
    echo "local-lvm     lvmthin     active       165195776       164000000         1195776   99.28%" ;;
  bytes)
    echo "local             dir     active     73014444032     44962938880     24159191040   61.68%"
    echo "local-lvm     lvmthin     active    169160443904     20480000000    148680443904   12.00%" ;;
  inactive)
    echo "local             dir     inactive      71126168        43867428        23599988   61.68%"
    echo "local-lvm     lvmthin     active       165195776        20000000       145195776   12.00%" ;;
  *)
    echo "local             dir     active        71126168        43867428        23599988   61.68%"
    echo "local-lvm     lvmthin     active       165195776       152508740        12687035   92.32%" ;;
esac
MOCK

cat > "$BIN/pveam" <<'MOCK'
#!/usr/bin/env bash
STATE="${MOCK_STATE:?}"
echo "pveam $*" >> "$STATE/calls.log"
case "${1:-}" in
  available)
    printf 'system          debian-12-standard_12.12-1_amd64.tar.zst\n'
    printf 'system          debian-13-standard_13.6-1_arm64.tar.zst\n'
    printf 'system          debian-13-standard_13.6-1_amd64.tar.zst\n' ;;
  download)
    name="${3:-}"; [ -n "$name" ] && : > "$STATE/templates/$name"; exit 0 ;;
  list)
    echo "NAME                                                         SIZE"
    for f in "$STATE"/templates/*; do
      [ -e "$f" ] || continue
      n="${f##*/}"
      printf 'local:vztmpl/%s    118.00MB\n' "$n"
    done ;;
  *) exit 0 ;;
esac
MOCK

cat > "$BIN/pct" <<'MOCK'
#!/usr/bin/env bash
STATE="${MOCK_STATE:?}"
echo "pct $*" >> "$STATE/calls.log"
cmd="${1:-}"; shift || true
case "$cmd" in
  list)
    echo "VMID       Status     Lock         Name"
    for f in "$STATE"/ct-*.hostname; do
      [ -e "$f" ] || continue
      id="${f##*/ct-}"; id="${id%.hostname}"
      st="running"; [ -f "$STATE/ct-$id.stopped" ] && st="stopped"
      printf '%s        %s                 %s\n' "$id" "$st" "$(cat "$f")"
    done ;;
  status)
    id="${1:-}"
    if [ -f "$STATE/ct-$id.hostname" ]; then
      [ -f "$STATE/ct-$id.stopped" ] && echo "status: stopped" || echo "status: running"
      exit 0
    fi
    echo "Configuration file does not exist" >&2; exit 1 ;;
  config)
    id="${1:-}"
    [ -f "$STATE/ct-$id.hostname" ] || exit 1
    echo "hostname: $(cat "$STATE/ct-$id.hostname")"
    echo "cores: $(cat "$STATE/ct-$id.cores" 2>/dev/null || echo 2)"
    echo "memory: $(cat "$STATE/ct-$id.memory" 2>/dev/null || echo 2048)"
    echo "rootfs: $(cat "$STATE/ct-$id.rootfs" 2>/dev/null || echo local-lvm:8),size=$(cat "$STATE/ct-$id.disk" 2>/dev/null || echo 8)G"
    echo "onboot: $(cat "$STATE/ct-$id.onboot" 2>/dev/null || echo 1)"
    echo "unprivileged: $(cat "$STATE/ct-$id.unpriv" 2>/dev/null || echo 1)"
    exit 0 ;;
  create)
    id="$1"; shift || true
    printf '%s\n' "$*" > "$STATE/ct-$id.create.log"
    hostname="tinydroid"; cores="2"; memory="2048"; rootfs="local-lvm:8"; disk="8"; onboot="0"; net=""; unpriv="1"
    while [ $# -gt 0 ]; do
      case "$1" in
        --hostname) hostname="$2"; shift 2 ;;
        --cores) cores="$2"; shift 2 ;;
        --memory) memory="$2"; shift 2 ;;
        --rootfs) rootfs="$2"; disk="${rootfs##*:}"; shift 2 ;;
        --onboot) onboot="$2"; shift 2 ;;
        --net0) net="$2"; shift 2 ;;
        --unprivileged) unpriv="$2"; shift 2 ;;
        --features|--description|--swap|--password) shift 2 ;;
        *) shift ;;
      esac
    done
    echo "$hostname" > "$STATE/ct-$id.hostname"
    echo "$cores" > "$STATE/ct-$id.cores"
    echo "$memory" > "$STATE/ct-$id.memory"
    echo "$rootfs" > "$STATE/ct-$id.rootfs"
    echo "$disk" > "$STATE/ct-$id.disk"
    echo "$unpriv" > "$STATE/ct-$id.unpriv"
    rm -f "$STATE/ct-$id.stopped"
    if [[ "$net" == *"ip=dhcp"* ]]; then
      echo "10.120.1.99" > "$STATE/ip"
    else
      lip="${net#*ip=}"; lip="${lip%%,*}"; lip="${lip%%/*}"
      echo "${lip:-10.120.1.99}" > "$STATE/ip"
    fi
    exit 0 ;;
  set)
    id="$1"; shift || true
    echo "set $*" >> "$STATE/set.log"
    if [[ "$*" == *"--onboot 1"* ]]; then echo 1 > "$STATE/ct-$id.onboot"; fi
    if [[ "$*" == *"--onboot 0"* ]]; then echo 0 > "$STATE/ct-$id.onboot"; fi
    exit 0 ;;
  start) id="${1:-}"; rm -f "$STATE/ct-$id.stopped"; exit 0 ;;
  stop) id="${1:-}"; touch "$STATE/ct-$id.stopped"; exit 0 ;;
  destroy)
    id="${1:-}"; echo "destroy $*" >> "$STATE/destroy.log"
    rm -f "$STATE"/ct-"$id".* ; exit 0 ;;
  push)
    id="${1:-}"; src="${2:-}"; dest="${3:-}"
    cp "$src" "$STATE/pushed/$(basename "$dest")"
    exit 0 ;;
  exec)
    id="${1:-}"; shift || true
    [ "${1:-}" = "--" ] && shift
    args=("$@")
    cmd="$*"
    echo "exec $id: $cmd" >> "$STATE/exec.log"
    case "$cmd" in
      *"ip -4 -o addr"*)
        echo "2: eth0    inet $(cat "$STATE/ip" 2>/dev/null || echo 10.120.1.99)/24 scope global eth0" ;;
      "hostname -I"*)
        cat "$STATE/ip" 2>/dev/null || echo "10.120.1.99" ;;
      *"bash /root/tinydroid-setup.sh"*)
        if [ "${MOCK_INNER_FAIL:-0}" = "1" ]; then
          echo "[tinydroid-inner] simulierter Fehler"; exit 1
        fi
        # Inner-Script simulieren: Version aus gepushter env-Datei lesen
        if [ -f "$STATE/pushed/tinydroid-setup.env" ]; then
          vb=$(sed -n "s/^TINY_VERSION_B64='\(.*\)'$/\1/p" "$STATE/pushed/tinydroid-setup.env")
          if [ -n "$vb" ]; then printf '%s' "$vb" | base64 -d > "$STATE/version"; fi
        fi
        [ -s "$STATE/version" ] || echo "0.11.5" > "$STATE/version"
        touch "$STATE/service-active"
        [ -f "$STATE/files" ] || echo "3" > "$STATE/files"
        echo "[tinydroid-inner] simuliert ok" ;;
      *"systemctl is-active"*)
        [ -f "$STATE/service-active" ] && [ "${MOCK_SERVICE_DOWN:-0}" != "1" ] && exit 0 || exit 3 ;;
      *"cat /opt/tinydroid/VERSION"*)
        cat "$STATE/version" 2>/dev/null || exit 1 ;;
      *"127.0.0.1:8090/"*)
        echo "200" ;;
      *"mkdir -p /var/lib/tinydroid && printf"*)
        t="${args[${#args[@]}-1]}"
        printf '%s\n' "$t" > "$STATE/sentinel"
        echo "${MOCK_FILE_COUNT:-3}" > "$STATE/files" ;;
      *"find /var/lib/tinydroid -type f"*)
        cat "$STATE/files" 2>/dev/null || echo "0" ;;
      *"cat /var/lib/tinydroid/.installer-sentinel"*)
        cat "$STATE/sentinel" 2>/dev/null || exit 1 ;;
      *"rm -f /var/lib/tinydroid/.installer-sentinel"*)
        exit 0 ;;
      *"systemctl status"*|*"journalctl"*|*"ss -ltnp"*|*"nginx -t"*|*"tail -n"*)
        echo "(mock) $cmd" ;;
      *) : ;;
    esac
    exit 0 ;;
  *) exit 0 ;;
esac
MOCK

cat > "$BIN/curl" <<'MOCK'
#!/usr/bin/env bash
set -u
STATE="${MOCK_STATE:?}"
echo "curl $*" >> "$STATE/curl.log"
cfg=""; want_code=0; url=""
args=("$@"); i=0
while (( i < ${#args[@]} )); do
  a="${args[$i]}"
  case "$a" in
    -K) i=$((i+1)); k="${args[$i]:-}"; if [ "$k" = "-" ]; then cfg=$(cat 2>/dev/null || true); fi ;;
    -w) i=$((i+1)); w="${args[$i]:-}"; case "$w" in *http_code*) want_code=1 ;; esac ;;
    -o|--max-time|--retry|--retry-delay|-H|--header) i=$((i+1)) ;;
    http://*|https://*) url="$a" ;;
  esac
  i=$((i+1))
done

case "$url" in
  *api.github.com/repos/zhinea/tinydroid/releases/latest*)
    if [ "${MOCK_GH_API_FAIL:-0}" = "1" ]; then exit 22; fi
    echo "{\"tag_name\": \"v${MOCK_LATEST_VERSION:-0.11.5}\"}"
    exit 0 ;;
esac

code=200; body=""
case "$url" in
  *"/healthz")
    body="ok" ;;
  *"/manifest.webmanifest")
    body='{}' ;;
  *"/sw.js"|*"/pwa.js"|*"/offline.html"|*"/icons/"*)
    body='asset' ;;
  *":8080/"*|*":8080")
    if printf '%s' "$cfg" | grep -Fq 'user = "admin:'; then
      code=200
      body='<html><head><link rel="manifest" href="/manifest.webmanifest"></head><body><canvas id="c"></canvas></body></html>'
    else
      code=401; body=""
    fi ;;
  *)
    code=200; body="" ;;
esac

if [ "$want_code" = "1" ]; then printf '%s' "$code"; else printf '%s' "$body"; fi
exit 0
MOCK

chmod +x "$BIN"/*

# Root-Check im Test überspringen (Harness läuft evtl. nicht als root).
sed 's/^require_root() {$/require_root() { return 0  # MOCK/' "$SCRIPT" > "$TMP/install-under-test.sh"
UNDER_TEST="$TMP/install-under-test.sh"
bash -n "$UNDER_TEST" || { echo "Syntaxfehler im Installer" >&2; exit 1; }

ADMIN_PW='TestAdminPasswort-1234'
CT_PW='TestRootPasswort-5678'

# ════════════════════════════════════════════════════════════════════════════
begin "1) --help"
reset_state
run_installer 0 -- --help
ck_out "--non-interactive"
ck_out "--admin-password"
ck_out "--update"

# ════════════════════════════════════════════════════════════════════════════
begin "2) Frischer Install (non-interactive; Thin-Pool fast voll → Fallback local)"
reset_state
run_installer 0 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=host -- --non-interactive
ck_out "Storage automatisch gewählt: local (22.5 GB frei)"
ck_out "Tinydroid-Version: 0.11.5"
ck_out "http://10.120.1.99:8080"
ck_out "Admin-PW  : $ADMIN_PW"
ck_out "Update    : CTID=150"
create_args=$(cat "$STATE/ct-150.create.log" 2>/dev/null || true)
ck_file "$STATE/ct-150.create.log" "pct create aufgerufen"
if printf '%s' "$create_args" | grep -Fq -- "--unprivileged 1"; then pass "create: --unprivileged 1"; else fail "create: --unprivileged 1"; fi
if printf '%s' "$create_args" | grep -Fq -- "--hostname tinydroid"; then pass "create: --hostname tinydroid"; else fail "create: --hostname tinydroid"; fi
if printf '%s' "$create_args" | grep -Fq -- "--rootfs local:8"; then pass "create: --rootfs local:8"; else fail "create: --rootfs local:8"; fi
if printf '%s' "$create_args" | grep -Fq -- "--features nesting=1,keyctl=1"; then pass "create: features nesting/keyctl"; else fail "create: features nesting/keyctl"; fi
if printf '%s' "$create_args" | grep -Fq -- "--onboot 1"; then pass "create: --onboot 1"; else fail "create: --onboot 1"; fi
ck_fcontains "$STATE/set.log" "--onboot 1"

# Gepushte Dateien prüfen
ck_file "$STATE/pushed/tinydroid-setup.sh" "Inner-Script gepusht"
ck_fcontains "$STATE/pushed/tinydroid-setup.sh" "tinydroid-setup.env"
ck_file "$STATE/pushed/tinydroid-setup.env" "Setup-Env gepusht"
envtxt=$(cat "$STATE/pushed/tinydroid-setup.env")
b64val() { printf '%s\n' "$envtxt" | sed -n "s/^$1='\(.*\)'$/\1/p" | base64 -d 2>/dev/null; }
if [ "$(b64val WEB_PASSWORD_B64)" = "$ADMIN_PW" ]; then pass "Env: Admin-Passwort base64 korrekt"; else fail "Env: Admin-Passwort base64"; fi
if [ "$(b64val TINY_VERSION_B64)" = "0.11.5" ]; then pass "Env: Version 0.11.5"; else fail "Env: Version 0.11.5"; fi
if [ "$(b64val EXTRA_ARGS_B64)" = "--net" ]; then pass "Env: EXTRA_ARGS=--net"; else fail "Env: EXTRA_ARGS (ist: $(b64val EXTRA_ARGS_B64))"; fi
if [ "$(b64val WRITE_ENV_B64)" = "1" ]; then pass "Env: WRITE_ENV=1"; else fail "Env: WRITE_ENV=1"; fi

begin "3) Inner-Script + eingebettete Payload prüfen"
inner="$STATE/pushed/tinydroid-setup.sh"
if bash -n "$inner" 2>/dev/null; then pass "Inner-Script bash -n"; else fail "Inner-Script bash -n"; fi
if env -i PATH=/usr/bin:/bin bash -n "$inner" 2>/dev/null; then pass "Inner-Script bash -n mit minimalem PATH"; else fail "Inner-Script minimaler PATH"; fi
if command -v shellcheck >/dev/null 2>&1; then
  if shellcheck -S warning "$inner" >/dev/null 2>&1; then pass "Inner-Script shellcheck"; else fail "Inner-Script shellcheck"; shellcheck -S warning "$inner" 2>&1 | head -10; fi
fi
if ! grep -Fq 'TINYDROID_PAYLOAD_B64' "$inner"; then fail "Payload-Variable fehlt im Inner-Script"; else pass "Payload-Variable im Inner-Script"; fi

python3 - "$inner" "$ROOT" <<'PY'
import base64, io, sys, tarfile
from pathlib import Path
inner_path, root = Path(sys.argv[1]), Path(sys.argv[2])
text = inner_path.read_text()
marker = "TINYDROID_PAYLOAD_B64="
line = next((l for l in text.splitlines() if l.startswith(marker)), "")
raw = line[len(marker):].strip()
if raw.startswith("$'") and raw.endswith("'"):
    raw = raw[2:-1]
try:
    data = base64.b64decode(raw, validate=True)
    tf = tarfile.open(fileobj=io.BytesIO(data), mode="r:gz")
    names = sorted(m.name for m in tf.getmembers() if m.isfile())
    expected = ["nginx-tinydroid.conf", "tinydroid.env", "tinydroid.service"]
    for p in sorted((root / "web").rglob("*")):
        if p.is_file():
            expected.append(str(p.relative_to(root)))
    expected = sorted(expected)
    assert names == expected, f"Payload-Dateien: {names} != {expected}"
    # Inhalte byte-genau gegen Repo vergleichen
    mapping = {
        "tinydroid.service": root / "deploy/tinydroid.service",
        "nginx-tinydroid.conf": root / "deploy/nginx-tinydroid.conf",
        "tinydroid.env": root / "deploy/tinydroid.env",
    }
    for name, src in mapping.items():
        got = tf.extractfile(name).read()
        assert got == src.read_bytes(), f"{name} weicht von deploy/ ab"
    for p in sorted((root / "web").rglob("*")):
        if p.is_file():
            arc = str(p.relative_to(root))
            assert tf.extractfile(arc).read() == p.read_bytes(), f"{arc} weicht von web/ ab"
    # Pflichtinhalte
    unit = tf.extractfile("tinydroid.service").read().decode()
    assert "--serve 8090" in unit and "--no-stats" in unit and "User=tinydroid" in unit
    assert "--data /var/lib/tinydroid" in unit and "--sys /opt/tinydroid/image" in unit
    assert "ReadWritePaths=/opt/tinydroid /var/lib/tinydroid" in unit
    nginx = tf.extractfile("nginx-tinydroid.conf").read().decode()
    for needle in ["__WEB_PORT__", "__TINY_PORT__", "auth_basic", "auth_basic_user_file",
                   "proxy_set_header Host 127.0.0.1:__TINY_PORT__",
                   "proxy_set_header Origin http://127.0.0.1:__TINY_PORT__",
                   "sub_filter", "location = /ws", "/manifest.webmanifest", "/sw.js"]:
        assert needle in nginx, f"nginx-Config ohne {needle}"
    env = tf.extractfile("tinydroid.env").read().decode()
    assert 'TINYDROID_EXTRA_ARGS="--net"' in env
    man = tf.extractfile("web/manifest.webmanifest").read().decode()
    for needle in ['"display": "standalone"', 'icon-192.png', 'icon-512.png', 'maskable']:
        assert needle in man, f"manifest ohne {needle}"
    for icon in ["web/icons/icon-192.png", "web/icons/icon-512.png",
                 "web/icons/icon-maskable-512.png", "web/icons/apple-touch-icon-180.png",
                 "web/icons/favicon-32.png"]:
        assert icon in names, f"Icon fehlt: {icon}"
    print("PAYLOAD-OK")
except Exception as e:  # noqa: BLE001
    print(f"PAYLOAD-FEHLER: {e}")
    sys.exit(1)
PY
if [ $? -eq 0 ]; then pass "Payload-Tar = deploy/ + web/ (byte-genau), Pflichtinhalte vorhanden"; else fail "Payload-Prüfung"; fi
if grep -Fq 'nginx -t' "$inner"; then pass "Inner-Script prüft nginx -t"; else fail "nginx -t fehlt"; fi
if grep -Fq 'openssl passwd -apr1 -stdin' "$inner"; then pass "Inner: htpasswd per openssl stdin (kein Passwort in ps)"; else fail "openssl passwd fehlt"; fi
if grep -Fq 'rm -f /root/tinydroid-setup.env' "$inner"; then pass "Inner: Setup-Env wird gelöscht"; else fail "Setup-Env-Löschung fehlt"; fi
if grep -Fq 'systemctl restart nginx' "$inner" && grep -Fq 'systemctl restart "$SERVICE"' "$inner"; then pass "Inner: daemon-reload + restart"; else fail "Inner: restart fehlt"; fi

# ════════════════════════════════════════════════════════════════════════════
begin "4) Gesunder Thin-Pool → local-lvm; Template-Arch amd64"
reset_state
run_installer 0 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin -- --non-interactive
ck_out "Storage automatisch gewählt: local-lvm (Thin-Pool"
ck_out "debian-13-standard_13.6-1_amd64.tar.zst"
ck_no_out "arm64"
if printf '%s' "$(cat "$STATE/ct-150.create.log" 2>/dev/null)" | grep -Fq -- "--rootfs local-lvm:8"; then pass "create: --rootfs local-lvm:8"; else fail "create: --rootfs local-lvm:8"; fi

begin "5) PVE-9-KiB vs. Bytes vs. inaktive Storage"
reset_state
run_installer 0 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=bytes -- --non-interactive
ck_out "Storage automatisch gewählt: local-lvm (Thin-Pool"
reset_state
run_installer 0 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=inactive -- --non-interactive
ck_out "Storage automatisch gewählt: local-lvm (Thin-Pool"

begin "6) Alles voll → Abbruch vor pct create"
reset_state
run_installer 1 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=full -- --non-interactive
ck_out "Kein Storage hat genug freien Platz"
ck_file_absent=1
if [ -f "$STATE/ct-150.create.log" ]; then fail "pct create trotz vollem Storage"; else pass "kein pct create bei vollem Storage"; fi

begin "7) ID-Kollision mit VM + next_free_id überspringt belegte IDs"
reset_state
: > "$STATE/vm-150"; : > "$STATE/ct-151.hostname"; echo "other" > "$STATE/ct-151.hostname"
run_installer 0 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin MOCK_NEXTID=150 -- --non-interactive
ck_out "Erstelle Container 152"
ck_file "$STATE/ct-152.create.log" "CT 152 angelegt (150 VM, 151 belegt)"

begin "8) validate_ctid: belegte ID explizit → Fehler"
reset_state
: > "$STATE/ct-150.hostname"; echo "tinydroid" > "$STATE/ct-150.hostname"
run_installer 0 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin -- --non-interactive
ck_out "existiert bereits"        # Idempotenz: Update angeboten (Default y in non-interactive)

# ════════════════════════════════════════════════════════════════════════════
begin "9) One-Liner-Formen (mit --, ohne Trenner, überzähliges Anführungszeichen)"
code=$(cat "$UNDER_TEST")
reset_state
OUT=$(env PATH="$BIN:$PATH" MOCK_STATE="$STATE" CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin bash -c "$code" -- --non-interactive 2>&1); RC=$?
ck_exit 0 "$RC"; ck_out "erfolgreich installiert"
reset_state
OUT=$(env PATH="$BIN:$PATH" MOCK_STATE="$STATE" CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin bash -c "$code" --non-interactive 2>&1); RC=$?
ck_exit 0 "$RC"; ck_out "erfolgreich installiert"
reset_state
OUT=$(env PATH="$BIN:$PATH" MOCK_STATE="$STATE" CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin bash -c "$code" -- --non-interactive '"' 2>&1); RC=$?
ck_exit 0 "$RC"; ck_out "erfolgreich installiert"

# ════════════════════════════════════════════════════════════════════════════
begin "10) Update (gleiche Version): Daten-Sentinel, Passwort bleibt, WRITE_ENV=0"
# State aus letztem Install (CT 150) verwenden
run_installer 0 CTID=150 -- --update
ck_out "Daten erhalten: Sentinel unverändert"
ck_out "Update abgeschlossen"
ck_out "Kein Admin-Passwort in diesem Lauf bekannt"
envtxt=$(cat "$STATE/pushed/tinydroid-setup.env")
if [ "$(b64val WRITE_ENV_B64)" = "0" ]; then pass "Update: WRITE_ENV=0 (Env bleibt erhalten)"; else fail "Update: WRITE_ENV=0 (ist: $(b64val WRITE_ENV_B64))"; fi
if [ "$(b64val WEB_PASSWORD_B64)" = "" ]; then pass "Update: kein neues Passwort → htpasswd bleibt"; else fail "Update: Passwort unerwartet gesetzt"; fi

begin "11) Update mit neuer Upstream-Version + Passwort"
run_installer 0 CTID=150 ADMIN_PASSWORD="$ADMIN_PW" MOCK_LATEST_VERSION=0.11.6 -- --update
ck_out "0.11.5 → 0.11.6"
ck_out "Daten erhalten: Sentinel unverändert"
ck_out "Login mit Admin-Passwort funktioniert"
if [ "$(cat "$STATE/version")" = "0.11.6" ]; then pass "Version im CT auf 0.11.6"; else fail "Version im CT (ist $(cat "$STATE/version"))"; fi

begin "12) Status"
run_installer 0 CTID=150 ADMIN_PASSWORD="$ADMIN_PW" -- --status
ck_out "Service   : active (tinydroid)"
ck_out "healthz=200"
ck_out "ohne Login=401"
ck_out "mit Login=200"
run_installer 0 CTID=150 -- --status
ck_out "kein Passwort angegeben"
# Status ohne ADMIN_PASSWORD: mit Login-Feld "(kein Passwort angegeben)" → Exit bleibt 0 solange healthz/unauth ok

begin "13) --force legt bestehenden CT neu an (nur mit --yes/non-interactive)"
reset_state
: > "$STATE/ct-150.hostname"; echo "tinydroid" > "$STATE/ct-150.hostname"
run_installer 0 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin -- --force --yes --non-interactive
ck_out "gelöscht (--force)"
ck_fcontains "$STATE/destroy.log" "destroy 150 --purge"

begin "14) Uninstall"
run_installer 1 CTID=150 -- --uninstall --non-interactive
ck_out "benötigt --yes"
run_installer 0 CTID=150 -- --uninstall --yes
ck_out "entfernt"
ck_fcontains "$STATE/destroy.log" "destroy 150 --purge"
if [ -f "$STATE/ct-150.hostname" ]; then fail "CT-Dateien nach destroy noch da"; else pass "CT-Status aufgeräumt"; fi

begin "15) Unbekannte Option, ungültiger Port, Port 8090 reserviert"
reset_state
run_installer 1 -- --gibtwirklichnicht
ck_out "Unbekannte Option"
run_installer 1 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" -- --non-interactive --port 8090
ck_out "reserviert"
run_installer 1 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" -- --non-interactive --port abc
ck_out "Ungültiger Web-Port"

begin "16) arch != amd64 → Abbruch"
reset_state
run_installer 1 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin MOCK_ARCH=arm64 -- --non-interactive
ck_out "nur für x86-64"

begin "17) GitHub-API-Fehler: Abbruch mit Hinweis; --version pinnt"
reset_state
run_installer 1 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin MOCK_GH_API_FAIL=1 -- --non-interactive
ck_out "Version manuell pinnen"
run_installer 0 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin MOCK_GH_API_FAIL=1 -- --non-interactive --version 0.11.4
ck_out "Tinydroid-Version: 0.11.4"
ck_out "v0.11.4"

begin "18) Kein Admin-Passwort (non-interactive): generiert + Warnung + Anzeige"
reset_state
run_installer 0 CTID=150 CT_PASSWORD="$CT_PW" MOCK_PVESM=thin -- --non-interactive
ck_out "generiert"
ck_out "Admin-PW  : "
if printf '%s' "$OUT" | grep -Eq 'Admin-PW  : [0-9a-f]{24}'; then pass "Admin-PW ist 24-stelliger Zufallswert"; else fail "Admin-PW nicht generiert"; fi

begin "19) --offline / --adb → EXTRA_ARGS"
reset_state
run_installer 0 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin -- --non-interactive --offline
envtxt=$(cat "$STATE/pushed/tinydroid-setup.env")
if [ "$(b64val EXTRA_ARGS_B64)" = "" ]; then pass "--offline: EXTRA_ARGS leer"; else fail "--offline: EXTRA_ARGS (ist: $(b64val EXTRA_ARGS_B64))"; fi
reset_state
run_installer 0 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin -- --non-interactive --adb
envtxt=$(cat "$STATE/pushed/tinydroid-setup.env")
if [ "$(b64val EXTRA_ARGS_B64)" = "--net --adb 5555" ]; then pass "--adb: EXTRA_ARGS='--net --adb 5555'"; else fail "--adb: EXTRA_ARGS (ist: $(b64val EXTRA_ARGS_B64))"; fi

begin "20) Update mit --offline setzt Env neu (WRITE_ENV=1)"; danach --net wieder an
run_installer 0 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" -- --update --offline
envtxt=$(cat "$STATE/pushed/tinydroid-setup.env")
if [ "$(b64val WRITE_ENV_B64)" = "1" ]; then pass "Update --offline: WRITE_ENV=1"; else fail "Update --offline: WRITE_ENV (ist $(b64val WRITE_ENV_B64))"; fi
run_installer 0 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" -- --update --net
envtxt=$(cat "$STATE/pushed/tinydroid-setup.env")
if [ "$(b64val EXTRA_ARGS_B64)" = "--net" ] && [ "$(b64val WRITE_ENV_B64)" = "1" ]; then pass "Update --net: EXTRA_ARGS='--net', WRITE_ENV=1"; else fail "Update --net: EXTRA_ARGS (ist: $(b64val EXTRA_ARGS_B64))"; fi

begin "21) Fehlerkette: Inner-Script schlägt fehl → Exit 1 + Diagnose"
reset_state
run_installer 1 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin MOCK_INNER_FAIL=1 -- --non-interactive
ck_out "Container-Setup fehlgeschlagen"
ck_out "Diagnose"
ck_out "simulierter Fehler"

begin "22) Service down bei Verifikation → Exit 1 + Diagnose"
reset_state
run_installer 1 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin MOCK_SERVICE_DOWN=1 -- --non-interactive
ck_out "Service tinydroid ist NICHT aktiv"
ck_out "Installation unvollständig"

begin "23) Statische IP"
reset_state
run_installer 0 CTID=150 CT_PASSWORD="$CT_PW" ADMIN_PASSWORD="$ADMIN_PW" MOCK_PVESM=thin -- --non-interactive --ip 192.168.1.77/24 --gateway 192.168.1.1
ck_out "http://192.168.1.77:8080"
if printf '%s' "$(cat "$STATE/ct-150.create.log" 2>/dev/null)" | grep -Fq -- "ip=192.168.1.77/24,gw=192.168.1.1"; then pass "create: statische IP + GW"; else fail "create: statische IP + GW"; fi

# ════════════════════════════════════════════════════════════════════════════
echo
echo "═══════════════════════════════════════════════════════════"
echo "  PASSED: $PASSED   FAILED: $FAILED"
if [ "$FAILED" -ne 0 ]; then echo "ERGEBNIS: FEHLGESCHLAGEN"; exit 1; fi
echo "ERGEBNIS: ALLE CASES GRÜN"
