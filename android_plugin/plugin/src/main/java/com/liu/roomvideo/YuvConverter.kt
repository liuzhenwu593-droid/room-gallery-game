package com.liu.roomvideo

import android.media.Image
import java.nio.ByteBuffer
import kotlin.math.min

/**
 * YUV_420_888 -> RGBA8 转换（BT.601 limited range，整数查表）。
 *
 * 性能思路（854x480 ≈ 41 万像素/帧）：
 *  - 预计算 Y 表和 U/V 贡献表，每像素只做几次查表+加法，无浮点、无除法；
 *  - 色度最近邻上采样，水平方向 2 像素共享一次色度计算；
 *  - 先把三个平面整块拷到可复用 ByteArray（避开 ByteBuffer 绝对 get 的
 *    边界检查与直接内存访问开销），再在数组上跑循环；
 *  - 处理 rowStride / pixelStride（NV12/NV21 半平面 pixelStride=2 很常见）。
 * 实测预期：中端 ARM 上约 3~8ms/帧（未真机验证，见 README 已知限制）。
 * 若将来不够快，升级路径：libyuv JNI 或 GL shader 转色（需与 Godot 的
 * GL 上下文协调，复杂度高，本版不做）。RenderScript 已被 Android 弃用，不用。
 *
 * 只在转换线程调用（单线程），scratch 数组可安全复用。
 */
class YuvConverter {

    private var yScratch = ByteArray(0)
    private var uScratch = ByteArray(0)
    private var vScratch = ByteArray(0)

    /**
     * @param image ImageReader 给出的 YUV_420_888 帧，尺寸 srcW x srcH
     * @param rotation MediaFormat.KEY_ROTATION（0/90/180/270，顺时针）
     * @param out 目标 RGBA8 数组，长度必须 >= outW*outH*4；
     *            outW/outH 是旋转后的显示尺寸（90/270 时与 src 互换）
     */
    fun convert(image: Image, rotation: Int, out: ByteArray, outW: Int, outH: Int) {
        val planes = image.planes
        if (planes.size < 3) return
        val srcW = image.width
        val srcH = image.height

        val yPlane = planes[0]
        val uPlane = planes[1]
        val vPlane = planes[2]
        val yData = copyPlane(yPlane.buffer, yScratch).also { yScratch = it }
        val uData = copyPlane(uPlane.buffer, uScratch).also { uScratch = it }
        val vData = copyPlane(vPlane.buffer, vScratch).also { vScratch = it }

        val yRow = yPlane.rowStride
        val uRow = uPlane.rowStride
        val vRow = vPlane.rowStride
        val uPix = uPlane.pixelStride
        val vPix = vPlane.pixelStride

        if (rotation == 0) {
            convertNoRotation(
                yData, uData, vData, yRow, uRow, vRow, uPix, vPix,
                srcW, srcH, out
            )
        } else {
            convertRotated(
                yData, uData, vData, yRow, uRow, vRow, uPix, vPix,
                srcW, srcH, rotation, out, outW, outH
            )
        }
    }

    private fun copyPlane(buffer: ByteBuffer, reuse: ByteArray): ByteArray {
        val dup = buffer.duplicate()
        val size = dup.remaining()
        val target = if (reuse.size >= size) reuse else ByteArray(size)
        dup.get(target, 0, size)
        return target
    }

    private fun convertNoRotation(
        yData: ByteArray, uData: ByteArray, vData: ByteArray,
        yRow: Int, uRow: Int, vRow: Int, uPix: Int, vPix: Int,
        w: Int, h: Int, out: ByteArray
    ) {
        var outIdx = 0
        for (row in 0 until h) {
            val yBase = row * yRow
            val uvRowIdx = row shr 1
            val uBase = uvRowIdx * uRow
            val vBase = uvRowIdx * vRow
            var col = 0
            while (col < w) {
                val uvCol = (col shr 1)
                val u = uData[uBase + uvCol * uPix].toInt() and 0xFF
                val v = vData[vBase + uvCol * vPix].toInt() and 0xFF
                val rAdd = RV[v]
                val gAdd = GU[u] + GV[v]
                val bAdd = BU[u]
                // 水平 2 像素共享色度（最后一列为奇数宽时只写 1 个）
                val pair = min(2, w - col)
                for (i in 0 until pair) {
                    val y = Y_TABLE[yData[yBase + col + i].toInt() and 0xFF]
                    out[outIdx] = clamp(y + rAdd)
                    out[outIdx + 1] = clamp(y + gAdd)
                    out[outIdx + 2] = clamp(y + bAdd)
                    out[outIdx + 3] = 0xFF.toByte()
                    outIdx += 4
                }
                col += 2
            }
        }
    }

    private fun convertRotated(
        yData: ByteArray, uData: ByteArray, vData: ByteArray,
        yRow: Int, uRow: Int, vRow: Int, uPix: Int, vPix: Int,
        srcW: Int, srcH: Int, rotation: Int,
        out: ByteArray, outW: Int, outH: Int
    ) {
        var outIdx = 0
        for (dy in 0 until outH) {
            for (dx in 0 until outW) {
                val sx: Int
                val sy: Int
                when (rotation) {
                    90 -> { sx = dy; sy = srcH - 1 - dx }
                    180 -> { sx = srcW - 1 - dx; sy = srcH - 1 - dy }
                    270 -> { sx = srcW - 1 - dy; sy = dx }
                    else -> { sx = dx; sy = dy }
                }
                val y = Y_TABLE[yData[sy * yRow + sx].toInt() and 0xFF]
                val uvRowIdx = sy shr 1
                val uvCol = sx shr 1
                val u = uData[uvRowIdx * uRow + uvCol * uPix].toInt() and 0xFF
                val v = vData[uvRowIdx * vRow + uvCol * vPix].toInt() and 0xFF
                out[outIdx] = clamp(y + RV[v])
                out[outIdx + 1] = clamp(y + GU[u] + GV[v])
                out[outIdx + 2] = clamp(y + BU[u])
                out[outIdx + 3] = 0xFF.toByte()
                outIdx += 4
            }
        }
    }

    private fun clamp(value: Int): Byte {
        // value 理论范围约 -223..481，钳制表覆盖 -256..511
        val idx = value + 256
        return when {
            idx < 0 -> 0
            idx >= CLAMP_TABLE.size -> 0xFF.toByte()
            else -> CLAMP_TABLE[idx]
        }
    }

    companion object {
        // BT.601 limited: r=1.164(y-16)+1.596(v-128)
        //                 g=1.164(y-16)-0.813(v-128)-0.391(u-128)
        //                 b=1.164(y-16)+2.018(u-128)
        // 定点 x256: 298 / 409 / -208 / -100 / 517
        private val Y_TABLE = IntArray(256) { (298 * (it - 16)) shr 8 }
        private val RV = IntArray(256) { (409 * (it - 128)) shr 8 }
        private val GU = IntArray(256) { (-100 * (it - 128)) shr 8 }
        private val GV = IntArray(256) { (-208 * (it - 128)) shr 8 }
        private val BU = IntArray(256) { (517 * (it - 128)) shr 8 }
        private val CLAMP_TABLE = ByteArray(768) { i ->
            (i - 256).coerceIn(0, 255).toByte()
        }
    }
}
