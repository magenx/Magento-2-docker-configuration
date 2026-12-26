#!/bin/bash

# # ---------------------------------------------------------------------------------------------------------------------#
# Backups of the shop database with restic (README "Backups"), in the backup container (profile "backup"):
#   - a full mariadb-dump every night at BACKUP_DUMP_TIME (TIMEZONE), with the binary log position (--master-data=2)
#   - the binary log files of the mariadb volume (read-only) every BACKUP_BINLOG_INTERVAL seconds
#   - forget by BACKUP_KEEP_DAILY / _WEEKLY / _MONTHLY after each dump, prune and check on Sundays
# A restore imports the latest dump before --time and replays the binary log from its position up to --time.
#
# Every backup belongs to a lineage: one continuous binary log of one database. A restore, or a binary log that starts
# again at a lower number (new database volume, RESET MASTER), starts a new lineage with a new dump, so binary log
# files of the same name from different histories never mix.
#
# Usage: doco run --rm backup COMMAND
#   run                  the scheduler (the service's command)
#   status               last dump and binary log snapshot, errors; exits 1 when a backup is overdue or failed
#   once                 a binary log snapshot and a dump now
#   binlog               a binary log snapshot now
#   snapshots            restic snapshots of this server
#   restore [--time "YYYY-MM-DD HH:MM:SS"] [--dump-only] [--yes]
#                        replace the database: the latest dump before --time (default now), then the binary log up to
#                        --time. Stop the shop and the backup service first: doco stop php cron backup
#   restic ARGS          restic with the repository of the server, e.g. restic stats
# # ---------------------------------------------------------------------------------------------------------------------#

set -euo pipefail

DATADIR=/var/lib/mysql
STATE=/var/cache/backup/state
RESTORE_DIR=/var/cache/backup/restore
CNF=/tmp/client.cnf
HOST="${BRAND:?}"
REASON=""
DB="${MARIADB_DATABASE:?}"
INTERVAL="${BACKUP_BINLOG_INTERVAL:-60}"
DUMP_TIME="${BACKUP_DUMP_TIME:-03:00}"
KEEP=(--keep-daily "${BACKUP_KEEP_DAILY:-14}" --keep-weekly "${BACKUP_KEEP_WEEKLY:-8}"
  --keep-monthly "${BACKUP_KEEP_MONTHLY:-6}")
export RESTIC_REPOSITORY="${BACKUP_REPOSITORY:-}" RESTIC_PASSWORD="${BACKUP_PASSWORD:-}"
export RESTIC_CACHE_DIR=/var/cache/backup/restic

log() { echo "backup: $*"; }
die() { echo "backup: $*" >&2; exit 1; }
now() { date +%s; }
get() { cat "${STATE}/$1" 2>/dev/null || true; }
put() { mkdir -p "${STATE}" && printf '%s\n' "$2" > "${STATE}/$1.tmp" && mv -f "${STATE}/$1.tmp" "${STATE}/$1"; }
ago() { [ -n "$1" ] && echo "$(date -d "@$1" '+%F %T') ($(( ($(now) - $1) / 60 )) min ago)" || echo "never"; }

configured() { [ -n "${RESTIC_REPOSITORY}" ] && [ -n "${RESTIC_PASSWORD}" ]; }

# root over the backend network: --master-data needs the binary log position, the restore drops the database
client_cnf() {
  [ -s "${CNF}" ] && return 0
  (umask 077 && printf '[client]\nhost=mariadb\nuser=root\npassword="%s"\n' "${MARIADB_ROOT_PASSWORD:?}" > "${CNF}")
}
sql() { mariadb --defaults-extra-file="${CNF}" "$@"; }

# the binary log files only: MariaDB 11.4+ writes a GTID index mariadb-bin.NNNNNN.idx next to each one
binlog_files() { find "${1:-${DATADIR}}" -maxdepth 1 -regextype posix-extended -regex '.*/mariadb-bin\.[0-9]+' | sort; }

lineage() { get lineage; }
new_lineage() {
  put lineage "$(date +%Y%m%d%H%M%S)-$(od -An -N3 -tx1 /dev/urandom | tr -d ' \n')"
  rm -f "${STATE}/ok_dump" "${STATE}/try_dump"
  log "lineage $(lineage)"
}

