#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-wechat-check.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT
python3 - "$check_dir" <<'PYTHON'
from pathlib import Path
import sys
body = '说明\r\n交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号\r\n2026-11-15 12:00:00,餐饮消费,虚构店铺,午餐,支出,¥12.34,现金,支付成功,TEST-0001\r\n2026-11-15 12:01:00,收入,合成客户,商品,收入,¥1.00,现金,收款成功,TEST-0002'
for encoding in ['utf8', 'gb18030', 'utf16']:
    Path(sys.argv[1], encoding + '-comma.csv').write_bytes(body.encode(encoding))
for name, separator in [('tab', '\t'), ('semicolon', ';')]:
    Path(sys.argv[1], 'utf8-' + name + '.csv').write_bytes(body.replace(',', separator).encode())
PYTHON
xcrun swiftc -module-cache-path "$check_dir/cache" -parse-as-library "$project_dir/Sources/LedgerWechatFile.swift" "$script_dir/verify-wechat-file.swift" -o "$check_dir/check"
"$check_dir/check" "$check_dir"
