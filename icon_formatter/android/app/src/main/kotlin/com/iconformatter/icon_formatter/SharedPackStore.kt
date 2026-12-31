package com.iconformatter.icon_formatter

import android.content.Context
import android.net.Uri
import androidx.documentfile.provider.DocumentFile
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.Signature
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * Manages the user-selected SAF shared folder (`N-Studio Sync`) so the Base
 * (`com.n_studio`) and Beta (`com.n_studio.test`) apps can:
 * 1) sign `com.nstudio.pack.device` with the same local `.p12` key (allowing
 *    in-place updates without `SIGNATURE_MISMATCH` and without hardcoding keys
 *    in the public repository), and
 * 2) read/write the editable `nstudio_shared_pack.npack.zip` archive.
 */
object SharedPackStore {
    private const val PREFS = "device_pack"
    private const val KEY_TREE_URI = "shared_tree_uri"
    private const val KEY_FILE_NAME = "nstudio_pack_key.p12"
    private const val PACK_FILE_NAME = "nstudio_shared_pack.npack.zip"
    private const val KEY_ALIAS = "pack"
    // Local file protection passphrase (stored only in the user's SAF folder).
    private val STORE_PASS = "nstudio-pack-sync".toCharArray()

    fun getTreeUri(context: Context): Uri? {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_TREE_URI, null) ?: return null
        val uri = runCatching { Uri.parse(raw) }.getOrNull() ?: return null
        val persisted = context.contentResolver.persistedUriPermissions.any {
            it.uri == uri && it.isReadPermission && it.isWritePermission
        }
        if (!persisted) return null
        val doc = DocumentFile.fromTreeUri(context, uri) ?: return null
        return if (doc.exists() && doc.canWrite()) uri else null
    }

    fun saveTreeUri(context: Context, uri: Uri) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_TREE_URI, uri.toString())
            .apply()
    }

    fun clearTreeUri(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_TREE_URI)
            .apply()
    }

    fun info(context: Context): Map<String, Any?>? {
        val uri = getTreeUri(context) ?: return null
        val dir = DocumentFile.fromTreeUri(context, uri) ?: return null
        val keyDoc = dir.findFile(KEY_FILE_NAME)
        val packDoc = dir.findFile(PACK_FILE_NAME)
        return mapOf(
            "uri" to uri.toString(),
            "name" to (dir.name ?: uri.lastPathSegment ?: "N-Studio Sync"),
            "hasKey" to (keyDoc != null && keyDoc.isFile),
            "hasPack" to (packDoc != null && packDoc.isFile && packDoc.length() > 0),
            "packModifiedMs" to (packDoc?.lastModified() ?: 0L),
        )
    }

    fun writePack(context: Context, sourcePath: String): Boolean {
        val uri = getTreeUri(context) ?: return false
        val dir = DocumentFile.fromTreeUri(context, uri) ?: return false
        val src = File(sourcePath)
        if (!src.isFile) return false
        val existing = dir.findFile(PACK_FILE_NAME)
        val target = existing ?: dir.createFile("application/zip", PACK_FILE_NAME) ?: return false
        context.contentResolver.openOutputStream(target.uri, "wt")?.use { out ->
            src.inputStream().use { inp -> inp.copyTo(out) }
        } ?: return false
        return true
    }

    fun readPackToTemp(context: Context): String? {
        val uri = getTreeUri(context) ?: return null
        val dir = DocumentFile.fromTreeUri(context, uri) ?: return null
        val packDoc = dir.findFile(PACK_FILE_NAME) ?: return null
        val outFile = File(context.cacheDir, "shared_pack_import.npack.zip")
        context.contentResolver.openInputStream(packDoc.uri)?.use { inp ->
            outFile.outputStream().use { out -> inp.copyTo(out) }
        } ?: return null
        return if (outFile.length() > 0) outFile.absolutePath else null
    }

    /**
     * Loads `nstudio_pack_key.p12` from the shared SAF folder, or creates it on
     * first use so both Base and Beta sign `com.nstudio.pack.device` identically.
     */
    fun getOrCreateSigningKey(context: Context, treeUri: Uri): Pair<PrivateKey, X509Certificate> {
        val dir = DocumentFile.fromTreeUri(context, treeUri)
            ?: error("Shared folder unavailable")
        val existing = dir.findFile(KEY_FILE_NAME)
        if (existing != null && existing.isFile && existing.length() > 0) {
            runCatching {
                context.contentResolver.openInputStream(existing.uri)?.use { inp ->
                    val ks = KeyStore.getInstance("PKCS12")
                    ks.load(inp, STORE_PASS)
                    val entry = ks.getEntry(
                        KEY_ALIAS,
                        KeyStore.PasswordProtection(STORE_PASS),
                    ) as? KeyStore.PrivateKeyEntry
                    if (entry != null) {
                        return entry.privateKey to (entry.certificate as X509Certificate)
                    }
                }
            }
        }

        val gen = KeyPairGenerator.getInstance("RSA")
        gen.initialize(2048, SecureRandom())
        val pair = gen.generateKeyPair()
        val cert = buildSelfSignedX509(pair.private, pair.public.encoded, "N-Studio Pack")

        val ks = KeyStore.getInstance("PKCS12")
        ks.load(null, STORE_PASS)
        ks.setKeyEntry(KEY_ALIAS, pair.private, STORE_PASS, arrayOf(cert))
        val bytes = ByteArrayOutputStream()
        ks.store(bytes, STORE_PASS)

        val target = existing ?: dir.createFile("application/x-pkcs12", KEY_FILE_NAME)
            ?: error("Cannot create shared signing key in selected folder")
        context.contentResolver.openOutputStream(target.uri, "wt")?.use { out ->
            out.write(bytes.toByteArray())
        } ?: error("Cannot write shared signing key")

        return pair.private to cert
    }

    // --------------------------------------------------- Minimal DER X.509 v3

    private fun buildSelfSignedX509(
        privateKey: PrivateKey,
        subjectPublicKeyInfoDer: ByteArray,
        commonName: String,
    ): X509Certificate {
        // sha256WithRSAEncryption: OID 1.2.840.113549.1.1.11 + NULL
        val sigAlgId = derSeq(
            derOid(byteArrayOf(0x2a, 0x86.toByte(), 0x48, 0x86.toByte(), 0xf7.toByte(), 0x0d, 0x01, 0x01, 0x0b)),
            byteArrayOf(0x05, 0x00),
        )
        // CN = <commonName>
        val cnAttr = derSeq(
            derOid(byteArrayOf(0x55, 0x04, 0x03)),
            derTag(0x0c, commonName.toByteArray(Charsets.UTF_8)),
        )
        val name = derSeq(derTag(0x31, cnAttr))

        val now = System.currentTimeMillis()
        val fmt = SimpleDateFormat("yyMMddHHmmss'Z'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }
        val notBefore = derTag(0x17, fmt.format(Date(now - 60_000L)).toByteArray(Charsets.US_ASCII))
        // 20 years (< 2050 so UTCTime stays valid per RFC 5280)
        val notAfter = derTag(0x17, fmt.format(Date(now + 20L * 365 * 24 * 3600 * 1000)).toByteArray(Charsets.US_ASCII))
        val validity = derSeq(notBefore, notAfter)

        val serialBytes = ByteArray(8).also { SecureRandom().nextBytes(it) }
        val serial = BigInteger(1, serialBytes).toByteArray()

        val tbs = derSeq(
            derTag(0xa0.toInt(), derInt(byteArrayOf(0x02))), // version v3 (2)
            derInt(serial),
            sigAlgId,
            name,
            validity,
            name,
            subjectPublicKeyInfoDer,
        )

        val sig = Signature.getInstance("SHA256withRSA").apply {
            initSign(privateKey)
            update(tbs)
        }.sign()

        val bitString = ByteArrayOutputStream().apply {
            write(0x00) // unused bits
            write(sig)
        }.toByteArray()

        val certDer = derSeq(tbs, sigAlgId, derTag(0x03, bitString))
        return CertificateFactory.getInstance("X.509")
            .generateCertificate(ByteArrayInputStream(certDer)) as X509Certificate
    }

    private fun derSeq(vararg items: ByteArray): ByteArray {
        val body = ByteArrayOutputStream()
        for (item in items) body.write(item)
        return derTag(0x30, body.toByteArray())
    }

    private fun derOid(encoded: ByteArray): ByteArray = derTag(0x06, encoded)

    private fun derInt(raw: ByteArray): ByteArray {
        val trimmed = if (raw.isEmpty()) byteArrayOf(0) else raw
        val needsPad = (trimmed[0].toInt() and 0x80) != 0
        val body = if (needsPad) byteArrayOf(0x00) + trimmed else trimmed
        return derTag(0x02, body)
    }

    private fun derTag(tag: Int, content: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(tag)
        val len = content.size
        when {
            len < 0x80 -> out.write(len)
            len <= 0xFF -> {
                out.write(0x81)
                out.write(len)
            }
            len <= 0xFFFF -> {
                out.write(0x82)
                out.write((len shr 8) and 0xFF)
                out.write(len and 0xFF)
            }
            else -> {
                out.write(0x83)
                out.write((len shr 16) and 0xFF)
                out.write((len shr 8) and 0xFF)
                out.write(len and 0xFF)
            }
        }
        out.write(content)
        return out.toByteArray()
    }
}
