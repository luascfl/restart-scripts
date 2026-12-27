#!/usr/bin/env bash
# Unified IceWM tray indicator and Dunst notification toolkit:
#   - nm-tray (network)
#   - pnmixer (volume)
#   - blueman-applet (Bluetooth, package blueman)
#   - xfce4-power-manager (battery, brightness, presentation mode)
#   - DiscoverNotifier (software update indicator, package plasma-discover-notifier)
#   - dunst-notify (Dunst history tray icon, popup click config, daemon switch, QTerminal notifier)
#
# Subcommands:
#   status       read-only health check ([ok] or [missing] per component)
#   enable       install missing APT packages, configure applets/Dunst/Discover,
#                update the single IceWM startup block, and launch on DISPLAY
#   disable      stop managed applets, remove startup/preferences/config files,
#                and revert managed xfce4-power-manager config (keeps APT packages)
#   to-dunst     switch LXQt notification daemon to dunst
#   to-lxqt      restore lxqt-notificationd as the LXQt notification daemon
#   tray         run the GTK Dunst notification history tray icon (alias: dunst-tray)
#   notify       send a QTerminal notification whose click focuses QTerminal
#   help         show this usage text
#
# Test overrides:
#   TARGET_HOME, ICEWM_STARTUP, ICEWM_PREFS, TRAY_GTK_DIR, NM_TRAY_GTK_DIR,
#   TRAY_ICON_THEME_DIR, TRAY_COLOR_SCHEME, DISCOVER_NOTIFIER_BIN,
#   DISCOVER_GTK_DIR, TRAY_PYTHON, XFPM_CONF, STATE_DIR,
#   TRAY_INDICATORS_SKIP_RUNTIME, APT_GET_BIN, XFCONF_QUERY_BIN, PYTHON_BIN
set -euo pipefail

readonly SCRIPT_NAME="$(basename "$0")"
readonly SELF="$(readlink -f -- "${BASH_SOURCE[0]}")"
readonly TARGET_HOME="${TARGET_HOME:-$HOME}"
readonly STARTUP_FILE="${ICEWM_STARTUP:-$TARGET_HOME/.icewm/startup}"
readonly PREFS_FILE="${ICEWM_PREFS:-$TARGET_HOME/.icewm/preferences}"
readonly TRAY_GTK_DIR="${TRAY_GTK_DIR:-$TARGET_HOME/.config/icewm-tray-gtk}"
readonly TRAY_GTK_SETTINGS="$TRAY_GTK_DIR/gtk-3.0/settings.ini"
readonly TRAY_GTK_XFCE_LINK="$TRAY_GTK_DIR/xfce4"
readonly LEGACY_TRAY_GTK_NMTRAY_LINK="$TRAY_GTK_DIR/nm-tray"
readonly NM_TRAY_GTK_DIR="${NM_TRAY_GTK_DIR:-$TARGET_HOME/.config/icewm-nm-tray-gtk}"
readonly NM_TRAY_GTK_SETTINGS="$NM_TRAY_GTK_DIR/gtk-3.0/settings.ini"
readonly NM_TRAY_LINK="$NM_TRAY_GTK_DIR/nm-tray"
readonly NM_TRAY_ICON_THEME_NAME="Papirus-Light"
readonly NM_TRAY_ICON_THEME_DIR="/usr/share/icons/Papirus-Light"
readonly NM_TRAY_ICON_THEME_PKG="papirus-icon-theme"
readonly TRAY_ICON_THEME_NAME="icewm-tray"
readonly TRAY_ICON_THEME_DIR="${TRAY_ICON_THEME_DIR:-$TARGET_HOME/.local/share/icons/$TRAY_ICON_THEME_NAME}"
readonly TRAY_COLOR_SCHEME="${TRAY_COLOR_SCHEME:-auto}"
readonly XFPM_CONF="${XFPM_CONF:-$TARGET_HOME/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-power-manager.xml}"
readonly STATE_DIR="${STATE_DIR:-$TARGET_HOME/.local/state/lubuntu-optimize}"
readonly STATE_FILE="$STATE_DIR/tray-indicators.state"
readonly XFPM_BACKUP="$STATE_DIR/xfce4-power-manager.xml.orig"
readonly LEGACY_TRAY_BIN="$TARGET_HOME/.local/bin/tray-indicators"
readonly SKIP_RUNTIME="${TRAY_INDICATORS_SKIP_RUNTIME:-0}"
readonly APT_GET_BIN="${APT_GET_BIN:-apt-get}"
readonly XFCONF_QUERY_BIN="${XFCONF_QUERY_BIN:-xfconf-query}"
readonly PYTHON_BIN="${PYTHON_BIN:-python3}"
readonly TRAY_PYTHON="${TRAY_PYTHON:-/usr/bin/python3}"

readonly DISCOVER_PKG="plasma-discover-notifier"
readonly DISCOVER_BIN="${DISCOVER_NOTIFIER_BIN:-/usr/lib/x86_64-linux-gnu/libexec/DiscoverNotifier}"
readonly DISCOVER_PROCESS_PATTERN='/DiscoverNotifier( |$)'
readonly DISCOVER_GTK_DIR="${DISCOVER_GTK_DIR:-$TARGET_HOME/.config/icewm-discover-gtk}"
readonly DISCOVER_GTK_SETTINGS="$DISCOVER_GTK_DIR/gtk-3.0/settings.ini"
readonly DISCOVER_RC_LINK="$DISCOVER_GTK_DIR/discoverrc"
readonly LEGACY_DISCOVER_MARKER="# Discover's packaged autostart is limited to KDE sessions. Start its update"

readonly DUNST_PKG="dunst"
readonly INSTALLED_DUNST_BIN="$TARGET_HOME/.local/bin/dunst-notify"
readonly LEGACY_DUNST_TRAY_BIN="$TARGET_HOME/.local/bin/dunst-tray-history"
readonly LEGACY_DUNST_NOTIFIER_BIN="$TARGET_HOME/.local/bin/notify-qterminal"
readonly POPUP_CLICKS_CONFIG="$TARGET_HOME/.config/dunst/dunstrc.d/90-popup-clicks.conf"
# The indicator runs as `python3 -c <code> dunst-notify-tray`; this trailing arg identifies it.
readonly DUNST_TRAY_ARGV_MARKER="dunst-notify-tray"
readonly DUNST_TRAY_PROCESS_PATTERN=" ${DUNST_TRAY_ARGV_MARKER}\$"
readonly LEGACY_DUNST_TRAY_PATTERN="${LEGACY_DUNST_TRAY_BIN}( |\$)"
readonly LEGACY_DUNST_BEGIN="# BEGIN dunst tray history"
readonly LEGACY_DUNST_END="# END dunst tray history"

readonly SYSTEM_LXQT_AUTOSTART="/etc/xdg/autostart/lxqt-notifications.desktop"
readonly USER_AUTOSTART_DIR="${TARGET_HOME}/.config/autostart"
readonly USER_LXQT_AUTOSTART="${USER_AUTOSTART_DIR}/lxqt-notifications.desktop"
readonly USER_DUNST_AUTOSTART="${USER_AUTOSTART_DIR}/dunst.desktop"

