package com.xiangyue.daoyan.music

import java.security.MessageDigest

/**
 * 纯 Kotlin SM4（GB/T 32907-2016）实现，CBC + PKCS7Padding。
 * 用于 URS 协议 p1 / 响应 data 加解密，不引入任何第三方依赖，也不调用外部进程。
 */
object Sm4 {
    private val SBOX_HEX = "d690e9fecce13db716b614c228fb2c052b679a762abe04c3aa441326498606999c4250f491ef987a33540b43edcfac62e4b31ca9c908e89580df94fa758f3fa64707a7fcf37317ba83593c19e6854fa8686b81b27164da8bf8eb0f4b70569d351e240e5e6358d1a225227c3b01217887d40046579fd327524c3602e7a0c4c89eeabf8ad240c738b5a3f7f2cef96115a1e0ae5da49b341a55ad933230f58cb1e31df6e22e8266ca60c02923ab0d534e6fd5db3745defd8e2f03ff6a726d6c5b518d1baf92bbddbc7f11d95c411f105ad80ac13188a5cd7bbd2d74d012b8e5b4b08969974a0c96777e65b9f109c56ec68418f07dec3adc4d2079ee5f3ed7cb3948"

    private val SBOX = IntArray(256) { i ->
        val hi = SBOX_HEX[i * 2].digitToInt(16)
        val lo = SBOX_HEX[i * 2 + 1].digitToInt(16)
        (hi shl 4) or lo
    }

    private val FK = intArrayOf(0xa3b1bac6.toInt(), 0x56aa3350, 0x677d9197, 0xb27022dc.toInt())
    private val CK = IntArray(32) { i ->
        (((4 * i) * 7 and 0xFF) shl 24) or
            (((4 * i + 1) * 7 and 0xFF) shl 16) or
            (((4 * i + 2) * 7 and 0xFF) shl 8) or
            (((4 * i + 3) * 7 and 0xFF))
    }

    private fun rotl(x: Int, n: Int): Int = Integer.rotateLeft(x, n)

    private fun tau(a: Int): Int =
        (SBOX[(a ushr 24) and 0xFF] shl 24) or
            (SBOX[(a ushr 16) and 0xFF] shl 16) or
            (SBOX[(a ushr 8) and 0xFF] shl 8) or
            SBOX[a and 0xFF]

    private fun linear(b: Int): Int = b xor rotl(b, 2) xor rotl(b, 10) xor rotl(b, 18) xor rotl(b, 24)
    private fun linearKey(b: Int): Int = b xor rotl(b, 13) xor rotl(b, 23)

    private fun roundKeys(key16: ByteArray): IntArray {
        require(key16.size == 16) { "SM4 key must be 16 bytes" }
        val mk = IntArray(36)
        for (i in 0 until 4) {
            mk[i] = readIntBE(key16, i * 4) xor FK[i]
        }
        val rk = IntArray(32)
        for (i in 0 until 32) {
            val nk = mk[i] xor linearKey(tau(mk[i + 1] xor mk[i + 2] xor mk[i + 3] xor CK[i]))
            rk[i] = nk
            mk[i + 4] = nk
        }
        return rk
    }

    private fun cryptBlock(input: ByteArray, inOff: Int, out: ByteArray, outOff: Int, rk: IntArray, decrypt: Boolean) {
        val x = IntArray(36)
        for (i in 0 until 4) x[i] = readIntBE(input, inOff + i * 4)
        for (i in 0 until 32) {
            val k = if (!decrypt) rk[i] else rk[31 - i]
            x[i + 4] = x[i] xor linear(tau(x[i + 1] xor x[i + 2] xor x[i + 3] xor k))
        }
        for (i in 0 until 4) writeIntBE(x[35 - i], out, outOff + i * 4)
    }

    fun cbcEncryptPkcs7(plain: ByteArray, key16: ByteArray, iv16: ByteArray): ByteArray {
        require(iv16.size == 16)
        val padLen = 16 - (plain.size % 16)
        val padded = ByteArray(plain.size + padLen)
        System.arraycopy(plain, 0, padded, 0, plain.size)
        for (i in plain.size until padded.size) padded[i] = padLen.toByte()
        val out = ByteArray(padded.size)
        val rk = roundKeys(key16)
        var prev = iv16.copyOf()
        val cur = ByteArray(16)
        for (off in padded.indices step 16) {
            for (j in 0 until 16) cur[j] = (padded[off + j].toInt() xor prev[j].toInt()).toByte()
            cryptBlock(cur, 0, out, off, rk, false)
            System.arraycopy(out, off, prev, 0, 16)
        }
        return out
    }

    fun cbcDecryptPkcs7(cipherText: ByteArray, key16: ByteArray, iv16: ByteArray): ByteArray {
        require(iv16.size == 16 && cipherText.isNotEmpty() && cipherText.size % 16 == 0)
        val out = ByteArray(cipherText.size)
        val rk = roundKeys(key16)
        var prev = iv16.copyOf()
        val tmp = ByteArray(16)
        for (off in cipherText.indices step 16) {
            System.arraycopy(cipherText, off, tmp, 0, 16)
            cryptBlock(cipherText, off, out, off, rk, true)
            for (j in 0 until 16) out[off + j] = (out[off + j].toInt() xor prev[j].toInt()).toByte()
            prev = tmp.copyOf()
        }
        val pad = out.last().toInt() and 0xFF
        require(pad in 1..16 && pad <= out.size) { "bad SM4 pkcs7 pad $pad" }
        return out.copyOf(out.size - pad)
    }

    private fun readIntBE(b: ByteArray, off: Int): Int =
        ((b[off].toInt() and 0xFF) shl 24) or
            ((b[off + 1].toInt() and 0xFF) shl 16) or
            ((b[off + 2].toInt() and 0xFF) shl 8) or
            (b[off + 3].toInt() and 0xFF)

    private fun writeIntBE(v: Int, b: ByteArray, off: Int) {
        b[off] = (v ushr 24).toByte()
        b[off + 1] = (v ushr 16).toByte()
        b[off + 2] = (v ushr 8).toByte()
        b[off + 3] = v.toByte()
    }

    fun bytesToHex(b: ByteArray, upper: Boolean = false): String {
        val digits = if (upper) "0123456789ABCDEF" else "0123456789abcdef"
        val sb = StringBuilder(b.size * 2)
        for (x in b) {
            val v = x.toInt() and 0xFF
            sb.append(digits[v ushr 4]).append(digits[v and 0xF])
        }
        return sb.toString()
    }

    fun hexToBytes(h: String): ByteArray {
        val s = h.trim()
        val out = ByteArray(s.length / 2)
        for (i in out.indices) {
            out[i] = ((s[i * 2].digitToInt(16) shl 4) or s[i * 2 + 1].digitToInt(16)).toByte()
        }
        return out
    }

    fun md5Hex(bytes: ByteArray): String = bytesToHex(MessageDigest.getInstance("MD5").digest(bytes))
}
