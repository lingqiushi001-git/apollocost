#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
app_path="$project_dir/.build/ApolloCost.app"
output="$project_dir/.build/ApolloCost-0.3.4-macOS-arm64.dmg"

if [[ -e "$output" ]]; then
  echo "输出文件已存在，请先另存或重命名：$output" >&2
  exit 1
fi
zsh "$script_dir/build.sh"
staging="$(mktemp -d "${TMPDIR:-/tmp}/ApolloCost-dmg.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT
ditto "$app_path" "$staging/ApolloCost.app"
/usr/libexec/PlistBuddy -c "Add :ApolloCostLegacyLedger string $project_dir/local-data/ledger.json" "$staging/ApolloCost.app/Contents/Info.plist"
codesign --force --sign - "$staging/ApolloCost.app"
codesign --verify --verbose=2 "$staging/ApolloCost.app"
ln -s /Applications "$staging/Applications"
cat > "$staging/安装说明.txt" <<'NOTE'
将 ApolloCost 拖到 Applications 文件夹后，从应用程序中打开。

本原型支持 Apple Silicon Mac 和 macOS 13 及更新版本。应用使用本地临时签名，未经 Apple 公证；首次打开可能需要在系统设置的隐私与安全性中允许打开。

安装版数据保存在 ~/Library/Application Support/ApolloCost/。首次启动时，如果该目录尚无账本，且本机原型账本仍在原位置，应用会复制原账本及筛选方案，原文件保留。安装版和原型之后使用各自的文件，不会自动同步。

这是功能开发中的个人原型，界面和完整账务行为尚未全面验收。
NOTE
hdiutil create -volname "ApolloCost" -srcfolder "$staging" -format UDZO "$output"
hdiutil verify "$output"
echo "Built: $output"
