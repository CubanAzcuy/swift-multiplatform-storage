package dev.swiftmultiplatform.storage

// What SwiftMultiplatformStorage needs from Android. Swift's half is StorageJNI.android.swift.

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import java.security.KeyStore
import java.security.ProviderException
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

object Vault {
    @JvmStatic external fun start(data: String, cache: String, noBackup: String, database: String)

    private const val GCM = "AES/GCM/NoPadding"
    private fun store() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private fun key(alias: String) = store().getKey(alias, null) as SecretKey?

    private fun generate(alias: String): SecretKey {
        fun make(strongBox: Boolean) = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).setIsStrongBoxBacked(strongBox).build())
            generateKey()
        }
        // StrongBoxUnavailableException is a ProviderException; some phones throw the plain one. Then the TEE holds it.
        return try { make(true) } catch (_: ProviderException) { make(false) }
    }

    /** IV, then ciphertext and tag. The name is authenticated with the value. */
    @JvmStatic fun seal(alias: String, name: String, plain: ByteArray): ByteArray {
        fun run(key: SecretKey) = Cipher.getInstance(GCM).run {
            init(Cipher.ENCRYPT_MODE, key)
            updateAAD(name.toByteArray())
            iv + doFinal(plain)
        }
        return try { run(key(alias) ?: generate(alias)) } catch (_: KeyPermanentlyInvalidatedException) { reset(alias); run(generate(alias)) }
    }

    /** First byte: 0 the value follows, 1 the key is gone, 2 this value is damaged. Other failures throw and lose nothing. */
    @JvmStatic fun open(alias: String, name: String, sealed: ByteArray): ByteArray {
        val key = key(alias) ?: return byteArrayOf(1)
        return try {
            Cipher.getInstance(GCM).run {
                init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, sealed, 0, 12))
                updateAAD(name.toByteArray())
                byteArrayOf(0) + doFinal(sealed, 12, sealed.size - 12)
            }
        } catch (_: KeyPermanentlyInvalidatedException) {
            byteArrayOf(1)
        } catch (_: AEADBadTagException) {
            byteArrayOf(2)
        } catch (_: IllegalArgumentException) {
            byteArrayOf(2)
        }
    }

    @JvmStatic fun reset(alias: String) = store().deleteEntry(alias)

    /** AES-256-GCM with a key that Swift holds. Null when the tag doesn't match. */
    @JvmStatic fun gcm(encrypt: Boolean, key: ByteArray, nonce: ByteArray, aad: ByteArray, input: ByteArray): ByteArray? = try {
        Cipher.getInstance(GCM).run {
            init(if (encrypt) Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
            updateAAD(aad)
            doFinal(input)
        }
    } catch (_: AEADBadTagException) {
        null
    }

    @JvmStatic fun hmac(key: ByteArray, data: ByteArray): ByteArray = Mac.getInstance("HmacSHA256").run { init(SecretKeySpec(key, "HmacSHA256")); doFinal(data) }
}
