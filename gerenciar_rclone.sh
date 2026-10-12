#!/bin/bash

# Cores
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Determinar usuário real (caso esteja rodando com sudo)
REAL_USER=${SUDO_USER:-$USER}
REAL_UID=$(id -u "$REAL_USER")
export XDG_RUNTIME_DIR="/run/user/$REAL_UID"

# Função helper para rodar comandos systemctl --user como o usuário real
user_systemctl() {
    if [ "$USER" = "root" ]; then
        sudo -u "$REAL_USER" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" systemctl --user "$@"
    else
        systemctl --user "$@"
    fi
}

resolve_services() {
    local scope="$1"
    local services=""
    shift

    if [ "$scope" = "files" ]; then
        services=$(user_systemctl list-unit-files --no-legend 'rclone-*.service' | awk '{print $1}')
    else
        services=$(user_systemctl list-units --all --no-legend --plain 'rclone-*.service' | awk '{print $1}')
    fi

    if [ "$#" -eq 0 ]; then
        echo "$services"
        return
    fi

    local filtered=""
    local filter=""
    for filter in "$@"; do
        local normalized="$filter"
        local exact=""
        local matches=""
        if [[ "$normalized" != rclone-* ]]; then
            normalized="rclone-$normalized"
        fi
        if [[ "$normalized" != *.service ]]; then
            normalized="${normalized}.service"
        fi

        exact=$(echo "$services" | awk -v s="$normalized" '$0 == s')
        if [ -n "$exact" ]; then
            filtered="${filtered}${exact}"$'\n'
        else
            matches=$(echo "$services" | grep -F "$filter" || true)
            if [ -n "$matches" ]; then
                filtered="${filtered}${matches}"$'\n'
            fi
        fi
    done

    echo "$filtered" | awk 'NF' | sort -u
}

fallback_list_services_from_dir() {
    local base_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    local found=0
    for unit in "$base_dir"/rclone-*.service; do
        [ -e "$unit" ] || continue
        short="${unit##*/}"
        short="${short#rclone-}"
        short="${short%.service}"
        printf "%-40s %s\n" "$short" "$unit"
        found=1
    done
    if [ "$found" -eq 0 ]; then
        echo "Nenhum unit file rclone encontrado em $base_dir."
    fi
}

list_services() {
    echo -e "${YELLOW}--- Serviços disponíveis (unit files) ---${NC}"
    local output
    if output=$(user_systemctl list-unit-files --no-legend --no-pager 'rclone-*.service' 2>&1); then
        while read -r unit state preset; do
            if [[ -z "$unit" || "$unit" != rclone-*.service ]]; then
                continue
            fi
            short="${unit#rclone-}"
            short="${short%.service}"
            printf "%-40s %-10s %s\n" "$short" "$state" "$unit"
        done <<< "$output"
    else
        echo -e "${RED}Não foi possível acessar o barramento systemd --user:${NC}"
        echo "$output"
        echo "Mostrando os unit files existentes no diretório de serviços do usuário:"
        fallback_list_services_from_dir
    fi
    echo
    echo "Use 'enable finance', 'disable mega', etc., passando o trecho após 'rclone-'."
}

extract_remote_from_service() {
    local service="$1"
    local unit_path=""
    local remote=""

    unit_path=$(user_systemctl show "$service" --property=FragmentPath --value 2>/dev/null)
    if [ -z "$unit_path" ] || [ ! -f "$unit_path" ]; then
        return 1
    fi

    remote=$(awk '
        BEGIN { FS="=" }
        /^ExecStart=/ {
            line=$2
            if (match(line, /rclone mount "([^"]+:)"/, m)) {
                print m[1]
                exit
            }
            if (match(line, /rclone mount ([^[:space:]]+:)/, m)) {
                print m[1]
                exit
            }
        }
    ' "$unit_path")

    if [ -z "$remote" ]; then
        return 1
    fi

    printf "%s\n" "$remote"
}

warn_remote_429_if_present() {
    local service="$1"
    local remote=""
    local probe_log=""

    remote=$(extract_remote_from_service "$service")
    if [ -z "$remote" ]; then
        return 0
    fi

    probe_log=$(mktemp)
    if rclone lsd "$remote" --max-depth 1 --retries 1 --low-level-retries 1 --contimeout 10s --timeout 20s >"$probe_log" 2>>"$probe_log"; then
        rm -f "$probe_log"
        return 0
    fi

    if grep -q "429 Too Many Requests" "$probe_log"; then
        echo -e "${YELLOW}[AVISO] $service recebeu resposta 429 no remoto \"$remote\".${NC}"
        echo "Esse erro costuma indicar credencial inválida/expirada ou rate limit do provedor."
        echo "Regrave com: rclone config (edite \"$remote\")"
        echo "Teste direto com: rclone lsd \"$remote\" --retries 1 --low-level-retries 1"
    fi

    rm -f "$probe_log"
}

