package com.zhuolin.yunkai.store

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

class SecretCipherTest {
    private fun aesKey(): SecretKey {
        val kg = KeyGenerator.getInstance("AES")
        kg.init(256)
        return kg.generateKey()
    }

    @Test
    fun encryptDecryptRoundtripAndRandomIv() {
        val key = aesKey()
        val cipher = JvmAesGcmSecretCipher { key }
        val plain = "sk-test-secret-123456"
        val c1 = cipher.encrypt(plain)
        val c2 = cipher.encrypt(plain)
        assertTrue(cipher.isEncrypted(c1))
        assertNotEquals(c1, c2)
        assertEquals(plain, cipher.decryptOrNull(c1))
        assertEquals(plain, cipher.decryptOrNull(c2))
    }

    @Test
    fun emptyAndInvalidAndWrongKeyHandling() {
        val key1 = aesKey()
        val key2 = aesKey()
        val c1 = JvmAesGcmSecretCipher { key1 }
        val c2 = JvmAesGcmSecretCipher { key2 }
        assertEquals("", c1.encrypt(""))
        assertEquals("", c1.decryptOrNull(""))
        assertNull(c1.decryptOrNull("plain-api-key"))
        val enc = c1.encrypt("sk-123")
        assertNull(c2.decryptOrNull(enc))
        assertNull(c1.decryptOrNull(enc.dropLast(2) + "AA"))
    }

    @Test
    fun decodeStoredSecretMigratesLegacyPlaintextOnly() {
        val key = aesKey()
        val cipher = JvmAesGcmSecretCipher { key }
        assertEquals("" to false, decodeStoredSecret(null, cipher))
        assertEquals("" to false, decodeStoredSecret("", cipher))

        val (plain, needMigrate) = decodeStoredSecret("sk-legacy-plain", cipher)
        assertEquals("sk-legacy-plain", plain)
        assertTrue(needMigrate)

        val enc = cipher.encrypt("sk-encrypted")
        val (dec, needMigrateEnc) = decodeStoredSecret(enc, cipher)
        assertEquals("sk-encrypted", dec)
        assertFalse(needMigrateEnc)
    }
}
