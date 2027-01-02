package com.zhuolin.yunkai

import com.zhuolin.yunkai.store.SecretCipher
import com.zhuolin.yunkai.store.decodeStoredSecret
import com.zhuolin.yunkai.ui.settings.filterBlacklistCandidatePackages
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RealDeviceRegressionTest {

    @Test
    fun filterBlacklistCandidatePackages_excludesSelfAndNonLaunchable() {
        val self = "com.zhuolin.yunkai"
        val launchables = setOf(self, "com.android.chrome", "com.miui.calculator")
        val nonSystem = listOf(self, "com.android.chrome", "com.example.background_service")

        val onlySelf = filterBlacklistCandidatePackages(self, setOf(self), listOf(self))
        assertTrue(onlySelf.isEmpty())

        val mixed = filterBlacklistCandidatePackages(self, launchables, nonSystem)
        assertEquals(setOf("com.android.chrome"), mixed)
    }

    @Test
    fun decodeStoredSecret_flagsLegacyPlaintextAndSkipsMigratedCiphertext() {
        val fakeCipher = object : SecretCipher {
            override fun encrypt(plain: String): String = "enc:v1:REV:${plain.reversed()}"
            override fun decryptOrNull(stored: String): String? =
                if (isEncrypted(stored)) stored.removePrefix("enc:v1:REV:").reversed() else null
        }

        val (legacyPlain, legacyNeedsMigration) = decodeStoredSecret("sk-test-legacy", fakeCipher)
        assertEquals("sk-test-legacy", legacyPlain)
        assertTrue(legacyNeedsMigration)

        val migrated = fakeCipher.encrypt(legacyPlain)
        val (decodedAfter, needsMigrationAfter) = decodeStoredSecret(migrated, fakeCipher)
        assertEquals("sk-test-legacy", decodedAfter)
        assertFalse(needsMigrationAfter)

        val (emptyVal, emptyNeedsMigration) = decodeStoredSecret("", fakeCipher)
        assertEquals("", emptyVal)
        assertFalse(emptyNeedsMigration)
    }
}
