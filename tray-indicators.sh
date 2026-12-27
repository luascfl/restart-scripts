#!/usr/bin/env bash
# Manages ready-made APT system tray indicators for IceWM:
#   - nm-tray (network)
#   - pnmixer (volume)
#   - blueman-applet (Bluetooth, package blueman)
#   - xfce4-power-manager (battery, brightness, presentation mode)
#
# Subcommands:
#   status   read-only health check ([ok] or [missing] per component)
#   enable   install missing APT packages, configure xfce4-power-manager,
#            update IceWM startup block, and launch applets on DISPLAY
#   disable  stop managed applets, remove startup block, revert managed
#            xfce4-power-manager config (keeps APT packages installed)
#   help     show this usage text
#
# Test overrides:
#   TARGET_HOME, ICEWM_STARTUP, ICEWM_PREFS, ICEWM_THEME_FILE,
#   ICEWM_DARK_THEME, ICEWM_LIGHT_THEME, TRAY_GTK_DIR, TRAY_ICON_THEME_DIR,
#   TRAY_COLOR_SCHEME, XFPM_CONF, STATE_DIR, TRAY_INDICATORS_SKIP_RUNTIME,
#   APT_GET_BIN, XFCONF_QUERY_BIN, PYTHON_BIN
set -euo pipefail

readonly SCRIPT_NAME="$(basename "$0")"
readonly TARGET_HOME="${TARGET_HOME:-$HOME}"
readonly STARTUP_FILE="${ICEWM_STARTUP:-$TARGET_HOME/.icewm/startup}"
readonly PREFS_FILE="${ICEWM_PREFS:-$TARGET_HOME/.icewm/preferences}"
readonly ICEWM_THEME_FILE="${ICEWM_THEME_FILE:-$TARGET_HOME/.icewm/theme}"
readonly ICEWM_DARK_THEME="${ICEWM_DARK_THEME:-Infadel2/default.theme}"
readonly ICEWM_LIGHT_THEME="${ICEWM_LIGHT_THEME:-default/default.theme}"
readonly TRAY_GTK_DIR="${TRAY_GTK_DIR:-$TARGET_HOME/.config/icewm-tray-gtk}"
readonly TRAY_GTK_SETTINGS="$TRAY_GTK_DIR/gtk-3.0/settings.ini"
readonly TRAY_GTK_XFCE_LINK="$TRAY_GTK_DIR/xfce4"
readonly TRAY_GTK_NMTRAY_LINK="$TRAY_GTK_DIR/nm-tray"
readonly TRAY_ICON_THEME_NAME="icewm-tray"
readonly TRAY_ICON_THEME_DIR="${TRAY_ICON_THEME_DIR:-$TARGET_HOME/.local/share/icons/$TRAY_ICON_THEME_NAME}"
readonly TRAY_COLOR_SCHEME="${TRAY_COLOR_SCHEME:-auto}"
readonly XFPM_CONF="${XFPM_CONF:-$TARGET_HOME/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-power-manager.xml}"
readonly STATE_DIR="${STATE_DIR:-$TARGET_HOME/.local/state/lubuntu-optimize}"
readonly STATE_FILE="$STATE_DIR/tray-indicators.state"
readonly XFPM_BACKUP="$STATE_DIR/xfce4-power-manager.xml.orig"
readonly THEME_STATE_FILE="$STATE_DIR/tray-indicators-theme.state"
readonly THEME_BACKUP="$STATE_DIR/icewm-theme.orig"
readonly LEGACY_TRAY_BIN="$TARGET_HOME/.local/bin/tray-indicators"
readonly SKIP_RUNTIME="${TRAY_INDICATORS_SKIP_RUNTIME:-0}"
readonly APT_GET_BIN="${APT_GET_BIN:-apt-get}"
readonly XFCONF_QUERY_BIN="${XFCONF_QUERY_BIN:-xfconf-query}"
readonly PYTHON_BIN="${PYTHON_BIN:-python3}"

readonly BEGIN_MARKER="# BEGIN icewm tray indicators"
readonly END_MARKER="# END icewm tray indicators"
readonly XFPM_CHANNEL="xfce4-power-manager"

# Format: binary;apt_package;pgrep_regex;use_tray_gtk;use_qt_gtk3
readonly -a INDICATORS=(
  'nm-tray;nm-tray;(^|/)nm-tray( |$);1;1'
  'pnmixer;pnmixer;(^|/)pnmixer( |$);0;0'
  'blueman-applet;blueman;(^|/)blueman-applet( |$);1;0'
  'xfce4-power-manager;xfce4-power-manager;(^|/)xfce4-power-manager( |$);1;0'
)

# Respect /etc/systemd/logind.conf.d/keep-lid.conf (HandleLidSwitch=ignore, IdleAction=ignore).
# Format: property|xfconf_type|value
readonly -a XFPM_PROPS=(
  '/xfce4-power-manager/show-tray-icon|bool|true'
  '/xfce4-power-manager/logind-handle-lid-switch|bool|true'
  '/xfce4-power-manager/inactivity-on-ac|uint|0'
  '/xfce4-power-manager/inactivity-on-battery|uint|0'
  '/xfce4-power-manager/dpms-enabled|bool|false'
  '/xfce4-power-manager/handle-brightness-keys|bool|true'
  '/xfce4-power-manager/brightness-slider-min-level|int|5'
)

APT_UPDATED=0
PREFS_CHANGED=0
GTK_CONFIG_CHANGED=0
STATUS_FAIL=0
temp_file=""

cleanup() {
  [[ -z "$temp_file" ]] || rm -f -- "$temp_file"
}
trap cleanup EXIT

already() { printf 'ja ok: %s\n' "$*"; }
applied() { printf 'aplicado: %s\n' "$*"; }
removed() { printf 'removido: %s\n' "$*"; }
already_off() { printf 'ja desabilitado: %s\n' "$*"; }
warn() { printf 'aviso: %s\n' "$*" >&2; }
die() {
  printf 'erro: %s\n' "$*" >&2
  exit 1
}

report() {
  if [[ "$1" == ok ]]; then
    printf '[ok] %s\n' "$2"
  else
    printf '[missing] %s: %s\n' "$2" "$3"
    STATUS_FAIL=1
  fi
}

