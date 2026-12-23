package com.liu.roomvideo

import android.content.Context
import android.graphics.ImageFormat
import android.media.AudioAttributes
import android.media.ImageReader
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaPlayer
import android.net.Uri
import android.os.Handler
import android.os.HandlerThread
import android.os.ParcelFileDescriptor
import android.util.Log
import java.io.File
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * 用户视频（MP4 等）解码上电视的核心。
 *
 * 管线：
 *   MediaExtractor -> MediaCodec（硬件解码）-> ImageReader(YUV_420_888)
 *     -> YuvConverter 转 RGBA8 -> 双缓冲，GDScript 轮询 counter 后取帧
 *   声音：MediaPlayer 播放同一文件（isLooping=false，循环由本类统一重启，
 *         保证音画一起回到 0 点）；每秒校正一次音画漂移（>200ms 才动）。
 *
 * 尺寸：显示尺寸（计入旋转元数据）等比缩到 <=854x480 且不放大原片，
 * 宽高取偶数。ImageReader 的 Surface 尺寸即缩放后尺寸，靠解码器硬件
 * 缩放输出（绝大多数机型支持；个别机型若裁剪而非缩放，见 README 风险）。
 *
 * 线程：解码线程（喂数据+按 PTS  pacing+丢迟到帧）、转换线程
 * （ImageReader 回调，acquireLatestImage 自动丢积压帧）、
 * 调用线程（Godot 主线程，只读双缓冲/改标志位）。
 */
class VideoEngine(private val context: Context) {

    private class Session(
        val extractor: MediaExtractor,
        val codec: MediaCodec,
        val imageReader: ImageReader,
        val convertThread: HandlerThread,
        val player: MediaPlayer?,
        val pfd: ParcelFileDescriptor?,
        val rotation: Int,
        val frameWidth: Int,
        val frameHeight: Int,
        val durationMs: Int
    ) {
        @Volatile var stopRequested = false
        @Volatile var userPaused = false
        @Volatile var lifecyclePaused = false
        @Volatile var ended = false
        @Volatile var lastPtsMs = 0
        var thread: Thread? = null

        val paused: Boolean get() = userPaused || lifecyclePaused
    }

    private val lifecycleLock = Any()
    @Volatile private var session: Session? = null
    @Volatile private var loopEnabled = true
    @Volatile private var volume = 1.0f
    @Volatile private var lastError = ""
    // 会话代次：切换/停止视频时 +1，旧会话转换线程的迟到帧直接丢弃
    // （同尺寸切换时仅靠宽高判断挡不住旧帧串入新视频）。
    @Volatile private var generation = 0

    // 帧双缓冲：转换线程写 back，写完在锁内交换；取帧在锁内 clone front。
    private val frameLock = Any()
    private var frontFrame = ByteArray(0)
    private var backFrame = ByteArray(0)
    @Volatile private var frameWidth = 0
    @Volatile private var frameHeight = 0
    private val frameCounter = AtomicInteger(0)
    private val converter = YuvConverter()

    // ---- 对外接口 --------------------------------------------------------

    fun play(path: String): Boolean {
        synchronized(lifecycleLock) {
            stopInternal()
            lastError = ""
            return try {
                val created = createSession(path)
                session = created
                val t = Thread({ decodeLoop(created) }, "RoomVideo-Decoder")
                t.isDaemon = true
                created.thread = t
                try {
                    created.player?.start()
                } catch (e: Exception) {
                    Log.w(TAG, "MediaPlayer start failed, video only", e)
                }
                t.start()
                true
            } catch (e: Exception) {
                Log.e(TAG, "play_video failed: $path", e)
                lastError = e.javaClass.simpleName + ": " + (e.message ?: "unknown")
                session?.let { releaseSession(it) }
                session = null
                false
            }
        }
    }

    fun pause() {
        val s = session ?: return
        if (s.ended) return
        s.userPaused = true
        try { s.player?.pause() } catch (_: Exception) {}
    }

