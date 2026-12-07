#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-screenshot-recognition.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

fixture="$project_dir/../stage3-work/fixtures/screenshot-FW/alipay-list-FW-20261116.png"
fixture_options=()
if [[ ! -f "$fixture" || "${1:-}" == "--store" ]]; then
  frozen_archive="$project_dir/../stage3-work/unified-review-20261122/ApolloCost 下一版集中复测.zip"
  fixture="$check_dir/unified-synthetic.png"
  python3 - "$frozen_archive" "$fixture" <<'PY'
from hashlib import sha256
from pathlib import Path
from sys import argv
from zipfile import ZipFile

expected = "97cca10d576bac41d1e277017c4fcaf60595f933c669ab0afea749203535c1a2"
with ZipFile(argv[1]) as archive:
    matches = []
    for name in archive.namelist():
        if name.startswith("__MACOSX/") or ".app/" in name or not name.endswith(".png"):
            continue
        data = archive.read(name)
        if sha256(data).hexdigest() == expected:
            matches.append(data)
    if len(matches) != 1:
        raise SystemExit("The frozen two-record OCR fixture was not uniquely found")
    Path(argv[2]).write_bytes(matches[0])
PY
  fixture_options=(--unified-fixture)
fi

if [[ "${1:-}" == "--store" ]]; then
  zsh "$script_dir/verify-ledger-write-conflict.sh" "$project_dir/Sources" --screenshot-ocr-import "$fixture"
  exit
fi

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  -framework Vision \
  -framework ImageIO \
  "$project_dir/Sources/LedgerScreenshotRecognition.swift" \
  "$script_dir/verify-screenshot-recognition.swift" \
  -o "$check_dir/verify-screenshot-recognition"

"$check_dir/verify-screenshot-recognition" "$fixture" "${fixture_options[@]}"
