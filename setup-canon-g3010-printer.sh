#!/usr/bin/env bash
set -euo pipefail

# Converges the local Canon G3010 CUPS setup on one queue (USB primary, Wi-Fi IPPS fallback).
SCRIPT_NAME="$(basename "$0")"
ROOT="${CANON_PRINTER_ROOT:-}"
PRINTER_NAME="${CANON_PRINTER_NAME:-G3010}"
PRINTER_URI_EXPLICIT=0
if [[ -n "${CANON_PRINTER_URI:-}" ]]; then
  PRINTER_URI_EXPLICIT=1
fi
DEFAULT_WIFI_IP="${CANON_PRINTER_DEFAULT_WIFI_IP:-192.168.0.27}"
PRINTER_URI="${CANON_PRINTER_URI:-ipps://${DEFAULT_WIFI_IP}:631/ipp/print}"
PRINTER_MAC="${CANON_PRINTER_MAC:-34:9f:7b:81:4e:f4}"
MDNS_FILTER_ENABLE="${CANON_PRINTER_MDNS_FILTER_ENABLE:-1}"
MDNS_NFT_FILE="$ROOT/etc/lubuntu-optimize/canon-g3010-mdns-filter.nft"
MDNS_SERVICE_NAME="canon-g3010-mdns-filter.service"
MDNS_SERVICE_FILE="$ROOT/etc/systemd/system/$MDNS_SERVICE_NAME"
NM_DISPATCHER_DIR="$ROOT/etc/NetworkManager/dispatcher.d"
NM_DISPATCHER_FILE="$NM_DISPATCHER_DIR/90-canon-g3010-route"
USB_VENDOR_ID="${CANON_PRINTER_USB_VENDOR_ID:-04a9}"
USB_PRODUCT_ID="${CANON_PRINTER_USB_PRODUCT_ID:-183b}"
USB_PRODUCT_HEX="${USB_VENDOR_ID#0}/${USB_PRODUCT_ID#0}"
USB_SYSFS_DIR="${CANON_PRINTER_USB_SYSFS_DIR:-$ROOT/sys/bus/usb/devices}"
USB_PPD_FILE="${CANON_PRINTER_USB_PPD_FILE:-$ROOT/usr/share/ppd/canong3010.ppd}"
CNIJBE2_BIN="${CANON_PRINTER_CNIJBE2_BIN:-/usr/lib/cups/backend/cnijbe2}"
LPA_BIN="${CANON_PRINTER_LPA_BIN:-/usr/sbin/legacy-printer-app}"
LPA_DISTRO_SERVICE="${CANON_PRINTER_LPA_DISTRO_SERVICE:-legacy-printer-app.service}"
USB_APP_PORT="${CANON_PRINTER_USB_APP_PORT:-8631}"
USB_APP_QUEUE_NAME="${CANON_PRINTER_USB_APP_QUEUE_NAME:-g3010-usb}"
USB_APP_DRIVER="${CANON_PRINTER_USB_APP_DRIVER:-canon--g-3010--borderless-ver-5-60-user-added-en}"
USB_APP_SYSTEM_URI="ipp://127.0.0.1:${USB_APP_PORT}/ipp/system"
USB_IPP_URI="ipp://127.0.0.1:${USB_APP_PORT}/ipp/print/${USB_APP_QUEUE_NAME}"
USB_APP_SERVICE_NAME="canon-g3010-usb-app.service"
USB_APP_SERVICE_FILE="$ROOT/etc/systemd/system/$USB_APP_SERVICE_NAME"
USB_APP_SPOOL_DIR="$ROOT/var/spool/canon-g3010-usb-app"
USB_APP_STATE_DIR="$ROOT/var/lib/canon-g3010-usb-app"
USB_APP_PPD_DIR="$USB_APP_STATE_DIR/ppd"
USB_APP_PPD_FILE="$USB_APP_PPD_DIR/canong3010-borderless.ppd"
USB_APP_FILTER_DIR="$USB_APP_STATE_DIR/filter"
USB_APP_FILTER_FILE="$USB_APP_FILTER_DIR/rastertocanonij-borderless"
USB_APP_REFRESHED=0
CUPS_BROWSED_SERVICE="${CANON_PRINTER_CUPS_BROWSED_SERVICE:-cups-browsed.service}"
UDEV_RULE_FILE="$ROOT/etc/udev/rules.d/69-canon-g3010-no-autoconfigure.rules"
ROUTE_HELPER_FILE="$ROOT/usr/local/sbin/canon-g3010-route"
ROUTE_SERVICE_NAME="canon-g3010-route.service"
ROUTE_SERVICE_FILE="$ROOT/etc/systemd/system/$ROUTE_SERVICE_NAME"
STATE_DIR="${CANON_PRINTER_STATE_DIR:-$ROOT/var/lib/lubuntu-optimize}"
STATE_FILE="$STATE_DIR/canon-g3010-printer.state"
STATE_RULE_FILE="$STATE_DIR/canon-g3010-previous.rules"
WIFI_PPD_CACHE_FILE="$STATE_DIR/${PRINTER_NAME}.wifi.ppd"
WIFI_IP_CACHE_FILE="$STATE_DIR/canon-g3010-wifi.ip"
GS_DEV_META_FILE="$STATE_DIR/ghostscript-dev.meta"

GS_DEV_ENABLE="${CANON_PRINTER_GS_DEV_ENABLE:-1}"
GS_DEV_REPO="${CANON_PRINTER_GS_DEV_REPO:-https://github.com/ArtifexSoftware/ghostpdl.git}"
GS_DEV_BRANCH="${CANON_PRINTER_GS_DEV_BRANCH:-master}"
GS_DEV_JOBS="${CANON_PRINTER_GS_DEV_JOBS:-2}"
GS_SYSTEM_BIN="$ROOT/usr/bin/gs"
GS_DISTRIB_BIN="$ROOT/usr/bin/gs.distrib"
GS_LOCAL_SHADOW_BIN="$ROOT/usr/local/bin/gs"
GS_DEV_PREFIX="$ROOT/usr/local/lib/ghostscript-dev"
GS_DEV_BIN="$GS_DEV_PREFIX/bin/gs"
if [[ -n "${CANON_PRINTER_GS_DEV_SRC_DIR:-}" ]]; then
  GS_DEV_SRC_DIR="$CANON_PRINTER_GS_DEV_SRC_DIR"
elif [[ -n "$ROOT" ]]; then
  GS_DEV_SRC_DIR="$ROOT/var/cache/lubuntu-optimize/ghostpdl"
elif [[ "${EUID}" -eq 0 ]]; then
  GS_DEV_SRC_DIR="/var/cache/lubuntu-optimize/ghostpdl"
else
  GS_DEV_SRC_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/lubuntu-optimize/ghostpdl"
fi
GS_DEV_PREBUILT_BIN="${CANON_PRINTER_GS_DEV_PREBUILT_BIN:-}"
GS_DEV_PREBUILT_COMMIT="${CANON_PRINTER_GS_DEV_PREBUILT_COMMIT:-}"

LPADMIN_BIN="${CANON_PRINTER_LPADMIN_BIN:-lpadmin}"
LPSTAT_BIN="${CANON_PRINTER_LPSTAT_BIN:-lpstat}"
CUPSENABLE_BIN="${CANON_PRINTER_CUPSENABLE_BIN:-cupsenable}"
CUPSDISABLE_BIN="${CANON_PRINTER_CUPSDISABLE_BIN:-cupsdisable}"
CUPSACCEPT_BIN="${CANON_PRINTER_CUPSACCEPT_BIN:-cupsaccept}"
CUPSREJECT_BIN="${CANON_PRINTER_CUPSREJECT_BIN:-cupsreject}"
SYSTEMCTL_BIN="${CANON_PRINTER_SYSTEMCTL_BIN:-systemctl}"
UDEVADM_BIN="${CANON_PRINTER_UDEVADM_BIN:-udevadm}"
NFT_BIN="${CANON_PRINTER_NFT_BIN:-/usr/sbin/nft}"
IP_BIN="${CANON_PRINTER_IP_BIN:-/usr/sbin/ip}"
ARP_SCAN_BIN="${CANON_PRINTER_ARP_SCAN_BIN:-/usr/sbin/arp-scan}"
SUDO_BIN="${CANON_PRINTER_SUDO_BIN:-sudo}"
PYTHON_BIN="${CANON_PRINTER_PYTHON_BIN:-python3}"
DPKG_DIVERT_BIN="${CANON_PRINTER_DPKG_DIVERT_BIN:-dpkg-divert}"
GIT_BIN="${CANON_PRINTER_GIT_BIN:-git}"
APT_GET_BIN="${CANON_PRINTER_APT_GET_BIN:-apt-get}"
DPKG_DEB_BIN="${CANON_PRINTER_DPKG_DEB_BIN:-dpkg-deb}"
SHA256SUM_BIN="${CANON_PRINTER_SHA256SUM_BIN:-sha256sum}"
LPSTAT_TIMEOUT_SECONDS="${CANON_PRINTER_LPSTAT_TIMEOUT_SECONDS:-5}"
QUEUE_READBACK_TIMEOUT_SECONDS="${CANON_PRINTER_QUEUE_READBACK_TIMEOUT_SECONDS:-60}"
QUEUE_READBACK_DEADLINE_US=0
QUEUE_LAST_URI=""
DESIRED_ROUTE_MODE="wifi"
DESIRED_ROUTE_URI="$PRINTER_URI"
DESIRED_USB_DEVICE_URI=""
GS_DEV_BUILT_BIN=""
GS_DEV_BUILT_COMMIT=""

DUPLICATE_QUEUES=("G3010-series" "Canon_G3010_series" "G3010USB")
STATUS_FAIL=0

usage() {
  cat <<EOF
Uso: $SCRIPT_NAME status|enable|disable

status   confere a fila Canon única (USB primário, Wi-Fi IPPS fallback), udev, roteador, cups-browsed e Ghostscript dev sem alterar o host
enable   mantém apenas $PRINTER_NAME (USB quando conectado, $PRINTER_URI no Wi-Fi) e instala/atualiza o Ghostscript dev ($GS_DEV_BRANCH) como padrão
disable  restaura somente as mudanças ainda reconhecidas como feitas pelo último enable
EOF
}

die() {
  printf 'Erro: %s\n' "$*" >&2
  exit 1
}

already() { printf 'ja ok: %s\n' "$*"; }
applied() { printf 'aplicado: %s\n' "$*"; }
removed() { printf 'removido: %s\n' "$*"; }
warn() { printf 'aviso: %s\n' "$*" >&2; }

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "$1 não encontrado"
}