# "epoch id lineage-..." of this server's snapshots that have every tag of $1 (comma separated), oldest first
list() {
  local json t tags id
  json=$(restic snapshots --json --host "${HOST}" --tag "$1") || return 1
  { grep -o '"time":"[^"]*"\|"tags":\[[^]]*\]\|"id":"[0-9a-f]*"' <<< "${json}" || true; } | paste - - - \
    | while IFS=$'\t' read -r t tags id; do
      t=${t#\"time\":\"}; id=${id#\"id\":\"}
      echo "$(date -d "${t%\"}" +%s) ${id%\"} $(grep -o 'lineage-[^"]*' <<< "${tags}" || true)"
    done | sort -n
}

# mariadb reachable, repository initialised, and this server's lineage known
ready() {
  local out
  client_cnf
  if ! sql -e 'SELECT 1' > /dev/null 2>&1; then REASON="mariadb is not reachable"; return 1; fi
  if [ -z "$(lineage)" ]; then
    restic cat config > /dev/null 2>&1 || restic init \
      || { REASON="restic init of the repository failed"; return 1; }
    out=$(restic snapshots --json --host "${HOST}") || { REASON="the repository is not readable"; return 1; }
    if [ "$(tr -d '[:space:]' <<< "${out}")" != "[]" ]; then
      REASON="the repository has backups of another database: restore them first (restore), or set BACKUP_REPOSITORY to a new path"
      return 1
    fi
    new_lineage
  fi
}

binlog() {
  local files last cur
  mapfile -t files < <(binlog_files)
  [ "${#files[@]}" -gt 0 ] || { log "no binary log in ${DATADIR}: log_bin is off (mariadb/config/my.cnf)"; return 1; }
  last=$(get binlog_last)
  cur=${files[-1]##*/}
  if [ -n "${last}" ] && [[ "${cur}" < "${last}" ]]; then
    log "the binary log started again (${last}, now ${cur}): a new lineage"
    new_lineage
  fi
  restic backup --quiet --host "${HOST}" --tag "binlog,lineage-$(lineage)" --group-by host,tags --skip-if-unchanged \
    "${files[@]}" || return 1
  put binlog_last "${cur}"
  put ok_binlog "$(now)"
}

dump() {
  client_cnf
  put try_dump "$(now)"
  log "mariadb-dump ${DB}"
  restic backup --quiet --host "${HOST}" --tag "dump,lineage-$(lineage)" --group-by host,tags \
    --stdin-from-command --stdin-filename "${DB}.sql" -- \
    mariadb-dump --defaults-extra-file="${CNF}" --single-transaction --quick --routines --triggers --events \
    --hex-blob --master-data=2 "${DB}" || return 1
  put ok_dump "$(now)"
  log "dump done"
}

prune() {
  restic forget --quiet --host "${HOST}" --group-by host,tags --tag dump "${KEEP[@]}" || return 1
  # a binary log snapshot holds the files of the last 2 days (binlog_expire_logs_seconds): keep every one of those
  restic forget --quiet --host "${HOST}" --group-by host,tags --tag binlog --keep-within 2d "${KEEP[@]}" || return 1
  if [ "$(date +%u)" = 7 ]; then
    restic prune --quiet --max-unused 10% || return 1
    restic check --quiet || return 1
  fi
}

# the nightly dump: none yet, or none since the last BACKUP_DUMP_TIME; a failed one is tried again after 15 minutes
dump_due() {
  local last try due
  last=$(get ok_dump)
  try=$(get try_dump)
  [ -z "${try}" ] || [ $(($(now) - try)) -ge 900 ] || return 1
  [ -n "${last}" ] || return 0
  due=$(date -d "today ${DUMP_TIME}" +%s)
  [ "$(now)" -ge "${due}" ] || due=$((due - 86400))
  [ "${last}" -lt "${due}" ]
}

# runs a step, records its error in the state (status shows it) and logs it once while it stays the same
step() {
  local msg
  REASON=""
  if "$1"; then
    rm -f "${STATE}/error_$1"
    return 0
  fi
  msg="${REASON:-$1 failed, see: doco logs backup}"
  [ "$(cut -d' ' -f3- "${STATE}/error_$1" 2> /dev/null)" = "${msg}" ] || log "${msg}"
  put "error_$1" "$(date '+%F %T') ${msg}"
  return 1
}

run() {
  trap 'exit 0' TERM INT
  log "repository ${RESTIC_REPOSITORY:-(none)}, dump at ${DUMP_TIME}, binary log every ${INTERVAL}s"
  while true; do
    if ! configured; then
      log "BACKUP_REPOSITORY or BACKUP_PASSWORD is empty: no backups (README \"Backups\")"
      sleep 3600 & wait $!
      continue
    fi
    if step ready; then
      step binlog || true
      if dump_due; then step dump && step prune || true; fi
    fi
    sleep "${INTERVAL}" & wait $!
  done
}

once() {
  configured || die "BACKUP_REPOSITORY or BACKUP_PASSWORD is empty"
  step ready || exit 1
  step binlog
  step dump
}

status() {
  local rc=0 b d f
  configured || { echo "backup: not configured, BACKUP_REPOSITORY or BACKUP_PASSWORD is empty"; return 1; }
  b=$(get ok_binlog)
  d=$(get ok_dump)
  echo "repository: ${RESTIC_REPOSITORY}"
  echo "lineage:    $(lineage)"
  echo "binary log: $(ago "${b}")"
  echo "dump:       $(ago "${d}")"
  [ -n "${b}" ] && [ $(($(now) - b)) -le $((INTERVAL * 5 + 300)) ] || { echo "binary log snapshot overdue"; rc=1; }
  [ -n "${d}" ] && [ $(($(now) - d)) -le 93600 ] || { echo "dump overdue (more than 26 hours)"; rc=1; }
  for f in "${STATE}"/error_*; do
    [ -e "${f}" ] || continue
    echo "error: $(cat "${f}")"
    rc=1
  done
  return "${rc}"
}

restore() {
  local target="" dump_only="" yes="" t stop dump_line did dl head file pos bid files answer until=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --time) [ -n "${2:-}" ] || die "--time needs a value"; target="$2"; shift ;;
      --dump-only) dump_only=1 ;;
      --yes) yes=1 ;;
      *) die "restore: unknown option $1" ;;
    esac
    shift
  done
  configured || die "BACKUP_REPOSITORY or BACKUP_PASSWORD is empty"
  client_cnf
  sql -e 'SELECT 1' > /dev/null || die "mariadb is not reachable"
  t=$(date -d "${target:-now}" +%s) || die "--time: not a date: ${target}"
  stop=$(date -d "@${t}" '+%F %T')
  [ -z "${target}" ] || until=(--stop-datetime="${stop}")

  dump_line=$(list dump | awk -v t="${t}" '$1 <= t' | tail -1)
  [ -n "${dump_line}" ] || die "no dump before ${stop}"
  read -r _ did dl <<< "${dump_line}"
  head=$(grep -m1 'CHANGE MASTER TO' < <(restic dump "${did}" "/${DB}.sql" 2> /dev/null | head -n 200) || true)
  file=$(sed -n "s/.*MASTER_LOG_FILE='\([^']*\)'.*/\1/p" <<< "${head}")
  pos=$(sed -n 's/.*MASTER_LOG_POS=\([0-9]*\).*/\1/p' <<< "${head}")
  [ -n "${file}" ] && [ -n "${pos}" ] || die "dump ${did} has no binary log position (CHANGE MASTER TO)"

  if [ -z "${dump_only}" ]; then
    # the first binary log snapshot of the dump's lineage after --time holds every event up to it, else the latest
    bid=$(list "binlog,${dl}" | awk -v t="${t}" '$1 >= t { print $2; exit }')
    [ -n "${bid}" ] || bid=$(list "binlog,${dl}" | tail -1 | cut -d' ' -f2)
    [ -n "${bid}" ] || die "no binary log snapshot of ${dl}: --dump-only restores the dump alone"
  fi

  echo "restore database ${DB} on mariadb:"
  echo "  dump        ${did:0:8} of $(date -d "@$(cut -d' ' -f1 <<< "${dump_line}")" '+%F %T'), ${dl}"
  if [ -z "${dump_only}" ]; then
    echo "  binary log  ${bid:0:8}, from ${file}:${pos} up to $([ -n "${target}" ] && echo "${stop}" || echo "its end")"
  fi
  echo "This drops database ${DB} and every change after the restore point. Stop the shop and the backup service"
  echo "first: doco stop php cron backup"
  if [ -z "${yes}" ]; then
    [ -t 0 ] || die "confirm with --yes, or run it in a terminal"
    read -r -p "Type RESTORE to go on: " answer
    [ "${answer}" = "RESTORE" ] || die "not restored"
  fi

  if [ -z "${dump_only}" ]; then
    rm -rf "${RESTORE_DIR}"
    restic restore --quiet "${bid}" --target "${RESTORE_DIR}"
    mapfile -t files < <(binlog_files "${RESTORE_DIR}${DATADIR}" \
      | awk -v f="${file}" '{ n = $0; sub(/.*\//, "", n) } n >= f')
    [ "${#files[@]}" -gt 0 ] && [ "${files[0]##*/}" = "${file}" ] \
      || die "binary log snapshot ${bid:0:8} has no ${file} any more: an older --time, or --dump-only"
  fi

  # not written to the binary log: the restored data starts a new lineage with its own dump
  log "importing dump ${did:0:8}"
  {
    # shellcheck disable=SC2016 # backticks are SQL
    printf 'SET SESSION sql_log_bin=0;\nDROP DATABASE IF EXISTS `%s`;\nCREATE DATABASE `%s`;\nUSE `%s`;\n' "${DB}" "${DB}" "${DB}"
    restic dump "${did}" "/${DB}.sql"
  } | sql
  if [ -z "${dump_only}" ]; then
    log "replaying the binary log from ${file}:${pos}"
    {
      echo 'SET SESSION sql_log_bin=0;'
      mariadb-binlog --start-position="${pos}" "${until[@]}" "${files[@]}"
    } | sql
    rm -rf "${RESTORE_DIR}"
  fi
  sql -e 'FLUSH BINARY LOGS'
  rm -f "${STATE}"/error_*
  new_lineage
  log "restored. Start the shop and the backup service, which takes a dump first: doco start backup cron php"
}

case "${1:-run}" in
  run) run ;;
  once) once ;;
  binlog) configured || die "not configured"; step ready || exit 1; step binlog ;;
  status) status ;;
  snapshots) configured || die "not configured"; shift; restic snapshots --host "${HOST}" --group-by host,tags "$@" ;;
  restore) shift; restore "$@" ;;
  restic) configured || die "not configured"; shift; restic "$@" ;;
  *) die "unknown command ${1}: run, status, once, binlog, snapshots, restore, restic" ;;
esac