usage() {
  cat <<EOF
Uso: $SCRIPT_NAME status|enable|disable|help

  status   verifica pacotes/binários, configuração do xfce4-power-manager, bloco
           no startup do IceWM e processos em execução (somente leitura)
  enable   instala pacotes APT ausentes (sem Snap), configura o
           xfce4-power-manager respeitando keep-lid.conf, atualiza o bloco no
           startup do IceWM e inicia os indicadores no DISPLAY atual
  disable  para os indicadores gerenciados, remove o bloco do startup e reverte
           a configuração do xfce4-power-manager (mantém os pacotes APT)
  help     mostra esta ajuda

Variáveis de ambiente para testes:
  TARGET_HOME, ICEWM_STARTUP, ICEWM_PREFS, ICEWM_THEME_FILE,
  ICEWM_DARK_THEME, ICEWM_LIGHT_THEME, TRAY_GTK_DIR, TRAY_ICON_THEME_DIR,
  TRAY_COLOR_SCHEME (auto|dark|light), XFPM_CONF, STATE_DIR,
  TRAY_INDICATORS_SKIP_RUNTIME, APT_GET_BIN, XFCONF_QUERY_BIN, PYTHON_BIN
EOF
}

has_cmd() {
  command -v "$1" >/dev/null 2>&1
}

root_cmd() {
  if [[ "${EUID}" -eq 0 ]]; then
    "$@"
    return
  fi

  has_cmd sudo || die "este passo precisa de root e sudo não está disponível"
  if [[ ! -t 0 ]] && ! sudo -n true >/dev/null 2>&1; then
    die "sudo requer senha interativa; execute '$SCRIPT_NAME enable' em um terminal visível"
  fi
  sudo "$@"
}

# ---------------------------------------------------------------------------
# Pacotes APT
# ---------------------------------------------------------------------------

ensure_apt_updated_once() {
  [[ "$APT_UPDATED" -eq 0 ]] || return 0
  root_cmd "$APT_GET_BIN" update
  APT_UPDATED=1
}

ensure_packages() {
  local spec bin pkg pat use_tray_gtk use_qt_gtk3
  local -a missing_pkgs=() missing_bins=()

  for spec in "${INDICATORS[@]}"; do
    IFS=';' read -r bin pkg pat use_tray_gtk use_qt_gtk3 <<<"$spec"
    if has_cmd "$bin"; then
      already "pacote $pkg ($bin)"
    else
      missing_pkgs+=("$pkg")
      missing_bins+=("$bin")
    fi
  done

  [[ "${#missing_pkgs[@]}" -gt 0 ]] || return 0

  has_cmd "$APT_GET_BIN" || die "$APT_GET_BIN não encontrado para instalar: ${missing_pkgs[*]}"
  ensure_apt_updated_once
  root_cmd env DEBIAN_FRONTEND=noninteractive "$APT_GET_BIN" install -y --no-install-recommends "${missing_pkgs[@]}"

  local i
  for i in "${!missing_pkgs[@]}"; do
    bin="${missing_bins[$i]}"
    pkg="${missing_pkgs[$i]}"
    has_cmd "$bin" || die "instalação de $pkg não disponibilizou $bin"
    applied "pacote $pkg instalado ($bin)"
  done
}

# ---------------------------------------------------------------------------
# Configuração do xfce4-power-manager (xfconf-query ao vivo ou XML em disco)
# ---------------------------------------------------------------------------

xfpm_use_xfconf() {
  [[ "$SKIP_RUNTIME" != 1 ]] || return 1
  [[ "$TARGET_HOME" == "$HOME" ]] || return 1
  has_cmd "$XFCONF_QUERY_BIN" || return 1
  "$XFCONF_QUERY_BIN" -l >/dev/null 2>&1
}

xfpm_xml_check() {
  "$PYTHON_BIN" - "$XFPM_CONF" "${XFPM_PROPS[@]}" <<'PY'
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

conf_path = Path(sys.argv[1])
specs = [arg.split("|", 2) for arg in sys.argv[2:]]

if not conf_path.is_file():
    sys.exit(1)

try:
    tree = ET.parse(conf_path)
    root = tree.getroot()
except ET.ParseError:
    sys.exit(1)

if root.tag != "channel" or root.attrib.get("name") != "xfce4-power-manager":
    sys.exit(1)

def get_prop(path):
    parts = [p for p in path.split("/") if p]
    node = root
    for part in parts:
        found = None
        for child in node:
            if child.tag == "property" and child.attrib.get("name") == part:
                found = child
                break
        if found is None:
            return None
        node = found
    return node.attrib.get("type"), node.attrib.get("value")

for prop, ptype, pval in specs:
    actual = get_prop(prop)
    if actual != (ptype, pval):
        sys.exit(1)
sys.exit(0)
PY
}

xfpm_xml_write() {
  local parent_dir
  parent_dir="$(dirname -- "$XFPM_CONF")"
  mkdir -p -- "$parent_dir"
  temp_file="$(mktemp "${XFPM_CONF}.tmp.XXXXXX")"

  "$PYTHON_BIN" - "$XFPM_CONF" "$temp_file" "${XFPM_PROPS[@]}" <<'PY'
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

conf_path = Path(sys.argv[1])
out_path = Path(sys.argv[2])
specs = [arg.split("|", 2) for arg in sys.argv[3:]]

root = None
if conf_path.is_file():
    try:
        parsed = ET.parse(conf_path).getroot()
        if parsed.tag == "channel" and parsed.attrib.get("name") == "xfce4-power-manager":
            root = parsed
    except ET.ParseError:
        root = None

if root is None:
    root = ET.Element("channel", {"name": "xfce4-power-manager", "version": "1.0"})

for prop, ptype, pval in specs:
    parts = [p for p in prop.split("/") if p]
    node = root
    for idx, part in enumerate(parts):
        found = None
        for child in node:
            if child.tag == "property" and child.attrib.get("name") == part:
                found = child
                break
        if found is None:
            if idx == len(parts) - 1:
                found = ET.SubElement(node, "property", {"name": part, "type": ptype, "value": pval})
            else:
                found = ET.SubElement(node, "property", {"name": part, "type": "empty"})
        elif idx == len(parts) - 1:
            found.attrib["type"] = ptype
            found.attrib["value"] = pval
        node = found

ET.indent(root, space="  ")
xml_text = '<?xml version="1.1" encoding="UTF-8"?>\n\n' + ET.tostring(root, encoding="unicode") + "\n"
out_path.write_text(xml_text, encoding="utf-8")
PY

  chmod 0644 "$temp_file"
  mv -f -- "$temp_file" "$XFPM_CONF"
  temp_file=""
}

xfpm_xfconf_get() {
  local prop="$1"
  "$XFCONF_QUERY_BIN" -c "$XFPM_CHANNEL" -p "$prop" 2>/dev/null || true
}

xfpm_xfconf_matches() {
  local spec prop ptype pval actual
  for spec in "${XFPM_PROPS[@]}"; do
    IFS='|' read -r prop ptype pval <<<"$spec"
    if ! "$XFCONF_QUERY_BIN" -c "$XFPM_CHANNEL" -p "$prop" >/dev/null 2>&1; then
      return 1
    fi
    actual="$(xfpm_xfconf_get "$prop")"
    [[ "$actual" == "$pval" ]] || return 1
  done
  return 0
}