readonly BEGIN_MARKER="# BEGIN icewm tray indicators"
readonly END_MARKER="# END icewm tray indicators"
readonly XFPM_CHANNEL="xfce4-power-manager"

# Format: binary;apt_package;pgrep_regex;gtk_profile;use_qt_gtk3
readonly -a INDICATORS=(
  'nm-tray;nm-tray;(^|/)nm-tray( |$);nm;1'
  'pnmixer;pnmixer;(^|/)pnmixer( |$);none;0'
  'blueman-applet;blueman;(^|/)blueman-applet( |$);tray;0'
  'xfce4-power-manager;xfce4-power-manager;(^|/)xfce4-power-manager( |$);tray;0'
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
NM_TRAY_GTK_CHANGED=0
DISCOVER_GTK_CHANGED=0
DUNST_BIN_CHANGED=0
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
Uso: $SCRIPT_NAME status|enable|disable|to-dunst|to-lxqt|tray|notify|help

  status       verifica pacotes/binários, xfce4-power-manager, DiscoverNotifier,
               Dunst, bloco unificado no startup do IceWM e processos (leitura)
  enable       instala pacotes APT ausentes (sem Snap), configura os indicadores,
               o DiscoverNotifier e o Dunst, atualiza o bloco no startup do
               IceWM e inicia os indicadores no DISPLAY atual
  disable      para os indicadores gerenciados, remove o bloco do startup e os
               arquivos gerenciados e reverte o xfce4-power-manager (mantém APT)
  to-dunst     troca o daemon de notificações do LXQt para o dunst
  to-lxqt      restaura o lxqt-notificationd
  tray         executa o indicador do histórico do Dunst (alias: dunst-tray)
  notify "Título" ["Mensagem"]
               envia notificação que foca o QTerminal ao clicar
  help         mostra esta ajuda

Variáveis de ambiente para testes:
  TARGET_HOME, ICEWM_STARTUP, ICEWM_PREFS, TRAY_GTK_DIR, NM_TRAY_GTK_DIR,
  TRAY_ICON_THEME_DIR, TRAY_COLOR_SCHEME (auto|dark|light),
  DISCOVER_NOTIFIER_BIN, DISCOVER_GTK_DIR, TRAY_PYTHON, XFPM_CONF, STATE_DIR,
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

gtk_dir_for_profile() {
  case "$1" in
    nm) printf '%s\n' "$NM_TRAY_GTK_DIR" ;;
    tray) printf '%s\n' "$TRAY_GTK_DIR" ;;
    *) printf '\n' ;;
  esac
}

ensure_packages() {
  local spec bin pkg pat gtk_profile use_qt_gtk3
  local -a missing_pkgs=() missing_checks=() missing_labels=()

  for spec in "${INDICATORS[@]}"; do
    IFS=';' read -r bin pkg pat gtk_profile use_qt_gtk3 <<<"$spec"
    if has_cmd "$bin"; then
      already "pacote $pkg ($bin)"
    else
      missing_pkgs+=("$pkg")
      missing_checks+=("cmd:$bin")
      missing_labels+=("$bin")
    fi
  done

  if [[ -d "$NM_TRAY_ICON_THEME_DIR" ]]; then
    already "pacote $NM_TRAY_ICON_THEME_PKG ($NM_TRAY_ICON_THEME_DIR)"
  else
    missing_pkgs+=("$NM_TRAY_ICON_THEME_PKG")
    missing_checks+=("dir:$NM_TRAY_ICON_THEME_DIR")
    missing_labels+=("$NM_TRAY_ICON_THEME_DIR")
  fi

  if [[ -x "$DISCOVER_BIN" ]]; then
    already "pacote $DISCOVER_PKG ($DISCOVER_BIN)"
  else
    missing_pkgs+=("$DISCOVER_PKG")
    missing_checks+=("exe:$DISCOVER_BIN")
    missing_labels+=("$DISCOVER_BIN")
  fi

  if has_cmd dunstctl; then
    already "pacote $DUNST_PKG (dunstctl)"
  else
    missing_pkgs+=("$DUNST_PKG")
    missing_checks+=("cmd:dunstctl")
    missing_labels+=("dunstctl")
  fi

  [[ "${#missing_pkgs[@]}" -gt 0 ]] || return 0

  has_cmd "$APT_GET_BIN" || die "$APT_GET_BIN não encontrado para instalar: ${missing_pkgs[*]}"
  ensure_apt_updated_once
  root_cmd env DEBIAN_FRONTEND=noninteractive "$APT_GET_BIN" install -y --no-install-recommends "${missing_pkgs[@]}"

  local i check label
  for i in "${!missing_pkgs[@]}"; do
    pkg="${missing_pkgs[$i]}"
    check="${missing_checks[$i]}"
    label="${missing_labels[$i]}"
    if [[ "$check" == exe:* ]]; then
      [[ -x "${check#exe:}" ]] || die "instalação de $pkg não disponibilizou $label"
    elif [[ "$check" == dir:* ]]; then
      [[ -d "${check#dir:}" ]] || die "instalação de $pkg não disponibilizou $label"
    else
      has_cmd "${check#cmd:}" || die "instalação de $pkg não disponibilizou $label"
    fi
    applied "pacote $pkg instalado ($label)"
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
    [[ ! -L "$LEGACY_TRAY_GTK_NMTRAY_LINK" ]]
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
  [[ ! -L "$LEGACY_TRAY_GTK_NMTRAY_LINK" ]] || rm -f -- "$LEGACY_TRAY_GTK_NMTRAY_LINK"
  tray_gtk_config_matches || die "falha ao validar $TRAY_GTK_SETTINGS"
  GTK_CONFIG_CHANGED=1
  applied "tema GTK da tray ($TRAY_GTK_SETTINGS, modo=$(resolve_color_scheme))"
}

remove_tray_gtk_config() {
  if [[ ! -d "$TRAY_GTK_DIR" && ! -e "$TRAY_GTK_SETTINGS" && ! -L "$TRAY_GTK_XFCE_LINK" && ! -L "$LEGACY_TRAY_GTK_NMTRAY_LINK" ]]; then
    already_off "tema GTK da tray"
    return 0
  fi

  rm -f -- "$TRAY_GTK_SETTINGS" "$TRAY_GTK_XFCE_LINK" "$LEGACY_TRAY_GTK_NMTRAY_LINK"
  rmdir -- "$TRAY_GTK_DIR/gtk-3.0" 2>/dev/null || true
  rmdir -- "$TRAY_GTK_DIR" 2>/dev/null || true
  removed "tema GTK da tray ($TRAY_GTK_DIR)"
}

# ---------------------------------------------------------------------------
# Tema GTK3 isolado do nm-tray (ícones Papirus-Light + escuro/claro)
# ---------------------------------------------------------------------------

gen_nm_tray_gtk_settings() {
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
# Managed by tray-indicators.sh so nm-tray uses Papirus-Light icons without the fallback background pill.
[Settings]
gtk-theme-name = $gtk_theme
gtk-application-prefer-dark-theme = $prefer_dark
gtk-icon-theme-name = $NM_TRAY_ICON_THEME_NAME
gtk-font-name = Ubuntu 11
gtk-cursor-theme-name = breeze_cursors
gtk-cursor-theme-size = 16
EOF
}

