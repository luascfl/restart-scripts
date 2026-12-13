#!/usr/bin/env bash
set -euo pipefail

# Converges the local Canon G3010 CUPS setup on one IPPS queue.
SCRIPT_NAME="$(basename "$0")"
ROOT="${CANON_PRINTER_ROOT:-}"
PRINTER_NAME="${CANON_PRINTER_NAME:-G3010USB}"
PRINTER_URI="${CANON_PRINTER_URI:-ipps://814EF4000000.local:631/ipp/print}"
CUPS_BROWSED_SERVICE="${CANON_PRINTER_CUPS_BROWSED_SERVICE:-cups-browsed.service}"
UDEV_RULE_FILE="$ROOT/etc/udev/rules.d/69-canon-g3010-no-autoconfigure.rules"
STATE_DIR="${CANON_PRINTER_STATE_DIR:-$ROOT/var/lib/lubuntu-optimize}"
STATE_FILE="$STATE_DIR/canon-g3010-printer.state"
STATE_RULE_FILE="$STATE_DIR/canon-g3010-previous.rules"

LPADMIN_BIN="${CANON_PRINTER_LPADMIN_BIN:-lpadmin}"
LPSTAT_BIN="${CANON_PRINTER_LPSTAT_BIN:-lpstat}"
CUPSENABLE_BIN="${CANON_PRINTER_CUPSENABLE_BIN:-cupsenable}"
CUPSDISABLE_BIN="${CANON_PRINTER_CUPSDISABLE_BIN:-cupsdisable}"
CUPSACCEPT_BIN="${CANON_PRINTER_CUPSACCEPT_BIN:-cupsaccept}"
CUPSREJECT_BIN="${CANON_PRINTER_CUPSREJECT_BIN:-cupsreject}"
SYSTEMCTL_BIN="${CANON_PRINTER_SYSTEMCTL_BIN:-systemctl}"
UDEVADM_BIN="${CANON_PRINTER_UDEVADM_BIN:-udevadm}"
SUDO_BIN="${CANON_PRINTER_SUDO_BIN:-sudo}"
PYTHON_BIN="${CANON_PRINTER_PYTHON_BIN:-python3}"
LPSTAT_TIMEOUT_SECONDS="${CANON_PRINTER_LPSTAT_TIMEOUT_SECONDS:-5}"
QUEUE_READBACK_TIMEOUT_SECONDS="${CANON_PRINTER_QUEUE_READBACK_TIMEOUT_SECONDS:-60}"
QUEUE_READBACK_DEADLINE_US=0
QUEUE_LAST_URI=""

DUPLICATE_QUEUES=("G3010-series" "Canon_G3010_series")
STATUS_FAIL=0

usage() {
  cat <<EOF
Uso: $SCRIPT_NAME status|enable|disable

status   confere a fila Canon única, a regra udev e cups-browsed sem alterar o host
enable   mantém apenas $PRINTER_NAME em $PRINTER_URI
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
}

epoch_microseconds() {
  local timestamp="$EPOCHREALTIME"
  printf '%s%06d' "${timestamp%.*}" "$((10#${timestamp#*.}))"
}

format_seconds() {
  local microseconds="$1"
  printf '%d.%06d' "$((microseconds / 1000000))" "$((microseconds % 1000000))"
}

