#!/bin/zsh
set -euo pipefail
stage4_dir="${0:A:h}"
project_dir="${stage4_dir:h}"
if (( $# != 1 )) || [[ "$1" != /* || -e "$1" || -L "$1" ]]; then
  print -u2 'Usage: run-local-reliability.sh /absolute/path/NewEvidenceDirectory'
  exit 2
fi
mkdir -p "$1"
cd "$project_dir"
run_check() {
  local label="$1"
  local log_path="$2.log"
  shift 2
  print "RUN $label"
  if "$@" > "$log_path" 2>&1; then
    print "PASS $label"
  else
    local status=$?
    print -u2 "FAIL $label (exit $status); inspect $log_path"
    return "$status"
  fi
}
# The fixture programs create and remove their own temporary fictional ledgers.
run_check 'local write conflict' "$1/write-conflict" zsh prototype/scripts/verify-ledger-write-conflict.sh
run_check 'local backup and restore' "$1/backup-restore" zsh prototype/scripts/verify-complete-local-backup.sh
run_check 'local book lifecycle' "$1/book-lifecycle" zsh prototype/scripts/verify-ledger-write-conflict.sh prototype/Sources --book-lifecycle