nm_tray_gtk_config_matches() {
  [[ -f "$NM_TRAY_GTK_SETTINGS" ]] &&
    gen_nm_tray_gtk_settings | cmp -s - "$NM_TRAY_GTK_SETTINGS" &&
    [[ -L "$NM_TRAY_LINK" ]] &&
    [[ "$(readlink -- "$NM_TRAY_LINK")" == "$TARGET_HOME/.config/nm-tray" ]]
}

ensure_nm_tray_gtk_config() {
  if nm_tray_gtk_config_matches; then
    already "tema GTK do nm-tray ($NM_TRAY_GTK_SETTINGS)"
    return 0
  fi

  mkdir -p -- "$(dirname -- "$NM_TRAY_GTK_SETTINGS")"
  temp_file="$(mktemp "${NM_TRAY_GTK_SETTINGS}.tmp.XXXXXX")"
  gen_nm_tray_gtk_settings >"$temp_file"
  chmod 0644 "$temp_file"
  mv -f -- "$temp_file" "$NM_TRAY_GTK_SETTINGS"
  temp_file=""

  ln -sfn -- "$TARGET_HOME/.config/nm-tray" "$NM_TRAY_LINK"
  nm_tray_gtk_config_matches || die "falha ao validar $NM_TRAY_GTK_SETTINGS"
  NM_TRAY_GTK_CHANGED=1
  applied "tema GTK do nm-tray ($NM_TRAY_GTK_SETTINGS, modo=$(resolve_color_scheme))"
}

remove_nm_tray_gtk_config() {
  if [[ ! -d "$NM_TRAY_GTK_DIR" && ! -e "$NM_TRAY_GTK_SETTINGS" && ! -L "$NM_TRAY_LINK" ]]; then
    already_off "tema GTK do nm-tray"
    return 0
  fi

  rm -f -- "$NM_TRAY_GTK_SETTINGS" "$NM_TRAY_LINK"
  rmdir -- "$NM_TRAY_GTK_DIR/gtk-3.0" 2>/dev/null || true
  rmdir -- "$NM_TRAY_GTK_DIR" 2>/dev/null || true
  removed "tema GTK do nm-tray ($NM_TRAY_GTK_DIR)"
}

# ---------------------------------------------------------------------------
# Tema GTK3 isolado do DiscoverNotifier (ícones oxygen + escuro/claro)
# ---------------------------------------------------------------------------

gen_discover_gtk_settings() {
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
# Managed by tray-indicators.sh so DiscoverNotifier resolves update-* icons under IceWM.
[Settings]
gtk-theme-name = $gtk_theme
gtk-application-prefer-dark-theme = $prefer_dark
gtk-icon-theme-name = oxygen
gtk-font-name = Ubuntu 11
gtk-cursor-theme-name = breeze_cursors
gtk-cursor-theme-size = 16
EOF
}

discover_gtk_config_matches() {
  [[ -f "$DISCOVER_GTK_SETTINGS" ]] &&
    gen_discover_gtk_settings | cmp -s - "$DISCOVER_GTK_SETTINGS" &&
    [[ -L "$DISCOVER_RC_LINK" ]] &&
    [[ "$(readlink -- "$DISCOVER_RC_LINK")" == "$TARGET_HOME/.config/discoverrc" ]]
}

ensure_discover_gtk_config() {
  if discover_gtk_config_matches; then
    already "tema GTK do Discover ($DISCOVER_GTK_SETTINGS)"
    return 0
  fi

  mkdir -p -- "$(dirname -- "$DISCOVER_GTK_SETTINGS")"
  temp_file="$(mktemp "${DISCOVER_GTK_SETTINGS}.tmp.XXXXXX")"
  gen_discover_gtk_settings >"$temp_file"
  chmod 0644 "$temp_file"
  mv -f -- "$temp_file" "$DISCOVER_GTK_SETTINGS"
  temp_file=""

  ln -sfn -- "$TARGET_HOME/.config/discoverrc" "$DISCOVER_RC_LINK"
  discover_gtk_config_matches || die "falha ao validar $DISCOVER_GTK_SETTINGS"
  DISCOVER_GTK_CHANGED=1
  applied "tema GTK do Discover ($DISCOVER_GTK_SETTINGS, modo=$(resolve_color_scheme))"
}