xfpm_config_matches() {
  if xfpm_use_xfconf; then
    xfpm_xfconf_matches
  else
    xfpm_xml_check
  fi
}

snapshot_xfpm_state() {
  [[ ! -f "$STATE_FILE" ]] || return 0
  mkdir -p -- "$STATE_DIR"
  if [[ -f "$XFPM_CONF" ]]; then
    cp -p -- "$XFPM_CONF" "$XFPM_BACKUP"
    printf 'xfpm_conf_existed=1\n' >"$STATE_FILE"
  else
    printf 'xfpm_conf_existed=0\n' >"$STATE_FILE"
  fi
}

apply_xfpm_config() {
  local changed=0 spec prop ptype pval actual

  snapshot_xfpm_state

  if xfpm_use_xfconf; then
    for spec in "${XFPM_PROPS[@]}"; do
      IFS='|' read -r prop ptype pval <<<"$spec"
      if "$XFCONF_QUERY_BIN" -c "$XFPM_CHANNEL" -p "$prop" >/dev/null 2>&1; then
        actual="$(xfpm_xfconf_get "$prop")"
        [[ "$actual" != "$pval" ]] || continue
        if ! "$XFCONF_QUERY_BIN" -c "$XFPM_CHANNEL" -p "$prop" -t "$ptype" -s "$pval" >/dev/null 2>&1; then
          "$XFCONF_QUERY_BIN" -c "$XFPM_CHANNEL" -p "$prop" -r >/dev/null 2>&1 || true
          "$XFCONF_QUERY_BIN" -c "$XFPM_CHANNEL" -p "$prop" -n -t "$ptype" -s "$pval" >/dev/null
        fi
      else
        "$XFCONF_QUERY_BIN" -c "$XFPM_CHANNEL" -p "$prop" -n -t "$ptype" -s "$pval" >/dev/null
      fi
      changed=1
    done
    if [[ "$changed" -eq 1 ]]; then
      applied "configuração do xfce4-power-manager via xfconf-query"
    else
      already "configuração do xfce4-power-manager via xfconf-query"
    fi
  else
    if xfpm_xml_check; then
      already "configuração do xfce4-power-manager ($XFPM_CONF)"
    else
      xfpm_xml_write
      xfpm_xml_check || die "falha ao validar $XFPM_CONF após gravação"
      applied "configuração do xfce4-power-manager ($XFPM_CONF)"
    fi
  fi
}

revert_xfpm_config() {
  local existed=""
  if [[ ! -f "$STATE_FILE" ]]; then
    already_off "configuração do xfce4-power-manager"
    return 0
  fi

  existed="$(sed -n 's/^xfpm_conf_existed=//p' "$STATE_FILE" | head -n 1)"

  if [[ "$existed" == "1" && -f "$XFPM_BACKUP" ]]; then
    mkdir -p -- "$(dirname -- "$XFPM_CONF")"
    cp -p -- "$XFPM_BACKUP" "$XFPM_CONF"
    rm -f -- "$XFPM_BACKUP" "$STATE_FILE"
    if xfpm_use_xfconf; then
      "$XFCONF_QUERY_BIN" -c "$XFPM_CHANNEL" -p /xfce4-power-manager/show-tray-icon -s false >/dev/null 2>&1 || true
    fi
    removed "configuração do xfce4-power-manager restaurada do backup"
  else
    if xfpm_use_xfconf; then
      "$XFCONF_QUERY_BIN" -c "$XFPM_CHANNEL" -p /xfce4-power-manager/show-tray-icon -s false >/dev/null 2>&1 || true
    fi
    rm -f -- "$XFPM_CONF" "$XFPM_BACKUP" "$STATE_FILE"
    removed "configuração gerenciada do xfce4-power-manager ($XFPM_CONF)"
  fi
}

# ---------------------------------------------------------------------------
# Tema GTK3 isolado da tray (ícones nítidos + modo escuro/claro automático)
# ---------------------------------------------------------------------------

resolve_color_scheme() {
  case "$TRAY_COLOR_SCHEME" in
    dark|light)
      printf '%s\n' "$TRAY_COLOR_SCHEME"
      return 0
      ;;
    auto) ;;
    *)
      die "valor inválido para TRAY_COLOR_SCHEME: '$TRAY_COLOR_SCHEME' (use auto, dark ou light)"
      ;;
  esac

  if [[ "$SKIP_RUNTIME" != 1 && "$TARGET_HOME" == "$HOME" ]] && has_cmd gsettings; then
    local gs
    gs="$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null || true)"
    case "$gs" in
      *prefer-dark*)
        printf 'dark\n'
        return 0
        ;;
      *prefer-light*)
        printf 'light\n'
        return 0
        ;;
    esac
  fi

  local sys_ini="$TARGET_HOME/.config/gtk-3.0/settings.ini"
  if [[ -f "$sys_ini" ]] && grep -qiE '^gtk-application-prefer-dark-theme[[:space:]]*=[[:space:]]*(1|true)$|^gtk-theme-name[[:space:]]*=[[:space:]]*.*dark' "$sys_ini"; then
    printf 'dark\n'
  else
    printf 'light\n'
  fi
}

gen_tray_gtk_settings() {
  local scheme gtk_theme prefer_dark
  scheme="$(resolve_color_scheme)"
  if [[ "$scheme" == "dark" ]]; then
    gtk_theme="Breeze-Dark"
    prefer_dark="1"
  else
    gtk_theme="Breeze"
    prefer_dark="0"
  fi
  cat <<EOF
# Managed by tray-indicators.sh for crisp icons and automatic dark/light menus on IceWM.
[Settings]
gtk-theme-name = $gtk_theme
gtk-application-prefer-dark-theme = $prefer_dark
gtk-icon-theme-name = $TRAY_ICON_THEME_NAME
gtk-font-name = Ubuntu 11
gtk-cursor-theme-name = breeze_cursors
gtk-cursor-theme-size = 16
EOF
}

tray_gtk_config_matches() {
  [[ -f "$TRAY_GTK_SETTINGS" ]] &&
    gen_tray_gtk_settings | cmp -s - "$TRAY_GTK_SETTINGS" &&
    [[ -L "$TRAY_GTK_XFCE_LINK" ]] &&
    [[ "$(readlink -- "$TRAY_GTK_XFCE_LINK")" == "$TARGET_HOME/.config/xfce4" ]] &&
    [[ -L "$TRAY_GTK_NMTRAY_LINK" ]] &&
    [[ "$(readlink -- "$TRAY_GTK_NMTRAY_LINK")" == "$TARGET_HOME/.config/nm-tray" ]]
}

