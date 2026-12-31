package pl.homelabs.multiparcels

internal class MissingBackupPrf : Exception()

/** Only the public credential ID is retained between prompts, never the PRF result. */
internal class BackupPasskeyRegistration private constructor(
    val verificationId: ByteArray?,
    val needsAlternative: Boolean
) {
    companion object {
        val unavailable = BackupPasskeyRegistration(null, true)

        fun created(id: ByteArray, supportsPrf: Boolean?): BackupPasskeyRegistration {
            require(id.size in 1..1023)
            if (supportsPrf == false) return unavailable
            // Some providers only report PRF support during an assertion.
            return BackupPasskeyRegistration(id, supportsPrf == null)
        }

        fun requireOutput(output: ByteArray?): ByteArray {
            if (output == null || output.size != 32) {
                output?.fill(0)
                throw MissingBackupPrf()
            }
            return output
        }
    }
}