remove_discover_gtk_config() {
  if [[ ! -d "$DISCOVER_GTK_DIR" && ! -e "$DISCOVER_GTK_SETTINGS" && ! -L "$DISCOVER_RC_LINK" ]]; then
    already_off "tema GTK do Discover"
    return 0
  fi

  rm -f -- "$DISCOVER_GTK_SETTINGS" "$DISCOVER_RC_LINK"
  rmdir -- "$DISCOVER_GTK_DIR/gtk-3.0" 2>/dev/null || true
  rmdir -- "$DISCOVER_GTK_DIR" 2>/dev/null || true
  removed "tema GTK do Discover ($DISCOVER_GTK_DIR)"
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
# Dunst: notificador QTerminal, ícone de histórico da tray, popup e daemon
# ---------------------------------------------------------------------------

cmd_notify() {
  local summary="${1:?Uso: ${SCRIPT_NAME} notify \"Título\" [\"Mensagem\"]}"
  local body="${2:-}"

  if has_cmd dunstify; then
    (
      action="$(dunstify -a QTerminal -A 'focus,Focus QTerminal' --block "$summary" "$body" 2>/dev/null || true)"
      if [[ "$action" == "focus" ]] && has_cmd wmctrl; then
        wmctrl -xa qterminal.qterminal >/dev/null 2>&1 || true
      fi
    ) >/dev/null 2>&1 &
  else
    notify-send --app-name=QTerminal "$summary" "$body"
  fi
}

DUNST_TRAY_PY=$(cat <<'PYTHON'
"""Expose Dunst notification history from an IceWM tray icon."""

from __future__ import annotations

import json
import re
import shutil
import subprocess
import sys
from typing import Any

import gi

gi.require_version("Gtk", "3.0")
from gi.repository import GLib, Gtk


DUNSTCTL = "dunstctl"
MAX_VISIBLE_NOTIFICATIONS = 10
REFRESH_SECONDS = 5

QTERMINAL_APP_NAMES = frozenset({"qterminal"})
QTERMINAL_WINDOW_CLASS = "qterminal.qterminal"


def run_dunstctl(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [DUNSTCTL, *args],
        check=False,
        text=True,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )


def activate_qterminal() -> bool:
    wmctrl = shutil.which("wmctrl")
    if wmctrl is None:
        return False

    return (
        subprocess.run(
            [wmctrl, "-xa", QTERMINAL_WINDOW_CLASS],
            check=False,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        ).returncode
        == 0
    )


def compact(value: Any, limit: int = 72) -> str:
    text = " ".join(str(value or "").split())
    return text if len(text) <= limit else f"{text[: limit - 1]}…"


def unpack_dbus_value(value: Any) -> Any:
    if isinstance(value, dict):
        if set(value) == {"type", "data"}:
            return unpack_dbus_value(value["data"])
        return {key: unpack_dbus_value(item) for key, item in value.items()}
    if isinstance(value, list):
        return [unpack_dbus_value(item) for item in value]
    return value


class DunstTrayHistory:
    def __init__(self) -> None:
        self.icon = Gtk.StatusIcon.new_from_icon_name("dialog-information")
        self.icon.set_visible(True)
        self.icon.connect("activate", self.show_menu)
        self.icon.connect("popup-menu", self.show_menu)
        GLib.timeout_add_seconds(REFRESH_SECONDS, self.refresh)
        self.refresh()

    def history(self) -> list[dict[str, Any]]:
        result = run_dunstctl("history")
        if result.returncode != 0:
            print(f"dunstctl history failed: {result.stderr.strip()}", file=sys.stderr)
            return []
        try:
            entries = unpack_dbus_value(json.loads(result.stdout))
        except json.JSONDecodeError as error:
            print(f"dunst history is not valid JSON: {error}", file=sys.stderr)
            return []
        while isinstance(entries, list) and len(entries) == 1 and isinstance(entries[0], list):
            entries = entries[0]
        if not isinstance(entries, list):
            return []
        valid = [entry for entry in entries if isinstance(entry, dict) and isinstance(entry.get("id"), int)]
        return sorted(valid, key=lambda entry: entry["id"], reverse=True)

    def refresh(self) -> bool:
        count = len(self.history())
        self.icon.set_from_icon_name("mail-unread" if count else "mail-read")
        self.icon.set_tooltip_text(
            f"Notificações: {count}. Clique para abrir o histórico."
            if count
            else "Sem notificações pendentes."
        )
        return True

    def show_menu(self, *_args: object) -> None:
        menu = Gtk.Menu()
        entries = self.history()

        heading = Gtk.MenuItem(label=f"Notificações pendentes: {len(entries)}")
        heading.set_sensitive(False)
        menu.append(heading)
        menu.append(Gtk.SeparatorMenuItem())

        if entries:
            for entry in entries[:MAX_VISIBLE_NOTIFICATIONS]:
                self.add_notification_item(menu, entry)
            if len(entries) > MAX_VISIBLE_NOTIFICATIONS:
                remaining = Gtk.MenuItem(label=f"… e mais {len(entries) - MAX_VISIBLE_NOTIFICATIONS}")
                remaining.set_sensitive(False)
                menu.append(remaining)
        else:
            empty = Gtk.MenuItem(label="Nenhuma notificação no histórico")
            empty.set_sensitive(False)
            menu.append(empty)

        menu.append(Gtk.SeparatorMenuItem())
        clear = Gtk.MenuItem(label="Marcar todas como lidas")
        clear.set_sensitive(bool(entries))
        clear.connect("activate", self.clear_history)
        menu.append(clear)

        paused = run_dunstctl("is-paused").stdout.strip() == "true"
        dnd = Gtk.MenuItem(label="Desativar não perturbe" if paused else "Ativar não perturbe")
        dnd.connect("activate", self.toggle_dnd)
        menu.append(dnd)

        menu.append(Gtk.SeparatorMenuItem())
        quit_item = Gtk.MenuItem(label="Encerrar indicador")
        quit_item.connect("activate", self.quit)
        menu.append(quit_item)

        menu.show_all()
        menu.popup_at_pointer(None)

    def add_notification_item(self, menu: Gtk.Menu, entry: dict[str, Any]) -> None:
        summary = compact(entry.get("summary") or entry.get("appname") or "Sem título")
        body = compact(entry.get("body"), limit=160)
        label = summary if not body else f"{summary}\n{body}"

        item = Gtk.MenuItem(label=label)
        item.connect("activate", self.open_notification, entry)
        menu.append(item)

    def open_notification(self, _item: Gtk.MenuItem, entry: dict[str, Any]) -> None:
        notification_id = entry["id"]
        match = re.search(r"https?://\S+", str(entry.get("urls", "")))
        appname = str(entry.get("appname") or "").casefold()

        if match:
            subprocess.Popen(
                ["xdg-open", match.group(0)],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        elif appname not in QTERMINAL_APP_NAMES or not activate_qterminal():
            popped = run_dunstctl("history-pop", str(notification_id))
            if popped.returncode == 0:
                run_dunstctl("action")

        run_dunstctl("history-rm", str(notification_id))
        self.refresh()

    def clear_history(self, _item: Gtk.MenuItem) -> None:
        run_dunstctl("history-clear")
        self.refresh()

    def toggle_dnd(self, _item: Gtk.MenuItem) -> None:
        run_dunstctl("set-paused", "toggle")
        self.refresh()

    def quit(self, _item: Gtk.MenuItem) -> None:
        Gtk.main_quit()


def main() -> int:
    DunstTrayHistory()
    Gtk.main()
    return 0


raise SystemExit(main())
PYTHON
)

cmd_tray() {
  exec "$TRAY_PYTHON" -c "$DUNST_TRAY_PY" "$DUNST_TRAY_ARGV_MARKER"
}

require_dunst_tray_runtime() {
  has_cmd dunstctl || die "dunstctl não foi encontrado. Instale e inicie o Dunst primeiro."
  [[ -x "$TRAY_PYTHON" ]] || die "$TRAY_PYTHON não foi encontrado."
  "$TRAY_PYTHON" -c "import gi; gi.require_version('Gtk', '3.0'); from gi.repository import Gtk" \
    || die "GTK Python indisponível. Instale python3-gi e gir1.2-gtk-3.0."
}

gen_popup_clicks() {
  cat <<'EOF'
[global]
# Invoke a notification action before it is dismissed by a left click.
mouse_left_click = do_action, close_current
EOF
}

popup_clicks_match() {
  [[ -f "$POPUP_CLICKS_CONFIG" ]] && gen_popup_clicks | cmp -s - "$POPUP_CLICKS_CONFIG"
}

dunst_binary_matches() {
  [[ -f "$INSTALLED_DUNST_BIN" ]] && cmp -s "$SELF" "$INSTALLED_DUNST_BIN"
}

dunst_tray_running() {
  pgrep -f "$DUNST_TRAY_PROCESS_PATTERN" >/dev/null 2>&1
}

ensure_dunst_install() {
  local popup_changed=0

  if dunst_binary_matches; then
    already "binário $INSTALLED_DUNST_BIN"
  else
    install -D -m 0755 "$SELF" "$INSTALLED_DUNST_BIN"
    DUNST_BIN_CHANGED=1
    applied "binário $INSTALLED_DUNST_BIN"
  fi

  if popup_clicks_match; then
    already "cliques do popup ($POPUP_CLICKS_CONFIG)"
  else
    install -d -m 0755 -- "$(dirname -- "$POPUP_CLICKS_CONFIG")"
    gen_popup_clicks >"$POPUP_CLICKS_CONFIG"
    chmod 0644 "$POPUP_CLICKS_CONFIG"
    popup_changed=1
    applied "cliques do popup ($POPUP_CLICKS_CONFIG)"
  fi

  if [[ "$popup_changed" -eq 1 && "$SKIP_RUNTIME" != 1 ]] && has_cmd dunstctl; then
    dunstctl reload /etc/xdg/dunst/dunstrc "$POPUP_CLICKS_CONFIG" >/dev/null 2>&1 || true
    applied "dunst recarregado com os cliques do popup"
  fi
}

remove_dunst_install() {
  if [[ -e "$POPUP_CLICKS_CONFIG" ]]; then
    rm -f -- "$POPUP_CLICKS_CONFIG"
    removed "cliques do popup ($POPUP_CLICKS_CONFIG)"
    if [[ "$SKIP_RUNTIME" != 1 ]] && has_cmd dunstctl; then
      dunstctl reload /etc/xdg/dunst/dunstrc >/dev/null 2>&1 || true
    fi
  else
    already_off "cliques do popup"
  fi

  if [[ -e "$INSTALLED_DUNST_BIN" ]]; then
    rm -f -- "$INSTALLED_DUNST_BIN"
    removed "binário $INSTALLED_DUNST_BIN"
  else
    already_off "binário $INSTALLED_DUNST_BIN"
  fi
}

ensure_user_session_context() {
  if [[ "${EUID}" -eq 0 ]]; then
    die "execute este comando como usuário normal, sem sudo"
  fi

  if [[ -z "${XDG_CURRENT_DESKTOP:-}" ]]; then
    warn "XDG_CURRENT_DESKTOP vazio, continuo mesmo assim"
  elif [[ "${XDG_CURRENT_DESKTOP}" != *LXQt* ]]; then
    warn "desktop atual não parece LXQt (${XDG_CURRENT_DESKTOP}), continuo mesmo assim"
  fi
}

install_dunst_if_missing() {
  if has_cmd dunst; then
    already "dunst instalado"
    return 0
  fi

  has_cmd "$APT_GET_BIN" || die "$APT_GET_BIN não está disponível para instalar dunst"
  ensure_apt_updated_once
  root_cmd env DEBIAN_FRONTEND=noninteractive "$APT_GET_BIN" install -y --no-install-recommends dunst
  has_cmd dunst || die "dunst não ficou disponível após instalação"
  applied "dunst instalado"
}

# Name of the daemon owning org.freedesktop.Notifications (empty if unavailable).
current_server() {
  has_cmd gdbus || return 0
  gdbus call --session \
    --dest org.freedesktop.Notifications \
    --object-path /org/freedesktop/Notifications \
    --method org.freedesktop.Notifications.GetServerInformation 2>/dev/null \
    | sed -n "s/^('\([^']*\)'.*/\1/p" || true
}

ensure_autostart_dir() {
  mkdir -p -- "$USER_AUTOSTART_DIR"
}

desktop_key_is() {
  grep -qx "$2=$3" "$1" 2>/dev/null
}

set_desktop_key() {
  local file_path="$1" key="$2" value="$3"
  if desktop_key_is "$file_path" "$key" "$value"; then
    return 1
  fi
  if grep -q "^${key}=" "$file_path"; then
    sed -i "s|^${key}=.*|${key}=${value}|" "$file_path"
  else
    printf '%s=%s\n' "$key" "$value" >>"$file_path"
  fi
}

ensure_user_lxqt_autostart() {
  ensure_autostart_dir
  if [[ -f "$USER_LXQT_AUTOSTART" ]]; then
    return 1
  fi
  if [[ -f "$SYSTEM_LXQT_AUTOSTART" ]]; then
    cp -- "$SYSTEM_LXQT_AUTOSTART" "$USER_LXQT_AUTOSTART"
  else
    cat >"$USER_LXQT_AUTOSTART" <<EOF
[Desktop Entry]
Type=Application
Name=Notification Daemon
Exec=lxqt-notificationd
OnlyShowIn=LXQt;
EOF
  fi
}

set_lxqt_autostart() {
  local enabled="$1" hidden changed=0
  [[ "$enabled" == true ]] && hidden=false || hidden=true
  ensure_user_lxqt_autostart && changed=1
  set_desktop_key "$USER_LXQT_AUTOSTART" "Hidden" "$hidden" && changed=1
  set_desktop_key "$USER_LXQT_AUTOSTART" "X-GNOME-Autostart-enabled" "$enabled" && changed=1
  if [[ "$changed" -eq 1 ]]; then
    applied "autostart do lxqt-notificationd (habilitado=$enabled)"
  else
    already "autostart do lxqt-notificationd (habilitado=$enabled)"
  fi
}

gen_dunst_autostart() {
  cat <<'EOF'
[Desktop Entry]
Type=Application
Name=Dunst Notification Daemon
Exec=dunst
OnlyShowIn=LXQt;
X-GNOME-Autostart-enabled=true
Hidden=false
EOF
}

dunst_autostart_matches() {
  [[ -f "$USER_DUNST_AUTOSTART" ]] && gen_dunst_autostart | cmp -s - "$USER_DUNST_AUTOSTART"
}

start_dunst_now() {
  pkill -x lxqt-notificationd || true
  pkill -x dunst || true

  if has_cmd setsid; then
    setsid -f dunst </dev/null >/dev/null 2>&1
  else
    nohup dunst </dev/null >/dev/null 2>&1 &
  fi
  sleep 1

  if pgrep -x dunst >/dev/null 2>&1; then
    applied "dunst ativo na sessão atual"
  else
    warn "não consegui confirmar dunst em execução"
  fi
}

start_lxqt_now() {
  pkill -x dunst || true
  pkill -x lxqt-notificationd || true

  if has_cmd setsid; then
    setsid -f lxqt-notificationd </dev/null >/dev/null 2>&1
  else
    nohup lxqt-notificationd </dev/null >/dev/null 2>&1 &
  fi
  sleep 1

  if pgrep -x lxqt-notificationd >/dev/null 2>&1; then
    applied "lxqt-notificationd ativo na sessão atual"
  else
    warn "não consegui confirmar lxqt-notificationd em execução"
  fi
}

cmd_to_dunst() {
  ensure_user_session_context
  install_dunst_if_missing
  set_lxqt_autostart false

  if dunst_autostart_matches; then
    already "autostart do dunst"
  else
    ensure_autostart_dir
    gen_dunst_autostart >"$USER_DUNST_AUTOSTART"
    applied "autostart do dunst"
  fi

  if [[ "$(current_server)" == dunst ]]; then
    already "dunst já é o daemon ativo"
  else
    start_dunst_now
  fi
}

cmd_to_lxqt() {
  ensure_user_session_context
  if [[ -e "$USER_DUNST_AUTOSTART" ]]; then
    rm -f -- "$USER_DUNST_AUTOSTART"
    removed "autostart do dunst"
  else
    already_off "autostart do dunst"
  fi
  set_lxqt_autostart true

  case "$(current_server)" in
    *lxqt*) already "lxqt-notificationd já é o daemon ativo" ;;
    *) start_lxqt_now ;;
  esac
}

