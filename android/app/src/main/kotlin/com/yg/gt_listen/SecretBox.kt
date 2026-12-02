package com.yg.gt_listen

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * 登录态落盘加密。
 *
 * 为什么不是「Flutter 侧 AES + 把密钥塞进 APK」：那样的密钥和密文躺在同一个
 * 安装包里，任何人 unzip 出来就能解，属于看着安全的自我安慰。
 *
 * 这里把密钥生成在 AndroidKeyStore 里（TEE / StrongBox 支持时由硬件保管），
 * 私钥材料**不可导出**：Dart 侧只能把明文递进来拿密文、把密文递进来拿明文，
 * 拿不到密钥本身。代价是密钥与应用绑定 —— 卸载重装后旧密文解不开，所以
 * 解密失败必须当成「没有登录态」，让用户重登一次，而不是崩。
 *
 * 算法：AES-256/GCM/NoPadding，每条随机 IV，输出 = [ivLen(1B)][iv][cipher+tag]，
 * 整体 Base64(NO_WRAP)。GCM 自带完整性校验：密文被人改过一个字节就解不开，
 * 不会解出一段垃圾 JSON。
 */
object SecretBox {
    private const val KEY_ALIAS = "gt_listen.acct.v1"
    private const val TRANSFORM = "AES/GCM/NoPadding"
    private const val TAG_BITS = 128

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = ks.getEntry(KEY_ALIAS, null)
        if (existing is KeyStore.SecretKeyEntry) return existing.secretKey
        val gen = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            "AndroidKeyStore",
        )
        gen.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setRandomizedEncryptionRequired(true)
                .build()
        )
        return gen.generateKey()
    }

    fun encrypt(plain: String): String {
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val iv = cipher.iv
        val body = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        val out = ByteArray(1 + iv.size + body.size)
        out[0] = iv.size.toByte()
        System.arraycopy(iv, 0, out, 1, iv.size)
        System.arraycopy(body, 0, out, 1 + iv.size, body.size)
        return Base64.encodeToString(out, Base64.NO_WRAP)
    }

    fun decrypt(blob: String): String {
        val all = Base64.decode(blob, Base64.NO_WRAP)
        require(all.size > 2) { "密文太短" }
        val ivLen = all[0].toInt()
        require(ivLen in 12..16 && all.size > 1 + ivLen) { "IV 长度不对" }
        val iv = all.copyOfRange(1, 1 + ivLen)
        val body = all.copyOfRange(1 + ivLen, all.size)
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, iv))
        return String(cipher.doFinal(body), Charsets.UTF_8)
    }
}
