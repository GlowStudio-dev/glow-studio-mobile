package no.hildrehyn.glowstudio.hue

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.security.cert.X509Certificate
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager

data class BridgeInfo(val ip: String, val key: String, val clientKey: String? = null, val pin: String? = null)

class HueException(msg: String) : Exception(msg)

/**
 * Snakker med Hue Bridge (CLIP v2) på hjemmenettet. Bridge har et eget sertifikat, så vi fester det første gang
 * (samme som PC- og iPhone-appen): kommer et annet sertifikat senere, stopper vi uten å sende nøkkelen.
 */
class HueClient(var info: BridgeInfo, private val onPinned: (String) -> Unit = {}) {
    private val trust = object : X509TrustManager {
        override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) {}
        override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
            val fp = MessageDigest.getInstance("SHA-256").digest(chain[0].encoded).joinToString("") { "%02x".format(it) }
            val pin = info.pin
            if (pin != null && pin != fp) throw java.security.cert.CertificateException("Bridge-sertifikatet har endret seg")
            if (pin == null) { info = info.copy(pin = fp); onPinned(fp) }
        }
        override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
    }

    val http: OkHttpClient = run {
        val ctx = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trust), null) }
        OkHttpClient.Builder()
            .sslSocketFactory(ctx.socketFactory, trust)
            .hostnameVerifier { host, _ -> host == info.ip }   // bare Bridgen vi kjenner
            .connectTimeout(6, TimeUnit.SECONDS)
            .readTimeout(10, TimeUnit.SECONDS)
            .build()
    }

    private suspend fun request(method: String, path: String, body: Any? = null, auth: Boolean = true): String =
        withContext(Dispatchers.IO) {
            val b = Request.Builder().url("https://${info.ip}$path")
            if (auth) b.header("hue-application-key", info.key)
            val rb = body?.toString()?.toRequestBody("application/json".toMediaType())
            b.method(method, rb ?: if (method == "GET" || method == "DELETE") null else "".toRequestBody())
            http.newCall(b.build()).execute().use { r ->
                if (!r.isSuccessful) throw HueException("HTTP ${r.code}")
                r.body?.string() ?: "{}"
            }
        }

    suspend fun get(type: String): List<JSONObject> {
        val o = JSONObject(request("GET", "/clip/v2/resource/$type"))
        val a = o.optJSONArray("data") ?: JSONArray()
        return (0 until a.length()).map { a.getJSONObject(it) }
    }

    suspend fun put(type: String, id: String, body: JSONObject) { request("PUT", "/clip/v2/resource/$type/$id", body) }

    suspend fun post(type: String, body: JSONObject): String {
        val o = JSONObject(request("POST", "/clip/v2/resource/$type", body))
        return o.optJSONArray("data")?.optJSONObject(0)?.optString("rid") ?: ""
    }

    suspend fun delete(type: String, id: String) { request("DELETE", "/clip/v2/resource/$type/$id") }

    companion object {
        /** Trykk på knappen på Bridge først. */
        suspend fun pair(ip: String, device: String): BridgeInfo {
            var pinned: String? = null
            val c = HueClient(BridgeInfo(ip, "")) { pinned = it }
            val body = JSONObject().put("devicetype", "glow_studio#" + device.take(19)).put("generateclientkey", true)
            val arr = JSONArray(c.request("POST", "/api", body, auth = false))
            val first = arr.getJSONObject(0)
            first.optJSONObject("error")?.let {
                if (it.optInt("type") == 101) throw HueException("button")
                throw HueException(it.optString("description", "pair"))
            }
            val ok = first.getJSONObject("success")
            return BridgeInfo(ip, ok.getString("username"), ok.optString("clientkey").ifEmpty { null }, pinned ?: c.info.pin)
        }
    }
}

fun json(vararg pairs: Pair<String, Any?>): JSONObject = JSONObject().apply { for ((k, v) in pairs) put(k, v) }