run_lpstat() {
  "$PYTHON_BIN" -c '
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
  cat <<'EOF'
# Stop the distribution's later printer auto-configuration rule for this Canon.
# The intended queue is configured explicitly by setup-canon-g3010-printer.sh.
ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="04a9", ATTR{idProduct}=="183b", OPTIONS+="last_rule"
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

queue_matches() {
  local current_uri

  queue_exists "$PRINTER_NAME" || return 1
  current_uri="$(queue_uri "$PRINTER_NAME")" || return 1
  QUEUE_LAST_URI="$current_uri"
  [[ "$current_uri" == "$PRINTER_URI" ]]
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
  [[ "$current_uri" == "$PRINTER_URI" ]] || return 0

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

write_state_snapshot() {
  local tmp cups_browsed_enabled=0 cups_browsed_active=0 index queue

  [[ -e "$STATE_FILE" ]] && return

  "$SYSTEMCTL_BIN" is-enabled --quiet "$CUPS_BROWSED_SERVICE" 2>/dev/null && cups_browsed_enabled=1 || true
  "$SYSTEMCTL_BIN" is-active --quiet "$CUPS_BROWSED_SERVICE" 2>/dev/null && cups_browsed_active=1 || true
  [[ -e "$UDEV_RULE_FILE" ]] && backup_udev_rule

  tmp="$(mktemp)"
  {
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
    for index in "${!DUPLICATE_QUEUES[@]}"; do
      queue="${DUPLICATE_QUEUES[$index]}"
      snapshot_queue "$queue" "DUPLICATE_${index}"
      printf 'DUPLICATE_%s_REMOVED=0\n' "$index"
    done
  } >"$tmp"
  root_cmd install -D -m 0600 "$tmp" "$STATE_FILE"
  rm -f "$tmp"
}

ensure_queue() {
  if queue_matches; then
    recover_unrecorded_queue_change
    already "fila $PRINTER_NAME usa $PRINTER_URI"
    return
  fi

  write_state_snapshot
  root_cmd "$LPADMIN_BIN" -p "$PRINTER_NAME" -v "$PRINTER_URI" -m everywhere
  capture_managed_queue_ppd
  state_update QUEUE_CHANGED 1
  if ! wait_for_queue_match; then
    die "a fila $PRINTER_NAME não convergiu em até ${QUEUE_READBACK_TIMEOUT_SECONDS} segundos; última URI observada: ${QUEUE_LAST_URI:-indisponível}"
  fi
  applied "fila $PRINTER_NAME em IPPS"
}

queue_configuration_is_managed() {
  local managed_ppd managed_ppd_present current_ppd exists_status
  [[ "$(queue_uri "$PRINTER_NAME" || true)" == "$PRINTER_URI" ]] || return 1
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
  applied "regra udev que bloqueia fila Canon genérica duplicada"
}

remove_duplicate_queues() {
  local index queue

  for index in "${!DUPLICATE_QUEUES[@]}"; do
    queue="${DUPLICATE_QUEUES[$index]}"
    if queue_exists "$queue"; then
      write_state_snapshot
      root_cmd "$LPADMIN_BIN" -x "$queue"
      queue_exists "$queue" && die "não foi possível remover a fila duplicada $queue"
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
    queue_exists "$queue" && return 0
  done
  return 1
}
report_discovered_destinations() {
  local available queue
  available="$(run_lpstat -e 2>/dev/null)" || return 0

  for queue in "${DUPLICATE_QUEUES[@]}"; do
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

  if queue_exists "$PRINTER_NAME"; then
    current_uri="$(queue_uri "$PRINTER_NAME" || true)"
    if [[ "$current_uri" == "$PRINTER_URI" ]]; then
      report ok "fila $PRINTER_NAME em IPPS"
    else
      report faltando "fila $PRINTER_NAME em IPPS" "URI atual: ${current_uri:-ausente}"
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
  if duplicate_queue_exists; then
    report faltando "filas CUPS duplicadas" "uma das filas locais conhecidas ainda existe"
  else
    report ok "filas CUPS duplicadas ausentes"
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

  ensure_queue
  ensure_default_printer
  ensure_queue_ready
  ensure_cups_browsed_disabled
  ensure_udev_rule
  remove_duplicate_queues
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

  for index in "${!DUPLICATE_QUEUES[@]}"; do restore_duplicate_queue "$index"; done
  restore_default_printer
  restore_queue_configuration
  restore_queue_readiness
  restore_cups_browsed
  remove_udev_rule
  root_cmd rm -f "$STATE_FILE" "$STATE_RULE_FILE" "$(state_ppd_file "$PRINTER_NAME")" "$(state_ppd_file "${PRINTER_NAME}.managed")"
  for index in "${!DUPLICATE_QUEUES[@]}"; do root_cmd rm -f "$(state_ppd_file "${DUPLICATE_QUEUES[$index]}")"; done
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