# ---------------------------------------------------------------------------
# Bloco unificado no startup do IceWM
# ---------------------------------------------------------------------------

gen_startup_block() {
  cat <<EOF
$BEGIN_MARKER
sync_icewm_tray_gtk_theme() {
  _theme='Breeze'
  _dark=0
  _scheme="\$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null || true)"
  case "\$_scheme" in
    *prefer-dark*) _theme='Breeze-Dark'; _dark=1 ;;
    *prefer-light*) _theme='Breeze'; _dark=0 ;;
    *) grep -qiE '^gtk-application-prefer-dark-theme[[:space:]]*=[[:space:]]*(1|true)\$|^gtk-theme-name[[:space:]]*=[[:space:]]*.*dark' '$TARGET_HOME/.config/gtk-3.0/settings.ini' 2>/dev/null && { _theme='Breeze-Dark'; _dark=1; } || true ;;
  esac
  mkdir -p '$TRAY_GTK_DIR/gtk-3.0' '$NM_TRAY_GTK_DIR/gtk-3.0' '$DISCOVER_GTK_DIR/gtk-3.0'
  printf '# Managed by tray-indicators.sh for crisp icons and automatic dark/light menus on IceWM.\n[Settings]\ngtk-theme-name = %s\ngtk-application-prefer-dark-theme = %s\ngtk-icon-theme-name = $TRAY_ICON_THEME_NAME\ngtk-font-name = Ubuntu 11\ngtk-cursor-theme-name = breeze_cursors\ngtk-cursor-theme-size = 16\n' "\$_theme" "\$_dark" >'$TRAY_GTK_SETTINGS'
  ln -sfn '$TARGET_HOME/.config/xfce4' '$TRAY_GTK_XFCE_LINK'
  printf '# Managed by tray-indicators.sh so nm-tray uses Papirus-Light icons without the fallback background pill.\n[Settings]\ngtk-theme-name = %s\ngtk-application-prefer-dark-theme = %s\ngtk-icon-theme-name = $NM_TRAY_ICON_THEME_NAME\ngtk-font-name = Ubuntu 11\ngtk-cursor-theme-name = breeze_cursors\ngtk-cursor-theme-size = 16\n' "\$_theme" "\$_dark" >'$NM_TRAY_GTK_SETTINGS'
  ln -sfn '$TARGET_HOME/.config/nm-tray' '$NM_TRAY_LINK'
  printf '# Managed by tray-indicators.sh so DiscoverNotifier resolves update-* icons under IceWM.\n[Settings]\ngtk-theme-name = %s\ngtk-application-prefer-dark-theme = %s\ngtk-icon-theme-name = oxygen\ngtk-font-name = Ubuntu 11\ngtk-cursor-theme-name = breeze_cursors\ngtk-cursor-theme-size = 16\n' "\$_theme" "\$_dark" >'$DISCOVER_GTK_SETTINGS'
  ln -sfn '$TARGET_HOME/.config/discoverrc' '$DISCOVER_RC_LINK'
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
start_icewm_tray_indicator 'nm-tray' '(^|/)nm-tray( |\$)' '$NM_TRAY_GTK_DIR' 'gtk3'
start_icewm_tray_indicator 'pnmixer' '(^|/)pnmixer( |\$)' '' ''
start_icewm_tray_indicator 'blueman-applet' '(^|/)blueman-applet( |\$)' '$TRAY_GTK_DIR' ''
start_icewm_tray_indicator 'xfce4-power-manager' '(^|/)xfce4-power-manager( |\$)' '$TRAY_GTK_DIR' ''
if [ -x '$DISCOVER_BIN' ] && ! pgrep -f '/DiscoverNotifier( |\$)' >/dev/null 2>&1; then
  if command -v setsid >/dev/null 2>&1; then
    QT_QPA_PLATFORMTHEME=gtk3 XDG_CONFIG_HOME='$DISCOVER_GTK_DIR' setsid -f '$DISCOVER_BIN' --check-delay 20 </dev/null >/dev/null 2>&1
  else
    QT_QPA_PLATFORMTHEME=gtk3 XDG_CONFIG_HOME='$DISCOVER_GTK_DIR' nohup '$DISCOVER_BIN' --check-delay 20 </dev/null >/dev/null 2>&1 &
  fi
