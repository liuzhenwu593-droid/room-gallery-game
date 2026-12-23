@tool
extends EditorPlugin
## RoomVideo 的 EditorExportPlugin 打包脚本（Godot Android plugin v2 规范）。
## 集成方式：把本目录的 plugin.cfg + export_plugin.gd 与构建出的 AAR 一起
## 放到 Godot 工程的 addons/RoomVideo/ 下（AAR 在 bin/debug|release/），
## 并在 Project Settings -> Plugins 启用 RoomVideo。
## CI 里由 ci/install_plugin.sh 自动完成，见 android_plugin/README.md。

var export_plugin: AndroidExportPlugin


func _enter_tree() -> void:
	export_plugin = AndroidExportPlugin.new()
	add_export_plugin(export_plugin)


func _exit_tree() -> void:
	remove_export_plugin(export_plugin)
	export_plugin = null


class AndroidExportPlugin extends EditorExportPlugin:
	var _plugin_name := "RoomVideo"

	func _supports_platform(platform: EditorExportPlatform) -> bool:
		return platform is EditorExportPlatformAndroid

	# 路径相对于工程的 addons/ 目录（官方 v2 规范）。
	func _get_android_libraries(
			platform: EditorExportPlatform, debug: bool) -> PackedStringArray:
		if debug:
			return PackedStringArray(
				["RoomVideo/bin/debug/RoomVideo-debug.aar"])
		return PackedStringArray(
			["RoomVideo/bin/release/RoomVideo-release.aar"])

	func _get_name() -> String:
		return _plugin_name
