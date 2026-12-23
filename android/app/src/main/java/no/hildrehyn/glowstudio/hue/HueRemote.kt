package no.hildrehyn.glowstudio.hue

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.util.Base64
import androidx.browser.customtabs.CustomTabsIntent
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import no.hildrehyn.glowstudio.BuildConfig
import okhttp3.FormBody
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.security.SecureRandom

/**
 * Philips Hue Remote API: logg inn med Hue-kontoen (OAuth2 med PKCE) i en nettleserfane,
 * så går kommandoene via api.meethue.com når du ikke er hjemme. Samme oppsett som iPhone- og PC-appen.
 */
object HueRemote {
    const val REDIRECT = "glowstudio://hue-auth"
    private val clientId get() = BuildConfig.HUE_CLIENT_ID
    private val secret get() = BuildConfig.HUE_CLIENT_SECRET
    val isConfigured get() = clientId.isNotEmpty() && secret.isNotEmpty()

    private fun b64url(b: ByteArray) = Base64.encodeToString(b, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
    private fun random(n: Int) = ByteArray(n).also { SecureRandom().nextBytes(it) }.let(::b64url)

    /** Steg 1: åpner Philips' innloggingsside. Svaret kommer tilbake til appen via glowstudio://hue-auth. */
    fun start(ctx: Context, prefs: android.content.SharedPreferences) {
        if (!isConfigured) throw HueException("not_configured")
        val verifier = random(48); val state = random(24)
        prefs.edit().putString("pkce_verifier", verifier).putString("pkce_state", state).apply()
        val challenge = b64url(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray()))
        val url = Uri.parse("$HUE_CLOUD/v2/oauth2/authorize").buildUpon()
            .appendQueryParameter("client_id", clientId)
            .appendQueryParameter("response_type", "code")
            .appendQueryParameter("state", state)
            .appendQueryParameter("code_challenge_method", "S256")
            .appendQueryParameter("code_challenge", challenge)
            .appendQueryParameter("deviceid", "glowstudio-android")
            .appendQueryParameter("devicename", (Build.MODEL ?: "Android").take(30))
            .build()
        try { CustomTabsIntent.Builder().build().launchUrl(ctx, url) }
        catch (_: Exception) { ctx.startActivity(Intent(Intent.ACTION_VIEW, url).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
    }

    /** Steg 2: Philips sendte oss tilbake med en kode. Bytter den mot tilgang og kobler appen til Bridgen. */
    suspend fun finish(uri: Uri, prefs: android.content.SharedPreferences): RemoteAuth {
        val state = prefs.getString("pkce_state", null)
        val verifier = prefs.getString("pkce_verifier", null) ?: throw HueException("state")
        prefs.edit().remove("pkce_state").remove("pkce_verifier").apply()
        if (uri.getQueryParameter("state") != state) throw HueException("state")
        val code = uri.getQueryParameter("code") ?: throw HueException("denied")
        val a = token(mapOf("grant_type" to "authorization_code", "code" to code, "code_verifier" to verifier))
        return a.copy(appKey = linkApp(a))
    }

    /** Tilgangen varer ca. 7 dager; fornyes når det er under ett døgn igjen. */
    suspend fun fresh(a: RemoteAuth): RemoteAuth {
        if (a.expires - System.currentTimeMillis() > 24 * 3600_000L) return a
        val n = token(mapOf("grant_type" to "refresh_token", "refresh_token" to a.refresh))
        return a.copy(access = n.access, refresh = n.refresh, expires = n.expires)
    }

    private suspend fun token(form: Map<String, String>): RemoteAuth = withContext(Dispatchers.IO) {
        val body = FormBody.Builder().apply { form.forEach { (k, v) -> add(k, v) } }.build()
        val basic = Base64.encodeToString("$clientId:$secret".toByteArray(), Base64.NO_WRAP)
        val req = Request.Builder().url("$HUE_CLOUD/v2/oauth2/token").post(body).header("Authorization", "Basic $basic").build()
        HueClient.cloudHttp.newCall(req).execute().use { r ->
            if (r.code != 200) throw HueException("token ${r.code}")
            val j = JSONObject(r.body?.string() ?: "{}")
            val secs = j.optString("expires_in", "604799").toDoubleOrNull() ?: 604799.0
            RemoteAuth(j.getString("access_token"), j.getString("refresh_token"), System.currentTimeMillis() + (secs * 1000).toLong())
        }
    }

    /** Lager en app-nøkkel på Bridgen gjennom skyen (som å trykke på knappen, bare eksternt). */
    private suspend fun linkApp(a: RemoteAuth): String = withContext(Dispatchers.IO) {
        fun call(method: String, path: String, body: JSONObject): String {
            val req = Request.Builder().url("$HUE_CLOUD/route$path")
                .method(method, body.toString().toRequestBody("application/json".toMediaType()))
                .header("Authorization", "Bearer ${a.access}").build()
            return HueClient.cloudHttp.newCall(req).execute().use { it.body?.string() ?: "" }
        }
        call("PUT", "/api/0/config", JSONObject().put("linkbutton", true))
        val res = JSONArray(call("POST", "/api", JSONObject().put("devicetype", "glow_studio#remote")))
        res.optJSONObject(0)?.optJSONObject("success")?.optString("username")?.takeIf { it.isNotEmpty() }
            ?: throw HueException("bridge")
    }
}