fi
if command -v dunstctl >/dev/null 2>&1 && [ -r '$POPUP_CLICKS_CONFIG' ]; then
  dunstctl reload /etc/xdg/dunst/dunstrc '$POPUP_CLICKS_CONFIG' >/dev/null 2>&1 || true
fi
if [ -x '$INSTALLED_DUNST_BIN' ] && ! pgrep -f '$DUNST_TRAY_PROCESS_PATTERN' >/dev/null 2>&1; then
  if command -v setsid >/dev/null 2>&1; then
    setsid -f '$INSTALLED_DUNST_BIN' tray </dev/null >/dev/null 2>&1
  else
    nohup '$INSTALLED_DUNST_BIN' tray </dev/null >/dev/null 2>&1 &
  fi
fi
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
  [[ -f "$STARTUP_FILE" ]] && grep -qE \
    '^# Start tray applets in IceWM native tray\.$|^start_tray_applet (nm-tray|pnmixer)$|^# Discover'\''s packaged autostart is limited to KDE sessions\. Start its update$|^# BEGIN dunst tray history$' \
    "$STARTUP_FILE"
}

# Removes the managed block plus legacy standalone tray, Discover, and Dunst blocks,
# leaving unrelated startup entries (such as picom or touchpad gestures) intact.
strip_blocks() {
  awk \
    -v begin="$BEGIN_MARKER" \
    -v end="$END_MARKER" \
    -v discover_marker="$LEGACY_DISCOVER_MARKER" \
    -v dunst_begin="$LEGACY_DUNST_BEGIN" \
    -v dunst_end="$LEGACY_DUNST_END" '
    $0 == begin { in_managed = 1; next }
    in_managed {
      if ($0 == end) in_managed = 0
      next
    }
    $0 == "# Start tray applets in IceWM native tray." { in_legacy_tray = 1; next }
    in_legacy_tray {
      if ($0 == "start_tray_applet pnmixer") in_legacy_tray = 0
      next
    }
    $0 == discover_marker { in_legacy_discover = 1; next }
    in_legacy_discover {
      if ($0 == "fi") in_legacy_discover = 0
      next
    }
    $0 == dunst_begin { in_legacy_dunst = 1; next }
    in_legacy_dunst {
      if ($0 == dunst_end) in_legacy_dunst = 0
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

remove_legacy_dunst_install() {
  local found=0
  if [[ "$SKIP_RUNTIME" != 1 ]] && pgrep -f "$LEGACY_DUNST_TRAY_PATTERN" >/dev/null 2>&1; then
    pkill -f "$LEGACY_DUNST_TRAY_PATTERN" || true
    found=1
  fi
  if [[ -e "$LEGACY_DUNST_TRAY_BIN" || -e "$LEGACY_DUNST_NOTIFIER_BIN" ]]; then
    rm -f -- "$LEGACY_DUNST_TRAY_BIN" "$LEGACY_DUNST_NOTIFIER_BIN"
    found=1
  fi
  if [[ "$found" -eq 1 ]]; then
    applied "instalação antiga (dunst-tray-history, notify-qterminal) removida"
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
  local pat="$1" gtk_dir="$2" use_qt_gtk3="$3" pid
  pid="$(pgrep -f "$pat" | head -n 1 || true)"
  [[ -n "$pid" && -r "/proc/$pid/environ" ]] || return 1
  if [[ -n "$gtk_dir" ]]; then
    tr '\0' '\n' <"/proc/$pid/environ" | grep -qxF "XDG_CONFIG_HOME=$gtk_dir" || return 1
  fi
  if [[ "$use_qt_gtk3" == 1 ]]; then
    tr '\0' '\n' <"/proc/$pid/environ" | grep -qxF "QT_QPA_PLATFORMTHEME=gtk3" || return 1
  fi
  return 0
}

discover_running() {
  applet_running "$DISCOVER_PROCESS_PATTERN"
}

discover_has_theme_env() {
  local pid
  pid="$(pgrep -f "$DISCOVER_PROCESS_PATTERN" | head -n 1 || true)"
  [[ -n "$pid" && -r "/proc/$pid/environ" ]] || return 1
  tr '\0' '\n' <"/proc/$pid/environ" | grep -qxF "QT_QPA_PLATFORMTHEME=gtk3" &&
    tr '\0' '\n' <"/proc/$pid/environ" | grep -qxF "XDG_CONFIG_HOME=$DISCOVER_GTK_DIR"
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

  local spec bin pkg pat gtk_profile use_qt_gtk3 gtk_dir cfg_changed restarted
  for spec in "${INDICATORS[@]}"; do
    IFS=';' read -r bin pkg pat gtk_profile use_qt_gtk3 <<<"$spec"
    gtk_dir="$(gtk_dir_for_profile "$gtk_profile")"
    cfg_changed=0
    case "$gtk_profile" in
      nm) cfg_changed="$NM_TRAY_GTK_CHANGED" ;;
      tray) cfg_changed="$GTK_CONFIG_CHANGED" ;;
    esac
    restarted=0
    if applet_running "$pat"; then
      if [[ -n "$gtk_dir" || "$use_qt_gtk3" == 1 ]] &&
         { [[ "$cfg_changed" -eq 1 ]] || ! applet_has_tray_env "$pat" "$gtk_dir" "$use_qt_gtk3"; }; then
        stop_single_applet "$bin" "$pat"
        restarted=1
      else
        already "$bin em execução"
        continue
      fi
    fi

    if has_cmd setsid; then
      if [[ -n "$gtk_dir" && "$use_qt_gtk3" == 1 ]]; then
        QT_QPA_PLATFORMTHEME=gtk3 XDG_CONFIG_HOME="$gtk_dir" setsid -f "$bin" </dev/null >/dev/null 2>&1
      elif [[ -n "$gtk_dir" ]]; then
        XDG_CONFIG_HOME="$gtk_dir" setsid -f "$bin" </dev/null >/dev/null 2>&1
      else
        setsid -f "$bin" </dev/null >/dev/null 2>&1
      fi
    elif [[ -n "$gtk_dir" && "$use_qt_gtk3" == 1 ]]; then
      QT_QPA_PLATFORMTHEME=gtk3 XDG_CONFIG_HOME="$gtk_dir" nohup "$bin" </dev/null >/dev/null 2>&1 &
    elif [[ -n "$gtk_dir" ]]; then
      XDG_CONFIG_HOME="$gtk_dir" nohup "$bin" </dev/null >/dev/null 2>&1 &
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

  local spec bin pkg pat gtk_profile use_qt_gtk3
  for spec in "${INDICATORS[@]}"; do
    IFS=';' read -r bin pkg pat gtk_profile use_qt_gtk3 <<<"$spec"
    if applet_running "$pat" || { [[ "$bin" == "blueman-applet" ]] && applet_running '(^|/)blueman-tray( |$)'; }; then
      stop_single_applet "$bin" "$pat"
      removed "$bin encerrado"
    else
      already_off "$bin"
    fi
  done
}

