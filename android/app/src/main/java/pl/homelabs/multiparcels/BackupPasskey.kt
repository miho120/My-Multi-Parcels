package pl.homelabs.multiparcels

import android.app.Activity
import androidx.credentials.CreatePublicKeyCredentialRequest
import androidx.credentials.CreatePublicKeyCredentialResponse
import androidx.credentials.CredentialManager
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetPublicKeyCredentialOption
import androidx.credentials.PublicKeyCredential
import org.json.JSONArray
import org.json.JSONObject
import java.security.SecureRandom
import java.util.Base64
import java.util.UUID

/** WebAuthn PRF is local. No server, personal identifier, or assertion upload. */
internal class BackupPasskey(private val activity: Activity) {
    private val domain = "multiparcels.home-labs.pl"
    private val manager = CredentialManager.create(activity)
    private fun encode(bytes: ByteArray) = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
    private fun decode(text: String) = Base64.getUrlDecoder().decode(text)
    private fun random() = encode(ByteArray(32).apply(SecureRandom()::nextBytes))

    suspend fun register(): BackupPasskeyRegistration {
        val label = "Multi Parcels · " + UUID.randomUUID().toString().take(8)
        val options = JSONObject()
            .put("challenge", random())
            .put("rp", JSONObject().put("id", domain).put("name", "Multi Parcels"))
            .put("user", JSONObject().put("id", random()).put("name", label).put("displayName", label))
            .put("pubKeyCredParams", JSONArray().put(JSONObject().put("type", "public-key").put("alg", -7)))
            .put("authenticatorSelection", JSONObject().put("residentKey", "required")
                .put("requireResidentKey", true).put("userVerification", "required"))
            .put("attestation", "none")
            .put("extensions", JSONObject().put("prf", JSONObject()))
        val created = manager.createCredential(activity, CreatePublicKeyCredentialRequest(options.toString()))
            as CreatePublicKeyCredentialResponse
        val response = JSONObject(created.registrationResponseJson)
        val id = decode(response.getString("rawId"))
        val supported = response.optJSONObject("clientExtensionResults")?.optJSONObject("prf")?.opt("enabled") as? Boolean
        return BackupPasskeyRegistration.created(id, supported)
    }

    suspend fun verify(id: ByteArray, key: BackupCipher): BackupCipher {
        // Never enable passkey mode based on registration alone.
        val prf = evaluate(id, key.prfSalt)
        return try { key.addingPasskey(id, prf) } finally { prf.fill(0) }
    }

    suspend fun unlock(file: String): ByteArray {
        val (id, salt) = BackupCipher.passkeyRequest(file)
        val prf = evaluate(id, salt)
        return try { BackupCipher.open(file, prf) } finally { prf.fill(0) }
    }

    private suspend fun evaluate(id: ByteArray, salt: ByteArray): ByteArray {
        val desc = JSONObject().put("type", "public-key").put("id", encode(id))
        val eval = JSONObject().put("first", encode(salt))
        val options = JSONObject().put("rpId", domain).put("challenge", random())
            .put("userVerification", "required").put("allowCredentials", JSONArray().put(desc))
            .put("extensions", JSONObject().put("prf", JSONObject().put("eval", eval)))
        val request = GetCredentialRequest(listOf(GetPublicKeyCredentialOption(options.toString())))
        val result = manager.getCredential(activity, request).credential as PublicKeyCredential
        val data = JSONObject(result.authenticationResponseJson)
        require(decode(data.getString("rawId")).contentEquals(id))
        val auth = decode(data.getJSONObject("response").getString("authenticatorData"))
        require(auth.size >= 37 && (auth[32].toInt() and 5) == 5)
        val output = data.optJSONObject("clientExtensionResults")?.optJSONObject("prf")
            ?.optJSONObject("results")?.opt("first") as? String
        return BackupPasskeyRegistration.requireOutput(output?.let { decode(it) })
    }
}