unit_on() {
    user_systemctl is-enabled --quiet "$1" 2>/dev/null && user_systemctl is-active --quiet "$1" 2>/dev/null
}

unit_any() {
    user_systemctl is-enabled --quiet "$1" 2>/dev/null || user_systemctl is-active --quiet "$1" 2>/dev/null
}

enable_rclone() {
    local filters=("$@")
    local services="" service="" changed=0

    services=$(resolve_services "files" "${filters[@]}")
    if [ -z "$services" ]; then
        echo -e "${YELLOW}Nenhum serviço rclone encontrado.${NC}"
        return 1
    fi

    for service in $services; do
        if unit_on "$service"; then
            echo "ja ok: $service"
        else
            user_systemctl enable "$service" --now
            echo "aplicado: $service habilitado e ativo"
            changed=1
            warn_remote_429_if_present "$service"
        fi
    done

    if [ "$changed" -eq 1 ]; then
        sleep 2
    fi
    status "${filters[@]}"
}

disable_rclone() {
    local filters=("$@")
    local services="" service=""

    # Com filtros, resolve por unit files para permitir parar serviços inativos.
    if [ "${#filters[@]}" -eq 0 ]; then
        services=$(resolve_services "units")
    else
        services=$(resolve_services "files" "${filters[@]}")
    fi

    if [ -n "$services" ]; then
        for service in $services; do
            if unit_any "$service"; then
                user_systemctl stop "$service"
                user_systemctl disable "$service" 2>/dev/null
                echo "removido: $service parado e desabilitado"
            else
                echo "ja desabilitado: $service"
            fi
        done
    else
        echo "ja desabilitado: nenhum serviço rclone encontrado"
    fi

    if [ "${#filters[@]}" -eq 0 ]; then
        # Varredura de segurança para processos órfãos (caso algum tenha sido rodado manualmente fora do systemd)
        if pgrep -f "rclone mount" > /dev/null; then
            echo -e "${YELLOW}Processos rclone ainda detectados (fora do systemd?). Forçando limpeza...${NC}"
            pkill -f "rclone mount"
            sleep 1
            if pgrep -f "rclone mount" > /dev/null; then
                pkill -9 -f "rclone mount"
            fi
        fi

        # Limpar montagens órfãs (FUSE às vezes deixa o mountpoint preso)
        mount | grep rclone | awk '{print $3}' | while read -r MOUNTPOINT; do
            echo "removido: montagem órfã $MOUNTPOINT"
            fusermount -u "$MOUNTPOINT" 2>/dev/null || sudo umount -l "$MOUNTPOINT" 2>/dev/null
        done
    fi
}

status() {
    local filters=("$@")
    local services="" service="" fail=0
    echo -e "${YELLOW}--- Serviços Systemd (User) ---${NC}"
    services=$(resolve_services "files" "${filters[@]}")
    if [ -n "$services" ]; then
        for service in $services; do
            if unit_on "$service"; then
                echo -e "${GREEN}[ok]${NC} $service habilitado e ativo"
            else
                echo -e "${RED}[faltando]${NC} $service: desabilitado ou inativo"
                fail=1
            fi
        done
    else
        echo "Nenhum serviço rclone encontrado."
        fail=1
    fi

    echo -e "\n${YELLOW}--- Processos Rodando ---${NC}"
    if ! pgrep -a rclone; then
        echo "Nenhum processo rclone."
    fi
    return "$fail"
}

usage() {
    echo "Uso: $0 {enable|disable|restart|status|list} [servico...]"
    echo "  enable:  Habilita e inicia, só no que faltar, todos os serviços ou os informados"
    echo "  disable: Para e desabilita, só no que estiver ligado, todos os serviços ou os informados"
    echo "  restart: Desabilita e habilita novamente os serviços informados"
    echo "  status:  Mostra o estado de todos ou dos serviços informados (sai com 1 se algum estiver desligado)"
    echo "  list:    Lista os unit files com o nome usado após 'rclone-'"
}

# Menu Principal
case "${1:-help}" in
    enable)
        shift
        enable_rclone "$@"
        ;;
    disable)
        shift
        disable_rclone "$@"
        ;;
    restart)
        shift
        disable_rclone "$@"
        sleep 2
        enable_rclone "$@"
        ;;
    status)
        shift
        status "$@"
        ;;
    list)
        list_services
        ;;
    help|-h|--help)
        usage
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac
