package com.liu.roomvideo

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.util.Log
import java.io.File
import java.io.FileOutputStream

/**
 * 拍照模式：把 PNG 字节存入系统相册 Pictures/RoomGallery/。
 * Android 10+（API 29+）MediaStore + RELATIVE_PATH，无需任何权限；
 * Android 9 及以下写公共 Pictures 目录 + MediaStore 登记，需要
 * WRITE_EXTERNAL_STORAGE 已授权（插件 manifest 声明 maxSdkVersion=28）。
 */
object GallerySaver {

    private const val TAG = "RoomVideo"
    private const val ALBUM = "RoomGallery"

    fun save(context: Context, pngBytes: ByteArray, filename: String): Boolean {
        if (pngBytes.isEmpty()) return false
        val safeName = sanitize(filename)
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                saveViaMediaStore(context, pngBytes, safeName)
            } else {
                saveLegacy(context, pngBytes, safeName)
            }
        } catch (e: Exception) {
            Log.e(TAG, "save_image_to_gallery failed", e)
            false
        }
    }

    private fun sanitize(filename: String): String {
        var name = filename.substringAfterLast('/').substringAfterLast('\\').trim()
        name = name.replace(Regex("[^A-Za-z0-9._-]"), "_")
        if (name.isEmpty() || name == ".png") name = "room_gallery.png"
        if (!name.lowercase().endsWith(".png")) name += ".png"
        return name
    }

    private fun saveViaMediaStore(context: Context, bytes: ByteArray, name: String): Boolean {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            put(
                MediaStore.Images.Media.RELATIVE_PATH,
                Environment.DIRECTORY_PICTURES + "/" + ALBUM
            )
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: return false
        var ok = false
        try {
            resolver.openOutputStream(uri)?.use { out ->
                out.write(bytes)
                out.flush()
                ok = true
            }
        } finally {
            if (ok) {
                val done = ContentValues().apply {
                    put(MediaStore.Images.Media.IS_PENDING, 0)
                }
                resolver.update(uri, done, null, null)
            } else {
                resolver.delete(uri, null, null)
            }
        }
        return ok
    }

    @Suppress("DEPRECATION")
    private fun saveLegacy(context: Context, bytes: ByteArray, name: String): Boolean {
        val pictures = Environment.getExternalStoragePublicDirectory(
            Environment.DIRECTORY_PICTURES
        )
        val dir = File(pictures, ALBUM)
        if (!dir.exists() && !dir.mkdirs()) return false
        val file = File(dir, name)
        FileOutputStream(file).use { it.write(bytes) }
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            put(MediaStore.Images.Media.DATA, file.absolutePath)
        }
        context.contentResolver.insert(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values
        )
        return true
    }
}
