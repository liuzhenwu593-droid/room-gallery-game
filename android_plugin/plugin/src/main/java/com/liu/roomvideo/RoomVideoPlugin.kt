package com.liu.roomvideo

import android.util.Log
import org.godotengine.godot.Godot
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.UsedByGodot

/**
 * Godot Android plugin v2 入口。单例名 "RoomVideo"（与 AndroidManifest 中的
 * org.godotengine.plugin.v2.RoomVideo meta-data 必须一致）。
 *
 * GDScript 侧：
 *   var rv = Engine.get_singleton("RoomVideo")  # 先 Engine.has_singleton 判断
 *
 * 注意：Godot 插件桥只支持 void/boolean/int/float/String/Dictionary/
 * int[]/byte[]/float[]/String[]（官方文档 "Godot crashes upon load" 一节），
 * 不支持 Vector2i，所以 get_frame_size() 返回 IntArray [宽, 高]，
 * GDScript 收到 PackedInt32Array，主逻辑自行转 Vector2i。
 * 同理 PackedByteArray 参数/返回值在 Kotlin 侧是 ByteArray。
 */
class RoomVideoPlugin(godot: Godot) : GodotPlugin(godot) {

    private var engine: VideoEngine? = null

    override fun getPluginName(): String = PLUGIN_NAME

    private fun engine(): VideoEngine? {
        engine?.let { return it }
        val act = activity
        if (act == null) {
            Log.e(TAG, "Activity not available yet")
            return null
        }
        val created = VideoEngine(act.applicationContext)
        engine = created
        return created
    }

    // ---- 规格接口 -------------------------------------------------------

    /**
     * 播放视频。path 支持：
     *  - 绝对文件路径（推荐：主逻辑把相册文件复制到 user:// 后传
     *    OS.get_user_data_dir() + "/xxx.mp4"）
     *  - content:// URI 字符串（SAF 授权范围内）
     *  - file:// URI
     * 不支持 res://（打包资源不是真实文件，主逻辑先复制到 user://）。
     * 成功返回 true；失败返回 false，原因见 get_last_error()。
     * 循环：插件内循环，默认开启，见 set_loop()。
     */
    @UsedByGodot
    fun play_video(path: String): Boolean = engine()?.play(path) ?: false

    @UsedByGodot
    fun pause_video() {
        engine?.pause()
    }

    @UsedByGodot
    fun resume_video() {
        engine?.resume()
    }

    @UsedByGodot
    fun stop_video() {
        engine?.stop()
    }

    /** 音量 0.0..1.0，超出范围自动钳制；未播放时设置会在下次 play 生效。 */
    @UsedByGodot
    fun set_volume(volume: Float) {
        engine()?.setVolume(volume)
    }

    /**
     * 是否有播放会话（播放中或暂停中都为 true）。
     * 这样主逻辑做视频列表轮播时，暂停不会被误判为播完；
     * 播完（set_loop(false) 时）或 stop_video() 后为 false。
     * 区分暂停用 is_paused()。
     */
    @UsedByGodot
    fun is_playing(): Boolean = engine?.isPlaying() ?: false

    /** 最新一帧 RGBA8 原始字节，长度 = 宽*高*4；尚无帧时返回空数组。 */
    @UsedByGodot
    fun get_latest_frame(): ByteArray = engine?.latestFrame() ?: ByteArray(0)

    /** [宽, 高]，GDScript 侧为 PackedInt32Array。尚无帧时为 [0, 0]。 */
    @UsedByGodot
    fun get_frame_size(): IntArray = engine?.frameSize() ?: intArrayOf(0, 0)

    /** 每转换出一帧 +1。主逻辑每帧轮询，变化时才 get_latest_frame()。 */
    @UsedByGodot
    fun get_frame_counter(): Int = engine?.frameCounter() ?: 0

    /**
     * 把 PNG 字节存入系统相册 Pictures/RoomGallery/。
     * Android 10+ 走 MediaStore，无需任何权限；Android 9 及以下需要
     * WRITE_EXTERNAL_STORAGE 已授权（插件 manifest 已声明 maxSdk 28）。
     */
    @UsedByGodot
    fun save_image_to_gallery(pngBytes: ByteArray, filename: String): Boolean {
        val act = activity ?: return false
        return GallerySaver.save(act.applicationContext, pngBytes, filename)
    }

    /**
     * 把文件选择器返回的 content:// URI 复制到绝对路径 destAbs
     * （主逻辑传 OS.get_user_data_dir() + "/gallery/slot_00.jpg" 之类）。
     * Godot FileAccess 打不开 content://，选图/选视频/选音乐都必须先经此复制。
     * 成功返回 true；失败返回 false 且不留残片。
     */
    @UsedByGodot
    fun copy_uri_to_file(uri: String, destAbs: String): Boolean {
        val act = activity ?: return false
        return UriCopy.copyToFile(act.applicationContext, uri, destAbs)
    }

    /** content:// 的显示名（如 "IMG_0001.jpg"），推断扩展名用；查不到返回 ""。 */
    @UsedByGodot
    fun get_display_name(uri: String): String {
        val act = activity ?: return ""
        return UriCopy.displayName(act.applicationContext, uri)
    }

    /** content:// 的 MIME 类型（如 "video/mp4"），推断扩展名用；查不到返回 ""。 */
    @UsedByGodot
    fun get_mime_type(uri: String): String {
        val act = activity ?: return ""
        return UriCopy.mimeType(act.applicationContext, uri)
    }

    // ---- 附加接口（主逻辑可选使用） -------------------------------------

    /** 是否循环播放，默认 true。视频列表轮播时主逻辑应设 false 后轮询 is_playing()。 */
    @UsedByGodot
    fun set_loop(loop: Boolean) {
        engine()?.setLoop(loop)
    }

    @UsedByGodot
    fun is_paused(): Boolean = engine?.isPaused() ?: false

    @UsedByGodot
    fun get_position_ms(): Int = engine?.positionMs() ?: 0

    @UsedByGodot
    fun get_duration_ms(): Int = engine?.durationMs() ?: 0

    @UsedByGodot
    fun get_frame_width(): Int = engine?.frameSize()?.getOrElse(0) { 0 } ?: 0

    @UsedByGodot
    fun get_frame_height(): Int = engine?.frameSize()?.getOrElse(1) { 0 } ?: 0

    @UsedByGodot
    fun get_last_error(): String = engine?.lastError() ?: ""

    // ---- 生命周期 --------------------------------------------------------

    override fun onMainPause() {
        // 切后台自动暂停（记住状态），回前台自动恢复；用户主动暂停的不受影响。
        engine?.pauseForLifecycle()
    }

    override fun onMainResume() {
        engine?.resumeFromLifecycle()
    }

    override fun onMainDestroy() {
        engine?.stop()
        engine = null
    }

    companion object {
        private const val TAG = "RoomVideo"
        const val PLUGIN_NAME = "RoomVideo"
    }
}
