#!/usr/bin/env bash
# Enable Discover update notifications in IceWM without starting KDE services.
set -euo pipefail

readonly SCRIPT_NAME="$(basename "$0")"
readonly TARGET_HOME="${TARGET_HOME:-$HOME}"
readonly notifier_package="plasma-discover-notifier"
readonly notifier_binary="${DISCOVER_NOTIFIER_BIN:-/usr/lib/x86_64-linux-gnu/libexec/DiscoverNotifier}"
readonly startup_file="${ICEWM_STARTUP:-$TARGET_HOME/.icewm/startup}"
readonly discover_gtk_dir="${DISCOVER_GTK_DIR:-$TARGET_HOME/.config/icewm-discover-gtk}"
readonly discover_gtk_settings="$discover_gtk_dir/gtk-3.0/settings.ini"
readonly discover_rc_link="$discover_gtk_dir/discoverrc"
readonly TRAY_COLOR_SCHEME="${TRAY_COLOR_SCHEME:-auto}"
readonly skip_runtime="${DISCOVER_NOTIFIER_SKIP_RUNTIME:-0}"
readonly managed_marker="# Discover's packaged autostart is limited to KDE sessions. Start its update"
readonly notifier_process_pattern='/DiscoverNotifier( |$)'
GTK_CONFIG_CHANGED=0
STATUS_FAIL=0

tmp_file=""
cleanup() {
    [[ -z "$tmp_file" ]] || rm -f -- "$tmp_file"
}
trap cleanup EXIT

usage() {
    cat <<EOF
Uso: $SCRIPT_NAME <status|enable|disable>

  status    confere pacote, executável, bloco no startup do IceWM e processo (somente leitura)
  enable    instala o pacote se faltar, grava o bloco no startup e inicia o notificador se não estiver rodando
  disable   para o notificador e remove o bloco gerenciado do startup (o pacote é mantido)

Sobrescritas para teste: TARGET_HOME, ICEWM_STARTUP, DISCOVER_NOTIFIER_BIN, DISCOVER_GTK_DIR, TRAY_COLOR_SCHEME (auto|dark|light), DISCOVER_NOTIFIER_SKIP_RUNTIME.
EOF
}

package_installed() {
    [[ "$(dpkg-query -W -f='${db:Status-Status}' "$notifier_package" 2>/dev/null || true)" == "installed" ]]
}

notifier_running() {
    pgrep -f "$notifier_process_pattern" >/dev/null 2>&1
}

resolve_color_scheme() {
    case "$TRAY_COLOR_SCHEME" in
        dark|light)
            printf '%s\n' "$TRAY_COLOR_SCHEME"
            return 0
            ;;
        auto) ;;
        *)
            printf 'Erro: valor inválido para TRAY_COLOR_SCHEME: %s (use auto, dark ou light)\n' "$TRAY_COLOR_SCHEME" >&2
            exit 1
            ;;
    esac

    if [[ "$skip_runtime" != 1 && "$TARGET_HOME" == "$HOME" ]] && command -v gsettings >/dev/null 2>&1; then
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

gen_gtk_settings() {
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
# Managed by setup_icewm_discover_notifier.sh so DiscoverNotifier resolves update-* icons under IceWM.
[Settings]
gtk-theme-name = $gtk_theme
gtk-application-prefer-dark-theme = $prefer_dark
gtk-icon-theme-name = oxygen
gtk-font-name = Ubuntu 11
gtk-cursor-theme-name = breeze_cursors
gtk-cursor-theme-size = 16
EOF
}

gtk_config_matches() {
    [[ -f "$discover_gtk_settings" ]] &&
        gen_gtk_settings | cmp -s - "$discover_gtk_settings" &&
        [[ -L "$discover_rc_link" ]] &&
        [[ "$(readlink -- "$discover_rc_link")" == "$TARGET_HOME/.config/discoverrc" ]]
}

ensure_gtk_config() {
    if gtk_config_matches; then
        printf 'ja ok: tema de ícones do Discover (%s)\n' "$discover_gtk_settings"
        return
    fi

    mkdir -p -- "$(dirname -- "$discover_gtk_settings")"
    tmp_file="$(mktemp "${discover_gtk_settings}.tmp.XXXXXX")"
    gen_gtk_settings >"$tmp_file"
    chmod 0644 "$tmp_file"
    mv -f -- "$tmp_file" "$discover_gtk_settings"
    tmp_file=""

    ln -sfn -- "$TARGET_HOME/.config/discoverrc" "$discover_rc_link"
    gtk_config_matches || {
        printf 'Erro: falha ao validar %s.\n' "$discover_gtk_settings" >&2
        exit 1
    }
    GTK_CONFIG_CHANGED=1
    printf 'aplicado: tema de ícones do Discover (%s)\n' "$discover_gtk_settings"
}

