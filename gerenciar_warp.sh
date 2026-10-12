#!/bin/bash
# Cloudflare WARP: daemon (warp-svc, sistema), ícone (warp-taskbar, usuário) e conexão.
set -u

# Cores
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

SCRIPT_NAME="$(basename "$0")"

# Determinar usuário real (caso esteja rodando com sudo)
REAL_USER=${SUDO_USER:-$USER}
REAL_UID=$(id -u "$REAL_USER")
export XDG_RUNTIME_DIR="/run/user/$REAL_UID"
STATUS_FAIL=0

usage() {
    cat <<EOF
Uso: $SCRIPT_NAME <status|enable|disable>

  status    mostra daemon, ícone e conexão do WARP (somente leitura; sai com 1 se algo estiver desligado)
  enable    habilita e inicia warp-svc e warp-taskbar e conecta, só no que faltar
  disable   desconecta, para e desabilita warp-taskbar e warp-svc, só no que estiver ligado

O pacote cloudflare-warp precisa estar instalado (warp-cli).
EOF
}

# Roda systemctl --user como o usuário real, mesmo sob sudo
user_systemctl() {
    if [ "$USER" = "root" ]; then
        sudo -u "$REAL_USER" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" systemctl --user "$@"
    else
        systemctl --user "$@"
    fi
}

# Roda systemctl de sistema com sudo quando necessário
system_systemctl() {
    if [ "$(id -u)" -ne 0 ]; then
        sudo systemctl "$@"
    else
        systemctl "$@"
    fi
}

user_unit_on() { user_systemctl is-enabled --quiet warp-taskbar 2>/dev/null && user_systemctl is-active --quiet warp-taskbar 2>/dev/null; }
system_unit_on() { systemctl is-enabled --quiet warp-svc 2>/dev/null && systemctl is-active --quiet warp-svc 2>/dev/null; }
user_unit_any() { user_systemctl is-enabled --quiet warp-taskbar 2>/dev/null || user_systemctl is-active --quiet warp-taskbar 2>/dev/null; }
system_unit_any() { systemctl is-enabled --quiet warp-svc 2>/dev/null || systemctl is-active --quiet warp-svc 2>/dev/null; }
connected() { ip addr 2>/dev/null | grep -q "CloudflareWARP"; }

require_warp() {
    command -v warp-cli >/dev/null 2>&1 || {
        echo -e "${RED}warp-cli não encontrado. Instale o pacote cloudflare-warp antes.${NC}" >&2
        exit 1
    }
}

report() {
    if [ "$1" = ok ]; then
        echo -e "${GREEN}[ok]${NC} $2"
    else
        echo -e "${RED}[faltando]${NC} $2: $3"
        STATUS_FAIL=1
    fi
}

do_status() {
    echo -e "${YELLOW}--- Interface (User Service) ---${NC}"
    if user_unit_on; then report ok "warp-taskbar habilitado e ativo"; else report faltando "warp-taskbar" "desabilitado ou inativo"; fi
    echo -e "${YELLOW}--- Daemon (System Service) ---${NC}"
    if system_unit_on; then report ok "warp-svc habilitado e ativo"; else report faltando "warp-svc" "desabilitado ou inativo"; fi
    echo -e "${YELLOW}--- Conexão ---${NC}"
    if connected; then report ok "conectado"; else report faltando "conexão" "desconectado"; fi
    return "$STATUS_FAIL"
}

do_enable() {
    require_warp

    if system_unit_on; then
        echo "ja ok: warp-svc"
    else
        system_systemctl enable --now warp-svc
        echo "aplicado: warp-svc habilitado e ativo"
        echo "Aguardando o daemon..."
        sleep 2
    fi

    if user_unit_on; then
        echo "ja ok: warp-taskbar"
    else
        user_systemctl enable --now warp-taskbar
        echo "aplicado: warp-taskbar habilitado e ativo"
    fi

    if connected; then
        echo "ja ok: conexão"
    else
        warp-cli connect
        echo "aplicado: conexão"
    fi
}

do_disable() {
    if connected; then
        warp-cli disconnect > /dev/null 2>&1
        echo "removido: conexão desfeita"
    else
        echo "ja desabilitado: conexão"
    fi

    # O warp-taskbar de usuário reinicia o daemon: parar primeiro.
    if user_unit_any; then
        user_systemctl stop warp-taskbar
        user_systemctl disable warp-taskbar > /dev/null 2>&1
        echo "removido: warp-taskbar parado e desabilitado"
    else
        echo "ja desabilitado: warp-taskbar"
    fi

    if system_unit_any; then
        system_systemctl stop warp-svc
        system_systemctl disable warp-svc > /dev/null 2>&1
        echo "removido: warp-svc parado e desabilitado"
    else
        echo "ja desabilitado: warp-svc"
    fi

    # Só os processos do próprio WARP, pelo nome exato (nunca por -f, que pega qualquer comando com "warp").
    if pgrep -x -u root warp-svc > /dev/null 2>&1 || pgrep -x warp-taskbar > /dev/null 2>&1; then
        echo "Limpando processos teimosos..."
        pkill -9 -x warp-taskbar 2>/dev/null || true
        pkill -9 -x warp-svc 2>/dev/null || sudo pkill -9 -x warp-svc || true
    fi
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