    fun resume() {
        val s = session ?: return
        if (s.ended) {
            s.userPaused = false
            return
        }
        s.userPaused = false
        if (!s.paused) {
            try { s.player?.start() } catch (_: Exception) {}
        }
    }

    fun stop() {
        synchronized(lifecycleLock) { stopInternal() }
    }

    fun setVolume(v: Float) {
        volume = v.coerceIn(0f, 1f)
        try { session?.player?.setVolume(volume, volume) } catch (_: Exception) {}
    }

    fun setLoop(loop: Boolean) {
        loopEnabled = loop
    }

    /** 会话存在且未播完（暂停中也算 true，见 RoomVideoPlugin 注释）。 */
    fun isPlaying(): Boolean {
        val s = session ?: return false
        return !s.ended && !s.stopRequested
    }

    fun isPaused(): Boolean = session?.paused ?: false

    fun positionMs(): Int {
        val s = session ?: return 0
        val p = s.player
        if (p != null) {
            try { return p.currentPosition.coerceAtLeast(0) } catch (_: Exception) {}
        }
        return s.lastPtsMs
    }

    fun durationMs(): Int = session?.durationMs ?: 0

    fun lastError(): String = lastError

    fun frameCounter(): Int = frameCounter.get()

    fun frameSize(): IntArray = intArrayOf(frameWidth, frameHeight)

    fun latestFrame(): ByteArray = synchronized(frameLock) { frontFrame.clone() }

    fun pauseForLifecycle() {
        val s = session ?: return
        if (s.ended) return
        s.lifecyclePaused = true
        try { s.player?.pause() } catch (_: Exception) {}
    }

    fun resumeFromLifecycle() {
        val s = session ?: return
        if (s.ended) return
        s.lifecyclePaused = false
        if (!s.paused) {
            try { s.player?.start() } catch (_: Exception) {}
        }
    }

    // ---- 会话创建 --------------------------------------------------------

    private fun createSession(path: String): Session {
        val extractor = MediaExtractor()
        var pfd: ParcelFileDescriptor? = null
        var codec: MediaCodec? = null
        var imageReader: ImageReader? = null
        var convertThread: HandlerThread? = null
        try {
            when {
                path.startsWith("user://") || path.startsWith("res://") -> {
                    // 虚拟路径不是真实文件，MediaCodec 打不开；
                    // 主逻辑必须先转 OS.get_user_data_dir() 绝对路径。
                    throw IllegalArgumentException(
                        "Virtual path not playable, pass absolute path: $path")
                }
                path.startsWith("content://") -> {
                    val uri = Uri.parse(path)
                    pfd = context.contentResolver.openFileDescriptor(uri, "r")
                        ?: throw IllegalArgumentException("Cannot open content URI")
                    extractor.setDataSource(pfd.fileDescriptor)
                }
                path.startsWith("file://") -> {
                    extractor.setDataSource(Uri.parse(path).path ?: path)
                }
                else -> {
                    val file = File(path)
                    if (!file.isFile) {
                        throw IllegalArgumentException("File not found: $path")
                    }
                    extractor.setDataSource(path)
                }
            }

            var videoTrack = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/")) {
                    videoTrack = i
                    format = f
                    break
                }
            }
            val videoFormat = format
                ?: throw IllegalArgumentException("No video track in file")
            extractor.selectTrack(videoTrack)

            val codedW = videoFormat.getInteger(MediaFormat.KEY_WIDTH)
            val codedH = videoFormat.getInteger(MediaFormat.KEY_HEIGHT)
            val rotation = if (videoFormat.containsKey(MediaFormat.KEY_ROTATION)) {
                videoFormat.getInteger(MediaFormat.KEY_ROTATION)
            } else 0
            val durationMs = if (videoFormat.containsKey(MediaFormat.KEY_DURATION)) {
                (videoFormat.getLong(MediaFormat.KEY_DURATION) / 1000L).toInt()
            } else 0

