package pl.homelabs.multiparcels

import java.security.MessageDigest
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
    enum class Mode(val id: Byte) { PASSWORD(1), RECOVERY(2), PASSKEY(3) }

    val mode get() = Mode.entries.first { it.id == header[0] }
    val prfSalt get() = salt(header)

    fun addingPasskey(id: ByteArray, prf: ByteArray): BackupCipher {
        require(mode == Mode.RECOVERY && id.size in 1..1023 && prf.size == 32)
        val info = byteArrayOf(Mode.PASSKEY.id) + header.copyOfRange(1, 17) +
            byteArrayOf((id.size shr 8).toByte(), id.size.toByte()) + id
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(prf, "AES"))
        check(cipher.iv.size == 12)
        cipher.updateAAD(PREFIX.encodeToByteArray() + info)
        return BackupCipher(info + cipher.iv + cipher.doFinal(key.encoded), key)
    }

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
                Mode.PASSKEY -> error("Use a recovery key before attaching a passkey")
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
                require(raw.size in 49..1134 && headerSize(raw) == raw.size - 32)
                return BackupCipher(raw.copyOf(raw.size - 32), SecretKeySpec(raw, raw.size - 32, 32, "AES"))
            } finally { raw.fill(0) }
        }

        private fun salt(header: ByteArray) = MessageDigest.getInstance("SHA-256")
            .digest("MultiParcels/v1/passkey/".encodeToByteArray() + header.copyOfRange(1, 17))

        private fun headerSize(bytes: ByteArray): Int {
            require(bytes.size >= 19 && Mode.entries.any { it.id == bytes[0] })
            if (bytes[0] != Mode.PASSKEY.id) return 17
            val length = (bytes[17].toInt() and 255) * 256 + (bytes[18].toInt() and 255)
            require(length in 1..1023 && bytes.size >= 79 + length)
            return 79 + length
        }

        fun passkeyRequest(file: String): Pair<ByteArray, ByteArray> {
            val bytes = unpack(file)
            require(bytes[0] == Mode.PASSKEY.id)
            return bytes.copyOfRange(19, headerSize(bytes) - 60) to salt(bytes)
        }

        fun open(file: String, prf: ByteArray): ByteArray {
            val bytes = unpack(file)
            require(bytes[0] == Mode.PASSKEY.id && prf.size == 32)
            val offset = headerSize(bytes) - 60
            val wrap = Cipher.getInstance("AES/GCM/NoPadding")
            wrap.init(Cipher.DECRYPT_MODE, SecretKeySpec(prf, "AES"), GCMParameterSpec(128, bytes, offset, 12))
            wrap.updateAAD(PREFIX.encodeToByteArray() + bytes.copyOf(offset))
            val raw = wrap.doFinal(bytes, offset + 12, 48)
            return try { decrypt(bytes, SecretKeySpec(raw, "AES")) } finally { raw.fill(0) }
        }

        private fun unpack(file: String): ByteArray {
            require(file.length <= MAX_BYTES && file.startsWith("\"" + PREFIX) && file.endsWith('"'))
            return Base64.getDecoder().decode(file.substring(1 + PREFIX.length, file.lastIndex))
                .also { require(it.size - headerSize(it) in 29..4_000_028) }
        }

        fun mode(file: String): Mode = unpack(file).let { bytes -> Mode.entries.first { it.id == bytes[0] } }

        fun open(file: String, input: String): ByteArray {
            val bytes = unpack(file)
            val mode = Mode.entries.first { it.id == bytes[0] }
            val decoder = create(if (mode == Mode.PASSKEY) Mode.RECOVERY else mode, input, bytes.copyOfRange(1, 17))
            return decrypt(bytes, decoder.key)
        }

        private fun decrypt(bytes: ByteArray, key: SecretKeySpec): ByteArray {
            val size = headerSize(bytes)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes, size, 12))
            cipher.updateAAD(PREFIX.encodeToByteArray() + bytes.copyOf(size))
            return cipher.doFinal(bytes, size + 12, bytes.size - size - 12)
        }
    }
}
