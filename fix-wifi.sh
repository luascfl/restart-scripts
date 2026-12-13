#!/usr/bin/env bash
set -euo pipefail

SCRIPT_NAME="$(basename "$0")"
SCRIPT_PATH="$(readlink -f "$0")"

# Prefixo para testes em sandbox: todos os caminhos de sistema ficam sob ele.
ROOT="${FIXWIFI_ROOT:-}"
SELFHEAL_SERVICE_NAME="fix-wifi-selfheal.service"
SELFHEAL_SERVICE_PATH="$ROOT/etc/systemd/system/${SELFHEAL_SERVICE_NAME}"
INSTALLED_SCRIPT_REAL="/usr/local/sbin/fix-wifi"
INSTALLED_SCRIPT_PATH="$ROOT$INSTALLED_SCRIPT_REAL"
UDEV_RULE_FILE="$ROOT/etc/udev/rules.d/70-wifi-name.rules"
R8169_ASPM_RULE_FILE="$ROOT/etc/udev/rules.d/99-r8169-aspm-fix.rules"
R8169_PCI_DIR="$ROOT/sys/bus/pci/devices/0000:01:00.0"
R8169_L0S_ASPM="$R8169_PCI_DIR/link/l0s_aspm"
R8169_CLKPM="$R8169_PCI_DIR/link/clkpm"
NM_APPLET_AUTOSTART="$ROOT/etc/xdg/autostart/nm-applet.desktop"
NM_TRAY_CONF_FILE="$ROOT/etc/xdg/nm-tray/nm-tray.conf"
NM_CONF_FILE="$ROOT/etc/NetworkManager/NetworkManager.conf"
NM_CONF_DIR="$ROOT/etc/NetworkManager/conf.d"
LEGACY_BOOT_SERVICE="$ROOT/etc/systemd/system/fix-wifi-boot.service"
LEGACY_WAIT_IWD="$ROOT/etc/systemd/system/NetworkManager.service.d/wait-iwd.conf"
SYS_NET="$ROOT/sys/class/net"
WIFI_MAC="5c:cd:5b:8c:c8:c8"   # MAC fixo da placa Intel AC 9462
EDUROAM_PROFILE="${EDUROAM_PROFILE:-eduroam (from geteduroam)}"
EDUROAM_API_URL="${EDUROAM_API_URL:-https://api.openai.com/v1/models}"
APT_UPDATED=0
CHANGES=0
STATUS_FAIL=0
PACKAGES=("nmcli network-manager" "rfkill rfkill" "iw iw" "dhcpcd dhcpcd")

log() {
  printf '[fix-wifi] %s\n' "$*"
}

warn() {
  printf '[fix-wifi] aviso: %s\n' "$*" >&2
}

die() {
  printf '[fix-wifi] erro: %s\n' "$*" >&2
  exit 1
}

applied() { log "aplicado: $*"; CHANGES=$((CHANGES + 1)); }
# Mudança que não exige reiniciar a stack Wi-Fi (só o que roda no próximo boot).
applied_quiet() { log "aplicado: $*"; }
already() { log "ja ok: $*"; }
removed() { log "removido: $*"; CHANGES=$((CHANGES + 1)); }
already_off() { log "ja desabilitado: $*"; }

usage() {
  cat <<EOF
Uso:
  $SCRIPT_NAME status      confere cada componente (incluindo perfil Eduroam e ausência de legados UFBA-Eduroam) e mostra detalhes de rede (somente leitura)
  $SCRIPT_NAME enable      instala e habilita o que faltar, limpa perfis legados UFBA-Eduroam e ativa o Eduroam se o SSID estiver visível; só reinicia a stack de rede se algo mudou ou se a conexão Wi-Fi não estiver saudável
  $SCRIPT_NAME disable     remove a auto recuperação, a regra udev e restaura o nm-applet do sistema
                           (NetworkManager e iwd continuam ativos, pacotes são mantidos)
  $SCRIPT_NAME self-heal   reparo: reinicia a stack de rede agora (é o que o serviço de boot executa)
  $SCRIPT_NAME help        mostra esta ajuda

Sobrescritas:
  FIXWIFI_ROOT     prefixo dos caminhos de sistema para teste
  EDUROAM_PROFILE  nome do perfil NetworkManager do Eduroam (padrão: "$EDUROAM_PROFILE")
EOF
}

has_cmd() {
  command -v "$1" >/dev/null
}