remove_gtk_config() {
    if [[ ! -d "$discover_gtk_dir" && ! -e "$discover_gtk_settings" && ! -L "$discover_rc_link" ]]; then
        printf 'ja desabilitado: tema de ícones do Discover\n'
        return
    fi

    rm -f -- "$discover_gtk_settings" "$discover_rc_link"
    rmdir -- "$discover_gtk_dir/gtk-3.0" 2>/dev/null || true
    rmdir -- "$discover_gtk_dir" 2>/dev/null || true
    printf 'removido: tema de ícones do Discover (%s)\n' "$discover_gtk_dir"
}

notifier_has_theme_env() {
    local pid
    pid="$(pgrep -f "$notifier_process_pattern" | head -n 1 || true)"
    [[ -n "$pid" && -r "/proc/$pid/environ" ]] || return 1
    tr '\0' '\n' <"/proc/$pid/environ" | grep -qxF "QT_QPA_PLATFORMTHEME=gtk3" &&
        tr '\0' '\n' <"/proc/$pid/environ" | grep -qxF "XDG_CONFIG_HOME=$discover_gtk_dir"
}

wait_for_notifier() {
    local attempt=1
    while [[ "$attempt" -le 16 ]]; do
        notifier_running && return 0
        sleep 0.25
        attempt=$((attempt + 1))
    done
    return 1
}

wait_for_notifier_exit() {
    local attempt=1
    while [[ "$attempt" -le 16 ]]; do
        notifier_running || return 0
        sleep 0.25
        attempt=$((attempt + 1))
    done
    return 1
}

launch_notifier() {
    if command -v setsid >/dev/null 2>&1; then
        QT_QPA_PLATFORMTHEME=gtk3 XDG_CONFIG_HOME="$discover_gtk_dir" setsid -f "$notifier_binary" --check-delay 20 </dev/null >/dev/null 2>&1
    else
        QT_QPA_PLATFORMTHEME=gtk3 XDG_CONFIG_HOME="$discover_gtk_dir" nohup "$notifier_binary" --check-delay 20 </dev/null >/dev/null 2>&1 &
    fi
}

# Bloco gerenciado: da linha-marcador até o "fi" que fecha o if (sem if aninhado).
gen_block() {
    cat <<EOF
$managed_marker
# notifier explicitly so IceWM displays available software updates in the tray.
if [ -x $notifier_binary ] &&
   ! pgrep -f '/DiscoverNotifier( |\$)' >/dev/null; then
  _dn_theme='Breeze'
  _dn_dark=0
  _dn_scheme="\$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null || true)"
  case "\$_dn_scheme" in
    *prefer-dark*) _dn_theme='Breeze-Dark'; _dn_dark=1 ;;
    *prefer-light*) _dn_theme='Breeze'; _dn_dark=0 ;;
    *) grep -qiE '^gtk-application-prefer-dark-theme[[:space:]]*=[[:space:]]*(1|true)\$|^gtk-theme-name[[:space:]]*=[[:space:]]*.*dark' '$TARGET_HOME/.config/gtk-3.0/settings.ini' 2>/dev/null && { _dn_theme='Breeze-Dark'; _dn_dark=1; } || true ;;
  esac
  mkdir -p '$discover_gtk_dir/gtk-3.0'
  printf '# Managed by setup_icewm_discover_notifier.sh so DiscoverNotifier resolves update-* icons under IceWM.\n[Settings]\ngtk-theme-name = %s\ngtk-application-prefer-dark-theme = %s\ngtk-icon-theme-name = oxygen\ngtk-font-name = Ubuntu 11\ngtk-cursor-theme-name = breeze_cursors\ngtk-cursor-theme-size = 16\n' "\$_dn_theme" "\$_dn_dark" >'$discover_gtk_settings'
  ln -sfn '$TARGET_HOME/.config/discoverrc' '$discover_rc_link'
  QT_QPA_PLATFORMTHEME=gtk3 XDG_CONFIG_HOME='$discover_gtk_dir' setsid -f $notifier_binary --check-delay 20 </dev/null >/dev/null 2>&1 || \\
    QT_QPA_PLATFORMTHEME=gtk3 XDG_CONFIG_HOME='$discover_gtk_dir' nohup $notifier_binary --check-delay 20 </dev/null >/dev/null 2>&1 &
fi
EOF
}

current_block() {
    [[ -f "$startup_file" ]] || return 0
    awk -v marker="$managed_marker" '
        $0 == marker { inside = 1 }
        inside { print }
        inside && $0 == "fi" { inside = 0 }
    ' "$startup_file"
}

block_is_current() { [[ "$(current_block)" == "$(gen_block)" ]]; }
block_present() { [[ -n "$(current_block)" ]]; }

# Remove o bloco gerenciado e as linhas em branco que sobrarem no fim.
strip_block() {
    awk -v marker="$managed_marker" '
        $0 == marker { skipping = 1; next }
        skipping {
            if ($0 == "fi") skipping = 0
            next
        }
        { lines[++n] = $0 }
        END { while (n > 0 && lines[n] == "") n--; for (i = 1; i <= n; i++) print lines[i] }
    ' "$startup_file"
}

refuse_symlink() {
    if [[ -L "$startup_file" ]]; then
        printf 'Erro: recusa alterar startup simbólico: %s\n' "$startup_file" >&2
        exit 1
    fi
}

