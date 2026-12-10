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
 * 为什么不是「Flutter 侧 AES + 把密钥塞进 APK」：那样的密钥和密文躺在同一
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

    // 缓存已加载的 SecretKey：避免每次加解密都走 KeyStore.load + getEntry Binder IPC。
    // 冷启动并发调用全部走 @Synchronized，读端用 @Volatile 保证可见性。
    @Volatile
    private var cachedKey: SecretKey? = null

    /** 内部 key 查找：命中缓存直接返回，未命中才访问 AndroidKeyStore，全程加锁。 */
    @Synchronized
    private fun key(): SecretKey {
        cachedKey?.let { return it }
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = ks.getEntry(KEY_ALIAS, null)
        val loaded = if (existing is KeyStore.SecretKeyEntry) {
            existing.secretKey
        } else {
            generateKey()
        }
        cachedKey = loaded
        return loaded
    }

    private fun generateKey(): SecretKey {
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

    /**
     * 加密失败专用：清缓存、删掉失效/被永久作废的条目（删不掉也忽略），重建一次。
     * 仅在 encrypt 路径调用；decrypt 绝不删 key，否则已有密文会全部作废。
     */
    @Synchronized
    private fun resetAndRegenerateKey(): SecretKey {
        cachedKey = null
        try {
            KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(KEY_ALIAS)
        } catch (_: Exception) {
            // 条目不存在或系统拒绝删除都可忽略，generateKey 会重建。
        }
        return generateKey().also { cachedKey = it }
    }

    private fun encryptWith(plain: String, key: SecretKey): String {
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val iv = cipher.iv
        val body = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        val out = ByteArray(1 + iv.size + body.size)
        out[0] = iv.size.toByte()
        System.arraycopy(iv, 0, out, 1, iv.size)
        System.arraycopy(body, 0, out, 1 + iv.size, body.size)
        return Base64.encodeToString(out, Base64.NO_WRAP)
    }

    /**
     * Cipher init/doFinal 抛异常（KeyPermanentlyInvalidatedException、
     * UnrecoverableKeyException、InvalidKeyException 或缓存句柄失效）时，
     * 清缓存 + 删坏条目 + 重建 key 一次，再重试一次。
     */
    @Synchronized
    fun encrypt(plain: String): String {
        return try {
            encryptWith(plain, key())
        } catch (e: Exception) {
            encryptWith(plain, resetAndRegenerateKey())
        }
    }

    private fun decryptWith(iv: ByteArray, body: ByteArray, key: SecretKey): String {
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_BITS, iv))
        return String(cipher.doFinal(body), Charsets.UTF_8)
    }

    @Synchronized
    fun decrypt(blob: String): String {
        // 格式校验放在重试逻辑之外：坏密文直接抛，不做无谓的 KeyStore 往返。
        val all = Base64.decode(blob, Base64.NO_WRAP)
        require(all.size > 2) { "密文太短" }
        val ivLen = all[0].toInt()
        require(ivLen in 12..16 && all.size > 1 + ivLen) { "IV 长度不对" }
        val iv = all.copyOfRange(1, 1 + ivLen)
        val body = all.copyOfRange(1 + ivLen, all.size)
        return try {
            decryptWith(iv, body, key())
        } catch (e: Exception) {
            // 绝不删/重建 key；只清缓存，从 KeyStore 重新取一次句柄再重试一次。
            cachedKey = null
            decryptWith(iv, body, key())
        }
    }
}