launch_discover() {
  if has_cmd setsid; then
    QT_QPA_PLATFORMTHEME=gtk3 XDG_CONFIG_HOME="$DISCOVER_GTK_DIR" setsid -f "$DISCOVER_BIN" --check-delay 20 </dev/null >/dev/null 2>&1
  else
    QT_QPA_PLATFORMTHEME=gtk3 XDG_CONFIG_HOME="$DISCOVER_GTK_DIR" nohup "$DISCOVER_BIN" --check-delay 20 </dev/null >/dev/null 2>&1 &
  fi
}

start_discover() {
  if [[ "$SKIP_RUNTIME" == 1 || -z "${DISPLAY:-}" ]]; then
    return 0
  fi
  [[ -x "$DISCOVER_BIN" ]] || die "executável do Discover não encontrado em $DISCOVER_BIN"

  if discover_running; then
    if [[ "$DISCOVER_GTK_CHANGED" -eq 1 ]] || ! discover_has_theme_env; then
      pkill -f "$DISCOVER_PROCESS_PATTERN" || true
      wait_for_applet_exit "$DISCOVER_PROCESS_PATTERN" || true
      launch_discover
      wait_for_applet "$DISCOVER_PROCESS_PATTERN" || die "DiscoverNotifier não permaneceu em execução após reiniciar"
      applied "DiscoverNotifier reiniciado com tema da tray"
    else
      already "DiscoverNotifier em execução"
    fi
  else
    launch_discover
    wait_for_applet "$DISCOVER_PROCESS_PATTERN" || die "DiscoverNotifier não permaneceu em execução"
    applied "DiscoverNotifier iniciado"
  fi
}

stop_discover() {
  if [[ "$SKIP_RUNTIME" == 1 ]]; then
    return 0
  fi

  if discover_running; then
    pkill -f "$DISCOVER_PROCESS_PATTERN" || true
    wait_for_applet_exit "$DISCOVER_PROCESS_PATTERN" || true
    removed "DiscoverNotifier encerrado"
  else
    already_off "DiscoverNotifier"
  fi
}

launch_dunst_tray() {
  if has_cmd setsid; then
    setsid -f "$INSTALLED_DUNST_BIN" tray </dev/null >/dev/null 2>&1
  else
    nohup "$INSTALLED_DUNST_BIN" tray </dev/null >/dev/null 2>&1 &
  fi
}

start_dunst_tray() {
  if [[ "$SKIP_RUNTIME" == 1 || -z "${DISPLAY:-}" ]]; then
    return 0
  fi

  if dunst_tray_running && [[ "$DUNST_BIN_CHANGED" -eq 0 ]]; then
    already "indicador de notificações do Dunst em execução"
  elif dunst_tray_running; then
    pkill -f "$DUNST_TRAY_PROCESS_PATTERN" || true
    wait_for_applet_exit "$DUNST_TRAY_PROCESS_PATTERN" || true
    launch_dunst_tray
    wait_for_applet "$DUNST_TRAY_PROCESS_PATTERN" || warn "indicador do Dunst encerrou imediatamente ao reiniciar"
    applied "indicador de notificações do Dunst reiniciado"
  else
    launch_dunst_tray
    wait_for_applet "$DUNST_TRAY_PROCESS_PATTERN" || warn "indicador do Dunst encerrou imediatamente ao iniciar"
    applied "indicador de notificações do Dunst iniciado"
  fi
}

stop_dunst_tray() {
  if [[ "$SKIP_RUNTIME" == 1 ]]; then
    return 0
  fi

  if dunst_tray_running; then
    pkill -f "$DUNST_TRAY_PROCESS_PATTERN" || true
    wait_for_applet_exit "$DUNST_TRAY_PROCESS_PATTERN" || true
    removed "indicador de notificações do Dunst encerrado"
  else
    already_off "indicador de notificações do Dunst"
  fi

  if pgrep -f "$LEGACY_DUNST_TRAY_PATTERN" >/dev/null 2>&1; then
    pkill -f "$LEGACY_DUNST_TRAY_PATTERN" || true
    wait_for_applet_exit "$LEGACY_DUNST_TRAY_PATTERN" || true
    removed "indicador legado dunst-tray-history encerrado"
  fi
}