ensure_package() {
    if package_installed; then
        printf 'ja ok: pacote %s\n' "$notifier_package"
        return
    fi
    printf 'aplicado: instalando %s\n' "$notifier_package"
    if [[ "$(id -u)" -eq 0 ]]; then
        apt-get install -y "$notifier_package"
    else
        sudo apt-get install -y "$notifier_package"
    fi
    if ! package_installed; then
        printf 'Erro: o pacote %s não ficou instalado.\n' "$notifier_package" >&2
        exit 1
    fi
}

do_enable() {
    ensure_package

    if [[ ! -x "$notifier_binary" ]]; then
        printf 'Erro: executável do Discover não encontrado em %s.\n' "$notifier_binary" >&2
        exit 1
    fi
    refuse_symlink

    mkdir -p -- "$(dirname -- "$startup_file")"
    [[ -f "$startup_file" ]] || printf '#!/bin/sh\n' > "$startup_file"

    if block_is_current; then
        printf 'ja ok: bloco no startup (%s)\n' "$startup_file"
    else
        local backup_file="${startup_file}.discover-notifier.orig"
        [[ -e "$backup_file" ]] || cp -- "$startup_file" "$backup_file"

        tmp_file="$(mktemp "$(dirname -- "$startup_file")/.startup.XXXXXX")"
        { strip_block; printf '\n'; gen_block; } > "$tmp_file"

        if ! sh -n "$tmp_file"; then
            printf 'Erro: a configuração gerada para %s é inválida.\n' "$startup_file" >&2
            exit 1
        fi

        chmod --reference="$startup_file" "$tmp_file"
        mv -- "$tmp_file" "$startup_file"
        tmp_file=""
        printf 'aplicado: bloco no startup (%s)\n' "$startup_file"
    fi

    ensure_gtk_config
    sh -n "$startup_file"

    if [[ "$skip_runtime" == 1 || -z "${DISPLAY:-}" ]]; then
        return 0
    fi

    if notifier_running; then
        if [[ "$GTK_CONFIG_CHANGED" -eq 1 ]] || ! notifier_has_theme_env; then
            pkill -f "$notifier_process_pattern" || true
            wait_for_notifier_exit || true
            launch_notifier
            wait_for_notifier || {
                printf 'Erro: DiscoverNotifier não permaneceu em execução após reiniciar.\n' >&2
                exit 1
            }
            printf 'aplicado: DiscoverNotifier reiniciado com tema de ícones\n'
        else
            printf 'ja ok: DiscoverNotifier em execução\n'
        fi
    else
        launch_notifier
        wait_for_notifier || {
            printf 'Erro: DiscoverNotifier não permaneceu em execução.\n' >&2
            exit 1
        }
        printf 'aplicado: DiscoverNotifier iniciado na sessão atual\n'
    fi
}

do_disable() {
    if [[ "$skip_runtime" != 1 ]]; then
        if notifier_running; then
            pkill -f "$notifier_process_pattern" || true
            printf 'removido: DiscoverNotifier parado\n'
        else
            printf 'ja desabilitado: DiscoverNotifier não está em execução\n'
        fi
    fi

    if block_present; then
        refuse_symlink
        tmp_file="$(mktemp "$(dirname -- "$startup_file")/.startup.XXXXXX")"
        strip_block > "$tmp_file"
        chmod --reference="$startup_file" "$tmp_file"
        mv -- "$tmp_file" "$startup_file"
        tmp_file=""
        printf 'removido: bloco no startup (%s)\n' "$startup_file"
    else
        printf 'ja desabilitado: bloco no startup\n'
    fi

    remove_gtk_config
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
    if package_installed; then report ok "pacote $notifier_package"; else report faltando "pacote $notifier_package" "não instalado"; fi
    if [[ -x "$notifier_binary" ]]; then report ok "executável $notifier_binary"; else report faltando "executável" "$notifier_binary ausente"; fi
    if gtk_config_matches; then report ok "tema de ícones do Discover ($discover_gtk_settings)"; else report faltando "tema de ícones do Discover" "ausente ou diferente em $discover_gtk_settings"; fi
    if block_is_current; then report ok "bloco no startup ($startup_file)"; else report faltando "bloco no startup" "ausente ou diferente em $startup_file"; fi
    if [[ "$skip_runtime" != 1 ]]; then
        if notifier_running; then
            if notifier_has_theme_env; then
                report ok "DiscoverNotifier em execução"
            else
                report faltando "DiscoverNotifier em execução" "rodando sem QT_QPA_PLATFORMTHEME=gtk3 e XDG_CONFIG_HOME=$discover_gtk_dir"
            fi
        else
            report faltando "DiscoverNotifier" "não está em execução"
        fi
    fi
    return "$STATUS_FAIL"
}

case "${1:-help}" in
    status) do_status ;;
    enable) do_enable ;;
    disable) do_disable ;;
    help|-h|--help) usage ;;
    *)
        usage >&2
        exit 2
        ;;
esac