            // 显示尺寸（旋转后）等比缩进 854x480，不放大，取偶数
            val rotated = rotation == 90 || rotation == 270
            val displayW = if (rotated) codedH else codedW
            val displayH = if (rotated) codedW else codedH
            val scale = min(
                1.0,
                min(MAX_WIDTH.toDouble() / displayW, MAX_HEIGHT.toDouble() / displayH)
            )
            val outW = evenAtLeast2((displayW * scale).roundToInt())
            val outH = evenAtLeast2((displayH * scale).roundToInt())
            // Surface 尺寸是旋转前的编码方向尺寸
            val surfaceW = if (rotated) outH else outW
            val surfaceH = if (rotated) outW else outH

            imageReader = ImageReader.newInstance(
                surfaceW, surfaceH, ImageFormat.YUV_420_888, 3
            )
            convertThread = HandlerThread("RoomVideo-Convert").apply { start() }
            val handler = Handler(convertThread.looper)
            val gen = ++generation
            imageReader.setOnImageAvailableListener({ reader ->
                if (gen == generation) {
                    convertLatest(reader, rotation, outW, outH)
                } else {
                    try { reader.acquireLatestImage()?.close() } catch (_: Exception) {}
                }
            }, handler)

            val mime = videoFormat.getString(MediaFormat.KEY_MIME)
                ?: throw IllegalArgumentException("Video track has no MIME type")
            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(videoFormat, imageReader.surface, null, 0)
            codec.start()