# ---------------------------------------------------------------------------
# Subcomandos
# ---------------------------------------------------------------------------

cmd_status() {
  local spec bin pkg pat gtk_profile use_qt_gtk3 gtk_dir server

  for spec in "${INDICATORS[@]}"; do
    IFS=';' read -r bin pkg pat gtk_profile use_qt_gtk3 <<<"$spec"
    if has_cmd "$bin"; then
      report ok "binário $bin (pacote $pkg)"
    else
      report missing "binário $bin" "ausente no PATH (pacote $pkg)"
    fi
  done

  if [[ -d "$NM_TRAY_ICON_THEME_DIR" ]]; then
    report ok "tema de ícones $NM_TRAY_ICON_THEME_NAME (pacote $NM_TRAY_ICON_THEME_PKG)"
  else
    report missing "tema de ícones $NM_TRAY_ICON_THEME_NAME" "ausente em $NM_TRAY_ICON_THEME_DIR (pacote $NM_TRAY_ICON_THEME_PKG)"
  fi

  if [[ -x "$DISCOVER_BIN" ]]; then
    report ok "executável $DISCOVER_BIN (pacote $DISCOVER_PKG)"
  else
    report missing "executável $DISCOVER_BIN" "ausente ou não executável (pacote $DISCOVER_PKG)"
  fi

  if has_cmd dunstctl; then
    report ok "binário dunstctl (pacote $DUNST_PKG)"
  else
    report missing "binário dunstctl" "ausente no PATH (pacote $DUNST_PKG)"
  fi

  if [[ "$SKIP_RUNTIME" != 1 ]]; then
    server="$(current_server)"
    if [[ "$server" == dunst ]]; then
      report ok "daemon de notificações: dunst"
    else
      report missing "daemon de notificações" "atual='${server:-indisponível}' (esperado dunst; use to-dunst)"
    fi

    if dunst_autostart_matches; then
      report ok "autostart do dunst ($USER_DUNST_AUTOSTART)"
    else
      report missing "autostart do dunst" "$USER_DUNST_AUTOSTART ausente ou diferente"
    fi

    if desktop_key_is "$USER_LXQT_AUTOSTART" Hidden true; then
      report ok "autostart do lxqt-notificationd desativado"
    else
      report missing "autostart do lxqt-notificationd" "ainda ativo em $USER_LXQT_AUTOSTART"
    fi
  fi

  if dunst_binary_matches; then
    report ok "binário $INSTALLED_DUNST_BIN"
  else
    report missing "binário $INSTALLED_DUNST_BIN" "ausente ou diferente deste script"
  fi

  if popup_clicks_match; then
    report ok "cliques do popup ($POPUP_CLICKS_CONFIG)"
  else
    report missing "cliques do popup" "$POPUP_CLICKS_CONFIG ausente ou diferente"
  fi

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

  if nm_tray_gtk_config_matches; then
    report ok "tema GTK do nm-tray ($NM_TRAY_GTK_SETTINGS)"
  else
    report missing "tema GTK do nm-tray" "ausente ou divergente em $NM_TRAY_GTK_SETTINGS"
  fi

  if discover_gtk_config_matches; then
    report ok "tema GTK do Discover ($DISCOVER_GTK_SETTINGS)"
  else
    report missing "tema GTK do Discover" "ausente ou divergente em $DISCOVER_GTK_SETTINGS"
  fi

  if prefs_block_matches; then
    report ok "preferências do IceWM sem bateria nativa ($PREFS_FILE)"
  else
    report missing "preferências do IceWM sem bateria nativa" "bloco ausente ou divergente em $PREFS_FILE"
  fi

  if startup_block_matches; then
    report ok "bloco unificado no startup do IceWM ($STARTUP_FILE)"
  else
    report missing "bloco unificado no startup do IceWM" "ausente ou divergente em $STARTUP_FILE"
  fi

  if [[ -x "$STARTUP_FILE" ]]; then
    report ok "startup do IceWM executável ($STARTUP_FILE)"
  else
    report missing "startup do IceWM executável" "$STARTUP_FILE não é executável"
  fi

  if legacy_block_present; then
    report missing "blocos legados no startup" "ainda presentes em $STARTUP_FILE"
  else
    report ok "blocos legados ausentes no startup"
  fi

  if [[ "$SKIP_RUNTIME" != 1 && -n "${DISPLAY:-}" ]]; then
    for spec in "${INDICATORS[@]}"; do
      IFS=';' read -r bin pkg pat gtk_profile use_qt_gtk3 <<<"$spec"
      gtk_dir="$(gtk_dir_for_profile "$gtk_profile")"
      if applet_running "$pat"; then
        if [[ -n "$gtk_dir" || "$use_qt_gtk3" == 1 ]] && ! applet_has_tray_env "$pat" "$gtk_dir" "$use_qt_gtk3"; then
          report missing "$bin em execução" "rodando sem variáveis de tema da tray (XDG_CONFIG_HOME/QT_QPA_PLATFORMTHEME)"
        else
          report ok "$bin em execução"
        fi
      else
        report missing "$bin em execução" "processo não encontrado"
      fi
    done

    if discover_running; then
      if discover_has_theme_env; then
        report ok "DiscoverNotifier em execução"
      else
        report missing "DiscoverNotifier em execução" "rodando sem QT_QPA_PLATFORMTHEME=gtk3 e XDG_CONFIG_HOME=$DISCOVER_GTK_DIR"
      fi
    else
      report missing "DiscoverNotifier em execução" "processo não encontrado"
    fi

    if dunst_tray_running; then
      report ok "indicador de notificações do Dunst em execução"
    else
      report missing "indicador de notificações do Dunst em execução" "processo não encontrado"
    fi
  fi

  return "$STATUS_FAIL"
}

cmd_enable() {
  ensure_packages
  [[ "$SKIP_RUNTIME" == 1 ]] || require_dunst_tray_runtime
  apply_xfpm_config
  ensure_tray_icon_theme
  ensure_tray_gtk_config
  ensure_nm_tray_gtk_config
  ensure_discover_gtk_config
  ensure_dunst_install
  ensure_prefs
  ensure_startup
  remove_legacy_custom_bin
  remove_legacy_dunst_install
  reload_icewm_if_needed
  start_applets
  start_discover
  start_dunst_tray
}

cmd_disable() {
  stop_dunst_tray
  stop_discover
  stop_applets
  remove_startup_block
  remove_prefs_block
  remove_dunst_install
  remove_discover_gtk_config
  remove_nm_tray_gtk_config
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
    to-dunst) cmd_to_dunst ;;
    to-lxqt) cmd_to_lxqt ;;
    tray|dunst-tray) cmd_tray ;;
    notify) cmd_notify "$@" ;;
    help|--help|-h) usage ;;
    *)
      usage >&2
      die "comando inválido: $command"
      ;;
  esac
}

main "$@"