ensure_tray_gtk_config() {
  if tray_gtk_config_matches; then
    already "tema GTK da tray ($TRAY_GTK_SETTINGS)"
    return 0
  fi

  mkdir -p -- "$(dirname -- "$TRAY_GTK_SETTINGS")"
  temp_file="$(mktemp "${TRAY_GTK_SETTINGS}.tmp.XXXXXX")"
  gen_tray_gtk_settings >"$temp_file"
  chmod 0644 "$temp_file"
  mv -f -- "$temp_file" "$TRAY_GTK_SETTINGS"
  temp_file=""

  ln -sfn -- "$TARGET_HOME/.config/xfce4" "$TRAY_GTK_XFCE_LINK"
  ln -sfn -- "$TARGET_HOME/.config/nm-tray" "$TRAY_GTK_NMTRAY_LINK"
  tray_gtk_config_matches || die "falha ao validar $TRAY_GTK_SETTINGS"
  GTK_CONFIG_CHANGED=1
  applied "tema GTK da tray ($TRAY_GTK_SETTINGS, modo=$(resolve_color_scheme))"
}

remove_tray_gtk_config() {
  if [[ ! -d "$TRAY_GTK_DIR" && ! -e "$TRAY_GTK_SETTINGS" && ! -L "$TRAY_GTK_XFCE_LINK" && ! -L "$TRAY_GTK_NMTRAY_LINK" ]]; then
    already_off "tema GTK da tray"
    return 0
  fi

  rm -f -- "$TRAY_GTK_SETTINGS" "$TRAY_GTK_XFCE_LINK" "$TRAY_GTK_NMTRAY_LINK"
  rmdir -- "$TRAY_GTK_DIR/gtk-3.0" 2>/dev/null || true
  rmdir -- "$TRAY_GTK_DIR" 2>/dev/null || true
  removed "tema GTK da tray ($TRAY_GTK_DIR)"
}

# ---------------------------------------------------------------------------
# Tema de ícones icewm-tray (bateria no estilo barra vertical do IceAPM)
# ---------------------------------------------------------------------------

tray_icon_theme_sync() {
  local mode="$1"
  "$PYTHON_BIN" - "$TRAY_ICON_THEME_DIR" "$mode" <<'PY'
import os
import struct
import sys
import zlib
from pathlib import Path

theme_dir = Path(sys.argv[1])
mode = sys.argv[2]
status_dir = theme_dir / "24x24" / "status"
index_path = theme_dir / "index.theme"

INDEX_TEXT = """[Icon Theme]
Name=IceWM Tray
Comment=IceWM APM-style battery icons inheriting Adwaita
Inherits=Adwaita
Directories=24x24/status

[24x24/status]
Size=24
Context=Status
Type=Scalable
MinSize=16
MaxSize=64
""".encode("utf-8")

BORDER = (16, 16, 36, 255)      # #101024
BG = (24, 24, 56, 255)          # #181838
GREEN = (0, 255, 0, 255)        # #00ff00 (charging / AC / charged)
YELLOW = (255, 255, 0, 255)     # #ffff00 (discharging)
RED = (255, 48, 48, 255)        # #ff3030 (critical low discharging)
TRANSPARENT = (0, 0, 0, 0)


def png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def render_apm_png(pct: int, color: tuple[int, int, int, int], min_bar: int = 0) -> bytes:
    width, height = 24, 24
    fill_h = round(18 * pct / 100)
    if min_bar > 0 and fill_h < min_bar:
        fill_h = min_bar
    elif pct > 0 and fill_h < 1:
        fill_h = 1
    if fill_h > 18:
        fill_h = 18
    fill_top = 21 - fill_h

    raw = bytearray()
    for y in range(height):
        raw.append(0)  # filter byte: None
        for x in range(width):
            if 6 <= x <= 17 and 2 <= y <= 21:
                if x in (6, 17) or y in (2, 21):
                    px = BORDER
                elif fill_h > 0 and fill_top <= y <= 20:
                    px = color
                else:
                    px = BG
            else:
                px = TRANSPARENT
            raw.extend(px)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=9)
    return (
        b"\x89PNG\r\n\x1a\n"
        + png_chunk(b"IHDR", ihdr)
        + png_chunk(b"IDAT", idat)
        + png_chunk(b"IEND", b"")
    )


def build_expected_icons() -> dict[str, bytes]:
    cache: dict[tuple[int, tuple[int, int, int, int], int], bytes] = {}

    def get(pct: int, color: tuple[int, int, int, int], min_bar: int = 0) -> bytes:
        key = (pct, color, min_bar)
        if key not in cache:
            cache[key] = render_apm_png(pct, color, min_bar)
        return cache[key]

    icons: dict[str, bytes] = {}

    def add_pair(base: str, data: bytes) -> None:
        icons[f"{base}-symbolic.png"] = data
        icons[f"{base}.png"] = data

    for level in range(0, 101, 10):
        dis_color = RED if level <= 10 else YELLOW
        add_pair(f"battery-level-{level}", get(level, dis_color, 0))
        add_pair(f"battery-level-{level}-charging", get(level, GREEN, 1))

    add_pair("battery-level-100-charged", get(100, GREEN, 0))

    semantics = {
        "battery-empty": (0, RED, 0),
        "battery-empty-charging": (10, GREEN, 1),
        "battery-caution": (15, RED, 0),
        "battery-caution-charging": (20, GREEN, 1),
        "battery-low": (30, YELLOW, 0),
        "battery-low-charging": (35, GREEN, 1),
        "battery-good": (65, YELLOW, 0),
        "battery-good-charging": (65, GREEN, 1),
        "battery-full": (95, YELLOW, 0),
        "battery-full-charging": (95, GREEN, 1),
        "battery-full-charged": (100, GREEN, 0),
        "ac-adapter": (100, GREEN, 0),
        "battery-missing": (0, BG, 0),
    }
    for base, (pct, color, min_bar) in semantics.items():
        add_pair(base, get(pct, color, min_bar))

    return icons


def atomic_write(path: Path, content: bytes) -> None:
    tmp = path.with_name(f".{path.name}.tmp.{os.getpid()}")
    tmp.write_bytes(content)
    os.chmod(tmp, 0o644)
    tmp.replace(path)


expected_icons = build_expected_icons()

if mode == "check":
    if not index_path.is_file() or index_path.read_bytes() != INDEX_TEXT:
        sys.exit(1)
    for name, data in expected_icons.items():
        p = status_dir / name
        if not p.is_file() or p.read_bytes() != data:
            sys.exit(1)
    sys.exit(0)

