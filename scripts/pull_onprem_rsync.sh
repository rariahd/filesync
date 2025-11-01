#!/usr/bin/env bash
set -euo pipefail

# Pull 100MB file dari banyak server via rsync+SSH, with queue, resume, retries

QUEUE_DIR="${QUEUE_DIR:-./sync_queue}"
DATA_DIR="${DATA_DIR:-./data}"
LOG_DIR="${LOG_DIR:-./logs}"
REMOTE_FILE_DEFAULT="\$HOME/file_to_download.txt"

CONCURRENCY="${CONCURRENCY:-4}"
MAX_RETRIES="${MAX_RETRIES:-6}"
SSH_CONNECT_TIMEOUT="${SSH_CONNECT_TIMEOUT:-10}"
SSH_BATCH_OPTS="-o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=15 -o ServerAliveCountMax=4 -o ConnectTimeout=${SSH_CONNECT_TIMEOUT}"
BWLIMIT="${BWLIMIT:-0}" # KB/s, 0 = unlimited
SSH_KEY="${SSH_KEY:-}"
SSH_PORT="${SSH_PORT:-22}"
SSH_USER="${SSH_USER:-}"
REMOTE_FILE="${REMOTE_FILE:-${REMOTE_FILE_DEFAULT}}"

usage() {
  cat <<EOF
Usage:
  $0 enqueue --hosts hosts.txt [--user USER] [--port PORT] [--ssh-key PATH] [--remote-file PATH] [--bwlimit KBPS]
  $0 run [-j CONCURRENCY]
  $0 status
  $0 requeue [failed|running|host HOST]
  $0 clean
Notes:
  Results: ${DATA_DIR}/<host>/file_to_download.txt
  Logs:    ${LOG_DIR}/<host>.log
  Env: CONCURRENCY, MAX_RETRIES, BWLIMIT, SSH_KEY, SSH_PORT, SSH_USER, REMOTE_FILE
EOF
}

ts() { date +"%Y-%m-%dT%H:%M:%S%z"; }

log() {
  local host="$1"; shift
  mkdir -p "${LOG_DIR}"
  echo "[$(ts)] $*" | tee -a "${LOG_DIR}/${host}.log" >/dev/null
}

ensure_dirs() {
  mkdir -p "${QUEUE_DIR}/pending" "${QUEUE_DIR}/running" "${QUEUE_DIR}/done" "${QUEUE_DIR}/failed" "${DATA_DIR}" "${LOG_DIR}"
}

rsync_pull() {
  local host="$1" rfile="$2" lfile="$3"
  local bw=()
  [[ "${BWLIMIT}" -gt 0 ]] && bw=(--bwlimit="${BWLIMIT}")
  local userprefix=""
  [[ -n "${SSH_USER}" ]] && userprefix="${SSH_USER}@"
  local keyopt=()
  [[ -n "${SSH_KEY}" ]] && keyopt=(-i "${SSH_KEY}")
  local rsync_rsh=(ssh -p "${SSH_PORT}" "${keyopt[@]}" ${SSH_BATCH_OPTS})

  mkdir -p "$(dirname "${lfile}")"
  rsync -az --partial --inplace --timeout=$((SSH_CONNECT_TIMEOUT + 30)) "${bw[@]}" \
    -e "$(printf "%q " "${rsync_rsh[@]}")" \
    "${userprefix}${host}:${rfile}" "${lfile}"
}

remote_checksum() {
  local host="$1" rfile="$2"
  local cmd='(command -v sha256sum >/dev/null 2>&1 && sha256sum '"$rfile"') || (command -v shasum >/dev/null 2>&1 && shasum -a 256 '"$rfile"')'
  if out=$(ssh -p "${SSH_PORT}" ${SSH_KEY:+-i "${SSH_KEY}"} ${SSH_BATCH_OPTS} ${SSH_USER:+${SSH_USER}@}"${host}" "set -e; ${cmd}" 2>/dev/null); then
    echo "${out%% *}"
  else
    echo ""
  fi
}

local_checksum() {
  local lfile="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "${lfile}" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "${lfile}" | awk '{print $1}'
  else
    echo ""
  fi
}

sync_one() {
  local host="$1"
  local rfile="${REMOTE_FILE}"
  local lfile="${DATA_DIR}/${host}/file_to_download.txt"

  log "${host}" "start rsync ${host}"
  if ! rsync_pull "${host}" "${rfile}" "${lfile}"; then
    log "${host}" "rsync failed"
    return 30
  fi

  if [[ -f "${lfile}" ]]; then
    local rc lc
    rc="$(remote_checksum "${host}" "${rfile}")" || rc=""
    lc="$(local_checksum "${lfile}")" || lc=""
    if [[ -n "${rc}" && -n "${lc}" && "${rc}" != "${lc}" ]]; then
      log "${host}" "checksum mismatch"
      return 40
    fi
    [[ -n "${rc}" && -n "${lc}" ]] && log "${host}" "checksum ok" || log "${host}" "checksum skipped"
  fi

  log "${host}" "done"
  return 0
}