validate_timeouts() {
  [[ "$LPSTAT_TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ ]] || die "CANON_PRINTER_LPSTAT_TIMEOUT_SECONDS deve ser um inteiro positivo"
  [[ "$QUEUE_READBACK_TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ ]] || die "CANON_PRINTER_QUEUE_READBACK_TIMEOUT_SECONDS deve ser um inteiro positivo"
  [[ "$GS_DEV_JOBS" =~ ^[1-9][0-9]*$ ]] || die "CANON_PRINTER_GS_DEV_JOBS deve ser um inteiro positivo"
}

epoch_microseconds() {
  local timestamp="${EPOCHREALTIME//[^0-9]/}"
  printf '%s' "$timestamp"
}

format_seconds() {
  local microseconds="$1"
  printf '%d.%06d' "$((microseconds / 1000000))" "$((microseconds % 1000000))"
}

run_lpstat() {
  LC_ALL=C "$PYTHON_BIN" -c '
import os
import signal
import subprocess
import sys
import time

query_timeout = float(sys.argv[1])
deadline_us = int(sys.argv[2])
if deadline_us and deadline_us <= time.time_ns() // 1000:
    sys.exit(124)
process = subprocess.Popen(sys.argv[3:], start_new_session=True)
if deadline_us:
    remaining_us = deadline_us - time.time_ns() // 1000
    if remaining_us <= 0:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        process.wait()
        sys.exit(124)
    query_timeout = min(query_timeout, remaining_us / 1000000)
try:
    status = process.wait(timeout=query_timeout)
except subprocess.TimeoutExpired:
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    process.wait()
    sys.exit(124)
sys.exit(status if status >= 0 else 128 - status)
' "$LPSTAT_TIMEOUT_SECONDS" "$QUEUE_READBACK_DEADLINE_US" "$LPSTAT_BIN" "$@"
}

root_cmd() {
  if [[ "${EUID}" -eq 0 || -n "$ROOT" ]]; then
    "$@"
  else
    "$SUDO_BIN" "$@"
  fi
}

root_path_exists() {
  local result
  result="$(root_cmd sh -c 'if test -e "$1"; then printf yes; else printf no; fi' sh "$1")" || return 2
  [[ "$result" == yes ]]
}

gen_udev_rule() {
  cat <<EOF
# Stop the distribution's later printer auto-configuration rule for this Canon,
# keep USB permissions/power stable, and route $PRINTER_NAME to USB (primary) or Wi-Fi IPPS (fallback).
ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="$USB_VENDOR_ID", ATTR{idProduct}=="$USB_PRODUCT_ID", MODE="0666", ATTR{power/control}="on", RUN+="/usr/bin/systemctl --no-block start $ROUTE_SERVICE_NAME", OPTIONS+="last_rule"
ACTION=="remove", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ENV{PRODUCT}=="$USB_PRODUCT_HEX/*", RUN+="/usr/bin/systemctl --no-block start $ROUTE_SERVICE_NAME"
EOF
}

gen_mdns_nft_rules() {
  cat <<EOF
# Managed by setup-canon-g3010-printer.sh.
# Drop mDNS (UDP 5353, IPv4+IPv6) from the Canon $PRINTER_NAME MAC on this host only
# so Bonjour does not duplicate $PRINTER_NAME in local print dialogs while phones keep AirPrint/Mopria.
table inet canon_g3010_mdns_filter
delete table inet canon_g3010_mdns_filter

table inet canon_g3010_mdns_filter {
  chain input {
    type filter hook input priority -10; policy accept;
    ether saddr $PRINTER_MAC udp dport 5353 drop
  }
}
EOF
}

gen_mdns_service() {
  cat <<EOF
[Unit]
Description=Hide duplicate Canon $PRINTER_NAME Bonjour/mDNS discovery on this host
Before=avahi-daemon.service
After=local-fs.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/nft -f /etc/lubuntu-optimize/canon-g3010-mdns-filter.nft
ExecStop=-/usr/sbin/nft delete table inet canon_g3010_mdns_filter

[Install]
WantedBy=multi-user.target
EOF
}

gen_usb_app_ppd() {
  "$PYTHON_BIN" - "$USB_PPD_FILE" <<'PY'
import re
import sys

with open(sys.argv[1], "r", encoding="latin-1") as f:
    txt = f.read()

txt = txt.replace("*HWMargins: 0 0 0 0", "*HWMargins: 9.64 14.38 9.36 8.50")
txt = txt.replace('*NickName: "Canon G3010 series Ver.5.60"', '*NickName: "Canon G3010 series Borderless Ver.5.60"')
txt = txt.replace("rastertocanonij", "rastertocanonij-borderless")
txt = txt.replace("(borderless)", " (Borderless)")

dims = {m[0]: (m[1], m[2]) for m in re.findall(r'^\*PaperDimension\s+(\S+):\s+"(\d+)\s+(\d+)"', txt, re.M)}
def fix_bl(m):
    name = m.group(1)
    if name in dims:
        w, h = dims[name]
        return f'*ImageableArea {name}: "0 0 {w} {h}"'
    return m.group(0)

txt = re.sub(r'^\*ImageableArea\s+(\S+\.bl):\s+"[^"]+"', fix_bl, txt, flags=re.M)
txt = re.sub(r"^\*UIConstraints:\s+\*MediaType plain \*PageSize \S+\.bl\n", "", txt, flags=re.M)

quality_block = """*OpenUI *cupsPrintQuality/Print Quality: PickOne
*DefaultcupsPrintQuality: Normal
*cupsPrintQuality Draft/Draft: "<</HWResolution[300 300]>>setpagedevice"
*cupsPrintQuality Normal/Normal: "<</HWResolution[600 600]>>setpagedevice"
*cupsPrintQuality High/High: "<</HWResolution[600 600]>>setpagedevice"
*CloseUI: *cupsPrintQuality

*CloseGroup: *CNGeneral"""
if "*OpenUI *cupsPrintQuality" not in txt:
    txt = txt.replace("*CloseGroup: *CNGeneral", quality_block, 1)

sys.stdout.buffer.write(txt.encode("latin-1"))
PY
}

gen_usb_app_filter() {
  cat <<'EOF'
#!/usr/bin/env bash
# Managed by setup-canon-g3010-printer.sh.
# Maps zero-margin IPP borderless jobs to Canon's *.bl page size keywords
# and promotes plain-paper High quality jobs to MediaType=matte (borderless)
# or MediaType=highres (bordered) so Canon's rastertocanonij performs genuine
# high-quality printing over USB.
set -euo pipefail

job_id="$1"
user="$2"
title="$3"
copies="$4"
opts="$5"
shift 5

is_borderless=0
if [[ "$opts" == *"media-bottom-margin=0"* && "$opts" == *"media-top-margin=0"* && "$opts" == *"media-left-margin=0"* && "$opts" == *"media-right-margin=0"* ]]; then
  is_borderless=1
  bl_size=""
  case "$opts" in
    *iso_a4_210x297mm*) bl_size="A4.bl" ;;
    *na_letter_8.5x11in*) bl_size="Letter.bl" ;;
    *na_index-4x6_4x6in*) bl_size="4x6.bl" ;;
    *na_5x7_5x7in*) bl_size="5x7.bl" ;;
    *na_govt-letter_8x10in*) bl_size="8x10.bl" ;;
    *jpn_hagaki_100x148mm*) bl_size="Postcard.bl" ;;
    *om_businesscard-bl_55.03x91.02mm*) bl_size="businesscard.bl" ;;
    *oe_square-127-bl_5x5in*) bl_size="square127.bl" ;;
    *oe_l-bl_3.5x5in*) bl_size="l.bl" ;;
  esac
  if [[ -n "$bl_size" ]]; then
    opts="$(sed -E 's/(^| )PageSize=[^ ]+//g' <<<"$opts") PageSize=$bl_size"
  fi
elif [[ " $opts " =~ \ PageSize=[^[:space:]]+\.bl\  ]]; then
  is_borderless=1
fi

if [[ " $opts " == *" cupsPrintQuality=High "* || " $opts " == *" print-quality=5 "* ]]; then
  high_media="highres"
  if [[ "$is_borderless" == 1 ]]; then
    high_media="matte"
  fi
  if [[ " $opts " == *" MediaType=plain "* ]]; then
    opts="$(sed -E "s/(^| )MediaType=plain( |\$)/\\1MediaType=${high_media}\\2/g" <<<"$opts")"
  elif [[ " $opts " != *" MediaType="* ]]; then
    opts="$opts MediaType=$high_media"
  fi
fi

export PPD="/usr/share/ppd/canong3010.ppd"
exec /usr/lib/cups/filter/rastertocanonij "$job_id" "$user" "$title" "$copies" "$opts" "$@"
EOF
}

gen_usb_app_service() {
  cat <<EOF
[Unit]
Description=Local IPP Everywhere bridge for Canon $PRINTER_NAME USB (legacy-printer-app)
After=local-fs.target

[Service]
Type=simple
Environment=SPOOL_DIR=/var/spool/canon-g3010-usb-app
Environment=STATE_DIR=/var/lib/canon-g3010-usb-app
Environment=STATE_FILE=/var/lib/canon-g3010-usb-app/state.conf
Environment=PPD_DIRS=/var/lib/canon-g3010-usb-app/ppd
Environment=FILTER_DIR=/var/lib/canon-g3010-usb-app/filter
Environment=BACKEND_DIR=/usr/lib/cups/backend
Environment=DBUS_SYSTEM_BUS_ADDRESS=unix:path=/nonexistent
ExecStartPre=/usr/bin/install -d -m 0755 /var/spool/canon-g3010-usb-app /var/lib/canon-g3010-usb-app /var/lib/canon-g3010-usb-app/ppd /var/lib/canon-g3010-usb-app/filter
ExecStart=/usr/sbin/legacy-printer-app server -o listen-hostname=127.0.0.1 -o server-port=$USB_APP_PORT -o server-options=no-tls,no-web-interface
ExecStop=/usr/sbin/legacy-printer-app -u $USB_APP_SYSTEM_URI shutdown
Restart=on-failure
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF
}

gen_nm_dispatcher() {
  cat <<EOF
#!/usr/bin/env bash
# Managed by setup-canon-g3010-printer.sh.
# Re-resolve Canon $PRINTER_NAME Wi-Fi IP by MAC when network comes up or DHCP changes.
case "\${2:-}" in
  up|dhcp4-change)
    /usr/bin/systemctl --no-block start $ROUTE_SERVICE_NAME
    ;;
esac
EOF
}

gen_route_service() {
  cat <<EOF
[Unit]
Description=Route Canon $PRINTER_NAME CUPS queue between USB (primary) and Wi-Fi IPPS (fallback)
After=cups.service avahi-daemon.service network-online.target
Wants=cups.service network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/canon-g3010-route

[Install]
WantedBy=multi-user.target
EOF
}

gen_route_helper() {
  cat <<EOF
#!/usr/bin/env bash
# Managed by setup-canon-g3010-printer.sh.
# Routes the Canon $PRINTER_NAME CUPS queue to driverless IPP Everywhere over USB
# (via legacy-printer-app on localhost:$USB_APP_PORT) when connected, or Wi-Fi IPPS
# (auto-discovering the printer IP by MAC $PRINTER_MAC) otherwise.
set -euo pipefail

export PATH="/usr/sbin:/usr/bin:/sbin:/bin"

readonly PRINTER_NAME="$PRINTER_NAME"
readonly WIFI_URI_EXPLICIT="$PRINTER_URI_EXPLICIT"
readonly DEFAULT_WIFI_URI="$PRINTER_URI"
readonly DEFAULT_WIFI_IP="$DEFAULT_WIFI_IP"
readonly PRINTER_MAC="\${CANON_ROUTE_PRINTER_MAC:-$PRINTER_MAC}"
readonly USB_VENDOR_ID="$USB_VENDOR_ID"
readonly USB_PRODUCT_ID="$USB_PRODUCT_ID"
readonly USB_APP_QUEUE_NAME="$USB_APP_QUEUE_NAME"
readonly USB_APP_DRIVER="$USB_APP_DRIVER"
readonly USB_APP_SYSTEM_URI="$USB_APP_SYSTEM_URI"
readonly USB_IPP_URI="$USB_IPP_URI"
readonly USB_APP_SERVICE_NAME="$USB_APP_SERVICE_NAME"
readonly USB_SYSFS_DIR="\${CANON_ROUTE_USB_SYSFS_DIR:-/sys/bus/usb/devices}"
readonly USB_PPD_FILE="\${CANON_ROUTE_USB_PPD_FILE:-/usr/share/ppd/canong3010.ppd}"
readonly CNIJBE2_BIN="\${CANON_ROUTE_CNIJBE2_BIN:-/usr/lib/cups/backend/cnijbe2}"
readonly LPA_BIN="\${CANON_ROUTE_LPA_BIN:-/usr/sbin/legacy-printer-app}"
readonly IP_BIN="\${CANON_ROUTE_IP_BIN:-/usr/sbin/ip}"
readonly ARP_SCAN_BIN="\${CANON_ROUTE_ARP_SCAN_BIN:-/usr/sbin/arp-scan}"
readonly SKIP_TCP_PROBE="\${CANON_ROUTE_SKIP_TCP_PROBE:-0}"
readonly STATE_DIR="\${CANON_ROUTE_STATE_DIR:-/var/lib/lubuntu-optimize}"
readonly CUPS_PPD_FILE="\${CANON_ROUTE_CUPS_PPD_FILE:-/etc/cups/ppd/\${PRINTER_NAME}.ppd}"
readonly MANAGED_PPD_FILE="\$STATE_DIR/\${PRINTER_NAME}.managed.ppd"
readonly WIFI_PPD_CACHE_FILE="\$STATE_DIR/\${PRINTER_NAME}.wifi.ppd"
readonly WIFI_IP_CACHE_FILE="\$STATE_DIR/canon-g3010-wifi.ip"
readonly LOCK_DIR="\${CANON_ROUTE_LOCK_DIR:-/run/lock}"
readonly LOCK_FILE="\$LOCK_DIR/canon-g3010-route.lock"
readonly PENDING_FILE="\$LOCK_DIR/canon-g3010-route.pending"
readonly LPADMIN_BIN="\${CANON_ROUTE_LPADMIN_BIN:-lpadmin}"
readonly LPSTAT_BIN="\${CANON_ROUTE_LPSTAT_BIN:-lpstat}"
readonly CUPSENABLE_BIN="\${CANON_ROUTE_CUPSENABLE_BIN:-cupsenable}"
readonly CUPSACCEPT_BIN="\${CANON_ROUTE_CUPSACCEPT_BIN:-cupsaccept}"
readonly SYSTEMCTL_BIN="\${CANON_ROUTE_SYSTEMCTL_BIN:-systemctl}"
readonly SETTLE_SECONDS="\${CANON_ROUTE_SETTLE_SECONDS:-2}"
readonly JOB_WAIT_MAX_SECONDS="\${CANON_ROUTE_JOB_WAIT_MAX_SECONDS:-300}"

NO_SETTLE=0
case "\${1:-}" in
  "") ;;
  --no-settle) NO_SETTLE=1 ;;
  *) printf 'Usage: %s [--no-settle]\n' "\${0##*/}" >&2; exit 2 ;;
esac