if mode == "apply":
    changed = False
    status_dir.mkdir(parents=True, exist_ok=True)
    if not index_path.is_file() or index_path.read_bytes() != INDEX_TEXT:
        atomic_write(index_path, INDEX_TEXT)
        changed = True
    for name, data in expected_icons.items():
        p = status_dir / name
        if not p.is_file() or p.read_bytes() != data:
            atomic_write(p, data)
            changed = True
    print("changed" if changed else "unchanged")
    sys.exit(0)

if mode == "clean":
    removed_any = False
    for name in expected_icons:
        p = status_dir / name
        if p.exists() or p.is_symlink():
            p.unlink()
            removed_any = True
    for extra in (index_path, theme_dir / "icon-theme.cache"):
        if extra.exists() or extra.is_symlink():
            extra.unlink()
            removed_any = True
    for d in (status_dir, theme_dir / "24x24", theme_dir):
        try:
            d.rmdir()
            removed_any = True
        except OSError:
            pass
    print("removed" if removed_any else "absent")
    sys.exit(0)

raise SystemExit(f"invalid mode: {mode}")
PY
}

tray_icon_theme_matches() {
  tray_icon_theme_sync check
}

ensure_tray_icon_theme() {
  local result
  result="$(tray_icon_theme_sync apply)"
  if [[ "$result" == "changed" ]]; then
    if has_cmd gtk-update-icon-cache; then
      gtk-update-icon-cache -f -t "$TRAY_ICON_THEME_DIR" >/dev/null 2>&1 || true
    fi
    GTK_CONFIG_CHANGED=1
    applied "tema de ícones IceWM APM ($TRAY_ICON_THEME_DIR)"
  else
    already "tema de ícones IceWM APM ($TRAY_ICON_THEME_DIR)"
  fi
}

remove_tray_icon_theme() {
  local result
  result="$(tray_icon_theme_sync clean)"
  if [[ "$result" == "removed" ]]; then
    removed "tema de ícones IceWM APM ($TRAY_ICON_THEME_DIR)"
  else
    already_off "tema de ícones IceWM APM"
  fi
}

# ---------------------------------------------------------------------------
# Bloco gerenciado no startup do IceWM
# ---------------------------------------------------------------------------

gen_startup_block() {
  cat <<EOF
$BEGIN_MARKER
sync_icewm_tray_gtk_theme() {
  _theme='Breeze'
  _dark=0
  _icewm_theme='$ICEWM_LIGHT_THEME'
  _scheme="\$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null || true)"
  case "\$_scheme" in
    *prefer-dark*) _theme='Breeze-Dark'; _dark=1; _icewm_theme='$ICEWM_DARK_THEME' ;;
    *prefer-light*) _theme='Breeze'; _dark=0; _icewm_theme='$ICEWM_LIGHT_THEME' ;;
    *) grep -qiE '^gtk-application-prefer-dark-theme[[:space:]]*=[[:space:]]*(1|true)\$|^gtk-theme-name[[:space:]]*=[[:space:]]*.*dark' '$TARGET_HOME/.config/gtk-3.0/settings.ini' 2>/dev/null && { _theme='Breeze-Dark'; _dark=1; _icewm_theme='$ICEWM_DARK_THEME'; } || true ;;
  esac
  mkdir -p '$TRAY_GTK_DIR/gtk-3.0'
  printf '# Managed by tray-indicators.sh for crisp icons and automatic dark/light menus on IceWM.\n[Settings]\ngtk-theme-name = %s\ngtk-application-prefer-dark-theme = %s\ngtk-icon-theme-name = $TRAY_ICON_THEME_NAME\ngtk-font-name = Ubuntu 11\ngtk-cursor-theme-name = breeze_cursors\ngtk-cursor-theme-size = 16\n' "\$_theme" "\$_dark" >'$TRAY_GTK_SETTINGS'
  ln -sfn '$TARGET_HOME/.config/xfce4' '$TRAY_GTK_XFCE_LINK'
  ln -sfn '$TARGET_HOME/.config/nm-tray' '$TRAY_GTK_NMTRAY_LINK'
  mkdir -p "\$(dirname -- '$ICEWM_THEME_FILE')"
  printf 'Theme="%s"\n' "\$_icewm_theme" >'$ICEWM_THEME_FILE'
}
start_icewm_tray_indicator() {
  _bin="\$1"
  _pat="\$2"
  _xdg_cfg="\$3"
  _qt_theme="\$4"
  command -v "\$_bin" >/dev/null 2>&1 || return 0
  pgrep -f "\$_pat" >/dev/null 2>&1 && return 0
  _attempt=1
  while [ "\$_attempt" -le 4 ]; do
    if command -v setsid >/dev/null 2>&1; then
      if [ -n "\$_xdg_cfg" ] && [ -n "\$_qt_theme" ]; then
        QT_QPA_PLATFORMTHEME="\$_qt_theme" XDG_CONFIG_HOME="\$_xdg_cfg" setsid -f "\$_bin" </dev/null >/dev/null 2>&1
      elif [ -n "\$_xdg_cfg" ]; then
        XDG_CONFIG_HOME="\$_xdg_cfg" setsid -f "\$_bin" </dev/null >/dev/null 2>&1
      else
        setsid -f "\$_bin" </dev/null >/dev/null 2>&1
      fi
    elif [ -n "\$_xdg_cfg" ] && [ -n "\$_qt_theme" ]; then
      QT_QPA_PLATFORMTHEME="\$_qt_theme" XDG_CONFIG_HOME="\$_xdg_cfg" nohup "\$_bin" </dev/null >/dev/null 2>&1 &
    elif [ -n "\$_xdg_cfg" ]; then
      XDG_CONFIG_HOME="\$_xdg_cfg" nohup "\$_bin" </dev/null >/dev/null 2>&1 &
    else
      nohup "\$_bin" </dev/null >/dev/null 2>&1 &
    fi
    sleep 2
    pgrep -f "\$_pat" >/dev/null 2>&1 && return 0
    _attempt=\$((_attempt + 1))
  done
}
sync_icewm_tray_gtk_theme
start_icewm_tray_indicator 'nm-tray' '(^|/)nm-tray( |\$)' '$TRAY_GTK_DIR' 'gtk3'
start_icewm_tray_indicator 'pnmixer' '(^|/)pnmixer( |\$)' '' ''
start_icewm_tray_indicator 'blueman-applet' '(^|/)blueman-applet( |\$)' '$TRAY_GTK_DIR' ''
start_icewm_tray_indicator 'xfce4-power-manager' '(^|/)xfce4-power-manager( |\$)' '$TRAY_GTK_DIR' ''
$END_MARKER
EOF
}

extract_managed_block() {
  [[ -f "$STARTUP_FILE" ]] || return 0
  awk -v begin="$BEGIN_MARKER" -v end="$END_MARKER" '
    $0 == begin { inside = 1 }
    inside { print }
    inside && $0 == end { inside = 0 }
  ' "$STARTUP_FILE"
}