            // 声音：同一文件交给 MediaPlayer。失败（无音轨/音频编码不支持
            // 如 AC3）则静音播放视频，不让 play_video 整体失败。
            val player = try {
                MediaPlayer().apply {
                    setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                            .build()
                    )
                    if (path.startsWith("content://")) {
                        setDataSource(context, Uri.parse(path))
                    } else if (path.startsWith("file://")) {
                        setDataSource(Uri.parse(path).path ?: path)
                    } else {
                        setDataSource(path)
                    }
                    isLooping = false // 循环由 decodeLoop 统一重启音画
                    setVolume(volume, volume)
                    prepare()
                }
            } catch (e: Exception) {
                Log.w(TAG, "MediaPlayer prepare failed, video only", e)
                null
            }

            frameWidth = outW
            frameHeight = outH
            synchronized(frameLock) {
                frontFrame = ByteArray(0)
                backFrame = ByteArray(outW * outH * 4)
            }

            return Session(
                extractor = extractor,
                codec = codec,
                imageReader = imageReader,
                convertThread = convertThread,
                player = player,
                pfd = pfd,
                rotation = rotation,
                frameWidth = outW,
                frameHeight = outH,
                durationMs = durationMs
            )
        } catch (e: Exception) {
            try { codec?.release() } catch (_: Exception) {}
            try { imageReader?.close() } catch (_: Exception) {}
            try { convertThread?.quitSafely() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}
            try { pfd?.close() } catch (_: Exception) {}
            throw e
        }
    }

    private fun evenAtLeast2(v: Int): Int {
        val even = v and 1.inv()
        return if (even < 2) 2 else even
    }

    // ---- 转换线程 --------------------------------------------------------

    private fun convertLatest(
        reader: ImageReader, rotation: Int, outW: Int, outH: Int
    ) {
        val image = try {
            reader.acquireLatestImage()
        } catch (_: Exception) {
            null
        } ?: return
        try {
            val needed = outW * outH * 4
            val target: ByteArray
            synchronized(frameLock) {
                if (backFrame.size != needed) backFrame = ByteArray(needed)
                target = backFrame
            }
            converter.convert(image, rotation, target, outW, outH)
            synchronized(frameLock) {
                // 转换期间若换了新会话（尺寸变化），丢弃这帧
                if (frameWidth == outW && frameHeight == outH) {
                    val tmp = frontFrame
                    frontFrame = target
                    backFrame = if (tmp.size == needed) tmp else ByteArray(needed)
                    frameCounter.incrementAndGet()
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Frame conversion failed", e)
        } finally {
            try { image.close() } catch (_: Exception) {}
        }
    }

    // ---- 解码线程 --------------------------------------------------------

    private fun decodeLoop(s: Session) {
        val codec = s.codec
        val extractor = s.extractor
        val info = MediaCodec.BufferInfo()
        var inputEos = false
        var clockStartNs = System.nanoTime()
        var lastSyncCheckNs = clockStartNs
        var firstFrame = true
        var ptsOffsetMs = -1  // 首帧 PTS，部分 MP4 不从 0 开始，pacing 用相对值

        try {
            while (!s.stopRequested) {
                if (s.paused) {
                    val pauseStart = System.nanoTime()
                    while (s.paused && !s.stopRequested) {
                        Thread.sleep(20)
                    }
                    // 暂停时长不计入播放时钟
                    clockStartNs += System.nanoTime() - pauseStart
                    lastSyncCheckNs = System.nanoTime()
                    continue
                }

                if (!inputEos) {
                    val inIdx = codec.dequeueInputBuffer(10_000)
                    if (inIdx >= 0) {
                        val buffer = codec.getInputBuffer(inIdx)
                        val sampleSize = if (buffer != null) {
                            extractor.readSampleData(buffer, 0)
                        } else -1
                        if (sampleSize < 0) {
                            codec.queueInputBuffer(
                                inIdx, 0, 0, 0,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM
                            )
                            inputEos = true
                        } else {
                            codec.queueInputBuffer(
                                inIdx, 0, sampleSize,
                                extractor.sampleTime, 0
                            )
                            extractor.advance()
                        }
                    }
                }

                val outIdx = codec.dequeueOutputBuffer(info, 10_000)
                when {
                    outIdx >= 0 -> {
                        val isEos = info.flags and
                            MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                        if (isEos) {
                            codec.releaseOutputBuffer(outIdx, false)
                            if (!handleEndOfStream(s)) {
                                break
                            }
                            // 循环重启：重置时钟与状态
                            inputEos = false
                            firstFrame = true
                            ptsOffsetMs = -1
                            clockStartNs = System.nanoTime()
                            lastSyncCheckNs = clockStartNs
                        } else {
                            val rawPtsMs = (info.presentationTimeUs / 1000L).toInt()
                            if (ptsOffsetMs < 0) ptsOffsetMs = rawPtsMs
                            val ptsMs = rawPtsMs - ptsOffsetMs
                            // 按 PTS pacing：等到该帧的播放时刻
                            val targetNs = clockStartNs + ptsMs * 1_000_000L
                            val adjusted = sleepUntil(s, targetNs)
                            clockStartNs += adjusted
                            val lateMs =
                                (System.nanoTime() - (clockStartNs + ptsMs * 1_000_000L)) / 1_000_000L
                            val drop = !firstFrame && lateMs > MAX_LATE_MS
                            codec.releaseOutputBuffer(outIdx, !drop)
                            if (!drop) {
                                s.lastPtsMs = ptsMs
                                firstFrame = false
                            }
                        }
                    }
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        Log.d(TAG, "Output format: ${codec.outputFormat}")
                    }
                    // INFO_TRY_AGAIN_LATER / INFO_OUTPUT_BUFFERS_CHANGED: 继续循环
                }

                // 音画漂移校正：以 MediaPlayer 位置为参考，偏差 >200ms 才挪时钟
                val now = System.nanoTime()
                val player = s.player
                if (player != null && now - lastSyncCheckNs > 1_000_000_000L) {
                    lastSyncCheckNs = now
                    try {
                        if (player.isPlaying) {
                            val videoPosMs = (now - clockStartNs) / 1_000_000L
                            val audioPosMs = player.currentPosition.toLong()
                            val diffMs = audioPosMs - videoPosMs
                            if (diffMs > SYNC_THRESHOLD_MS ||
                                diffMs < -SYNC_THRESHOLD_MS
                            ) {
                                clockStartNs -= diffMs * 1_000_000L
                            }
                        }
                    } catch (_: Exception) {
                        // player 已释放等情况忽略
                    }
                }
            }
        } catch (e: Exception) {
            if (!s.stopRequested) {
                Log.e(TAG, "Decode loop error", e)
                lastError = e.javaClass.simpleName + ": " + (e.message ?: "decode error")
                s.ended = true
            }
        }
    }

    /**
     * 睡到 targetNs（期间响应暂停/停止）。
     * @return 因暂停而需要给播放时钟加上的纳秒数
     */
    private fun sleepUntil(s: Session, targetNs: Long): Long {
        var shiftNs = 0L
        var target = targetNs
        while (!s.stopRequested) {
            if (s.paused) {
                val pauseStart = System.nanoTime()
                while (s.paused && !s.stopRequested) {
                    Thread.sleep(20)
                }
                val pausedNs = System.nanoTime() - pauseStart
                shiftNs += pausedNs
                target += pausedNs
                continue
            }
            val remainingMs = (target - System.nanoTime()) / 1_000_000L
            if (remainingMs <= 1) break
            Thread.sleep(min(remainingMs, 20L))
        }
        return shiftNs
    }

    /**
     * 播到结尾。返回 true 表示已循环重启（调用方重置时钟），
     * false 表示播放结束（is_playing 变 false，保留最后一帧画面）。
     */
    private fun handleEndOfStream(s: Session): Boolean {
        // 等音频尾巴播完再重启/结束，避免掐尾（上限 2 秒防异常时长）
        val player = s.player
        if (player != null && s.durationMs > 0) {
            try {
                var waited = 0
                while (!s.stopRequested && waited < 2000) {
                    val remaining = s.durationMs - player.currentPosition
                    if (remaining <= 30) break
                    Thread.sleep(min(remaining.toLong(), 50L))
                    waited += 50
                }
            } catch (_: Exception) {}
        }

        if (!loopEnabled || s.stopRequested) {
            s.ended = true
            try { player?.pause() } catch (_: Exception) {}
            return false
        }

        return try {
            s.extractor.seekTo(0, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            s.codec.flush()
            s.lastPtsMs = 0
            if (player != null) {
                try {
                    player.pause()
                    player.seekTo(0)
                    if (!s.paused) player.start()
                } catch (e: Exception) {
                    Log.w(TAG, "MediaPlayer loop restart failed", e)
                }
            }
            true
        } catch (e: Exception) {
            Log.e(TAG, "Loop restart failed", e)
            s.ended = true
            false
        }
    }

    // ---- 停止/释放 -------------------------------------------------------

    private fun stopInternal() {
        generation++
        val s = session ?: return
        session = null
        s.stopRequested = true
        try { s.player?.stop() } catch (_: Exception) {}
        val t = s.thread
        if (t != null && t !== Thread.currentThread()) {
            try { t.join(800) } catch (_: InterruptedException) {}
        }
        releaseSession(s)
    }

    private fun releaseSession(s: Session) {
        try { s.codec.stop() } catch (_: Exception) {}
        try { s.codec.release() } catch (_: Exception) {}
        try { s.imageReader.close() } catch (_: Exception) {}
        try { s.convertThread.quitSafely() } catch (_: Exception) {}
        try { s.extractor.release() } catch (_: Exception) {}
        try { s.player?.release() } catch (_: Exception) {}
        try { s.pfd?.close() } catch (_: Exception) {}
    }

    companion object {
        private const val TAG = "RoomVideo"
        private const val MAX_WIDTH = 854
        private const val MAX_HEIGHT = 480
        private const val MAX_LATE_MS = 150L
        private const val SYNC_THRESHOLD_MS = 200L
    }
}
