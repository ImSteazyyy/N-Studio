package com.iconformatter.icon_formatter

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * The user's own Gemini API key, encrypted with an AES-GCM key that lives in the
 * Android Keystore (it cannot be exported). The ciphertext is written to the
 * no-backup folder, so it is in neither the Android backup nor a device transfer;
 * a copy restored elsewhere could not be decrypted anyway.
 *
 * File layout: one byte with the IV length, the IV, then the ciphertext.
 * Errors never include the key: the callers only get null, false or a generic failure.
 */
object GeminiKeyStore {
    private const val KEY_ALIAS = "iconformatter_gemini_key"
    private const val FILE_NAME = "gemini_key.bin"
    private const val GCM_TAG_BITS = 128
    private const val MAX_KEY_CHARS = 256
    private const val MIN_FILE_BYTES = 1 + 12 + 16

    private fun file(ctx: Context): File = File(ctx.noBackupFilesDir, FILE_NAME)

    private fun secretKey(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return gen.generateKey()
    }

    /** True when a key is stored (it is not decrypted here). */
    fun hasKey(ctx: Context): Boolean {
        val f = file(ctx)
        return f.isFile && f.length() >= MIN_FILE_BYTES
    }

    /** Encrypts and stores [key]; false when it is empty, too long or the write fails. */
    fun save(ctx: Context, key: String): Boolean {
        val text = key.trim()
        if (text.isEmpty() || text.length > MAX_KEY_CHARS) return false
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val iv = cipher.iv
        val data = cipher.doFinal(text.toByteArray(Charsets.UTF_8))
        val tmp = File(ctx.noBackupFilesDir, "$FILE_NAME.tmp")
        tmp.writeBytes(byteArrayOf(iv.size.toByte()) + iv + data)
        val target = file(ctx)
        if (target.exists()) target.delete()
        if (!tmp.renameTo(target)) {
            tmp.delete()
            return false
        }
        return true
    }

    /** The decrypted key, or null when none is stored or the Keystore can no longer open it. */
    fun load(ctx: Context): String? {
        val f = file(ctx)
        if (!f.isFile || f.length() < MIN_FILE_BYTES) return null
        return try {
            val bytes = f.readBytes()
            val ivLen = bytes[0].toInt()
            if (ivLen <= 0 || 1 + ivLen >= bytes.size) return null
            val iv = bytes.copyOfRange(1, 1 + ivLen)
            val data = bytes.copyOfRange(1 + ivLen, bytes.size)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(GCM_TAG_BITS, iv))
            String(cipher.doFinal(data), Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }

    /** Deletes the stored key. The Keystore key is kept (it holds no secret of the user). */
    fun remove(ctx: Context) {
        val f = file(ctx)
        if (f.exists()) f.delete()
        File(ctx.noBackupFilesDir, "$FILE_NAME.tmp").delete()
    }
}