startup_block_matches() {
  [[ "$(extract_managed_block)" == "$(gen_startup_block)" ]]
}

startup_block_present() {
  [[ -n "$(extract_managed_block)" ]]
}

legacy_block_present() {
  [[ -f "$STARTUP_FILE" ]] && grep -qE '^# Start tray applets in IceWM native tray\.$|^start_tray_applet (nm-tray|pnmixer)$' "$STARTUP_FILE"
}

# Removes both the managed block and the legacy unmarked nm-tray/pnmixer block,
# leaving unrelated startup entries intact.
strip_blocks() {
  awk -v begin="$BEGIN_MARKER" -v end="$END_MARKER" '
    $0 == begin { in_managed = 1; next }
    in_managed {
      if ($0 == end) in_managed = 0
      next
    }
    $0 == "# Start tray applets in IceWM native tray." { in_legacy = 1; next }
    in_legacy {
      if ($0 == "start_tray_applet pnmixer") in_legacy = 0
      next
    }
    { lines[++n] = $0 }
    END {
      while (n > 0 && lines[n] == "") n--
      for (i = 1; i <= n; i++) print lines[i]
    }
  ' "$STARTUP_FILE"
}

ensure_startup() {
  local backup_file
  [[ ! -L "$STARTUP_FILE" ]] || die "recusa alterar startup simbólico: $STARTUP_FILE"

  if startup_block_matches && ! legacy_block_present && [[ -x "$STARTUP_FILE" ]]; then
    already "bloco no startup do IceWM ($STARTUP_FILE)"
    return 0
  fi

  mkdir -p -- "$(dirname -- "$STARTUP_FILE")"
  if [[ ! -f "$STARTUP_FILE" ]]; then
    printf '#!/bin/sh\n' >"$STARTUP_FILE"
    chmod 0755 "$STARTUP_FILE"
  fi

  if startup_block_matches && ! legacy_block_present; then
    chmod 0755 "$STARTUP_FILE"
    applied "permissão executável em $STARTUP_FILE"
    return 0
  fi

  backup_file="${STARTUP_FILE}.tray-indicators.orig"
  [[ -e "$backup_file" ]] || cp -- "$STARTUP_FILE" "$backup_file"

  temp_file="$(mktemp "$(dirname -- "$STARTUP_FILE")/.startup.XXXXXX")"
  {
    strip_blocks
    printf '\n'
    gen_startup_block
  } >"$temp_file"
  chmod 0755 "$temp_file"
  sh -n "$temp_file"
  mv -f -- "$temp_file" "$STARTUP_FILE"
  temp_file=""

  startup_block_matches || die "falha ao gravar bloco gerenciado em $STARTUP_FILE"
  applied "bloco no startup do IceWM ($STARTUP_FILE)"
}

remove_startup_block() {
  if ! startup_block_present; then
    already_off "bloco no startup do IceWM"
    return 0
  fi
  [[ ! -L "$STARTUP_FILE" ]] || die "recusa alterar startup simbólico: $STARTUP_FILE"

  temp_file="$(mktemp "$(dirname -- "$STARTUP_FILE")/.startup.XXXXXX")"
  awk -v begin="$BEGIN_MARKER" -v end="$END_MARKER" '
    $0 == begin { in_managed = 1; next }
    in_managed {
      if ($0 == end) in_managed = 0
      next
    }
    { lines[++n] = $0 }
    END {
      while (n > 0 && lines[n] == "") n--
      for (i = 1; i <= n; i++) print lines[i]
    }
  ' "$STARTUP_FILE" >"$temp_file"
  chmod --reference="$STARTUP_FILE" "$temp_file"
  sh -n "$temp_file"
  mv -f -- "$temp_file" "$STARTUP_FILE"
  temp_file=""
  removed "bloco no startup do IceWM ($STARTUP_FILE)"
}

remove_legacy_custom_bin() {
  if [[ -f "$LEGACY_TRAY_BIN" ]] && grep -q 'BRIGHTNESS_ARGV_MARKER' "$LEGACY_TRAY_BIN"; then
    rm -f -- "$LEGACY_TRAY_BIN"
    removed "binário legado $LEGACY_TRAY_BIN"
  fi
}

# ---------------------------------------------------------------------------
# Preferências do IceWM (oculta a barrinha nativa IceAPM)
# ---------------------------------------------------------------------------

gen_prefs_block() {
  cat <<EOF
$BEGIN_MARKER
TaskBarShowAPMAuto=0
TaskBarShowAPMStatus=0
$END_MARKER
EOF
}

extract_prefs_block() {
  [[ -f "$PREFS_FILE" ]] || return 0
  awk -v begin="$BEGIN_MARKER" -v end="$END_MARKER" '
    $0 == begin { inside = 1 }
    inside { print }
    inside && $0 == end { inside = 0 }
  ' "$PREFS_FILE"
}

prefs_block_matches() {
  [[ "$(extract_prefs_block)" == "$(gen_prefs_block)" ]]
}

prefs_block_present() {
  [[ -n "$(extract_prefs_block)" ]]
}

strip_prefs_block() {
  awk -v begin="$BEGIN_MARKER" -v end="$END_MARKER" '
    $0 == begin { in_managed = 1; next }
    in_managed {
      if ($0 == end) in_managed = 0
      next
    }
    { lines[++n] = $0 }
    END {
      while (n > 0 && lines[n] == "") n--
      for (i = 1; i <= n; i++) print lines[i]
    }
  ' "$PREFS_FILE"
}

ensure_prefs() {
  local backup_file
  [[ ! -L "$PREFS_FILE" ]] || die "recusa alterar preferências simbólicas: $PREFS_FILE"

  if prefs_block_matches; then
    already "preferências do IceWM sem bateria nativa ($PREFS_FILE)"
    return 0
  fi

  mkdir -p -- "$(dirname -- "$PREFS_FILE")"
  [[ -f "$PREFS_FILE" ]] || : >"$PREFS_FILE"

  backup_file="${PREFS_FILE}.tray-indicators.orig"
  [[ -e "$backup_file" ]] || cp -- "$PREFS_FILE" "$backup_file"

  temp_file="$(mktemp "$(dirname -- "$PREFS_FILE")/.preferences.XXXXXX")"
  if [[ -s "$PREFS_FILE" ]]; then
    strip_prefs_block >"$temp_file"
    if [[ -s "$temp_file" ]]; then
      printf '\n' >>"$temp_file"
    fi
  fi
  gen_prefs_block >>"$temp_file"
  chmod 0644 "$temp_file"
  mv -f -- "$temp_file" "$PREFS_FILE"
  temp_file=""

  prefs_block_matches || die "falha ao gravar bloco gerenciado em $PREFS_FILE"
  PREFS_CHANGED=1
  applied "preferências do IceWM sem bateria nativa ($PREFS_FILE)"
}

