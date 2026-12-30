package pl.homelabs.multiparcels

import java.security.SecureRandom
import java.text.Normalizer
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/** MPB1 is a JSON string, never a configuration object. See BackupCipher.swift. */
internal class BackupCipher private constructor(private val header: ByteArray, private val key: SecretKeySpec) {
    enum class Mode(val id: Byte) { PASSWORD(1), RECOVERY(2) }

    fun localKey(): String = Base64.getEncoder().encodeToString(header + key.encoded)

    fun seal(payload: ByteArray): String {
        require(payload.size in 1..4_000_000)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key)
        check(cipher.iv.size == 12)
        cipher.updateAAD(PREFIX.encodeToByteArray() + header)
        val bytes = header + cipher.iv + cipher.doFinal(payload)
        return "\"" + PREFIX + Base64.getEncoder().encodeToString(bytes) + "\""
    }

    companion object {
        const val MAX_BYTES = 6_000_000
        private const val PREFIX = "MPB1."
        private val random = SecureRandom()

        fun recoveryKey(): String = ByteArray(32).apply(random::nextBytes).joinToString("") { "%02X".format(it) }

        fun validPassword(input: String): Boolean {
            val text = Normalizer.normalize(input, Normalizer.Form.NFC)
            return text.trim().codePoints().count() >= 15 && text.encodeToByteArray().size <= 512 &&
                text.codePoints().distinct().count() >= 5
        }

        fun create(mode: Mode, input: String, salt: ByteArray = ByteArray(16).apply(random::nextBytes)): BackupCipher {
            require(salt.size == 16 && input.encodeToByteArray().size <= 1024)
            val text = when (mode) {
                Mode.PASSWORD -> Normalizer.normalize(input, Normalizer.Form.NFC).also { require(validPassword(it)) }
                Mode.RECOVERY -> input.filterNot { it.isWhitespace() || it == '-' }.uppercase()
                    .also { require(it.matches(Regex("[0-9A-F]{64}"))) }
            }
            val spec = PBEKeySpec(text.toCharArray(), salt, 600_000, 256)
            try {
                val raw = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded
                return try {
                    BackupCipher(byteArrayOf(mode.id) + salt, SecretKeySpec(raw, "AES"))
                } finally { raw.fill(0) }
            } finally { spec.clearPassword() }
        }

        fun fromLocalKey(value: String): BackupCipher {
            val raw = Base64.getDecoder().decode(value)
            try {
                require(raw.size == 49 && Mode.entries.any { it.id == raw[0] })
                return BackupCipher(raw.copyOf(17), SecretKeySpec(raw, 17, 32, "AES"))
            } finally { raw.fill(0) }
        }

        private fun unpack(file: String): ByteArray {
            require(file.length <= MAX_BYTES && file.startsWith("\"" + PREFIX) && file.endsWith('"'))
            return Base64.getDecoder().decode(file.substring(1 + PREFIX.length, file.lastIndex))
                .also { require(it.size in 46..4_000_045) }
        }

        fun mode(file: String): Mode = unpack(file).let { bytes -> Mode.entries.first { it.id == bytes[0] } }

        fun open(file: String, input: String): ByteArray {
            val bytes = unpack(file)
            val mode = Mode.entries.first { it.id == bytes[0] }
            val decoder = create(mode, input, bytes.copyOfRange(1, 17))
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, decoder.key, GCMParameterSpec(128, bytes, 17, 12))
            cipher.updateAAD(PREFIX.encodeToByteArray() + decoder.header)
            return cipher.doFinal(bytes, 29, bytes.size - 29)
        }
    }
}