detect_usb_uri() {
  local dev vid pid serial uri=""
  for dev in "\$USB_SYSFS_DIR"/*; do
    [[ -r "\$dev/idVendor" && -r "\$dev/idProduct" ]] || continue
    vid="\$(cat "\$dev/idVendor" 2>/dev/null || true)"
    pid="\$(cat "\$dev/idProduct" 2>/dev/null || true)"
    if [[ "\$vid" == "\$USB_VENDOR_ID" && "\$pid" == "\$USB_PRODUCT_ID" ]]; then
      if [[ -r "\$dev/serial" ]]; then
        serial="\$(tr -d '[:space:]' <"\$dev/serial" 2>/dev/null || true)"
        [[ -n "\$serial" ]] && uri="cnijbe2://Canon/?port=usb&serial=\$serial"
      fi
      if [[ -z "\$uri" && -x "\$CNIJBE2_BIN" ]]; then
        uri="\$(timeout 3 "\$CNIJBE2_BIN" 2>/dev/null | awk '\$2 ~ /^cnijbe2:\/\/Canon\/\?port=usb/ { print \$2; exit }')"
      fi
      if [[ -n "\$uri" ]]; then
        printf '%s\n' "\$uri"
        return 0
      fi
    fi
  done
  return 1
}

ipp_port_reachable() {
  local ip="\$1"
  [[ "\$SKIP_TCP_PROBE" == 1 ]] && return 0
  timeout 2 bash -c 'exec 3<>"/dev/tcp/\$1/631"' _ "\$ip" 2>/dev/null
}

lookup_ip_from_neigh() {
  local mac_lower="\${PRINTER_MAC,,}"
  [[ -x "\$IP_BIN" ]] || return 1
  "\$IP_BIN" -4 neigh show 2>/dev/null | awk -v mac="\$mac_lower" '
    {
      if (\$NF == "FAILED") next
      for (i = 1; i < NF; i++) {
        if (\$i == "lladdr" && tolower(\$(i + 1)) == mac) {
          print \$1
          exit
        }
      }
    }
  '
}

lookup_ip_from_arpscan() {
  local mac_lower="\${PRINTER_MAC,,}" iface=""
  [[ -x "\$ARP_SCAN_BIN" && -x "\$IP_BIN" ]] || return 1
  iface="\$("\$IP_BIN" -4 route show default 2>/dev/null | awk 'NR == 1 { for (i = 1; i < NF; i++) if (\$i == "dev") { print \$(i + 1); exit } }')"
  [[ -n "\$iface" ]] || return 1
  timeout 8 "\$ARP_SCAN_BIN" --interface="\$iface" --localnet --quiet --plain --retry=1 --timeout=300 2>/dev/null | awk -v mac="\$mac_lower" '
    tolower(\$2) == mac { print \$1; exit }
  '
}

save_wifi_ip_cache() {
  local ip="\$1" tmp
  mkdir -p "\$STATE_DIR"
  tmp="\$(mktemp "\$STATE_DIR/.canon-g3010-wifi.ip.XXXXXX")"
  printf '%s\n' "\$ip" >"\$tmp"
  chmod 0644 "\$tmp"
  mv -f "\$tmp" "\$WIFI_IP_CACHE_FILE"
}

resolve_wifi_uri() {
  local ip="" cached_ip=""
  if [[ "\$WIFI_URI_EXPLICIT" == 1 ]]; then
    printf '%s\n' "\$DEFAULT_WIFI_URI"
    return 0
  fi

  ip="\$(lookup_ip_from_neigh || true)"
  if [[ -n "\$ip" ]] && ipp_port_reachable "\$ip"; then
    save_wifi_ip_cache "\$ip"
    printf 'ipps://%s:631/ipp/print\n' "\$ip"
    return 0
  fi

  ip="\$(lookup_ip_from_arpscan || true)"
  if [[ -n "\$ip" ]]; then
    save_wifi_ip_cache "\$ip"
    printf 'ipps://%s:631/ipp/print\n' "\$ip"
    return 0
  fi

  if [[ -r "\$WIFI_IP_CACHE_FILE" ]]; then
    cached_ip="\$(tr -d '[:space:]' <"\$WIFI_IP_CACHE_FILE" 2>/dev/null || true)"
    if [[ "\$cached_ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}\$ ]]; then
      printf 'ipps://%s:631/ipp/print\n' "\$cached_ip"
      return 0
    fi
  fi

  printf 'ipps://%s:631/ipp/print\n' "\$DEFAULT_WIFI_IP"
}

current_queue_uri() {
  LC_ALL=C "\$LPSTAT_BIN" -v "\$PRINTER_NAME" 2>/dev/null | awk -F': ' 'NF > 1 { print \$NF; exit }'
}

wait_until_idle() {
  local waited=0 active
  while ((waited < JOB_WAIT_MAX_SECONDS)); do
    active="\$(LC_ALL=C "\$LPSTAT_BIN" -o "\$PRINTER_NAME" 2>/dev/null || true)"
    [[ -z "\$active" ]] && return 0
    sleep 2
    waited=\$((waited + 2))
  done
  return 1
}

sync_managed_ppd() {
  if [[ -r "\$CUPS_PPD_FILE" ]]; then
    install -D -m 0600 "\$CUPS_PPD_FILE" "\$MANAGED_PPD_FILE"
  fi
}

cache_wifi_ppd() {
  if [[ -r "\$CUPS_PPD_FILE" ]]; then
    install -D -m 0600 "\$CUPS_PPD_FILE" "\$WIFI_PPD_CACHE_FILE"
  fi
}

wait_for_usb_app() {
  local attempt
  for attempt in \$(seq 1 50); do
    if "\$LPA_BIN" -u "\$USB_APP_SYSTEM_URI" status >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.2
  done
  return 1
}

ensure_usb_app_ready() {
  local usb_device_uri="\$1" printers_out state_file="/var/lib/canon-g3010-usb-app/state.conf"
  "\$SYSTEMCTL_BIN" start "\$USB_APP_SERVICE_NAME"
  wait_for_usb_app || return 1
  printers_out="\$("\$LPA_BIN" -u "\$USB_APP_SYSTEM_URI" printers 2>/dev/null || true)"
  if grep -Fqx -- "\$USB_APP_QUEUE_NAME" <<<"\$printers_out"; then
    if [[ -r "\$state_file" ]] && grep -Fq "driver=\"\$USB_APP_DRIVER\"" "\$state_file" && grep -Fq "uri=\"cups:\$usb_device_uri\"" "\$state_file" && grep -Fq "print-color-mode-default color" "\$state_file" && grep -Fq "print-quality-default normal" "\$state_file"; then
      return 0
    fi
    "\$LPA_BIN" -u "\$USB_IPP_URI" modify -m "\$USB_APP_DRIVER" -v "cups:\$usb_device_uri" -o print-color-mode=color -o print-quality=normal >/dev/null || {
      "\$LPA_BIN" -u "\$USB_IPP_URI" delete >/dev/null || true
      "\$LPA_BIN" -u "\$USB_APP_SYSTEM_URI" add -d "\$USB_APP_QUEUE_NAME" -m "\$USB_APP_DRIVER" -v "cups:\$usb_device_uri" -o print-color-mode=color -o print-quality=normal >/dev/null
    }
  else
    "\$LPA_BIN" -u "\$USB_APP_SYSTEM_URI" add -d "\$USB_APP_QUEUE_NAME" -m "\$USB_APP_DRIVER" -v "cups:\$usb_device_uri" -o print-color-mode=color -o print-quality=normal >/dev/null
  fi
}

apply_route() {
  local current_uri usb_uri wifi_uri

  LC_ALL=C "\$LPSTAT_BIN" -p "\$PRINTER_NAME" >/dev/null 2>&1 || return 0
  current_uri="\$(current_queue_uri || true)"

  if [[ "\$current_uri" == ipps://*:631/ipp/print && ! -r "\$WIFI_PPD_CACHE_FILE" ]]; then
    cache_wifi_ppd
  fi

  if [[ -x "\$LPA_BIN" && -r "\$USB_PPD_FILE" && -x "\$CNIJBE2_BIN" ]] && usb_uri="\$(detect_usb_uri)"; then
    ensure_usb_app_ready "\$usb_uri" || return 1
    if [[ "\$current_uri" == "\$USB_IPP_URI" ]]; then
      return 0
    fi
    wait_until_idle || return 0
    "\$LPADMIN_BIN" -p "\$PRINTER_NAME" -v "\$USB_IPP_URI" -m everywhere
    "\$CUPSENABLE_BIN" "\$PRINTER_NAME" || true
    "\$CUPSACCEPT_BIN" "\$PRINTER_NAME" || true
    sync_managed_ppd
  else
    wifi_uri="\$(resolve_wifi_uri)"
    if [[ "\$current_uri" != "\$wifi_uri" ]]; then
      wait_until_idle || return 0
      if "\$LPADMIN_BIN" -p "\$PRINTER_NAME" -v "\$wifi_uri" -m everywhere 2>/dev/null; then
        cache_wifi_ppd
      elif [[ -r "\$WIFI_PPD_CACHE_FILE" ]]; then
        "\$LPADMIN_BIN" -p "\$PRINTER_NAME" -v "\$wifi_uri" -P "\$WIFI_PPD_CACHE_FILE"
      else
        "\$LPADMIN_BIN" -p "\$PRINTER_NAME" -v "\$wifi_uri" -m everywhere
        cache_wifi_ppd
      fi
      "\$CUPSENABLE_BIN" "\$PRINTER_NAME" || true
      "\$CUPSACCEPT_BIN" "\$PRINTER_NAME" || true
      sync_managed_ppd
    fi
    "\$SYSTEMCTL_BIN" stop "\$USB_APP_SERVICE_NAME" 2>/dev/null || true
  fi
}

mkdir -p "\$LOCK_DIR"
exec 9>"\$LOCK_FILE"
if ! flock -n 9; then
  : >"\$PENDING_FILE"
  exit 0
fi

while :; do
  rm -f "\$PENDING_FILE"
  if [[ "\$NO_SETTLE" -eq 0 && "\$SETTLE_SECONDS" -gt 0 ]]; then
    sleep "\$SETTLE_SECONDS"
  fi
  NO_SETTLE=0
  apply_route
  [[ -e "\$PENDING_FILE" ]] || break
done
EOF
}

state_value() {
  local key="$1"
  local fallback="${2:-}"

  [[ -e "$STATE_FILE" ]] || {
    printf '%s\n' "$fallback"
    return
  }

  root_cmd awk -F= -v key="$key" -v fallback="$fallback" '$1 == key { print substr($0, length(key) + 2); found=1; exit } END { if (!found) print fallback }' "$STATE_FILE"
}

state_update() {
  local key="$1"
  local value="$2"
  local tmp

  [[ -e "$STATE_FILE" ]] || die "estado de restauração ausente"
  tmp="$(mktemp)"
  root_cmd awk -F= -v key="$key" -v value="$value" '
    $1 == key { print key "=" value; found=1; next }
    { print }
    END { if (!found) print key "=" value }
  ' "$STATE_FILE" >"$tmp"
  root_cmd install -m 0600 "$tmp" "$STATE_FILE"
  rm -f "$tmp"
}

queue_ppd_file() {
  printf '%s/etc/cups/ppd/%s.ppd\n' "$ROOT" "$1"
}

state_ppd_file() {
  printf '%s/%s.ppd\n' "$STATE_DIR" "$1"
}

queue_exists() {
  local output reported
  output="$(run_lpstat -p "$1" 2>/dev/null)" || return 1
  reported="$(awk 'NR == 1 && $1 == "printer" { print $2; exit }' <<<"$output")"
  [[ "$reported" == "$1" ]]
}

queue_uri() {
  run_lpstat -v "$1" 2>/dev/null | awk -F': ' 'NF > 1 { print $NF; exit }'
}

default_printer() {
  run_lpstat -d 2>/dev/null | awk 'NF { print $NF; exit }'
}

queue_is_enabled() {
  local output
  output="$(run_lpstat -p "$1" 2>/dev/null)" || return 1
  ! grep -Eiq 'disabled|desabilitada' <<<"$output"
}

queue_accepts_jobs() {
  local output
  output="$(run_lpstat -a "$1" 2>/dev/null)" || return 1
  ! grep -Eiq 'not accepting|não.*aceit' <<<"$output"
}

detect_usb_uri() {
  local dev vid pid serial uri=""
  for dev in "$USB_SYSFS_DIR"/*; do
    [[ -r "$dev/idVendor" && -r "$dev/idProduct" ]] || continue
    vid="$(cat "$dev/idVendor" 2>/dev/null || true)"
    pid="$(cat "$dev/idProduct" 2>/dev/null || true)"
    if [[ "$vid" == "$USB_VENDOR_ID" && "$pid" == "$USB_PRODUCT_ID" ]]; then
      if [[ -r "$dev/serial" ]]; then
        serial="$(tr -d '[:space:]' <"$dev/serial" 2>/dev/null || true)"
        [[ -n "$serial" ]] && uri="cnijbe2://Canon/?port=usb&serial=$serial"
      fi
      if [[ -z "$uri" && -x "$CNIJBE2_BIN" ]]; then
        uri="$(timeout 3 "$CNIJBE2_BIN" 2>/dev/null | awk '$2 ~ /^cnijbe2:\/\/Canon\/\?port=usb/ { print $2; exit }')"
      fi
      if [[ -n "$uri" ]]; then
        printf '%s\n' "$uri"
        return 0
      fi
    fi
  done
  return 1
}

resolve_wifi_uri() {
  local mac_lower="${PRINTER_MAC,,}" ip="" cached_ip=""
  if [[ "$PRINTER_URI_EXPLICIT" == 1 ]]; then
    printf '%s\n' "$PRINTER_URI"
    return 0
  fi

  if [[ -x "$IP_BIN" ]]; then
    ip="$("$IP_BIN" -4 neigh show 2>/dev/null | awk -v mac="$mac_lower" '
      {
        if ($NF == "FAILED") next
        for (i = 1; i < NF; i++) {
          if ($i == "lladdr" && tolower($(i + 1)) == mac) {
            print $1
            exit
          }
        }
      }
    ')"
  fi
  if [[ -n "$ip" ]]; then
    printf 'ipps://%s:631/ipp/print\n' "$ip"
    return 0
  fi

  if [[ -r "$WIFI_IP_CACHE_FILE" ]]; then
    cached_ip="$(tr -d '[:space:]' <"$WIFI_IP_CACHE_FILE" 2>/dev/null || true)"
    if [[ "$cached_ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
      printf 'ipps://%s:631/ipp/print\n' "$cached_ip"
      return 0
    fi
  fi

  printf '%s\n' "$PRINTER_URI"
}

can_use_usb_route() {
  [[ -x "$LPA_BIN" && -r "$USB_PPD_FILE" && -x "$CNIJBE2_BIN" ]]
}

refresh_desired_route() {
  local usb_uri
  if can_use_usb_route && usb_uri="$(detect_usb_uri)"; then
    DESIRED_ROUTE_MODE="usb"
    DESIRED_ROUTE_URI="$USB_IPP_URI"
    DESIRED_USB_DEVICE_URI="$usb_uri"
  else
    DESIRED_ROUTE_MODE="wifi"
    DESIRED_ROUTE_URI="$(resolve_wifi_uri)"
    DESIRED_USB_DEVICE_URI=""
  fi
}

is_managed_queue_uri() {
  local uri="$1"
  [[ "$uri" == "$PRINTER_URI" || "$uri" == "$USB_IPP_URI" || "$uri" == "ipps://814EF4000000.local:631/ipp/print" || "$uri" == cnijbe2://Canon/\?port=usb* || "$uri" =~ ^ipps://([0-9]{1,3}\.){3}[0-9]{1,3}:631/ipp/print$ ]]
}

queue_matches() {
  local current_uri

  refresh_desired_route
  queue_exists "$PRINTER_NAME" || return 1
  current_uri="$(queue_uri "$PRINTER_NAME")" || return 1
  QUEUE_LAST_URI="$current_uri"
  [[ "$current_uri" == "$DESIRED_ROUTE_URI" ]]
}

wait_for_queue_match() {
  local attempt now_us remaining_us sleep_us

  QUEUE_LAST_URI=""
  QUEUE_READBACK_DEADLINE_US=$(( $(epoch_microseconds) + QUEUE_READBACK_TIMEOUT_SECONDS * 1000000 ))
  for ((attempt = 0; attempt < QUEUE_READBACK_TIMEOUT_SECONDS; attempt++)); do
    now_us="$(epoch_microseconds)"
    remaining_us=$((QUEUE_READBACK_DEADLINE_US - now_us))
    ((remaining_us > 0)) || break

    if queue_matches; then
      now_us="$(epoch_microseconds)"
      if ((now_us < QUEUE_READBACK_DEADLINE_US)); then
        QUEUE_READBACK_DEADLINE_US=0
        return 0
      fi
      break
    fi

    now_us="$(epoch_microseconds)"
    remaining_us=$((QUEUE_READBACK_DEADLINE_US - now_us))
    ((remaining_us > 0)) || break
    if ((remaining_us > 1000000)); then
      sleep_us=1000000
    else
      sleep_us="$remaining_us"
    fi
    sleep "$(format_seconds "$sleep_us")"
  done
  QUEUE_READBACK_DEADLINE_US=0
  return 1
}

recover_unrecorded_queue_change() {
  local current_uri original_present original_uri

  [[ -e "$STATE_FILE" ]] || return 0
  [[ "$(state_value QUEUE_CHANGED 0)" == 1 ]] && return 0
  current_uri="$(queue_uri "$PRINTER_NAME" || true)"
  is_managed_queue_uri "$current_uri" || return 0

  original_present="$(state_value QUEUE_WAS_PRESENT 0)"
  original_uri="$(state_value QUEUE_URI)"
  if [[ "$original_present" == 1 && "$original_uri" == "$current_uri" ]]; then
    return 0
  fi

  capture_managed_queue_ppd
  state_update QUEUE_CHANGED 1
  applied "alteração anterior da fila registrada para permitir rollback"
}

cups_browsed_disabled() {
  ! "$SYSTEMCTL_BIN" is-enabled --quiet "$CUPS_BROWSED_SERVICE" 2>/dev/null &&
    ! "$SYSTEMCTL_BIN" is-active --quiet "$CUPS_BROWSED_SERVICE" 2>/dev/null
}

udev_rule_matches() {
  [[ -f "$UDEV_RULE_FILE" ]] && gen_udev_rule | cmp -s - "$UDEV_RULE_FILE"
}

route_helper_matches() {
  [[ -f "$ROUTE_HELPER_FILE" && -x "$ROUTE_HELPER_FILE" ]] && gen_route_helper | cmp -s - "$ROUTE_HELPER_FILE"
}

route_service_matches() {
  [[ -f "$ROUTE_SERVICE_FILE" ]] && gen_route_service | cmp -s - "$ROUTE_SERVICE_FILE"
}

usb_app_service_matches() {
  [[ -f "$USB_APP_SERVICE_FILE" ]] && gen_usb_app_service | cmp -s - "$USB_APP_SERVICE_FILE"
}

usb_app_service_active() {
  [[ -n "$ROOT" ]] && return 0
  "$SYSTEMCTL_BIN" is-active --quiet "$USB_APP_SERVICE_NAME" 2>/dev/null
}

mdns_nft_matches() {
  [[ -f "$MDNS_NFT_FILE" ]] && gen_mdns_nft_rules | cmp -s - "$MDNS_NFT_FILE"
}

mdns_service_matches() {
  [[ -f "$MDNS_SERVICE_FILE" ]] && gen_mdns_service | cmp -s - "$MDNS_SERVICE_FILE"
}

mdns_service_enabled() {
  [[ -n "$ROOT" ]] && return 0
  "$SYSTEMCTL_BIN" is-enabled --quiet "$MDNS_SERVICE_NAME" 2>/dev/null
}

mdns_service_active() {
  [[ -n "$ROOT" ]] && return 0
  "$SYSTEMCTL_BIN" is-active --quiet "$MDNS_SERVICE_NAME" 2>/dev/null
}

ensure_mdns_filter() {
  local tmp changed=0
  if [[ "$MDNS_FILTER_ENABLE" != 1 ]]; then
    already "filtro mDNS local desabilitado por CANON_PRINTER_MDNS_FILTER_ENABLE=0"
    return 0
  fi

  if [[ -z "$ROOT" && ! -x "$NFT_BIN" ]]; then
    die "nft não encontrado em $NFT_BIN (necessário para o filtro mDNS local)"
  fi

  if mdns_nft_matches; then
    already "regras nftables mDNS Canon ($MDNS_NFT_FILE)"
  else
    write_state_snapshot
    tmp="$(mktemp)"
    gen_mdns_nft_rules >"$tmp"
    root_cmd install -D -m 0644 "$tmp" "$MDNS_NFT_FILE"
    rm -f "$tmp"
    mdns_nft_matches || die "as regras mDNS $MDNS_NFT_FILE não foram gravadas corretamente"
    state_update MDNS_FILTER_INSTALLED 1
    applied "regras nftables mDNS Canon ($PRINTER_MAC)"
    changed=1
  fi

  if mdns_service_matches; then
    already "serviço $MDNS_SERVICE_NAME"
  else
    write_state_snapshot
    tmp="$(mktemp)"
    gen_mdns_service >"$tmp"
    root_cmd install -D -m 0644 "$tmp" "$MDNS_SERVICE_FILE"
    rm -f "$tmp"
    mdns_service_matches || die "o serviço $MDNS_SERVICE_FILE não foi gravado corretamente"
    state_update MDNS_FILTER_INSTALLED 1
    if [[ -z "$ROOT" ]]; then
      root_cmd "$SYSTEMCTL_BIN" daemon-reload
    fi
    applied "serviço $MDNS_SERVICE_NAME"
    changed=1
  fi

  if [[ -z "$ROOT" ]]; then
    if mdns_service_enabled && mdns_service_active && [[ "$changed" == 0 ]]; then
      already "filtro mDNS local ativo ($MDNS_SERVICE_NAME)"
    else
      write_state_snapshot
      root_cmd "$SYSTEMCTL_BIN" enable "$MDNS_SERVICE_NAME"
      root_cmd "$SYSTEMCTL_BIN" restart "$MDNS_SERVICE_NAME"
      state_update MDNS_FILTER_INSTALLED 1
      if "$SYSTEMCTL_BIN" is-active --quiet avahi-daemon.service 2>/dev/null; then
        root_cmd "$SYSTEMCTL_BIN" restart avahi-daemon.service
      fi
      applied "filtro mDNS local ativo (Canon_G3010_series oculto neste host)"
    fi
  fi
}

remove_mdns_filter() {
  local need_daemon_reload=0 removed_any=0
  [[ "$(state_value MDNS_FILTER_INSTALLED 0)" == 1 || -e "$MDNS_NFT_FILE" || -e "$MDNS_SERVICE_FILE" ]] || return 0

  if [[ -z "$ROOT" ]]; then
    if "$SYSTEMCTL_BIN" is-active --quiet "$MDNS_SERVICE_NAME" 2>/dev/null || "$SYSTEMCTL_BIN" is-enabled --quiet "$MDNS_SERVICE_NAME" 2>/dev/null; then
      root_cmd "$SYSTEMCTL_BIN" disable --now "$MDNS_SERVICE_NAME" || true
      removed_any=1
    fi
  fi

  if [[ -e "$MDNS_SERVICE_FILE" ]]; then
    if mdns_service_matches; then
      root_cmd rm -f "$MDNS_SERVICE_FILE"
      need_daemon_reload=1
      removed_any=1
      removed "serviço $MDNS_SERVICE_NAME"
    else
      warn "$MDNS_SERVICE_FILE mudou após enable, mantido"
    fi
  fi

  if [[ "$need_daemon_reload" == 1 && -z "$ROOT" ]]; then
    root_cmd "$SYSTEMCTL_BIN" daemon-reload
  fi

  if [[ -e "$MDNS_NFT_FILE" ]]; then
    if mdns_nft_matches; then
      root_cmd rm -f "$MDNS_NFT_FILE"
      removed_any=1
      removed "regras nftables mDNS Canon ($MDNS_NFT_FILE)"
    else
      warn "$MDNS_NFT_FILE mudou após enable, mantido"
    fi
  fi

  if [[ "$removed_any" == 1 && -z "$ROOT" ]] && "$SYSTEMCTL_BIN" is-active --quiet avahi-daemon.service 2>/dev/null; then
    root_cmd "$SYSTEMCTL_BIN" restart avahi-daemon.service || true
  fi
}

wait_for_usb_app_ready() {
  local attempt
  for attempt in $(seq 1 50); do
    if "$LPA_BIN" -u "$USB_APP_SYSTEM_URI" status >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.2
  done
  return 1
}

usb_app_ppd_matches() {
  [[ -r "$USB_PPD_FILE" && -f "$USB_APP_PPD_FILE" ]] && gen_usb_app_ppd | cmp -s - "$USB_APP_PPD_FILE"
}

usb_app_filter_matches() {
  [[ -f "$USB_APP_FILTER_FILE" && -x "$USB_APP_FILTER_FILE" ]] && gen_usb_app_filter | cmp -s - "$USB_APP_FILTER_FILE"
}

ensure_usb_printer_app() {
  local tmp printers_out restart_needed=0

  if [[ ! -x "$LPA_BIN" ]]; then
    if [[ -n "$ROOT" ]]; then
      die "legacy-printer-app ausente em $LPA_BIN"
    fi
    require_command "$APT_GET_BIN"
    write_state_snapshot
    root_cmd "$APT_GET_BIN" install -y legacy-printer-app
    [[ -x "$LPA_BIN" ]] || die "falha ao instalar legacy-printer-app"
    applied "pacote legacy-printer-app instalado"
  else
    already "legacy-printer-app instalado ($LPA_BIN)"
  fi

  if [[ -z "$ROOT" ]] && { "$SYSTEMCTL_BIN" is-enabled --quiet "$LPA_DISTRO_SERVICE" 2>/dev/null || "$SYSTEMCTL_BIN" is-active --quiet "$LPA_DISTRO_SERVICE" 2>/dev/null; }; then
    write_state_snapshot
    root_cmd "$SYSTEMCTL_BIN" disable --now "$LPA_DISTRO_SERVICE"
    applied "serviço padrão $LPA_DISTRO_SERVICE desabilitado (usando $USB_APP_SERVICE_NAME local)"
  fi

  if [[ -r "$USB_PPD_FILE" ]]; then
    if usb_app_ppd_matches; then
      already "PPD USB borderless ($USB_APP_PPD_FILE)"
    else
      write_state_snapshot
      tmp="$(mktemp)"
      gen_usb_app_ppd >"$tmp"
      root_cmd install -D -m 0644 "$tmp" "$USB_APP_PPD_FILE"
      rm -f "$tmp"
      usb_app_ppd_matches || die "o PPD $USB_APP_PPD_FILE não foi gravado corretamente"
      state_update ROUTE_INSTALLED 1
      applied "PPD USB borderless ($USB_APP_PPD_FILE)"
      restart_needed=1
    fi
  fi

  if usb_app_filter_matches; then
    already "filtro USB borderless ($USB_APP_FILTER_FILE)"
  else
    write_state_snapshot
    tmp="$(mktemp)"
    gen_usb_app_filter >"$tmp"
    root_cmd install -D -m 0755 "$tmp" "$USB_APP_FILTER_FILE"
    rm -f "$tmp"
    if [[ -x /usr/lib/cups/filter/cmdtocanonij3 ]]; then
      root_cmd ln -sf /usr/lib/cups/filter/cmdtocanonij3 "$USB_APP_FILTER_DIR/cmdtocanonij3"
    fi
    usb_app_filter_matches || die "o filtro $USB_APP_FILTER_FILE não foi gravado corretamente"
    state_update ROUTE_INSTALLED 1
    applied "filtro USB borderless ($USB_APP_FILTER_FILE)"
    restart_needed=1
  fi

  if usb_app_service_matches; then
    already "serviço $USB_APP_SERVICE_NAME"
  else
    write_state_snapshot
    tmp="$(mktemp)"
    gen_usb_app_service >"$tmp"
    root_cmd install -D -m 0644 "$tmp" "$USB_APP_SERVICE_FILE"
    rm -f "$tmp"
    usb_app_service_matches || die "o serviço $USB_APP_SERVICE_FILE não foi gravado corretamente"
    state_update ROUTE_INSTALLED 1
    if [[ -z "$ROOT" ]]; then
      root_cmd "$SYSTEMCTL_BIN" daemon-reload
    fi
    applied "serviço $USB_APP_SERVICE_NAME (IPP Everywhere USB em 127.0.0.1:$USB_APP_PORT)"
    restart_needed=1
  fi

  refresh_desired_route
  if [[ "$DESIRED_ROUTE_MODE" == usb ]]; then
    if [[ -z "$ROOT" ]]; then
      if [[ -r "$USB_APP_STATE_DIR/state.conf" ]] && ! grep -Fq "driver=\"$USB_APP_DRIVER\"" "$USB_APP_STATE_DIR/state.conf"; then
        root_cmd "$SYSTEMCTL_BIN" stop "$USB_APP_SERVICE_NAME" 2>/dev/null || true
        root_cmd rm -f "$USB_APP_STATE_DIR/state.conf"
        restart_needed=1
      fi
      if [[ "$restart_needed" == 1 ]]; then
        root_cmd "$SYSTEMCTL_BIN" restart "$USB_APP_SERVICE_NAME"
        USB_APP_REFRESHED=1
      elif ! usb_app_service_active; then
        root_cmd "$SYSTEMCTL_BIN" start "$USB_APP_SERVICE_NAME"
      fi
      wait_for_usb_app_ready || die "serviço $USB_APP_SERVICE_NAME não respondeu em $USB_APP_SYSTEM_URI"
    fi
    printers_out="$("$LPA_BIN" -u "$USB_APP_SYSTEM_URI" printers 2>/dev/null || true)"
    if grep -Fqx -- "$USB_APP_QUEUE_NAME" <<<"$printers_out"; then
      if [[ -r "$USB_APP_STATE_DIR/state.conf" ]] && grep -Fq "driver=\"$USB_APP_DRIVER\"" "$USB_APP_STATE_DIR/state.conf" && grep -Fq "uri=\"cups:$DESIRED_USB_DEVICE_URI\"" "$USB_APP_STATE_DIR/state.conf" && grep -Fq "print-color-mode-default color" "$USB_APP_STATE_DIR/state.conf" && grep -Fq "print-quality-default normal" "$USB_APP_STATE_DIR/state.conf"; then
        already "fila USB IPP $USB_APP_QUEUE_NAME em $USB_APP_SERVICE_NAME"
      else
        root_cmd "$LPA_BIN" -u "$USB_IPP_URI" modify -m "$USB_APP_DRIVER" -v "cups:$DESIRED_USB_DEVICE_URI" -o print-color-mode=color -o print-quality=normal >/dev/null || {
          root_cmd "$LPA_BIN" -u "$USB_IPP_URI" delete >/dev/null || true
          root_cmd "$LPA_BIN" -u "$USB_APP_SYSTEM_URI" add -d "$USB_APP_QUEUE_NAME" -m "$USB_APP_DRIVER" -v "cups:$DESIRED_USB_DEVICE_URI" -o print-color-mode=color -o print-quality=normal >/dev/null
        }
        USB_APP_REFRESHED=1
        applied "fila USB IPP $USB_APP_QUEUE_NAME atualizada em $USB_APP_SERVICE_NAME"
      fi
    else
      root_cmd "$LPA_BIN" -u "$USB_APP_SYSTEM_URI" add -d "$USB_APP_QUEUE_NAME" -m "$USB_APP_DRIVER" -v "cups:$DESIRED_USB_DEVICE_URI" -o print-color-mode=color -o print-quality=normal >/dev/null
      USB_APP_REFRESHED=1
      applied "fila USB IPP $USB_APP_QUEUE_NAME em $USB_APP_SERVICE_NAME"
    fi
  elif [[ -z "$ROOT" ]] && usb_app_service_active; then
    root_cmd "$SYSTEMCTL_BIN" stop "$USB_APP_SERVICE_NAME" || true
  fi
}

route_service_enabled() {
  [[ -n "$ROOT" ]] && return 0
  "$SYSTEMCTL_BIN" is-enabled --quiet "$ROUTE_SERVICE_NAME" 2>/dev/null
}

backup_ppd_as() {
  local source_queue="$1"
  local backup_name="$2"
  local source_path
  source_path="$(queue_ppd_file "$source_queue")"

  root_cmd test -r "$source_path" || return 0
  root_cmd install -D -m 0600 "$source_path" "$(state_ppd_file "$backup_name")"
}

backup_ppd() {
  backup_ppd_as "$1" "$1"
}

capture_managed_queue_ppd() {
  local current_ppd managed_ppd
  current_ppd="$(queue_ppd_file "$PRINTER_NAME")"
  managed_ppd="$(state_ppd_file "${PRINTER_NAME}.managed")"

  if root_cmd test -r "$current_ppd"; then
    root_cmd install -D -m 0600 "$current_ppd" "$managed_ppd"
    state_update QUEUE_MANAGED_PPD_PRESENT 1
  else
    root_cmd rm -f "$managed_ppd"
    state_update QUEUE_MANAGED_PPD_PRESENT 0
  fi
}

backup_udev_rule() {
  root_cmd test -r "$UDEV_RULE_FILE" || return 0
  root_cmd install -D -m 0600 "$UDEV_RULE_FILE" "$STATE_RULE_FILE"
}

snapshot_queue() {
  local queue="$1"
  local prefix="$2"
  local present=0 enabled=0 accepting=0 uri

  if queue_exists "$queue"; then
    present=1
    uri="$(queue_uri "$queue" || true)"
    queue_is_enabled "$queue" && enabled=1
    queue_accepts_jobs "$queue" && accepting=1
    backup_ppd "$queue"
  else
    uri=""
  fi

  printf '%s_WAS_PRESENT=%s\n' "$prefix" "$present"
  printf '%s_URI=%s\n' "$prefix" "$uri"
  printf '%s_WAS_ENABLED=%s\n' "$prefix" "$enabled"
  printf '%s_WAS_ACCEPTING=%s\n' "$prefix" "$accepting"
}

snapshot_queue_into_state() {
  local queue="$1"
  local prefix="$2"
  local present=0 enabled=0 accepting=0 uri

  if queue_exists "$queue"; then
    present=1
    uri="$(queue_uri "$queue" || true)"
    queue_is_enabled "$queue" && enabled=1
    queue_accepts_jobs "$queue" && accepting=1
    backup_ppd "$queue"
  else
    uri=""
  fi

  state_update "${prefix}_WAS_PRESENT" "$present"
  state_update "${prefix}_URI" "$uri"
  state_update "${prefix}_WAS_ENABLED" "$enabled"
  state_update "${prefix}_WAS_ACCEPTING" "$accepting"
}

write_state_snapshot() {
  local tmp cups_browsed_enabled=0 cups_browsed_active=0 index queue

  if [[ -e "$STATE_FILE" ]]; then
    if [[ "$(state_value MANAGED_PRINTER_NAME)" != "$PRINTER_NAME" ]]; then
      snapshot_queue_into_state "$PRINTER_NAME" QUEUE
      state_update QUEUE_CHANGED 0
      state_update MANAGED_PRINTER_NAME "$PRINTER_NAME"
    fi
    return
  fi

  "$SYSTEMCTL_BIN" is-enabled --quiet "$CUPS_BROWSED_SERVICE" 2>/dev/null && cups_browsed_enabled=1 || true
  "$SYSTEMCTL_BIN" is-active --quiet "$CUPS_BROWSED_SERVICE" 2>/dev/null && cups_browsed_active=1 || true
  [[ -e "$UDEV_RULE_FILE" ]] && backup_udev_rule

  tmp="$(mktemp)"
  {
    printf 'MANAGED_PRINTER_NAME=%s\n' "$PRINTER_NAME"
    snapshot_queue "$PRINTER_NAME" QUEUE
    printf 'DEFAULT_PRINTER=%s\n' "$(default_printer || true)"
    printf 'CUPS_BROWSED_WAS_ENABLED=%s\n' "$cups_browsed_enabled"
    printf 'CUPS_BROWSED_WAS_ACTIVE=%s\n' "$cups_browsed_active"
    printf 'RULE_WAS_PRESENT=%s\n' "$([[ -e "$UDEV_RULE_FILE" ]] && printf 1 || printf 0)"
    printf 'QUEUE_CHANGED=0\n'
    printf 'DEFAULT_CHANGED=0\n'
    printf 'QUEUE_ENABLE_CHANGED=0\n'
    printf 'QUEUE_ACCEPT_CHANGED=0\n'
    printf 'CUPS_BROWSED_CHANGED=0\n'
    printf 'RULE_CREATED=0\n'
    printf 'ROUTE_INSTALLED=0\n'
    printf 'MDNS_FILTER_INSTALLED=0\n'
    printf 'GS_DEV_CHANGED=0\n'
    for index in "${!DUPLICATE_QUEUES[@]}"; do
      queue="${DUPLICATE_QUEUES[$index]}"
      [[ "$queue" != "$PRINTER_NAME" ]] || continue
      snapshot_queue "$queue" "DUPLICATE_${index}"
      printf 'DUPLICATE_%s_REMOVED=0\n' "$index"
    done
  } >"$tmp"
  root_cmd install -D -m 0600 "$tmp" "$STATE_FILE"
  rm -f "$tmp"
}

cache_wifi_ppd_if_current() {
  local current_uri current_ppd
  current_uri="$(queue_uri "$PRINTER_NAME" || true)"
  current_ppd="$(queue_ppd_file "$PRINTER_NAME")"
  if [[ "$current_uri" == ipps://*:631/ipp/print ]] && root_cmd test -r "$current_ppd"; then
    root_cmd install -D -m 0600 "$current_ppd" "$WIFI_PPD_CACHE_FILE"
  fi
}

ensure_queue() {
  cache_wifi_ppd_if_current
  if queue_matches && [[ "$USB_APP_REFRESHED" != 1 ]]; then
    recover_unrecorded_queue_change
    if [[ "$DESIRED_ROUTE_MODE" == usb ]]; then
      already "fila $PRINTER_NAME usa USB ($DESIRED_ROUTE_URI)"
    else
      already "fila $PRINTER_NAME usa Wi-Fi IPPS ($DESIRED_ROUTE_URI)"
    fi
    return
  fi

  write_state_snapshot
  if [[ "$DESIRED_ROUTE_MODE" == usb ]]; then
    root_cmd "$LPADMIN_BIN" -p "$PRINTER_NAME" -v "$DESIRED_ROUTE_URI" -m everywhere
  elif root_cmd "$LPADMIN_BIN" -p "$PRINTER_NAME" -v "$DESIRED_ROUTE_URI" -m everywhere; then
    :
  elif root_cmd test -r "$WIFI_PPD_CACHE_FILE"; then
    root_cmd "$LPADMIN_BIN" -p "$PRINTER_NAME" -v "$DESIRED_ROUTE_URI" -P "$WIFI_PPD_CACHE_FILE"
  else
    die "não foi possível configurar $PRINTER_NAME em $DESIRED_ROUTE_URI"
  fi
  cache_wifi_ppd_if_current
  capture_managed_queue_ppd
  state_update QUEUE_CHANGED 1
  if ! wait_for_queue_match; then
    die "a fila $PRINTER_NAME não convergiu em até ${QUEUE_READBACK_TIMEOUT_SECONDS} segundos; última URI observada: ${QUEUE_LAST_URI:-indisponível}"
  fi
  if [[ "$DESIRED_ROUTE_MODE" == usb ]]; then
    applied "fila $PRINTER_NAME em USB IPP Everywhere ($DESIRED_ROUTE_URI)"
  else
    applied "fila $PRINTER_NAME em Wi-Fi IPPS"
  fi
}

queue_configuration_is_managed() {
  local managed_ppd managed_ppd_present current_ppd exists_status current_uri
  current_uri="$(queue_uri "$PRINTER_NAME" || true)"
  is_managed_queue_uri "$current_uri" || return 1
  managed_ppd="$(state_ppd_file "${PRINTER_NAME}.managed")"
  current_ppd="$(queue_ppd_file "$PRINTER_NAME")"
  managed_ppd_present="$(state_value QUEUE_MANAGED_PPD_PRESENT unknown)"

  case "$managed_ppd_present" in
    1) [[ -e "$managed_ppd" ]] && root_cmd cmp -s "$managed_ppd" "$current_ppd" ;;
    0)
      if root_path_exists "$current_ppd"; then
        return 1
      else
        exists_status=$?
      fi
      [[ "$exists_status" == 1 ]]
      ;;
    *) [[ -e "$managed_ppd" ]] && root_cmd cmp -s "$managed_ppd" "$current_ppd" ;;
  esac
}

ensure_default_printer() {
  if [[ "$(default_printer || true)" == "$PRINTER_NAME" ]]; then
    already "$PRINTER_NAME é a impressora padrão"
    return
  fi

  write_state_snapshot
  root_cmd "$LPADMIN_BIN" -d "$PRINTER_NAME"
  [[ "$(default_printer || true)" == "$PRINTER_NAME" ]] || die "não foi possível definir $PRINTER_NAME como padrão"
  state_update DEFAULT_CHANGED 1
  applied "$PRINTER_NAME como impressora padrão"
}

ensure_queue_ready() {
  if queue_is_enabled "$PRINTER_NAME"; then
    already "fila $PRINTER_NAME habilitada"
  else
    write_state_snapshot
    root_cmd "$CUPSENABLE_BIN" "$PRINTER_NAME"
    queue_is_enabled "$PRINTER_NAME" || die "não foi possível habilitar $PRINTER_NAME"
    state_update QUEUE_ENABLE_CHANGED 1
    applied "fila $PRINTER_NAME habilitada"
  fi

  if queue_accepts_jobs "$PRINTER_NAME"; then
    already "fila $PRINTER_NAME aceita trabalhos"
  else
    write_state_snapshot
    root_cmd "$CUPSACCEPT_BIN" "$PRINTER_NAME"
    queue_accepts_jobs "$PRINTER_NAME" || die "não foi possível fazer $PRINTER_NAME aceitar trabalhos"
    state_update QUEUE_ACCEPT_CHANGED 1
    applied "fila $PRINTER_NAME aceita trabalhos"
  fi
}

ensure_cups_browsed_disabled() {
  if cups_browsed_disabled; then
    already "$CUPS_BROWSED_SERVICE desabilitado"
    return
  fi

  write_state_snapshot
  root_cmd "$SYSTEMCTL_BIN" disable --now "$CUPS_BROWSED_SERVICE"
  cups_browsed_disabled || die "não foi possível desabilitar $CUPS_BROWSED_SERVICE"
  state_update CUPS_BROWSED_CHANGED 1
  applied "$CUPS_BROWSED_SERVICE desabilitado"
}

ensure_udev_rule() {
  if udev_rule_matches; then
    already "regra udev Canon"
    return
  fi

  write_state_snapshot
  local tmp
  tmp="$(mktemp)"
  gen_udev_rule >"$tmp"
  root_cmd install -D -m 0644 "$tmp" "$UDEV_RULE_FILE"
  rm -f "$tmp"
  udev_rule_matches || die "a regra udev Canon não foi gravada corretamente"
  state_update RULE_CREATED 1
  root_cmd "$UDEVADM_BIN" control --reload-rules
  applied "regra udev Canon (USB primário, Wi-Fi fallback e bloqueio de fila duplicada)"
}

ensure_route_automation() {
  local changed=0 tmp

  if route_helper_matches; then
    already "roteador automático USB/Wi-Fi ($ROUTE_HELPER_FILE)"
  else
    write_state_snapshot
    tmp="$(mktemp)"
    gen_route_helper >"$tmp"
    root_cmd install -D -m 0755 "$tmp" "$ROUTE_HELPER_FILE"
    rm -f "$tmp"
    route_helper_matches || die "o roteador $ROUTE_HELPER_FILE não foi gravado corretamente"
    state_update ROUTE_INSTALLED 1
    applied "roteador automático USB/Wi-Fi ($ROUTE_HELPER_FILE)"
    changed=1
  fi

  if route_service_matches; then
    already "serviço $ROUTE_SERVICE_NAME"
  else
    write_state_snapshot
    tmp="$(mktemp)"
    gen_route_service >"$tmp"
    root_cmd install -D -m 0644 "$tmp" "$ROUTE_SERVICE_FILE"
    rm -f "$tmp"
    route_service_matches || die "o serviço $ROUTE_SERVICE_FILE não foi gravado corretamente"
    state_update ROUTE_INSTALLED 1
    if [[ -z "$ROOT" ]]; then
      root_cmd "$SYSTEMCTL_BIN" daemon-reload
    fi
    applied "serviço $ROUTE_SERVICE_NAME"
    changed=1
  fi

  if route_service_enabled; then
    already "serviço $ROUTE_SERVICE_NAME habilitado"
  else
    write_state_snapshot
    root_cmd "$SYSTEMCTL_BIN" enable "$ROUTE_SERVICE_NAME"
    state_update ROUTE_INSTALLED 1
    applied "serviço $ROUTE_SERVICE_NAME habilitado"
  fi

  if [[ -d "$NM_DISPATCHER_DIR" ]]; then
    if [[ -f "$NM_DISPATCHER_FILE" && -x "$NM_DISPATCHER_FILE" ]] && gen_nm_dispatcher | cmp -s - "$NM_DISPATCHER_FILE"; then
      already "hook NetworkManager Canon ($NM_DISPATCHER_FILE)"
    else
      write_state_snapshot
      tmp="$(mktemp)"
      gen_nm_dispatcher >"$tmp"
      root_cmd install -D -m 0755 "$tmp" "$NM_DISPATCHER_FILE"
      rm -f "$tmp"
      state_update ROUTE_INSTALLED 1
      applied "hook NetworkManager para atualizar IP pelo MAC ($NM_DISPATCHER_FILE)"
    fi
  fi
}

remove_duplicate_queues() {
  local index queue

  for index in "${!DUPLICATE_QUEUES[@]}"; do
    queue="${DUPLICATE_QUEUES[$index]}"
    [[ "$queue" != "$PRINTER_NAME" ]] || continue
    if queue_exists "$queue"; then
      write_state_snapshot
      if [[ -z "$(state_value "DUPLICATE_${index}_WAS_PRESENT")" ]]; then
        snapshot_queue_into_state "$queue" "DUPLICATE_${index}"
      fi
      root_cmd "$LPADMIN_BIN" -x "$queue"
      queue_exists "$queue" && die "não foi possível remover a fila duplicada $queue"
      root_cmd rm -f "$(state_ppd_file "${queue}.managed")"
      state_update "DUPLICATE_${index}_REMOVED" 1
      removed "fila duplicada $queue"
    else
      already "fila duplicada $queue ausente"
    fi
  done
}

duplicate_queue_exists() {
  local queue
  for queue in "${DUPLICATE_QUEUES[@]}"; do
    [[ "$queue" != "$PRINTER_NAME" ]] || continue
    queue_exists "$queue" && return 0
  done
  return 1
}

gs_dev_meta_value() {
  local key="$1"
  local fallback="${2:-}"
  [[ -r "$GS_DEV_META_FILE" ]] || {
    printf '%s\n' "$fallback"
    return
  }
  awk -F= -v key="$key" -v fallback="$fallback" '$1 == key { print substr($0, length(key) + 2); found=1; exit } END { if (!found) print fallback }' "$GS_DEV_META_FILE"
}

gs_dev_file_sha256() {
  "$SHA256SUM_BIN" "$1" 2>/dev/null | awk '{ print $1; exit }'
}

gs_dev_diversion_active() {
  if [[ -n "$ROOT" ]]; then
    [[ -e "$GS_DISTRIB_BIN" ]]
    return
  fi
  [[ "$(LC_ALL=C "$DPKG_DIVERT_BIN" --truename "$GS_SYSTEM_BIN" 2>/dev/null || true)" == "$GS_DISTRIB_BIN" ]]
}

gs_dev_binary_has_cups() {
  local bin="$1" help_out
  [[ -x "$bin" ]] || return 1
  help_out="$("$bin" -h 2>/dev/null)" || return 1
  grep -qw cups <<<"$help_out"
}

gs_dev_binary_version() {
  local bin="$1"
  [[ -x "$bin" ]] || return 1
  "$bin" --version 2>/dev/null | awk 'NF { print $1; exit }'
}

gs_dev_matches() {
  local expected_sha expected_ver actual_sys_sha actual_dev_sha actual_ver
  [[ "$GS_DEV_ENABLE" == 1 ]] || return 0
  [[ -r "$GS_DEV_META_FILE" ]] || return 1
  [[ -x "$GS_DEV_BIN" && -x "$GS_SYSTEM_BIN" ]] || return 1
  gs_dev_diversion_active || return 1

  expected_sha="$(gs_dev_meta_value GS_DEV_SHA256)"
  expected_ver="$(gs_dev_meta_value GS_DEV_VERSION)"
  [[ -n "$expected_sha" && -n "$expected_ver" ]] || return 1

  actual_dev_sha="$(gs_dev_file_sha256 "$GS_DEV_BIN")"
  actual_sys_sha="$(gs_dev_file_sha256 "$GS_SYSTEM_BIN")"
  [[ "$actual_dev_sha" == "$expected_sha" && "$actual_sys_sha" == "$expected_sha" ]] || return 1

  actual_ver="$(gs_dev_binary_version "$GS_SYSTEM_BIN")" || return 1
  [[ "$actual_ver" == "$expected_ver" ]] || return 1
  gs_dev_binary_has_cups "$GS_SYSTEM_BIN" || return 1
}

gs_dev_shadowed_by_usr_local() {
  [[ -e "$GS_LOCAL_SHADOW_BIN" ]] || return 1
  local local_real sys_real
  local_real="$(readlink -f "$GS_LOCAL_SHADOW_BIN" 2>/dev/null || printf '%s' "$GS_LOCAL_SHADOW_BIN")"
  sys_real="$(readlink -f "$GS_SYSTEM_BIN" 2>/dev/null || printf '%s' "$GS_SYSTEM_BIN")"
  [[ "$local_real" != "$sys_real" ]]
}

gs_dev_remote_head() {
  "$GIT_BIN" ls-remote "$GS_DEV_REPO" "refs/heads/$GS_DEV_BRANCH" 2>/dev/null | awk 'NR == 1 { print $1 }'
}

gs_dev_prepare_cups_headers() {
  local cups_dev_dir="$1"
  local cups_root="$cups_dev_dir/root"
  local libdir="/lib/x86_64-linux-gnu"

  if [[ -f /usr/include/cups/cups.h && -f /usr/include/cups/raster.h ]] && command -v cups-config >/dev/null 2>&1; then
    return 0
  fi

  require_command "$APT_GET_BIN"
  require_command "$DPKG_DEB_BIN"
  mkdir -p "$cups_dev_dir" "$cups_root"
  if [[ ! -f "$cups_root/usr/include/cups/raster.h" || ! -x "$cups_root/usr/bin/cups-config" ]]; then
    (
      cd "$cups_dev_dir"
      rm -f libcups2-dev_*.deb libcupsimage2-dev_*.deb
      "$APT_GET_BIN" download libcups2-dev libcupsimage2-dev >/dev/null
      "$DPKG_DEB_BIN" -x libcups2-dev_*.deb "$cups_root"
      "$DPKG_DEB_BIN" -x libcupsimage2-dev_*.deb "$cups_root"
    )
  fi

  [[ -d "$libdir" ]] || libdir="/usr/lib/x86_64-linux-gnu"
  mkdir -p "$cups_root/usr/lib/x86_64-linux-gnu"
  [[ -e "$libdir/libcups.so.2" ]] || die "libcups.so.2 não encontrada em $libdir"
  [[ -e "$libdir/libcupsimage.so.2" ]] || die "libcupsimage.so.2 não encontrada em $libdir"
  ln -sf "$libdir/libcups.so.2" "$cups_root/usr/lib/x86_64-linux-gnu/libcups.so"
  ln -sf "$libdir/libcupsimage.so.2" "$cups_root/usr/lib/x86_64-linux-gnu/libcupsimage.so"
}

gs_dev_build_from_source() {
  local cups_dev_dir="${GS_DEV_SRC_DIR}.cups-dev"
  local cups_root="$cups_dev_dir/root"
  local built_bin commit extra_path extra_cppflags extra_ldflags

  GS_DEV_BUILT_BIN=""
  GS_DEV_BUILT_COMMIT=""

  if [[ -n "$GS_DEV_PREBUILT_BIN" ]]; then
    [[ -x "$GS_DEV_PREBUILT_BIN" ]] || die "binário pré-compilado inválido: $GS_DEV_PREBUILT_BIN"
    GS_DEV_BUILT_BIN="$GS_DEV_PREBUILT_BIN"
    GS_DEV_BUILT_COMMIT="${GS_DEV_PREBUILT_COMMIT:-prebuilt}"
    return 0
  fi

  require_command "$GIT_BIN"
  require_command autoconf
  require_command automake
  require_command autoreconf
  require_command gcc
  require_command make

  mkdir -p "$(dirname "$GS_DEV_SRC_DIR")"
  if [[ -d "$GS_DEV_SRC_DIR/.git" ]]; then
    local current_head target_head
    "$GIT_BIN" -C "$GS_DEV_SRC_DIR" fetch --depth 1 origin "$GS_DEV_BRANCH"
    current_head="$("$GIT_BIN" -C "$GS_DEV_SRC_DIR" rev-parse HEAD 2>/dev/null || true)"
    target_head="$("$GIT_BIN" -C "$GS_DEV_SRC_DIR" rev-parse "origin/$GS_DEV_BRANCH")"
    if [[ "$current_head" == "$target_head" && "${CANON_PRINTER_GS_FORCE_UPDATE:-0}" != 1 ]] &&
      "$GIT_BIN" -C "$GS_DEV_SRC_DIR" diff --quiet &&
      "$GIT_BIN" -C "$GS_DEV_SRC_DIR" diff --cached --quiet &&
      gs_dev_binary_has_cups "$GS_DEV_SRC_DIR/bin/gs"; then
      GS_DEV_BUILT_BIN="$GS_DEV_SRC_DIR/bin/gs"
      GS_DEV_BUILT_COMMIT="$target_head"
      return 0
    fi
    "$GIT_BIN" -C "$GS_DEV_SRC_DIR" checkout -B "$GS_DEV_BRANCH" "origin/$GS_DEV_BRANCH"
    "$GIT_BIN" -C "$GS_DEV_SRC_DIR" reset --hard "origin/$GS_DEV_BRANCH"
    "$GIT_BIN" -C "$GS_DEV_SRC_DIR" clean -fdx >/dev/null
  else
    rm -rf "$GS_DEV_SRC_DIR"
    "$GIT_BIN" clone --depth 1 --branch "$GS_DEV_BRANCH" "$GS_DEV_REPO" "$GS_DEV_SRC_DIR"
  fi

  commit="$("$GIT_BIN" -C "$GS_DEV_SRC_DIR" rev-parse HEAD)"
  gs_dev_prepare_cups_headers "$cups_dev_dir"

  extra_path="$PATH"
  extra_cppflags=""
  extra_ldflags=""
  if [[ -x "$cups_root/usr/bin/cups-config" ]]; then
    extra_path="$cups_root/usr/bin:$PATH"
    extra_cppflags="-I$cups_root/usr/include"
    extra_ldflags="-L$cups_root/usr/lib/x86_64-linux-gnu"
  fi

  (
    cd "$GS_DEV_SRC_DIR"
    PATH="$extra_path" ./autogen.sh \
      --without-x \
      --disable-gtk \
      --disable-dbus \
      --without-tesseract \
      --enable-cups \
      ${extra_cppflags:+CPPFLAGS="$extra_cppflags"} \
      ${extra_ldflags:+LDFLAGS="$extra_ldflags"} \
      CFLAGS="-O2"
    grep -q 'cups\.dev' Makefile || die "configure do Ghostscript dev não habilitou o dispositivo cups"
    make -j"$GS_DEV_JOBS" bin/gs
  )

  built_bin="$GS_DEV_SRC_DIR/bin/gs"
  [[ -x "$built_bin" ]] || die "compilação do Ghostscript dev não gerou $built_bin"
  GS_DEV_BUILT_BIN="$built_bin"
  GS_DEV_BUILT_COMMIT="$commit"
}

gs_dev_install_binary() {
  local built_bin="$1"
  local commit="$2"
  local version sha tmp_meta

  version="$(gs_dev_binary_version "$built_bin")" || die "não foi possível ler --version de $built_bin"
  gs_dev_binary_has_cups "$built_bin" || die "binário $built_bin sem suporte ao dispositivo cups"
  sha="$(gs_dev_file_sha256 "$built_bin")"
  [[ -n "$sha" ]] || die "não foi possível calcular sha256 de $built_bin"

  write_state_snapshot
  root_cmd install -D -m 0755 "$built_bin" "$GS_DEV_BIN"

  if ! gs_dev_diversion_active; then
    if [[ -n "$ROOT" ]]; then
      if [[ -e "$GS_SYSTEM_BIN" && ! -e "$GS_DISTRIB_BIN" ]]; then
        root_cmd mv "$GS_SYSTEM_BIN" "$GS_DISTRIB_BIN"
      fi
    else
      require_command "$DPKG_DIVERT_BIN"
      root_cmd "$DPKG_DIVERT_BIN" --local --rename --divert "$GS_DISTRIB_BIN" --add "$GS_SYSTEM_BIN"
    fi
  fi

  root_cmd install -D -m 0755 "$GS_DEV_BIN" "$GS_SYSTEM_BIN"

  tmp_meta="$(mktemp)"
  {
    printf 'GS_DEV_REPO=%s\n' "$GS_DEV_REPO"
    printf 'GS_DEV_BRANCH=%s\n' "$GS_DEV_BRANCH"
    printf 'GS_DEV_COMMIT=%s\n' "$commit"
    printf 'GS_DEV_VERSION=%s\n' "$version"
    printf 'GS_DEV_SHA256=%s\n' "$sha"
  } >"$tmp_meta"
  root_cmd install -D -m 0644 "$tmp_meta" "$GS_DEV_META_FILE"
  rm -f "$tmp_meta"

  state_update GS_DEV_CHANGED 1
  gs_dev_matches || die "instalação do Ghostscript dev não pôde ser verificada em $GS_SYSTEM_BIN"
}

ensure_gs_dev() {
  local version current_commit remote_commit short_commit prebuilt_sha expected_sha was_installed=0
  if [[ "$GS_DEV_ENABLE" != 1 ]]; then
    already "Ghostscript dev desabilitado por CANON_PRINTER_GS_DEV_ENABLE=0"
    return 0
  fi

  if gs_dev_matches; then
    was_installed=1
    version="$(gs_dev_meta_value GS_DEV_VERSION)"
    current_commit="$(gs_dev_meta_value GS_DEV_COMMIT)"
    short_commit="${current_commit:0:10}"
    if [[ "${CANON_PRINTER_GS_FORCE_UPDATE:-0}" != 1 ]]; then
      if [[ -n "$GS_DEV_PREBUILT_BIN" ]]; then
        [[ -x "$GS_DEV_PREBUILT_BIN" ]] || die "binário pré-compilado inválido: $GS_DEV_PREBUILT_BIN"
        expected_sha="$(gs_dev_meta_value GS_DEV_SHA256)"
        prebuilt_sha="$(gs_dev_file_sha256 "$GS_DEV_PREBUILT_BIN")"
        if [[ -n "$prebuilt_sha" && "$prebuilt_sha" == "$expected_sha" ]]; then
          already "Ghostscript dev padrão ($version @ $short_commit)"
          return 0
        fi
      else
        remote_commit=""
        if command -v "$GIT_BIN" >/dev/null 2>&1; then
          remote_commit="$(gs_dev_remote_head || true)"
        fi
        if [[ -n "$remote_commit" && "$current_commit" == "$remote_commit" ]]; then
          already "Ghostscript dev padrão ($version @ $short_commit)"
          return 0
        elif [[ -z "$remote_commit" ]]; then
          warn "não foi possível consultar $GS_DEV_REPO ($GS_DEV_BRANCH); mantendo Ghostscript dev instalado ($version @ $short_commit)"
          already "Ghostscript dev padrão ($version @ $short_commit)"
          return 0
        fi
      fi
    fi
  fi

  gs_dev_build_from_source
  gs_dev_install_binary "$GS_DEV_BUILT_BIN" "$GS_DEV_BUILT_COMMIT"
  version="$(gs_dev_meta_value GS_DEV_VERSION)"
  short_commit="${GS_DEV_BUILT_COMMIT:0:10}"
  if [[ "$was_installed" == 1 ]]; then
    applied "Ghostscript dev padrão atualizado ($version @ $short_commit, suporte cups)"
  else
    applied "Ghostscript dev padrão ($version @ $short_commit, suporte cups)"
  fi
}

restore_gs_dev() {
  local expected_sha actual_sys_sha
  [[ "$(state_value GS_DEV_CHANGED 0)" == 1 ]] || return 0

  expected_sha="$(gs_dev_meta_value GS_DEV_SHA256)"
  if [[ -e "$GS_SYSTEM_BIN" && -n "$expected_sha" ]]; then
    actual_sys_sha="$(gs_dev_file_sha256 "$GS_SYSTEM_BIN")"
    if [[ "$actual_sys_sha" != "$expected_sha" ]]; then
      warn "$GS_SYSTEM_BIN mudou após enable, mantido"
      return 0
    fi
  fi

  if gs_dev_diversion_active; then
    root_cmd rm -f "$GS_SYSTEM_BIN"
    if [[ -n "$ROOT" ]]; then
      [[ ! -e "$GS_DISTRIB_BIN" ]] || root_cmd mv "$GS_DISTRIB_BIN" "$GS_SYSTEM_BIN"
    else
      require_command "$DPKG_DIVERT_BIN"
      root_cmd "$DPKG_DIVERT_BIN" --local --rename --remove "$GS_SYSTEM_BIN"
    fi
    removed "Ghostscript dev padrão (restaurado gs da distribuição)"
  elif [[ -e "$GS_DEV_BIN" ]]; then
    removed "binário gerenciado Ghostscript dev"
  fi

  root_cmd rm -f "$GS_DEV_BIN" "$GS_DEV_META_FILE"
  root_cmd rmdir "$GS_DEV_PREFIX/bin" "$GS_DEV_PREFIX" 2>/dev/null || true
}
report_discovered_destinations() {
  local available queue
  available="$(run_lpstat -e 2>/dev/null)" || return 0

  for queue in "${DUPLICATE_QUEUES[@]}"; do
    [[ "$queue" != "$PRINTER_NAME" ]] || continue
    if ! queue_exists "$queue" && grep -Fqx -- "$queue" <<<"$available"; then
      printf '[info] %s foi descoberto na rede, não é uma fila CUPS local; pode aparecer no seletor enquanto Bonjour estiver ativo\n' "$queue"
    fi
  done
}

report() {
  if [[ "$1" == ok ]]; then
    printf '[ok] %s\n' "$2"
  else
    printf '[faltando] %s: %s\n' "$2" "$3"
    STATUS_FAIL=1
  fi
}

do_status() {
  local current_uri current_default

  validate_timeouts
  require_command "$PYTHON_BIN"
  require_command "$LPSTAT_BIN"
  require_command "$SYSTEMCTL_BIN"

  refresh_desired_route
  if queue_exists "$PRINTER_NAME"; then
    current_uri="$(queue_uri "$PRINTER_NAME" || true)"
    if [[ "$current_uri" == "$DESIRED_ROUTE_URI" ]]; then
      if [[ "$DESIRED_ROUTE_MODE" == usb ]]; then
        report ok "fila $PRINTER_NAME em USB ($current_uri)"
      else
        report ok "fila $PRINTER_NAME em Wi-Fi IPPS"
      fi
    else
      report faltando "fila $PRINTER_NAME ($DESIRED_ROUTE_MODE esperado)" "URI atual: ${current_uri:-ausente}, esperada: $DESIRED_ROUTE_URI"
    fi
  else
    report faltando "fila $PRINTER_NAME" "não existe"
  fi

  current_default="$(default_printer || true)"
  if [[ "$current_default" == "$PRINTER_NAME" ]]; then
    report ok "$PRINTER_NAME como padrão"
  else
    report faltando "impressora padrão" "atual: ${current_default:-nenhuma}"
  fi

  if queue_exists "$PRINTER_NAME" && queue_is_enabled "$PRINTER_NAME"; then report ok "fila $PRINTER_NAME habilitada"; else report faltando "fila $PRINTER_NAME" "desabilitada ou ausente"; fi
  if queue_accepts_jobs "$PRINTER_NAME"; then report ok "fila $PRINTER_NAME aceita trabalhos"; else report faltando "fila $PRINTER_NAME" "não aceita trabalhos"; fi
  if cups_browsed_disabled; then report ok "$CUPS_BROWSED_SERVICE desabilitado"; else report faltando "$CUPS_BROWSED_SERVICE" "habilitado, pode recriar filas genéricas"; fi
  if udev_rule_matches; then report ok "regra udev Canon"; else report faltando "regra udev Canon" "$UDEV_RULE_FILE ausente ou diferente"; fi
  if route_helper_matches; then report ok "roteador automático USB/Wi-Fi ($ROUTE_HELPER_FILE)"; else report faltando "roteador automático USB/Wi-Fi" "$ROUTE_HELPER_FILE ausente ou diferente"; fi
  if [[ -x "$LPA_BIN" ]]; then
    report ok "legacy-printer-app ($LPA_BIN)"
  else
    report faltando "legacy-printer-app" "$LPA_BIN ausente (rode enable)"
  fi
  if usb_app_ppd_matches && usb_app_filter_matches; then
    report ok "PPD e filtro USB borderless ($USB_APP_PPD_FILE)"
  else
    report faltando "PPD/filtro USB borderless" "$USB_APP_PPD_FILE ou $USB_APP_FILTER_FILE ausente/diferente (rode enable)"
  fi
  if usb_app_service_matches; then
    if [[ "$DESIRED_ROUTE_MODE" == usb ]] && ! usb_app_service_active; then
      report faltando "serviço $USB_APP_SERVICE_NAME" "inativo com USB conectado"
    else
      report ok "serviço $USB_APP_SERVICE_NAME"
    fi
  else
    report faltando "serviço $USB_APP_SERVICE_NAME" "$USB_APP_SERVICE_FILE ausente ou diferente"
  fi
  if route_service_matches && route_service_enabled; then
    report ok "serviço $ROUTE_SERVICE_NAME habilitado"
  else
    report faltando "serviço $ROUTE_SERVICE_NAME" "$ROUTE_SERVICE_FILE ausente, diferente ou desabilitado"
  fi
  if [[ -d "$NM_DISPATCHER_DIR" ]]; then
    if [[ -f "$NM_DISPATCHER_FILE" && -x "$NM_DISPATCHER_FILE" ]] && gen_nm_dispatcher | cmp -s - "$NM_DISPATCHER_FILE"; then
      report ok "hook NetworkManager Canon ($NM_DISPATCHER_FILE)"
    else
      report faltando "hook NetworkManager Canon" "$NM_DISPATCHER_FILE ausente ou diferente"
    fi
  fi
  if [[ "$MDNS_FILTER_ENABLE" == 1 ]]; then
    if mdns_nft_matches && mdns_service_matches && mdns_service_enabled && mdns_service_active; then
      report ok "filtro mDNS local Canon ($PRINTER_MAC)"
    else
      report faltando "filtro mDNS local Canon" "$MDNS_NFT_FILE ou $MDNS_SERVICE_NAME ausente/inativo (rode enable)"
    fi
  fi
  if duplicate_queue_exists; then
    report faltando "filas CUPS duplicadas" "uma das filas locais conhecidas ainda existe"
  else
    report ok "filas CUPS duplicadas ausentes"
  fi
  if [[ "$GS_DEV_ENABLE" == 1 ]]; then
    if gs_dev_matches; then
      local gs_ver gs_commit
      gs_ver="$(gs_dev_meta_value GS_DEV_VERSION)"
      gs_commit="$(gs_dev_meta_value GS_DEV_COMMIT)"
      report ok "Ghostscript dev padrão ($gs_ver @ ${gs_commit:0:10}, suporte cups)"
    else
      local current_gs_ver
      current_gs_ver="$(gs_dev_binary_version "$GS_SYSTEM_BIN" || printf 'ausente')"
      report faltando "Ghostscript dev padrão" "atual em $GS_SYSTEM_BIN: $current_gs_ver (esperado build dev gerenciado com suporte cups)"
    fi
    if gs_dev_shadowed_by_usr_local; then
      report faltando "PATH do Ghostscript" "$GS_LOCAL_SHADOW_BIN sobrescreve $GS_SYSTEM_BIN"
    fi
  fi
  report_discovered_destinations

  return "$STATUS_FAIL"
}

do_enable() {
  validate_timeouts
  require_command "$PYTHON_BIN"
  require_command "$LPADMIN_BIN"
  require_command "$LPSTAT_BIN"
  require_command "$CUPSENABLE_BIN"
  require_command "$CUPSACCEPT_BIN"
  require_command "$SYSTEMCTL_BIN"
  require_command "$UDEVADM_BIN"
  require_command "$SHA256SUM_BIN"

  ensure_usb_printer_app
  ensure_queue
  ensure_default_printer
  ensure_queue_ready
  ensure_cups_browsed_disabled
  ensure_mdns_filter
  ensure_route_automation
  ensure_udev_rule
  remove_duplicate_queues
  ensure_gs_dev
  do_status
}

restore_queue_configuration() {
  local original_uri original_present original_ppd
  [[ "$(state_value QUEUE_CHANGED 0)" == 1 ]] || return 0

  if ! queue_configuration_is_managed; then
    warn "a configuração atual de $PRINTER_NAME mudou após enable, mantida"
    return
  fi

  original_present="$(state_value QUEUE_WAS_PRESENT 0)"
  original_uri="$(state_value QUEUE_URI)"
  original_ppd="$(state_ppd_file "$PRINTER_NAME")"

  if [[ "$original_present" == 1 ]]; then
    [[ -n "$original_uri" ]] || die "o estado salvo não contém a URI original de $PRINTER_NAME"
    if [[ -e "$original_ppd" ]]; then
      root_cmd "$LPADMIN_BIN" -p "$PRINTER_NAME" -v "$original_uri" -P "$original_ppd"
    else
      root_cmd "$LPADMIN_BIN" -p "$PRINTER_NAME" -v "$original_uri"
      warn "PPD original não estava disponível; a URI original foi restaurada sem ele"
    fi
    applied "configuração anterior de $PRINTER_NAME restaurada"
  else
    root_cmd "$LPADMIN_BIN" -x "$PRINTER_NAME"
    removed "fila criada $PRINTER_NAME"
  fi
}

restore_queue_readiness() {
  local was_enabled was_accepting
  queue_exists "$PRINTER_NAME" || return 0

  was_enabled="$(state_value QUEUE_WAS_ENABLED 0)"
  was_accepting="$(state_value QUEUE_WAS_ACCEPTING 0)"

  if [[ "$(state_value QUEUE_ENABLE_CHANGED 0)" == 1 && "$was_enabled" == 0 ]]; then
    root_cmd "$CUPSDISABLE_BIN" "$PRINTER_NAME"
    applied "estado desabilitado anterior de $PRINTER_NAME restaurado"
  fi
  if [[ "$(state_value QUEUE_ACCEPT_CHANGED 0)" == 1 && "$was_accepting" == 0 ]]; then
    root_cmd "$CUPSREJECT_BIN" "$PRINTER_NAME"
    applied "estado de rejeição anterior de $PRINTER_NAME restaurado"
  fi
}

restore_default_printer() {
  local previous_default
  [[ "$(state_value DEFAULT_CHANGED 0)" == 1 ]] || return 0
  [[ "$(default_printer || true)" == "$PRINTER_NAME" ]] || {
    warn "a impressora padrão mudou após enable, mantida"
    return
  }

  previous_default="$(state_value DEFAULT_PRINTER)"
  if [[ -z "$previous_default" ]]; then
    root_cmd "$LPADMIN_BIN" -d ""
    removed "impressora padrão criada pelo script"
    return 0
  fi
  queue_exists "$previous_default" || {
    warn "a impressora padrão anterior $previous_default não existe mais"
    return
  }
  root_cmd "$LPADMIN_BIN" -d "$previous_default"
  applied "impressora padrão anterior $previous_default restaurada"
}

restore_duplicate_queue() {
  local index="$1" queue="${DUPLICATE_QUEUES[$1]}" prefix original_uri original_ppd
  [[ "$queue" != "$PRINTER_NAME" ]] || return 0
  prefix="DUPLICATE_${index}"

  [[ "$(state_value "${prefix}_REMOVED" 0)" == 1 ]] || return 0
  [[ "$(state_value "${prefix}_WAS_PRESENT" 0)" == 1 ]] || return 0
  if queue_exists "$queue"; then
    warn "a fila $queue foi recriada ou alterada após enable, mantida"
    return
  fi

  original_uri="$(state_value "${prefix}_URI")"
  [[ -n "$original_uri" ]] || die "o estado salvo não contém a URI original de $queue"
  original_ppd="$(state_ppd_file "$queue")"
  if [[ -e "$original_ppd" ]]; then
    root_cmd "$LPADMIN_BIN" -p "$queue" -v "$original_uri" -P "$original_ppd"
  else
    root_cmd "$LPADMIN_BIN" -p "$queue" -v "$original_uri"
    warn "PPD original de $queue não estava disponível; URI restaurada sem ele"
  fi

  if [[ "$(state_value "${prefix}_WAS_ENABLED" 0)" == 1 ]]; then root_cmd "$CUPSENABLE_BIN" "$queue"; else root_cmd "$CUPSDISABLE_BIN" "$queue"; fi
  if [[ "$(state_value "${prefix}_WAS_ACCEPTING" 0)" == 1 ]]; then root_cmd "$CUPSACCEPT_BIN" "$queue"; else root_cmd "$CUPSREJECT_BIN" "$queue"; fi
  applied "fila anterior $queue restaurada"
}

restore_cups_browsed() {
  local was_enabled was_active
  [[ "$(state_value CUPS_BROWSED_CHANGED 0)" == 1 ]] || return 0
  was_enabled="$(state_value CUPS_BROWSED_WAS_ENABLED 0)"
  was_active="$(state_value CUPS_BROWSED_WAS_ACTIVE 0)"

  if ! cups_browsed_disabled; then
    warn "$CUPS_BROWSED_SERVICE mudou após enable, mantido"
    return 0
  fi

  [[ "$was_enabled" != 1 ]] || root_cmd "$SYSTEMCTL_BIN" enable "$CUPS_BROWSED_SERVICE"
  [[ "$was_active" != 1 ]] || root_cmd "$SYSTEMCTL_BIN" start "$CUPS_BROWSED_SERVICE"
  applied "$CUPS_BROWSED_SERVICE restaurado"
}

remove_udev_rule() {
  [[ "$(state_value RULE_CREATED 0)" == 1 ]] || return 0
  if udev_rule_matches; then
    if [[ "$(state_value RULE_WAS_PRESENT 0)" == 1 ]]; then
      if [[ -e "$STATE_RULE_FILE" ]]; then
        root_cmd install -m 0644 "$STATE_RULE_FILE" "$UDEV_RULE_FILE"
        applied "regra udev Canon anterior restaurada"
      else
        warn "a regra udev anterior não pôde ser restaurada, a regra atual foi mantida"
        return 0
      fi
    else
      root_cmd rm -f "$UDEV_RULE_FILE"
      removed "regra udev Canon"
    fi
    root_cmd "$UDEVADM_BIN" control --reload-rules
  else
    warn "$UDEV_RULE_FILE mudou após enable, mantida"
  fi
}

remove_route_automation() {
  local need_daemon_reload=0
  [[ "$(state_value ROUTE_INSTALLED 0)" == 1 || -e "$ROUTE_HELPER_FILE" || -e "$ROUTE_SERVICE_FILE" || -e "$USB_APP_SERVICE_FILE" ]] || return 0

  if [[ -z "$ROOT" ]] && "$SYSTEMCTL_BIN" is-enabled --quiet "$ROUTE_SERVICE_NAME" 2>/dev/null; then
    root_cmd "$SYSTEMCTL_BIN" disable "$ROUTE_SERVICE_NAME"
  fi
  if [[ -z "$ROOT" ]] && "$SYSTEMCTL_BIN" is-active --quiet "$USB_APP_SERVICE_NAME" 2>/dev/null; then
    root_cmd "$SYSTEMCTL_BIN" stop "$USB_APP_SERVICE_NAME"
  fi

  if [[ -e "$ROUTE_SERVICE_FILE" ]]; then
    if route_service_matches; then
      root_cmd rm -f "$ROUTE_SERVICE_FILE"
      need_daemon_reload=1
      removed "serviço $ROUTE_SERVICE_NAME"
    else
      warn "$ROUTE_SERVICE_FILE mudou após enable, mantido"
    fi
  fi

  if [[ -e "$USB_APP_SERVICE_FILE" ]]; then
    if usb_app_service_matches; then
      root_cmd rm -f "$USB_APP_SERVICE_FILE"
      need_daemon_reload=1
      removed "serviço $USB_APP_SERVICE_NAME"
    else
      warn "$USB_APP_SERVICE_FILE mudou após enable, mantido"
    fi
  fi

  if [[ "$need_daemon_reload" == 1 && -z "$ROOT" ]]; then
    root_cmd "$SYSTEMCTL_BIN" daemon-reload
  fi

  if [[ -e "$ROUTE_HELPER_FILE" ]]; then
    if route_helper_matches; then
      root_cmd rm -f "$ROUTE_HELPER_FILE"
      removed "roteador automático USB/Wi-Fi ($ROUTE_HELPER_FILE)"
    else
      warn "$ROUTE_HELPER_FILE mudou após enable, mantido"
    fi
  fi

  if [[ -e "$NM_DISPATCHER_FILE" ]]; then
    if gen_nm_dispatcher | cmp -s - "$NM_DISPATCHER_FILE"; then
      root_cmd rm -f "$NM_DISPATCHER_FILE"
      removed "hook NetworkManager Canon ($NM_DISPATCHER_FILE)"
    else
      warn "$NM_DISPATCHER_FILE mudou após enable, mantido"
    fi
  fi

  root_cmd rm -rf "$USB_APP_SPOOL_DIR" "$USB_APP_STATE_DIR"
}

do_disable() {
  local index
  if [[ ! -e "$STATE_FILE" ]]; then
    already "nenhum estado aplicado por $SCRIPT_NAME para restaurar"
    return
  fi

  validate_timeouts
  require_command "$PYTHON_BIN"
  require_command "$LPADMIN_BIN"
  require_command "$LPSTAT_BIN"
  require_command "$CUPSDISABLE_BIN"
  require_command "$CUPSREJECT_BIN"
  require_command "$SYSTEMCTL_BIN"
  require_command "$UDEVADM_BIN"

  remove_udev_rule
  remove_mdns_filter
  remove_route_automation
  for index in "${!DUPLICATE_QUEUES[@]}"; do restore_duplicate_queue "$index"; done
  restore_default_printer
  restore_queue_configuration
  restore_queue_readiness
  restore_cups_browsed
  restore_gs_dev
  root_cmd rm -f "$STATE_FILE" "$STATE_RULE_FILE" "$GS_DEV_META_FILE" "$WIFI_PPD_CACHE_FILE" "$WIFI_IP_CACHE_FILE" "$(state_ppd_file "$PRINTER_NAME")" "$(state_ppd_file "${PRINTER_NAME}.managed")"
  for index in "${!DUPLICATE_QUEUES[@]}"; do root_cmd rm -f "$(state_ppd_file "${DUPLICATE_QUEUES[$index]}")" "$(state_ppd_file "${DUPLICATE_QUEUES[$index]}.managed")"; done
}

main() {
  case "${1:-help}" in
    status) do_status ;;
    enable) do_enable ;;
    disable) do_disable ;;
    help|-h|--help) usage ;;
    *) usage >&2; exit 2 ;;
  esac
}

main "$@"