remove_prefs_block() {
  if ! prefs_block_present; then
    already_off "preferências do IceWM"
    return 0
  fi
  [[ ! -L "$PREFS_FILE" ]] || die "recusa alterar preferências simbólicas: $PREFS_FILE"

  temp_file="$(mktemp "$(dirname -- "$PREFS_FILE")/.preferences.XXXXXX")"
  strip_prefs_block >"$temp_file"
  chmod --reference="$PREFS_FILE" "$temp_file"
  mv -f -- "$temp_file" "$PREFS_FILE"
  temp_file=""
  PREFS_CHANGED=1
  removed "bloco de preferências do IceWM ($PREFS_FILE)"
}

gen_icewm_theme() {
  local scheme
  scheme="$(resolve_color_scheme)"
  if [[ "$scheme" == "dark" ]]; then
    printf 'Theme="%s"\n' "$ICEWM_DARK_THEME"
  else
    printf 'Theme="%s"\n' "$ICEWM_LIGHT_THEME"
  fi
}

icewm_theme_matches() {
  [[ -f "$ICEWM_THEME_FILE" ]] && gen_icewm_theme | cmp -s - "$ICEWM_THEME_FILE"
}

ensure_icewm_theme() {
  [[ ! -L "$ICEWM_THEME_FILE" ]] || die "recusa alterar tema simbólico: $ICEWM_THEME_FILE"

  if icewm_theme_matches; then
    already "tema do IceWM ($ICEWM_THEME_FILE)"
    return 0
  fi

  mkdir -p -- "$STATE_DIR" "$(dirname -- "$ICEWM_THEME_FILE")"
  if [[ ! -f "$THEME_STATE_FILE" ]]; then
    if [[ -f "$ICEWM_THEME_FILE" ]]; then
      cp -p -- "$ICEWM_THEME_FILE" "$THEME_BACKUP"
      printf 'icewm_theme_existed=1\n' >"$THEME_STATE_FILE"
    else
      printf 'icewm_theme_existed=0\n' >"$THEME_STATE_FILE"
    fi
  fi

  temp_file="$(mktemp "$(dirname -- "$ICEWM_THEME_FILE")/.theme.XXXXXX")"
  gen_icewm_theme >"$temp_file"
  chmod 0644 "$temp_file"
  mv -f -- "$temp_file" "$ICEWM_THEME_FILE"
  temp_file=""

  icewm_theme_matches || die "falha ao validar $ICEWM_THEME_FILE"
  PREFS_CHANGED=1
  applied "tema do IceWM ($ICEWM_THEME_FILE, modo=$(resolve_color_scheme))"
}

revert_icewm_theme() {
  local existed=""
  if [[ ! -f "$THEME_STATE_FILE" ]]; then
    already_off "tema do IceWM"
    return 0
  fi

  existed="$(sed -n 's/^icewm_theme_existed=//p' "$THEME_STATE_FILE" | head -n 1)"
  if [[ "$existed" == "1" && -f "$THEME_BACKUP" ]]; then
    mkdir -p -- "$(dirname -- "$ICEWM_THEME_FILE")"
    cp -p -- "$THEME_BACKUP" "$ICEWM_THEME_FILE"
  else
    rm -f -- "$ICEWM_THEME_FILE"
  fi
  rm -f -- "$THEME_BACKUP" "$THEME_STATE_FILE"
  PREFS_CHANGED=1
  removed "tema do IceWM revertido ($ICEWM_THEME_FILE)"
}

reload_icewm_if_needed() {
  if [[ "$PREFS_CHANGED" -eq 1 && "$SKIP_RUNTIME" != 1 && -n "${DISPLAY:-}" ]] &&
     has_cmd icewm && pgrep -x icewm >/dev/null 2>&1; then
    icewm --restart >/dev/null 2>&1 || true
    sleep 1
    applied "IceWM recarregado (icewm --restart)"
  fi
}

# ---------------------------------------------------------------------------
# Processos em execução (X11)
# ---------------------------------------------------------------------------

applet_running() {
  local pat="$1"
  pgrep -f "$pat" >/dev/null 2>&1
}

wait_for_applet() {
  local pat="$1" attempt=1
  while [[ "$attempt" -le 16 ]]; do
    applet_running "$pat" && return 0
    sleep 0.25
    attempt=$((attempt + 1))
  done
  return 1
}

wait_for_applet_exit() {
  local pat="$1" attempt=1
  while [[ "$attempt" -le 16 ]]; do
    applet_running "$pat" || return 0
    sleep 0.25
    attempt=$((attempt + 1))
  done
  return 1
}

applet_has_tray_env() {
  local pat="$1" use_tray_gtk="$2" use_qt_gtk3="$3" pid
  pid="$(pgrep -f "$pat" | head -n 1 || true)"
  [[ -n "$pid" && -r "/proc/$pid/environ" ]] || return 1
  if [[ "$use_tray_gtk" == 1 ]]; then
    tr '\0' '\n' <"/proc/$pid/environ" | grep -qxF "XDG_CONFIG_HOME=$TRAY_GTK_DIR" || return 1
  fi
  if [[ "$use_qt_gtk3" == 1 ]]; then
    tr '\0' '\n' <"/proc/$pid/environ" | grep -qxF "QT_QPA_PLATFORMTHEME=gtk3" || return 1
  fi
  return 0
}

stop_single_applet() {
  local bin="$1" pat="$2"
  if [[ "$bin" == "xfce4-power-manager" ]] && has_cmd xfce4-power-manager; then
    xfce4-power-manager --quit >/dev/null 2>&1 || true
    wait_for_applet_exit "$pat" || true
  fi
  if applet_running "$pat"; then
    pkill -f "$pat" || true
    wait_for_applet_exit "$pat" || true
  fi
  if [[ "$bin" == "blueman-applet" ]] && applet_running '(^|/)blueman-tray( |$)'; then
    pkill -f '(^|/)blueman-tray( |$)' || true
    wait_for_applet_exit '(^|/)blueman-tray( |$)' || true
  fi
}

