package com.zhuolin.yunkai.store

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

interface SecretCipher {
    fun encrypt(plain: String): String
    fun decryptOrNull(stored: String): String?
    fun isEncrypted(stored: String): Boolean = stored.startsWith(ENC_PREFIX)

    companion object {
        const val ENC_PREFIX = "enc:v1:"
    }
}

/**
 * 256-bit AES-GCM 加解密：加密时不手传 IV（兼容 AndroidKeyStore randomizedEncryptionRequired=true），
 * 直接读取 cipher.iv 随密文拼接成 enc:v1:<iv_b64>:<ct_b64>。
 */
class JvmAesGcmSecretCipher(private val keyProvider: () -> SecretKey) : SecretCipher {
    override fun encrypt(plain: String): String {
        if (plain.isEmpty()) return ""
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, keyProvider())
        val iv = cipher.iv
        val ct = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        val enc = Base64.getEncoder()
        return "${SecretCipher.ENC_PREFIX}${enc.encodeToString(iv)}:${enc.encodeToString(ct)}"
    }

    override fun decryptOrNull(stored: String): String? {
        if (stored.isEmpty()) return ""
        if (!isEncrypted(stored)) return null
        val payload = stored.removePrefix(SecretCipher.ENC_PREFIX)
        val sep = payload.indexOf(':')
        if (sep <= 0 || sep >= payload.lastIndex) return null
        return try {
            val dec = Base64.getDecoder()
            val iv = dec.decode(payload.substring(0, sep))
            val ct = dec.decode(payload.substring(sep + 1))
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, keyProvider(), GCMParameterSpec(GCM_TAG_BITS, iv))
            String(cipher.doFinal(ct), Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }

    private companion object {
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val GCM_TAG_BITS = 128
    }
}

object AndroidKeyStoreSecrets {
    private const val PROVIDER = "AndroidKeyStore"
    private const val ALIAS = "yunkai_cfg_aes_v1"

    val cipher: SecretCipher = JvmAesGcmSecretCipher(::getOrCreateKey)

    @Synchronized
    private fun getOrCreateKey(): SecretKey {
        val ks = KeyStore.getInstance(PROVIDER).apply { load(null) }
        val existing = ks.getKey(ALIAS, null) as? SecretKey
        if (existing != null) return existing
        val kg = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER)
        val spec = KeyGenParameterSpec.Builder(
            ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        kg.init(spec)
        return kg.generateKey()
    }
}

/** 分流解析已落盘密钥：返回 (明文, 是否为需迁移的旧版明文)。 */
internal fun decodeStoredSecret(raw: String?, cipher: SecretCipher): Pair<String, Boolean> {
    if (raw.isNullOrEmpty()) return "" to false
    if (cipher.isEncrypted(raw)) return (cipher.decryptOrNull(raw) ?: "") to false
    return raw to true
}
