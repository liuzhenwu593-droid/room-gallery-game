#!/usr/bin/env python3
"""在 CI 里生成 Godot 4.5.2 Android export_presets.cfg。

设计原则：
- 仓库里不放 export_presets.cfg（更不放任何密码/keystore 路径）；
  本脚本只写非敏感字段，签名三件套（路径/别名/密码）由 Godot 官方
  环境变量 GODOT_ANDROID_KEYSTORE_RELEASE_PATH / _USER / _PASSWORD
  在导出时注入，preset 里 keystore/* 全部留空。
- 横屏不在 preset 里：Godot 从 project.godot 的
  display/window/handheld/orientation 派生 Android screenOrientation
  （0=landscape 锁定，4=sensorLandscape）。主逻辑负责写 project.godot。
- 插件启用也不在 preset 里：v2 插件靠 addons/RoomVideo + project.godot
  的 [editor_plugins] 启用，见 install_plugin.sh。
"""
import argparse
import sys

TEMPLATE = """\
[preset.0]

name="Android"
platform="Android"
runnable=true
dedicated_server=false
custom_features=""
export_filter="all_resources"
include_filter=""
exclude_filter=""
export_path="{export_path}"
encryption_include_filters=""
encryption_exclude_filters=""
encrypt_pck=false
encrypt_directory=false
script_export_mode=2

[preset.0.options]

custom_template/debug=""
custom_template/release=""
gradle_build/use_gradle_build=true
gradle_build/gradle_build_directory=""
gradle_build/android_source_template=""
gradle_build/compress_native_libraries=false
gradle_build/export_format=0
gradle_build/min_sdk=""
gradle_build/target_sdk=""
architectures/armeabi-v7a=false
architectures/arm64-v8a=true
architectures/x86=false
architectures/x86_64=false
version/code={version_code}
version/name="{version_name}"
package/unique_name="{package}"
package/name="{app_name}"
package/signed=true
package/app_category=2
package/retain_data_on_uninstall=false
package/exclude_from_recents=false
package/show_in_android_tv=false
package/show_in_app_library=true
package/show_as_launcher_app=false
launcher_icons/main_192x192=""
launcher_icons/adaptive_foreground_432x432=""
launcher_icons/adaptive_background_432x432=""
launcher_icons/adaptive_monochrome_432x432=""
graphics/opengl_debug=false
xr_features/xr_mode=0
gesture/swipe_to_dismiss=false
screen/immersive_mode=true
screen/support_small=true
screen/support_normal=true
screen/support_large=true
screen/support_xlarge=true
user_data_backup/allow=false
keystore/debug=""
keystore/debug_user=""
keystore/debug_password=""
keystore/release=""
keystore/release_user=""
keystore/release_password=""
permissions/custom_permissions=PackedStringArray()
permissions/internet=false
permissions/access_network_state=false
permissions/access_wifi_state=false
permissions/vibrate=false
permissions/wake_lock=false
permissions/read_external_storage=false
permissions/write_external_storage=false
"""


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True,
                        help="输出路径，一般是 project/export_presets.cfg")
    parser.add_argument("--package", default="com.liu.roomgallery")
    parser.add_argument("--app-name", default="图片墙小房间")
    parser.add_argument("--version-name", default="1.0.0")
    parser.add_argument("--version-code", type=int, default=1)
    parser.add_argument("--export-path", default="../build/room-gallery.apk",
                        help="preset 里记录的导出路径（CI 命令行会覆盖）")
    args = parser.parse_args()

    if args.version_code < 1:
        print("version-code 必须 >= 1", file=sys.stderr)
        return 1
    for value in (args.package, args.app_name, args.version_name):
        if '"' in value or "\n" in value:
            print(f"非法字符: {value!r}", file=sys.stderr)
            return 1

    content = TEMPLATE.format(
        export_path=args.export_path,
        version_code=args.version_code,
        version_name=args.version_name,
        package=args.package,
        app_name=args.app_name,
    )
    with open(args.output, "w", encoding="utf-8") as fh:
        fh.write(content)
    print(f"已生成 {args.output} "
          f"(package={args.package} version={args.version_name} "
          f"code={args.version_code} arm64 gradle-build APK)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
