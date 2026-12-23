package com.liu.roomvideo

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Log
import java.io.File
import java.io.FileOutputStream
import java.io.FileInputStream
import android.os.ParcelFileDescriptor

/**
 * 系统文件选择器返回的 content:// URI 处理。
 *
 * Godot 的 FileAccess 打不开 content://（不是真实文件路径），
 * 必须经 ContentResolver 读流复制到 app 私有目录（user:// 对应的
 * 绝对路径）后，GDScript 才能读图/播视频/放音乐。
 * 复制在选择器回调里立即同步完成，此时临时读授权仍有效。
 */
object UriCopy {

    private const val TAG = "RoomVideo"
    @Volatile var lastError: String = ""
        private set

    /**
     * 把 content:// URI 的内容流式复制到 destAbs（绝对路径）。
     * 成功（且文件非空）返回 true；失败删除残片返回 false。
     */
    fun copyToFile(context: Context, uriString: String, destAbs: String): Boolean {
        val dest = File(destAbs)
        return try {
            val uri = Uri.parse(uriString)
            lastError = ""
            val input = context.contentResolver.openInputStream(uri)
                ?: run {
                    lastError = "E_OPEN: 相册没有给读取权限"
                    Log.e(TAG, "copy_uri_to_file: cannot open $uriString")
                    return false
                }
            dest.parentFile?.mkdirs()
            input.use { ins ->
                FileOutputStream(dest).use { out ->
                    val buffer = ByteArray(256 * 1024)
                    while (true) {
                        val read = ins.read(buffer)
                        if (read <= 0) break
                        out.write(buffer, 0, read)
                    }
                    out.flush()
                }
            }
            val ok = dest.isFile && dest.length() > 0L
            if (!ok) { lastError = "E_EMPTY: 选中的文件是空的"; dest.delete() }
            ok
        } catch (e: Exception) {
            lastError = "E_COPY: ${e.javaClass.simpleName} ${e.message ?: ""}".trim()
            Log.e(TAG, "copy_uri_to_file failed: $uriString -> $destAbs", e)
            try { dest.delete() } catch (_: Exception) {}
            false
        }
    }

    /** 显示名（如 "IMG_20260101.jpg"），查不到返回空串。扩展名推断用。 */
    fun displayName(context: Context, uriString: String): String {
        return try {
            val uri = Uri.parse(uriString)
            context.contentResolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) ?: "" else ""
                } else ""
            } ?: (uri.lastPathSegment ?: "")
        } catch (e: Exception) {
            Log.w(TAG, "get_display_name failed: $uriString", e)
            ""
        }
    }

    /** MIME 类型（如 "image/jpeg"、"video/mp4"），查不到返回空串。 */
    fun mimeType(context: Context, uriString: String): String {
        return try {
            context.contentResolver.getType(Uri.parse(uriString)) ?: ""
        } catch (e: Exception) {
            Log.w(TAG, "get_mime_type failed: $uriString", e)
            ""
        }
    }

    /** 在 ActivityResult 回调内同步打开 fd（授权有效），之后可异步复制。 */
    fun openFd(context: Context, uri: Uri): ParcelFileDescriptor? = try {
        context.contentResolver.openFileDescriptor(uri, "r")
    } catch (e: Exception) {
        lastError = "E_OPEN: ${e.javaClass.simpleName} ${e.message ?: ""}".trim()
        Log.e(TAG, "openFileDescriptor failed: $uri", e); null
    }

    fun copyFdToFile(pfd: ParcelFileDescriptor, destAbs: String): Boolean {
        val dest = File(destAbs)
        return try {
            dest.parentFile?.mkdirs()
            FileInputStream(pfd.fileDescriptor).use { ins ->
                FileOutputStream(dest).use { out ->
                    val buffer = ByteArray(256 * 1024)
                    while (true) { val r = ins.read(buffer); if (r <= 0) break; out.write(buffer, 0, r) }
                    out.flush()
                }
            }
            val ok = dest.isFile && dest.length() > 0L
            if (!ok) { lastError = "E_EMPTY: 选中的文件是空的"; dest.delete() }
            ok
        } catch (e: Exception) {
            lastError = "E_COPY: ${e.javaClass.simpleName} ${e.message ?: ""}".trim()
            Log.e(TAG, "copyFd failed -> $destAbs", e)
            try { dest.delete() } catch (_: Exception) {}
            false
        } finally { try { pfd.close() } catch (_: Exception) {} }
    }
}
