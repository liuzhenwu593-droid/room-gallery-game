#!/usr/bin/env bash
# 验证导出的 release APK：签名、包名/版本、arm64、横屏、RoomVideo 插件在内。
# 用法: verify_apk.sh <apk路径> [期望包名] [期望versionName]
# 需要 ANDROID_HOME（或 ANDROID_SDK_ROOT）指向 Android SDK。
set -euo pipefail

APK="${1:?用法: verify_apk.sh <apk路径> [包名] [versionName]}"
EXPECT_PACKAGE="${2:-com.liu.roomgallery}"
EXPECT_VERSION="${3:-1.0.0}"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:?需要 ANDROID_HOME}}"

if [ ! -f "$APK" ]; then
  echo "::error::APK 不存在: $APK" >&2
  exit 1
fi

# 找最新 build-tools
BUILD_TOOLS="$(ls -d "$SDK"/build-tools/*/ 2>/dev/null | sort -V | tail -n 1)"
if [ -z "$BUILD_TOOLS" ]; then
  echo "::error::$SDK/build-tools 下没有 build-tools" >&2
  exit 1
fi
APKSIGNER="${BUILD_TOOLS}apksigner"
AAPT="${BUILD_TOOLS}aapt"
echo "build-tools: $BUILD_TOOLS"
ls -lh "$APK"

echo "== apksigner verify =="
"$APKSIGNER" verify --verbose --print-certs "$APK"

echo "== aapt dump badging（节选） =="
BADGING="$("$AAPT" dump badging "$APK")"
echo "$BADGING" | grep -E "^package:|^sdkVersion:|^targetSdkVersion:|^native-code:" || true
echo "$BADGING" | grep -q "name='$EXPECT_PACKAGE'" || {
  echo "::error::包名不是 $EXPECT_PACKAGE" >&2; exit 1; }
echo "$BADGING" | grep -q "versionName='$EXPECT_VERSION'" || {
  echo "::error::versionName 不是 $EXPECT_VERSION" >&2; exit 1; }
echo "$BADGING" | grep -q "arm64-v8a" || {
  echo "::error::APK 不含 arm64-v8a native code" >&2; exit 1; }

echo "== AndroidManifest 检查（RoomVideo 注册 + 横屏） =="
MANIFEST="$("$AAPT" dump xmltree "$APK" AndroidManifest.xml)"
echo "$MANIFEST" | grep -q "org.godotengine.plugin.v2.RoomVideo" || {
  echo "::error::manifest 里没有 RoomVideo 插件注册（AAR 没打进去？）" >&2
  exit 1; }
# screenOrientation: 0=landscape, 11=sensorLandscape（Android 枚举值）
if echo "$MANIFEST" | grep -A2 "screenOrientation" | grep -Eq "0x0$|0xb$|=0$|=11$"; then
  echo "screenOrientation 为横屏"
else
  echo "::warning::未能确认 screenOrientation 为横屏，请人工看上面的 xmltree 输出"
  echo "$MANIFEST" | grep -B2 -A2 "screenOrientation" || true
fi

echo "== 内容检查（Godot arm64 库 + 插件类） =="
LISTING="$(unzip -l "$APK")"
echo "$LISTING" | grep -q "lib/arm64-v8a/libgodot_android.so" || {
  echo "::error::APK 缺 lib/arm64-v8a/libgodot_android.so" >&2; exit 1; }
TMPDIR_VERIFY="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_VERIFY"' EXIT
unzip -o -q "$APK" 'classes*.dex' -d "$TMPDIR_VERIFY"
if grep -rqs "com/liu/roomvideo/RoomVideoPlugin" "$TMPDIR_VERIFY"; then
  echo "dex 中找到 com.liu.roomvideo.RoomVideoPlugin"
else
  echo "::error::dex 里没有 RoomVideoPlugin 类（插件 AAR 未合入）" >&2
  exit 1
fi

echo "APK 验证通过: $APK"
