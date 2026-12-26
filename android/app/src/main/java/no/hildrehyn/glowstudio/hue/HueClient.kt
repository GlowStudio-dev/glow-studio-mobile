package no.hildrehyn.glowstudio.hue

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.sync.withLock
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

/** Innlogging med Hue-kontoen for å styre lysene hjemmefra (Hue Remote API). */
data class RemoteAuth(val access: String, val refresh: String, val expires: Long, val appKey: String? = null)

const val HUE_CLOUD = "https://api.meethue.com"

class HueException(msg: String) : Exception(msg)

/**
 * Snakker med Hue Bridge (CLIP v2) på hjemmenettet. Bridge har et eget sertifikat, så vi fester det første gang
 * (samme som PC- og iPhone-appen): kommer et annet sertifikat senere, stopper vi uten å sende nøkkelen.
 */
class HueClient(var info: BridgeInfo, private val onPinned: (String) -> Unit = {}) {
    /** Satt når vi er borte fra hjemmet: kommandoene går da via Philips' sky. */
    @Volatile var remote: RemoteAuth? = null
    val isRemote get() = remote?.appKey != null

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
            val r = remote
            val cloud = r?.appKey != null && auth
            val b = Request.Builder().url(if (cloud) "$HUE_CLOUD/route$path" else "https://${info.ip}$path")
            if (cloud) { b.header("Authorization", "Bearer ${r!!.access}"); b.header("hue-application-key", r.appKey!!) }
            else if (auth) b.header("hue-application-key", info.key)
            val rb = body?.toString()?.toRequestBody("application/json".toMediaType())
            b.method(method, rb ?: if (method == "GET" || method == "DELETE") null else "".toRequestBody())
            // Bridge tåler ca. 10 endringer i sekundet: litt avstand mellom skrivinger, og ved 429 venter vi og prøver igjen.
            if (method != "GET") writeGate(if (cloud) 250L else 90L)
            var attempt = 0
            while (true) {
                val res = (if (cloud) cloudHttp else http).newCall(b.build()).execute()
                res.use {
                    if (it.code == 429 && attempt < 3) { attempt++; null }
                    else if (!it.isSuccessful) {
                        // Bridgen forklarer ofte hva som er galt – vis det i stedet for bare koden.
                        val msg = runCatching { JSONObject(it.body?.string() ?: "").optJSONArray("errors")?.optJSONObject(0)?.optString("description") }.getOrNull()
                        throw HueException(if (!msg.isNullOrBlank()) msg else "HTTP ${it.code}")
                    }
                    else it.body?.string() ?: "{}"
                }?.let { return@withContext it }
                kotlinx.coroutines.delay(400L * attempt)
            }
            @Suppress("UNREACHABLE_CODE") ""
        }

    /** En kopi som alltid går lokalt (brukes til å teste om vi er hjemme). */
    fun copyLocal() = this

    /** Svarer Bridgen på hjemmenettet? (kort ventetid, så vi raskt kan bytte til skyen) */
    suspend fun reachableLocally(): Boolean = withContext(Dispatchers.IO) {
        try {
            http.newBuilder().connectTimeout(2500, TimeUnit.MILLISECONDS).readTimeout(2500, TimeUnit.MILLISECONDS).build()
                .newCall(Request.Builder().url("https://${info.ip}/api/config").build()).execute().use { it.isSuccessful }
        } catch (_: Exception) { false }
    }

    /** Gammelt v1-API (tidsplaner ligger bare der). Svaret er JSONObject eller JSONArray. */
    suspend fun v1(method: String, path: String, body: JSONObject? = null): Any {
        val key = remote?.appKey ?: info.key
        val txt = request(method, "/api/$key$path", body)
        val res = org.json.JSONTokener(txt).nextValue()
        // v1 svarer «200 OK» også ved feil, med [{"error": {...}}] – før gikk det stille og så ut som lagret.
        if (res is JSONArray) for (i in 0 until res.length()) {
            res.optJSONObject(i)?.optJSONObject("error")?.let { throw HueException(it.optString("description", "Bridge error")) }
        }
        return res
    }

    suspend fun get(type: String): List<JSONObject> {
        val o = JSONObject(request("GET", "/clip/v2/resource/$type"))
        val a = o.optJSONArray("data") ?: JSONArray()
        return (0 until a.length()).map { a.getJSONObject(it) }
    }

    suspend fun put(type: String, id: String, body: JSONObject) { request("PUT", "/clip/v2/resource/$type/$id", body); SceneSaveMark.mark(type, body) }

    suspend fun post(type: String, body: JSONObject): String {
        val o = JSONObject(request("POST", "/clip/v2/resource/$type", body))
        SceneSaveMark.mark(type, body)
        return o.optJSONArray("data")?.optJSONObject(0)?.optString("rid") ?: ""
    }

    suspend fun delete(type: String, id: String) { request("DELETE", "/clip/v2/resource/$type/$id") }

    companion object {
        private val gateLock = kotlinx.coroutines.sync.Mutex()
        private var nextWrite = 0L
        /** Felles kø for skrivinger til Bridgen (alle lamper og rom deler den). */
        suspend fun writeGate(gap: Long) {
            val wait = gateLock.withLock {
                val now = System.currentTimeMillis(); val at = maxOf(now, nextWrite); nextWrite = at + gap; at - now
            }
            if (wait > 0) kotlinx.coroutines.delay(wait)
        }

        /** Vanlig TLS-sjekk mot Philips' sky (ikke festet sertifikat som mot Bridgen). */
        val cloudHttp: OkHttpClient = OkHttpClient.Builder().connectTimeout(10, TimeUnit.SECONDS).readTimeout(15, TimeUnit.SECONDS).build()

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

/** Når du lagrer en scene her, skal scenene med samme navn bli like med en gang (ikke etter opptil ett minutt). */
object SceneSaveMark {
    @Volatile var at = 0L
    @Volatile var syncing = false
    @Volatile var savedId: String? = null       // scenen du nettopp lagret: fasit når like scener gjøres like
    fun mark(type: String, body: JSONObject) {
        if (type == "scene" && !body.has("recall") && !syncing) at = System.currentTimeMillis()
    }
    fun mark(id: String) { savedId = id; at = System.currentTimeMillis() }
}
