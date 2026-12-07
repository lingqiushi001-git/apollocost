#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
repo_root="${project_dir:h}"
snapshot_path="$repo_root/fixtures/synthetic/same-day-cross-currency-snapshot.json"

if [[ ! -f "$snapshot_path" ]]; then
  print -u2 "ERROR: Missing synthetic snapshot at $snapshot_path"
  exit 2
fi

run_suite() {
  local label="$1"
  shift
  print -r -- ""
  print -r -- "============================================================"
  print -r -- "[ApolloCost Regression] $label"
  print -r -- "============================================================"
  "$@"
}

run_suite "1/5 同日开户与跨币余额规则 (verify-same-day-opening.sh)" \
  zsh "$script_dir/verify-same-day-opening.sh" "$snapshot_path"

run_suite "2/5 跨币转账核心规则 (verify-foreign-transfer.sh)" \
  zsh "$script_dir/verify-foreign-transfer.sh"

run_suite "3/5 信用卡与多币种规则 (verify-credit-currency.sh)" \
  zsh "$script_dir/verify-credit-currency.sh"

run_suite "4/5 账户分组规则 (verify-account-groups.sh)" \
  zsh "$script_dir/verify-account-groups.sh"

run_suite "5/5 首页退款与报销显示开关隔离 (verify-overview-refund-toggle.sh)" \
  zsh "$script_dir/verify-overview-refund-toggle.sh"

print -r -- ""
print -r -- "============================================================"
print -r -- "ALL 5 CORE REGRESSION SUITES PASSED"
print -r -- "============================================================"