backoff_sleep() {
  local attempt="$1"
  local base=2 max=60 s=$(( base ** attempt ))
  (( s > max )) && s=${max}
  sleep "${s}"
}

enqueue_hosts() {
  local hosts_file="$1"
  ensure_dirs
  while IFS= read -r host; do
    [[ -z "${host}" || "${host}" =~ ^# ]] && continue
    : > "${QUEUE_DIR}/pending/${host}"
  done < "${hosts_file}"
  echo "enqueued from ${hosts_file}"
}

move_task() {
  local from="$1" to="$2" host="$3"
  if [[ -f "${QUEUE_DIR}/${from}/${host}" ]]; then
    mv "${QUEUE_DIR}/${from}/${host}" "${QUEUE_DIR}/${to}/${host}"
  fi
}

do_task() {
  local host="$1"
  move_task "pending" "running" "${host}" || true
  local attempt=0 rc=1
  while (( attempt < MAX_RETRIES )); do
    if sync_one "${host}"; then
      rc=0; break
    else
      rc=$?
      log "${host}" "retry $((attempt+1))/${MAX_RETRIES} (rc=${rc})"
      attempt=$((attempt+1))
      backoff_sleep "${attempt}"
    fi
  done
  if [[ "${rc}" -eq 0 ]]; then
    move_task "running" "done" "${host}"
  else
    move_task "running" "failed" "${host}"
    log "${host}" "failed after ${MAX_RETRIES} attempts"
  fi
  return "${rc}"
}

status() {
  ensure_dirs
  for s in pending running done failed; do
    local n
    n=$(find "${QUEUE_DIR}/${s}" -type f 2>/dev/null | wc -l | awk '{print $1}')
    echo "${s}: ${n}"
  done
}

requeue() {
  ensure_dirs
  local what="${1:-failed}"
  case "${what}" in
    failed|running)
      for f in "${QUEUE_DIR}/${what}/"*; do
        [[ -f "$f" ]] || continue
        mv "$f" "${QUEUE_DIR}/pending/$(basename "$f")"
      done
      ;;
    host)
      local h="$2"
      [[ -z "${h}" ]] && { echo "host name required"; exit 1; }
      for s in running done failed; do
        [[ -f "${QUEUE_DIR}/${s}/${h}" ]] && mv "${QUEUE_DIR}/${s}/${h}" "${QUEUE_DIR}/pending/${h}"
      done
      [[ -f "${QUEUE_DIR}/pending/${h}" ]] || : > "${QUEUE_DIR}/pending/${h}"
      ;;
    *)
      echo "unknown target ${what}"; exit 1 ;;
  esac
}

clean() {
  rm -rf "${QUEUE_DIR}" "${LOG_DIR}"
  echo "cleaned queue and logs"
}

run_workers() {
  ensure_dirs
  local fifo="$(mktemp -u)"
  mkfifo "${fifo}"
  exec 9<>"${fifo}"
  rm -f "${fifo}"
  for ((i=0; i<CONCURRENCY; i++)); do echo >&9; done

  while true; do
    shopt -s nullglob
    local tasks=("${QUEUE_DIR}/pending/"*)
    shopt -u nullglob
    if (( ${#tasks[@]} == 0 )); then
      sleep 1
      shopt -s nullglob
      local still_running=("${QUEUE_DIR}/running/"*)
      shopt -u nullglob
      (( ${#still_running[@]} == 0 )) && break || continue
    fi

    for t in "${tasks[@]}"; do
      read -r -u 9 || true
      {
        local host; host="$(basename "${t}")"
        do_task "${host}" || true
        echo >&9
      } &
    done
    wait
  done

  exec 9>&-
}

parse_args() {
  local cmd="${1:-}"; [[ -z "${cmd}" ]] && { usage; exit 1; }
  shift || true
  case "${cmd}" in
    enqueue)
      local hosts=""
      while [[ $# -gt 0 ]]; do
        case "$1" in
          --hosts) hosts="$2"; shift 2 ;;
          --user) SSH_USER="$2"; shift 2 ;;
          --port) SSH_PORT="$2"; shift 2 ;;
          --ssh-key) SSH_KEY="$2"; shift 2 ;;
          --remote-file) REMOTE_FILE="$2"; shift 2 ;;
          --bwlimit) BWLIMIT="$2"; shift 2 ;;
          *) echo "unknown: $1"; usage; exit 1 ;;
        esac
      done
      [[ -z "${hosts}" ]] && { echo "--hosts required"; exit 1; }
      enqueue_hosts "${hosts}"
      ;;
    run)
      while [[ $# -gt 0 ]]; do
        case "$1" in
          -j|--jobs) CONCURRENCY="$2"; shift 2 ;;
          *) echo "unknown: $1"; usage; exit 1 ;;
        esac
      done
      run_workers
      ;;
    status) status ;;
    requeue) requeue "${1:-failed}" "${2:-}" ;;
    clean) clean ;;
    *) usage; exit 1 ;;
  esac
}

parse_args "$@"
