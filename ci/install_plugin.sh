#!/usr/bin/env bash
# 把构建好的 RoomVideo AAR + export 脚本装进 Godot 工程的 addons/RoomVideo，
# 并确保 project.godot 里插件已启用（Godot Android plugin v2 规范）。
# 只改 CI 工作区，不回写仓库；AAR 不进 git。
#
# 用法: install_plugin.sh <android_plugin目录> <godot工程目录>
set -euo pipefail

PLUGIN_SRC="${1:?用法: install_plugin.sh <android_plugin目录> <godot工程目录>}"
PROJECT_DIR="${2:?用法: install_plugin.sh <android_plugin目录> <godot工程目录>}"

DEBUG_AAR="$PLUGIN_SRC/plugin/build/outputs/aar/RoomVideo-debug.aar"
RELEASE_AAR="$PLUGIN_SRC/plugin/build/outputs/aar/RoomVideo-release.aar"
for aar in "$DEBUG_AAR" "$RELEASE_AAR"; do
  if [ ! -f "$aar" ]; then
    echo "::error::找不到插件 AAR: $aar（先构建 android_plugin）" >&2
    exit 1
  fi
done
if [ ! -f "$PROJECT_DIR/project.godot" ]; then
  echo "::error::找不到 $PROJECT_DIR/project.godot" >&2
  exit 1
fi

ADDON_DIR="$PROJECT_DIR/addons/RoomVideo"
mkdir -p "$ADDON_DIR/bin/debug" "$ADDON_DIR/bin/release"
cp "$PLUGIN_SRC/export_scripts_template/plugin.cfg" "$ADDON_DIR/plugin.cfg"
cp "$PLUGIN_SRC/export_scripts_template/export_plugin.gd" "$ADDON_DIR/export_plugin.gd"
cp "$DEBUG_AAR" "$ADDON_DIR/bin/debug/RoomVideo-debug.aar"
cp "$RELEASE_AAR" "$ADDON_DIR/bin/release/RoomVideo-release.aar"
echo "RoomVideo AAR 已装入 $ADDON_DIR"

# 确保 [editor_plugins] enabled 包含 RoomVideo（幂等）。
# project.godot 是主逻辑（coordinator）的文件，CI 只在工作区里补这一行；
# 若主逻辑已在仓库里启用，这里什么都不改。
python3 - "$PROJECT_DIR/project.godot" <<'PYEOF'
import re
import sys

path = sys.argv[1]
entry = '"res://addons/RoomVideo/plugin.cfg"'
with open(path, encoding="utf-8") as fh:
    text = fh.read()

if "addons/RoomVideo/plugin.cfg" in text:
    print("project.godot 已启用 RoomVideo 插件，不修改")
    sys.exit(0)

match = re.search(r"(?m)^enabled=PackedStringArray\(([^)]*)\)", text)
if match:
    inner = match.group(1).strip()
    new_inner = f"{inner}, {entry}" if inner else entry
    text = text[:match.start()] + f"enabled=PackedStringArray({new_inner})" + text[match.end():]
elif "[editor_plugins]" in text:
    text = text.replace(
        "[editor_plugins]",
        f"[editor_plugins]\n\nenabled=PackedStringArray({entry})",
        1,
    )
else:
    if not text.endswith("\n"):
        text += "\n"
    text += f"\n[editor_plugins]\n\nenabled=PackedStringArray({entry})\n"

with open(path, "w", encoding="utf-8") as fh:
    fh.write(text)
print("已在 CI 工作区的 project.godot 中启用 RoomVideo 插件")
PYEOF

# 横屏检查（只警告不失败）：orientation 在 project.godot，
# 0=landscape 锁定 / 4=sensorLandscape 均可；缺失时 Godot 默认 landscape。
if grep -Eq 'window/handheld/orientation=(0|4)\b' "$PROJECT_DIR/project.godot"; then
  echo "横屏 orientation 已设置"
elif grep -q 'window/handheld/orientation=' "$PROJECT_DIR/project.godot"; then
  echo "::warning::project.godot 的 window/handheld/orientation 不是 0/4，APK 可能不是横屏"
else
  echo "::warning::project.godot 未设置 window/handheld/orientation（Godot 默认 landscape=0）"
fi