start_applets() {
  if [[ "$SKIP_RUNTIME" == 1 || -z "${DISPLAY:-}" ]]; then
    return 0
  fi

  local spec bin pkg pat use_tray_gtk use_qt_gtk3 restarted
  for spec in "${INDICATORS[@]}"; do
    IFS=';' read -r bin pkg pat use_tray_gtk use_qt_gtk3 <<<"$spec"
    restarted=0
    if applet_running "$pat"; then
      if [[ "$use_tray_gtk" == 1 || "$use_qt_gtk3" == 1 ]] &&
         { [[ "$GTK_CONFIG_CHANGED" -eq 1 ]] || ! applet_has_tray_env "$pat" "$use_tray_gtk" "$use_qt_gtk3"; }; then
        stop_single_applet "$bin" "$pat"
        restarted=1
      else
        already "$bin em execução"
        continue
      fi
    fi

    if has_cmd setsid; then
      if [[ "$use_tray_gtk" == 1 && "$use_qt_gtk3" == 1 ]]; then
        QT_QPA_PLATFORMTHEME=gtk3 XDG_CONFIG_HOME="$TRAY_GTK_DIR" setsid -f "$bin" </dev/null >/dev/null 2>&1
      elif [[ "$use_tray_gtk" == 1 ]]; then
        XDG_CONFIG_HOME="$TRAY_GTK_DIR" setsid -f "$bin" </dev/null >/dev/null 2>&1
      else
        setsid -f "$bin" </dev/null >/dev/null 2>&1
      fi
    elif [[ "$use_tray_gtk" == 1 && "$use_qt_gtk3" == 1 ]]; then
      QT_QPA_PLATFORMTHEME=gtk3 XDG_CONFIG_HOME="$TRAY_GTK_DIR" nohup "$bin" </dev/null >/dev/null 2>&1 &
    elif [[ "$use_tray_gtk" == 1 ]]; then
      XDG_CONFIG_HOME="$TRAY_GTK_DIR" nohup "$bin" </dev/null >/dev/null 2>&1 &
    else
      nohup "$bin" </dev/null >/dev/null 2>&1 &
    fi

    if wait_for_applet "$pat"; then
      if [[ "$restarted" -eq 1 ]]; then
        applied "$bin reiniciado com tema da tray"
      else
        applied "$bin iniciado"
      fi
    else
      warn "$bin encerrou imediatamente ao iniciar em DISPLAY=$DISPLAY"
    fi
  done
}

stop_applets() {
  if [[ "$SKIP_RUNTIME" == 1 ]]; then
    return 0
  fi

  local spec bin pkg pat use_tray_gtk use_qt_gtk3
  for spec in "${INDICATORS[@]}"; do
    IFS=';' read -r bin pkg pat use_tray_gtk use_qt_gtk3 <<<"$spec"
    if applet_running "$pat" || { [[ "$bin" == "blueman-applet" ]] && applet_running '(^|/)blueman-tray( |$)'; }; then
      stop_single_applet "$bin" "$pat"
      removed "$bin encerrado"
    else
      already_off "$bin"
    fi
  done
}

# ---------------------------------------------------------------------------
# Subcomandos
# ---------------------------------------------------------------------------

cmd_status() {
  local spec bin pkg pat use_tray_gtk use_qt_gtk3

  for spec in "${INDICATORS[@]}"; do
    IFS=';' read -r bin pkg pat use_tray_gtk use_qt_gtk3 <<<"$spec"
    if has_cmd "$bin"; then
      report ok "binário $bin (pacote $pkg)"
    else
      report missing "binário $bin" "ausente no PATH (pacote $pkg)"
    fi
  done

  if xfpm_config_matches; then
    report ok "configuração do xfce4-power-manager"
  else
    report missing "configuração do xfce4-power-manager" "ausente ou divergente"
  fi

  if tray_icon_theme_matches; then
    report ok "tema de ícones IceWM APM ($TRAY_ICON_THEME_DIR)"
  else
    report missing "tema de ícones IceWM APM" "ausente ou divergente em $TRAY_ICON_THEME_DIR"
  fi

  if tray_gtk_config_matches; then
    report ok "tema GTK da tray ($TRAY_GTK_SETTINGS)"
  else
    report missing "tema GTK da tray" "ausente ou divergente em $TRAY_GTK_SETTINGS"
  fi

  if icewm_theme_matches; then
    report ok "tema do IceWM ($ICEWM_THEME_FILE)"
  else
    report missing "tema do IceWM" "ausente ou divergente em $ICEWM_THEME_FILE"
  fi

  if prefs_block_matches; then
    report ok "preferências do IceWM sem bateria nativa ($PREFS_FILE)"
  else
    report missing "preferências do IceWM sem bateria nativa" "bloco ausente ou divergente em $PREFS_FILE"
  fi

  if startup_block_matches; then
    report ok "bloco no startup do IceWM ($STARTUP_FILE)"
  else
    report missing "bloco no startup do IceWM" "ausente ou divergente em $STARTUP_FILE"
  fi

  if [[ -x "$STARTUP_FILE" ]]; then
    report ok "startup do IceWM executável ($STARTUP_FILE)"
  else
    report missing "startup do IceWM executável" "$STARTUP_FILE não é executável"
  fi

  if legacy_block_present; then
    report missing "bloco legado start_tray_applet" "ainda presente em $STARTUP_FILE"
  else
    report ok "bloco legado start_tray_applet ausente"
  fi

  if [[ "$SKIP_RUNTIME" != 1 && -n "${DISPLAY:-}" ]]; then
    for spec in "${INDICATORS[@]}"; do
      IFS=';' read -r bin pkg pat use_tray_gtk use_qt_gtk3 <<<"$spec"
      if applet_running "$pat"; then
        if [[ "$use_tray_gtk" == 1 || "$use_qt_gtk3" == 1 ]] && ! applet_has_tray_env "$pat" "$use_tray_gtk" "$use_qt_gtk3"; then
          report missing "$bin em execução" "rodando sem variáveis de tema da tray (XDG_CONFIG_HOME/QT_QPA_PLATFORMTHEME)"
        else
          report ok "$bin em execução"
        fi
      else
        report missing "$bin em execução" "processo não encontrado"
      fi
    done
  fi

  return "$STATUS_FAIL"
}

cmd_enable() {
  ensure_packages
  apply_xfpm_config
  ensure_tray_icon_theme
  ensure_tray_gtk_config
  ensure_icewm_theme
  ensure_prefs
  ensure_startup
  remove_legacy_custom_bin
  reload_icewm_if_needed
  start_applets
}

cmd_disable() {
  stop_applets
  remove_startup_block
  remove_prefs_block
  revert_icewm_theme
  remove_tray_gtk_config
  remove_tray_icon_theme
  revert_xfpm_config
  reload_icewm_if_needed
}

main() {
  local command="${1:-help}"
  [[ $# -eq 0 ]] || shift

  case "$command" in
    status) cmd_status ;;
    enable) cmd_enable ;;
    disable) cmd_disable ;;
    help|--help|-h) usage ;;
    *)
      usage >&2
      die "comando inválido: $command"
      ;;
  esac
}

main "$@"