root_cmd() {
  if [[ $EUID -eq 0 || -n "$ROOT" ]]; then
    "$@"
    return
  fi

  if has_cmd sudo; then
    sudo "$@"
    return
  fi

  die "este passo precisa de root e sudo não está disponível"
}

ensure_apt_updated_once() {
  if [[ "$APT_UPDATED" -eq 1 ]]; then
    return
  fi

  log "Atualizando índice de pacotes (apt)"
  root_cmd apt-get update
  APT_UPDATED=1
}

install_package_if_missing() {
  local cmd_name="$1"
  local package_name="$2"

  if has_cmd "$cmd_name"; then
    already "pacote $package_name ($cmd_name)"
    return
  fi

  has_cmd apt-get || die "falta '$cmd_name' e apt-get não está disponível para instalar '$package_name'"

  log "Instalando pacote obrigatório: $package_name"
  ensure_apt_updated_once
  root_cmd env DEBIAN_FRONTEND=noninteractive apt-get install -y "$package_name"

  has_cmd "$cmd_name" || die "instalação de '$package_name' não disponibilizou '$cmd_name'"
  applied "pacote $package_name"
}

detect_wifi_iface() {
  local iface

  # 1. Procura pelo MAC fixo da placa (mais confiável)
  if [[ -n "${WIFI_MAC:-}" ]]; then
    for dev in "$SYS_NET"/*/address; do
      local addr
      addr="$(cat "$dev" 2>/dev/null || true)"
      if [[ "$addr" == "$WIFI_MAC" ]]; then
        iface="$(basename "$(dirname "$dev")")"
        printf '%s\n' "$iface"
        return 0
      fi
    done
  fi

  # 2. nmcli
  iface="$(nmcli -t -f DEVICE,TYPE device status 2>/dev/null | awk -F: '$2=="wifi" {print $1; exit}')"
  if [[ -n "$iface" ]]; then
    printf '%s\n' "$iface"
    return 0
  fi

  # 3. iw
  if has_cmd iw; then
    iface="$(iw dev | awk '$1=="Interface" {print $2; exit}')"
    if [[ -n "$iface" ]]; then
      printf '%s\n' "$iface"
      return 0
    fi
  fi

  # 4. sysfs
  iface="$(ls "$SYS_NET"/ | grep -E '^wl' | head -1)"
  if [[ -n "$iface" ]]; then
    printf '%s\n' "$iface"
    return 0
  fi

  return 1
}

detect_target_user() {
  if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
    printf '%s\n' "$SUDO_USER"
    return 0
  fi

  if [[ -n "${USER:-}" && "${USER}" != "root" ]]; then
    printf '%s\n' "$USER"
    return 0
  fi

  awk -F: '$3>=1000 && $1!="nobody" {print $1; exit}' /etc/passwd
}

reload_wifi_module() {
  log "Recarregando módulo do Wi-Fi (iwlmvm/iwlwifi)"

  # Para iwd antes para liberar o módulo
  root_cmd systemctl stop iwd.service || true
  sleep 2

  # Descarrega
  root_cmd modprobe -r iwlmvm 2>/dev/null || root_cmd rmmod -f iwlmvm 2>/dev/null || true
  root_cmd modprobe -r iwlwifi 2>/dev/null || root_cmd rmmod -f iwlwifi 2>/dev/null || true
  sleep 2

  # Recarrega
  root_cmd modprobe iwlwifi
  sleep 2
  root_cmd modprobe iwlmvm
  sleep 3

  # Aguarda interface aparecer (pode ser wlan0 ou wlan1)
  local attempts=0
  local iface=""
  while [[ -z "$iface" ]]; do
    iface="$(detect_wifi_iface || true)"
    if [[ -n "$iface" ]]; then
      break
    fi
    sleep 1
    attempts=$((attempts + 1))
    if [[ $attempts -ge 15 ]]; then
      die "interface Wi-Fi não apareceu após recarregar módulo"
    fi
  done

  log "Interface Wi-Fi detectada após reload: $iface"
}

is_iface_dormant_or_disconnected() {
  local iface="$1"
  local state

  state="$(cat "$SYS_NET"/"$iface"/operstate 2>/dev/null || true)"
  # dormant = associado mas sem IP / não autenticado; down = sem link
  [[ "$state" == "dormant" || "$state" == "down" || "$state" == "unknown" ]]
}

restart_wifi_stack() {
  local iface="$1"

  log "Desbloqueando rádio Wi-Fi"
  root_cmd rfkill unblock wifi || true

  # Se a interface está dormant/desconectada, tenta reload do módulo
  if is_iface_dormant_or_disconnected "$iface"; then
    warn "Interface $iface em estado problemático — recarregando módulo"
    reload_wifi_module
    # Reatualiza o nome da interface (pode ter mudado após reload)
    iface="$(detect_wifi_iface || true)"
    [[ -n "$iface" ]] || die "nenhuma interface Wi-Fi após reload do módulo"
    log "Interface após reload: $iface"
  fi

  log "Reiniciando iwd"
  root_cmd systemctl restart iwd.service
  sleep 5

  log "Aguardando iwd conectar em $iface..."
  local attempts=0
  while ! iwctl station "$iface" show 2>/dev/null | grep -q "connected"; do
    sleep 2
    attempts=$((attempts + 1))
    if [[ $attempts -ge 15 ]]; then
      warn "iwd não conectou em 30s — continuando assim mesmo"
      break
    fi
  done

  log "Rodando dhcpcd para garantir IP e rota"
  root_cmd dhcpcd "$iface" || true
  sleep 5

  log "Habilitando e reiniciando NetworkManager"
  root_cmd systemctl enable NetworkManager >/dev/null
  root_cmd systemctl restart NetworkManager
  sleep 5

  # Reatualiza iface após iwd subir — pode ter mudado de wlan1 para wlan0
  local active_iface
  active_iface="$(detect_wifi_iface || true)"
  [[ -n "$active_iface" ]] && iface="$active_iface"

  nmcli radio wifi on || true
  nmcli device set "$iface" managed yes || true

  if [[ -n "${DISPLAY:-}" ]] && has_cmd nm-tray; then
    log "Reiniciando nm-tray"
    pkill -x nm-tray || true
    local tray_attempt
    for tray_attempt in {1..5}; do
      if pgrep -x nm-tray >/dev/null 2>&1; then
        log "nm-tray reiniciado pela sessão"
        return
      fi
      sleep 1
    done
    nohup nm-tray >/dev/null 2>&1 &
  fi
}

report_result() {
  local iface="$1"
  local state ip4

  state="$(nmcli -t -f DEVICE,STATE device status 2>/dev/null | awk -F: -v iface="$iface" '$1==iface {print $2; exit}')"
  ip4="$(nmcli -g IP4.ADDRESS device show "$iface" 2>/dev/null | awk 'NF {print; exit}')"

  printf '\n'
  log "Estado final da interface $iface: ${state:-desconhecido}"

  if [[ -n "$ip4" ]]; then
    log "IP obtido: $ip4"
    ping -c 2 8.8.8.8 > /dev/null 2>&1 && log "Internet OK" || warn "sem rota para internet"
    ping -c 2 google.com > /dev/null 2>&1 && log "DNS OK" || warn "DNS falhou"
  else
    warn "Sem IP — em redes novas, selecione a rede no tray e informe a senha uma vez para salvar o perfil"
  fi
}


unit_on() {
  systemctl is-enabled --quiet "$1" 2>/dev/null && systemctl is-active --quiet "$1" 2>/dev/null
}

unit_enabled() { systemctl is-enabled --quiet "$1" 2>/dev/null; }
unit_active() { systemctl is-active --quiet "$1" 2>/dev/null; }

# Instala origem em destino com modo, via root, só quando o conteúdo difere.
gen_udev_rule() {
  printf 'SUBSYSTEM=="net", ACTION=="add", ATTR{address}=="%s", NAME="wlan0"\n' "$WIFI_MAC"
}

gen_nm_tray_conf() {
  cat <<'EOF'
[General]
connectionsEditor=nm-connection-editor
EOF
}

gen_r8169_aspm_rule() {
  cat <<'EOF'
# Keep the Realtek RTL810xE PCIe link out of L0s and Clock PM.
# US-007 measured 144 visible AER errors plus 102 rate-limited errors in 90 seconds
# with both settings on, and zero errors in the same window with both settings off.
# Reversal: remove this file, reload udev rules, and reboot.
ACTION=="add", SUBSYSTEM=="pci", ATTR{vendor}=="0x10ec", ATTR{device}=="0x8136", TEST=="link/l0s_aspm", ATTR{link/l0s_aspm}="0"
ACTION=="add", SUBSYSTEM=="pci", ATTR{vendor}=="0x10ec", ATTR{device}=="0x8136", TEST=="link/clkpm", ATTR{link/clkpm}="0"
EOF
}

gen_selfheal_unit() {
  cat <<EOF
[Unit]
Description=Auto recuperação do Wi-Fi e indicador do NetworkManager
After=iwd.service NetworkManager.service
Wants=iwd.service NetworkManager.service

[Service]
Type=oneshot
RemainAfterExit=no
ExecStart=${INSTALLED_SCRIPT_REAL} self-heal

[Install]
WantedBy=multi-user.target
EOF
}

install_generated() { # gerador destino modo
  local tmp
  tmp="$(mktemp)"
  "$1" > "$tmp"
  root_cmd install -D -m "$3" "$tmp" "$2"
  rm -f "$tmp"
}

udev_rule_ok() { [[ -f "$UDEV_RULE_FILE" ]] && grep -q "$WIFI_MAC" "$UDEV_RULE_FILE" 2>/dev/null; }
nm_tray_conf_ok() { [[ -f "$NM_TRAY_CONF_FILE" ]] && gen_nm_tray_conf | cmp -s - "$NM_TRAY_CONF_FILE"; }
selfheal_unit_ok() { [[ -f "$SELFHEAL_SERVICE_PATH" ]] && gen_selfheal_unit | cmp -s - "$SELFHEAL_SERVICE_PATH"; }
selfheal_script_ok() { [[ -x "$INSTALLED_SCRIPT_PATH" ]] && cmp -s "$SCRIPT_PATH" "$INSTALLED_SCRIPT_PATH"; }

r8169_aspm_rule_ok() { [[ -f "$R8169_ASPM_RULE_FILE" ]] && gen_r8169_aspm_rule | cmp -s - "$R8169_ASPM_RULE_FILE"; }

apply_r8169_aspm_settings() {
  if [[ ! -r "$R8169_L0S_ASPM" || ! -r "$R8169_CLKPM" ]]; then
    already "RTL810xE ausente, regra será aplicada quando ela aparecer"
    return
  fi

  if [[ "$(cat "$R8169_L0S_ASPM")" == 0 && "$(cat "$R8169_CLKPM")" == 0 ]]; then
    already "L0s e clock PM da RTL810xE desabilitados"
    return
  fi

  root_cmd sh -c 'printf 0 > "$1"; printf 0 > "$2"' sh "$R8169_L0S_ASPM" "$R8169_CLKPM"
  [[ "$(cat "$R8169_L0S_ASPM")" == 0 && "$(cat "$R8169_CLKPM")" == 0 ]] || die "não foi possível desabilitar L0s e clock PM da RTL810xE"
  applied_quiet "L0s e clock PM da RTL810xE desabilitados"
}

ensure_r8169_aspm_rule() {
  if r8169_aspm_rule_ok; then
    already "regra AER da RTL810xE ($R8169_ASPM_RULE_FILE)"
  else
    install_generated gen_r8169_aspm_rule "$R8169_ASPM_RULE_FILE" 0644
    root_cmd udevadm control --reload-rules || true
    applied_quiet "regra AER da RTL810xE"
  fi

  apply_r8169_aspm_settings
}

wifi_healthy() { # iface → conectado e com IPv4
  local iface="$1" state ip4
  state="$(nmcli -t -f DEVICE,STATE device status 2>/dev/null | awk -F: -v iface="$iface" '$1==iface {print $2; exit}')"
  ip4="$(nmcli -g IP4.ADDRESS device show "$iface" 2>/dev/null | awk 'NF {print; exit}')"
  [[ "$state" == connected && -n "$ip4" ]]
}

ensure_udev_mac_rule() {
  if [[ -z "${WIFI_MAC:-}" ]]; then
    warn "WIFI_MAC não definido, pulando regra udev"
    return
  fi

  if udev_rule_ok; then
    already "regra udev ($UDEV_RULE_FILE)"
    return
  fi

  install_generated gen_udev_rule "$UDEV_RULE_FILE" 0644
  root_cmd udevadm control --reload-rules || true
  applied "regra udev para fixar o nome da interface Wi-Fi como wlan0"
}

remove_wifi_backend_iwd_from_file() {
  local file_path="$1"

  [[ -f "$file_path" ]] || return 0

  if grep -q '^[[:space:]]*wifi\.backend=iwd[[:space:]]*$' "$file_path"; then
    root_cmd sed -i '/^[[:space:]]*wifi\.backend=iwd[[:space:]]*$/d' "$file_path"
    removed "wifi.backend=iwd de $file_path"
  fi
}

fix_tray_duplicates() {
  if [[ -f "$NM_APPLET_AUTOSTART" ]]; then
    root_cmd mv "$NM_APPLET_AUTOSTART" "$NM_APPLET_AUTOSTART.bak" || true
    pkill -x nm-applet || true
    applied "nm-applet duplicado do sistema desabilitado"
  else
    already "nm-applet duplicado do sistema desabilitado"
  fi

  local target_user user_home autostart_file
  target_user="$(detect_target_user || true)"
  if [[ -n "$target_user" ]]; then
    user_home="$(getent passwd "$target_user" | cut -d: -f6)"
    autostart_file="$user_home/.config/autostart/fix-wifi-networkmanager-tray.desktop"
    if [[ -f "$autostart_file" ]]; then
      rm -f "$autostart_file"
      removed "autostart legado do tray"
    fi
  fi
}

ensure_nm_tray_editor() {
  if nm_tray_conf_ok; then
    already "editor de conexões do nm-tray ($NM_TRAY_CONF_FILE)"
    return
  fi

  install_generated gen_nm_tray_conf "$NM_TRAY_CONF_FILE" 0644
  applied_quiet "editor de conexões do nm-tray ($NM_TRAY_CONF_FILE)"
}

cleanup_old_fix_and_conflicts() {
  local changed=0
  local conf_file

  if [[ -f "$LEGACY_BOOT_SERVICE" ]]; then
    root_cmd systemctl disable --now fix-wifi-boot.service || true
    root_cmd rm -f "$LEGACY_BOOT_SERVICE"
    removed "serviço legado fix-wifi-boot.service"
    changed=1
  fi

  if [[ -f "$LEGACY_WAIT_IWD" ]]; then
    root_cmd rm -f "$LEGACY_WAIT_IWD"
    removed "override legado wait-iwd.conf"
    changed=1
  fi

  remove_wifi_backend_iwd_from_file "$NM_CONF_FILE"

  if [[ -d "$NM_CONF_DIR" ]]; then
    while IFS= read -r conf_file; do
      remove_wifi_backend_iwd_from_file "$conf_file"
    done < <(find "$NM_CONF_DIR" -maxdepth 1 -type f -name '*.conf' -print)
  fi

  if unit_on iwd.service; then
    already "iwd habilitado e ativo como backend de Wi-Fi"
  else
    root_cmd systemctl enable iwd.service || true
    root_cmd systemctl start iwd.service || true
    applied "iwd habilitado e ativo como backend de Wi-Fi"
  fi

  if [[ "$changed" -eq 1 ]]; then
    root_cmd systemctl daemon-reload
  fi
}

ensure_selfheal_service() {
  local unit_changed=0

  if selfheal_script_ok; then
    already "script instalado ($INSTALLED_SCRIPT_PATH)"
  else
    root_cmd install -D -m 0755 "$SCRIPT_PATH" "$INSTALLED_SCRIPT_PATH"
    applied_quiet "script instalado ($INSTALLED_SCRIPT_PATH)"
  fi

  if selfheal_unit_ok; then
    already "serviço de auto recuperação ($SELFHEAL_SERVICE_PATH)"
  else
    install_generated gen_selfheal_unit "$SELFHEAL_SERVICE_PATH" 0644
    applied_quiet "serviço de auto recuperação ($SELFHEAL_SERVICE_PATH)"
    unit_changed=1
  fi
  [[ "$unit_changed" -eq 0 ]] || root_cmd systemctl daemon-reload

  if unit_enabled "$SELFHEAL_SERVICE_NAME"; then
    already "$SELFHEAL_SERVICE_NAME habilitado"
  else
    root_cmd systemctl enable "$SELFHEAL_SERVICE_NAME" >/dev/null
    applied_quiet "$SELFHEAL_SERVICE_NAME habilitado"
  fi
}

ensure_networkmanager_enabled() {
  if unit_enabled NetworkManager; then
    already "NetworkManager habilitado"
  else
    root_cmd systemctl enable NetworkManager >/dev/null
    applied_quiet "NetworkManager habilitado"
  fi
}

do_enable() {
  local iface

  for entry in "${PACKAGES[@]}"; do
    install_package_if_missing ${entry}
  done

  ensure_udev_mac_rule
  ensure_r8169_aspm_rule
  fix_tray_duplicates
  ensure_nm_tray_editor
  cleanup_old_fix_and_conflicts
  ensure_selfheal_service
  ensure_networkmanager_enabled

  iface="$(detect_wifi_iface || true)"
  [[ -n "$iface" ]] || die "nenhuma interface Wi-Fi detectada"

  if [[ "$CHANGES" -eq 0 ]] && wifi_healthy "$iface"; then
    already "stack Wi-Fi saudável em $iface (nenhum reinício necessário)"
  else
    restart_wifi_stack "$iface"

    # Reatualiza iface pois pode ter mudado após reload do módulo
    iface="$(detect_wifi_iface || true)"
    [[ -n "$iface" ]] || die "nenhuma interface Wi-Fi detectada após restart"

    report_result "$iface"
  fi

  ensure_eduroam
}

do_disable() {
  local daemon_reload=0

  if unit_enabled "$SELFHEAL_SERVICE_NAME" || unit_active "$SELFHEAL_SERVICE_NAME"; then
    root_cmd systemctl disable --now "$SELFHEAL_SERVICE_NAME" >/dev/null 2>&1 || true
    removed "$SELFHEAL_SERVICE_NAME desabilitado"
  else
    already_off "$SELFHEAL_SERVICE_NAME"
  fi

  if [[ -e "$SELFHEAL_SERVICE_PATH" ]]; then
    root_cmd rm -f "$SELFHEAL_SERVICE_PATH"
    removed "unit $SELFHEAL_SERVICE_PATH"
    daemon_reload=1
  else
    already_off "unit do serviço de auto recuperação"
  fi

  if [[ -e "$INSTALLED_SCRIPT_PATH" ]]; then
    root_cmd rm -f "$INSTALLED_SCRIPT_PATH"
    removed "script instalado $INSTALLED_SCRIPT_PATH"
  else
    already_off "script instalado"
  fi
  [[ "$daemon_reload" -eq 0 ]] || root_cmd systemctl daemon-reload

  if [[ -f "$UDEV_RULE_FILE" ]]; then
    if gen_udev_rule | cmp -s - "$UDEV_RULE_FILE"; then
      root_cmd rm -f "$UDEV_RULE_FILE"
      root_cmd udevadm control --reload-rules || true
      removed "regra udev ($UDEV_RULE_FILE)"
    else
      warn "$UDEV_RULE_FILE foi modificada manualmente, mantida"
    fi
  else
    already_off "regra udev"
  fi

  if [[ -f "$R8169_ASPM_RULE_FILE" ]]; then
    if gen_r8169_aspm_rule | cmp -s - "$R8169_ASPM_RULE_FILE"; then
      root_cmd rm -f "$R8169_ASPM_RULE_FILE"
      root_cmd udevadm control --reload-rules || true
      removed "regra AER da RTL810xE"
    else
      warn "$R8169_ASPM_RULE_FILE foi modificada manualmente, mantida"
    fi
  else
    already_off "regra AER da RTL810xE"
  fi

  if [[ -f "$NM_APPLET_AUTOSTART.bak" && ! -e "$NM_APPLET_AUTOSTART" ]]; then
    root_cmd mv "$NM_APPLET_AUTOSTART.bak" "$NM_APPLET_AUTOSTART"
    removed "nm-applet do sistema restaurado"
  else
    already_off "nm-applet do sistema (nada a restaurar)"
  fi

  if [[ -f "$NM_TRAY_CONF_FILE" ]]; then
    if gen_nm_tray_conf | cmp -s - "$NM_TRAY_CONF_FILE"; then
      root_cmd rm -f "$NM_TRAY_CONF_FILE"
      root_cmd rmdir --ignore-fail-on-non-empty "$(dirname "$NM_TRAY_CONF_FILE")" 2>/dev/null || true
      removed "editor de conexões do nm-tray ($NM_TRAY_CONF_FILE)"
    else
      warn "$NM_TRAY_CONF_FILE foi modificada manualmente, mantida"
    fi
  else
    already_off "editor de conexões do nm-tray"
  fi
}

report() {
  if [[ "$1" == ok ]]; then
    printf '[ok] %s\n' "$2"
  else
    printf '[faltando] %s: %s\n' "$2" "$3"
    STATUS_FAIL=1
  fi
}

show_network_details() {
  local iface="$1"
  log "Status geral de rede"
  nmcli general status || true
  nmcli device status || true

  if [[ -n "$iface" ]]; then
    log "Detalhes da interface Wi-Fi: $iface"
    nmcli -f GENERAL.DEVICE,GENERAL.STATE,IP4.ADDRESS,IP4.GATEWAY device show "$iface" || true
  fi
}

do_status() {
  local iface entry cmd_name package_name

  for entry in "${PACKAGES[@]}"; do
    read -r cmd_name package_name <<< "$entry"
    if has_cmd "$cmd_name"; then report ok "pacote $package_name"; else report faltando "pacote $package_name" "$cmd_name não encontrado"; fi
  done

  if udev_rule_ok; then report ok "regra udev"; else report faltando "regra udev" "$UDEV_RULE_FILE ausente ou sem $WIFI_MAC"; fi
  if r8169_aspm_rule_ok; then report ok "regra AER da RTL810xE"; else report faltando "regra AER da RTL810xE" "$R8169_ASPM_RULE_FILE ausente ou diferente"; fi
  if [[ -d "$R8169_PCI_DIR" ]]; then
    if [[ "$(cat "$R8169_L0S_ASPM" 2>/dev/null)" == 0 && "$(cat "$R8169_CLKPM" 2>/dev/null)" == 0 ]]; then
      report ok "L0s e clock PM da RTL810xE desabilitados"
    else
      report faltando "L0s e clock PM da RTL810xE" "valores atuais: l0s=$(cat "$R8169_L0S_ASPM" 2>/dev/null || true), clkpm=$(cat "$R8169_CLKPM" 2>/dev/null || true)"
    fi
  else
    report ok "RTL810xE não presente neste host"
  fi
  if [[ -f "$NM_APPLET_AUTOSTART" ]]; then report faltando "nm-applet duplicado" "autostart do sistema ainda ativo"; else report ok "nm-applet duplicado desabilitado"; fi
  if nm_tray_conf_ok; then report ok "editor de conexões do nm-tray"; else report faltando "editor de conexões do nm-tray" "$NM_TRAY_CONF_FILE ausente ou diferente"; fi
  if unit_on iwd.service; then report ok "iwd habilitado e ativo"; else report faltando "iwd" "desabilitado ou inativo"; fi
  if unit_on NetworkManager.service; then report ok "NetworkManager habilitado e ativo"; else report faltando "NetworkManager" "desabilitado ou inativo"; fi
  if selfheal_script_ok; then report ok "script instalado"; else report faltando "script instalado" "$INSTALLED_SCRIPT_PATH ausente ou diferente"; fi
  if selfheal_unit_ok; then report ok "unit de auto recuperação"; else report faltando "unit de auto recuperação" "$SELFHEAL_SERVICE_PATH ausente ou diferente"; fi
  if unit_enabled "$SELFHEAL_SERVICE_NAME"; then report ok "$SELFHEAL_SERVICE_NAME habilitado"; else report faltando "$SELFHEAL_SERVICE_NAME" "desabilitado"; fi

  iface="$(detect_wifi_iface || true)"
  if [[ -z "$iface" ]]; then
    report faltando "interface Wi-Fi" "nenhuma detectada"
  elif wifi_healthy "$iface"; then
    report ok "interface $iface conectada com IPv4"
  else
    report faltando "interface $iface" "sem conexão ou sem IPv4"
  fi

  if eduroam_profile_exists; then
    report ok "perfil Eduroam ($EDUROAM_PROFILE)"
  else
    report faltando "perfil Eduroam" "$EDUROAM_PROFILE não encontrado (importe com geteduroam)"
  fi

  if [[ -z "$(eduroam_legacy_uuids || true)" ]]; then
    report ok "sem perfis legados UFBA-Eduroam"
  else
    report faltando "perfis legados UFBA-Eduroam" "ainda presente (rode enable)"
  fi

  local active_eduroam_dev
  active_eduroam_dev="$(eduroam_find_active_profile_device || true)"
  if [[ -n "$active_eduroam_dev" ]]; then
    report ok "Eduroam ativo em $active_eduroam_dev"
  fi

  show_network_details "$iface"
  return "$STATUS_FAIL"
}

run_self_heal() {
  local iface

  has_cmd nmcli || die "nmcli não encontrado, rode '$SCRIPT_NAME enable' para o bootstrap completo"
  has_cmd rfkill || die "rfkill não encontrado, rode '$SCRIPT_NAME enable' para o bootstrap completo"

  fix_tray_duplicates
  ensure_nm_tray_editor
  cleanup_old_fix_and_conflicts

  iface="$(detect_wifi_iface || true)"
  [[ -n "$iface" ]] || die "nenhuma interface Wi-Fi detectada"

  restart_wifi_stack "$iface"

  # Reatualiza iface pois pode ter mudado após reload do módulo
  iface="$(detect_wifi_iface || true)"
  [[ -n "$iface" ]] || die "nenhuma interface Wi-Fi detectada após restart"

  report_result "$iface"
}

eduroam_find_wifi_devices() {
  nmcli -t -f DEVICE,TYPE device status |
    awk -F: '$2 == "wifi" { print $1 }'
}

eduroam_find_wifi_device() {
  eduroam_find_wifi_devices | awk 'NR == 1 { print; exit }'
}

eduroam_is_visible() {
  local wifi_device="$1"

  nmcli -t -f SSID device wifi list ifname "$wifi_device" --rescan auto |
    awk '$0 == "eduroam" { found = 1 } END { exit !found }'
}

eduroam_profile_exists() {
  nmcli -g connection.uuid connection show "$EDUROAM_PROFILE" >/dev/null 2>&1
}

eduroam_profile_is_active() {
  local wifi_device="$1"
  [[ "$(nmcli -g GENERAL.CONNECTION device show "$wifi_device" 2>/dev/null)" == "$EDUROAM_PROFILE" ]]
}

eduroam_find_active_profile_device() {
  local wifi_device

  while IFS= read -r wifi_device; do
    if eduroam_profile_is_active "$wifi_device"; then
      printf '%s\n' "$wifi_device"
      return 0
    fi
  done < <(eduroam_find_wifi_devices)

  return 1
}

eduroam_legacy_uuids() {
  local uuid name type ssid

  [[ "$EDUROAM_PROFILE" == "UFBA-Eduroam" ]] && return 0

  while IFS=: read -r uuid name type; do
    [[ "$name" == "UFBA-Eduroam" && "$type" == "802-11-wireless" ]] || continue

    ssid="$(nmcli -g 802-11-wireless.ssid connection show uuid "$uuid" 2>/dev/null || true)"
    [[ "$ssid" == "eduroam" ]] || continue

    printf '%s\n' "$uuid"
  done < <(nmcli -t -f UUID,NAME,TYPE connection show 2>/dev/null || true)
}

eduroam_check_openai_reachability() {
  local status

  has_cmd curl || return 0

  if ! status="$(curl --silent --show-error --max-time 15 --output /dev/null --write-out '%{http_code}' "$EDUROAM_API_URL" 2>/dev/null)"; then
    warn "eduroam: não foi possível estabelecer HTTPS com api.openai.com"
    return 0
  fi

  if [[ "$status" == "000" ]]; then
    warn "eduroam: api.openai.com não retornou resposta HTTP"
    return 0
  fi

  log "eduroam: api.openai.com acessível (HTTP $status)"
}

ensure_eduroam() {
  local uuid removed_legacy=0 active_wifi_device wifi_device

  [[ "$(uname -s)" == "Linux" ]] || return 0
  has_cmd nmcli || return 0

  if ! eduroam_profile_exists; then
    warn "eduroam: perfil NetworkManager não encontrado: $EDUROAM_PROFILE (importe com geteduroam primeiro)"
    return 0
  fi

  while IFS= read -r uuid; do
    [[ -n "$uuid" ]] || continue
    nmcli connection delete uuid "$uuid" >/dev/null
    applied_quiet "eduroam: perfil legado UFBA-Eduroam removido ($uuid)"
    removed_legacy=1
  done < <(eduroam_legacy_uuids)

  if [[ "$removed_legacy" -eq 0 ]]; then
    already "eduroam: sem perfis legados UFBA-Eduroam"
  fi

  active_wifi_device="$(eduroam_find_active_profile_device || true)"
  if [[ -n "$active_wifi_device" ]]; then
    already "eduroam: perfil ativo em $active_wifi_device ($EDUROAM_PROFILE)"
    eduroam_check_openai_reachability
    return 0
  fi

  wifi_device="$(eduroam_find_wifi_device || true)"
  if [[ -n "$wifi_device" ]] && eduroam_is_visible "$wifi_device"; then
    log "eduroam: ativando $EDUROAM_PROFILE em $wifi_device"
    if [[ -t 0 ]]; then
      nmcli --ask connection up "$EDUROAM_PROFILE" ifname "$wifi_device"
    else
      nmcli connection up "$EDUROAM_PROFILE" ifname "$wifi_device"
    fi
    applied_quiet "eduroam: perfil conectado em $wifi_device ($EDUROAM_PROFILE)"
    eduroam_check_openai_reachability
  else
    already "eduroam: SSID eduroam fora de alcance (mantendo conexão atual)"
  fi
}

main() {
  case "${1:-help}" in
    status)
      has_cmd nmcli || die "nmcli não encontrado"
      has_cmd systemctl || die "systemctl não encontrado"
      do_status
      ;;
    enable) do_enable ;;
    disable) do_disable ;;
    self-heal) run_self_heal ;;
    help|-h|--help) usage ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
}

main "$@"
