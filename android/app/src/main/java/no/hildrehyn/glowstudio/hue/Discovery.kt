package no.hildrehyn.glowstudio.hue

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import kotlinx.coroutines.*
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.net.Inet4Address
import java.security.cert.X509Certificate
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager

data class FoundBridge(val ip: String, val name: String)

/** Finner Hue Bridge på hjemmenettet: mDNS (_hue._tcp), og et raskt søk gjennom nettet som reserve. */
class Discovery(private val ctx: Context) {
    private val open = object : X509TrustManager {
        override fun checkClientTrusted(c: Array<X509Certificate>, a: String) {}
        override fun checkServerTrusted(c: Array<X509Certificate>, a: String) {}
        override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
    }
    // Bare til å lese /api/config (uten nøkkel) under søket – ingen hemmeligheter sendes.
    private val http = OkHttpClient.Builder()
        .sslSocketFactory(SSLContext.getInstance("TLS").apply { init(null, arrayOf(open), null) }.socketFactory, open)
        .hostnameVerifier { _, _ -> true }
        .connectTimeout(1200, TimeUnit.MILLISECONDS).readTimeout(1500, TimeUnit.MILLISECONDS).build()

    suspend fun scan(): List<FoundBridge> = coroutineScope {
        val mdns = async { mdns() }
        val sweep = async { sweep() }
        (mdns.await() + sweep.await()).distinctBy { it.ip }.sortedBy { it.ip }
    }

    private suspend fun config(ip: String): FoundBridge? = withContext(Dispatchers.IO) {
        try {
            http.newCall(Request.Builder().url("https://$ip/api/config").build()).execute().use { r ->
                if (!r.isSuccessful) return@use null
                val o = JSONObject(r.body?.string() ?: "{}")
                if (o.has("bridgeid")) FoundBridge(ip, o.optString("name", "Hue Bridge")) else null
            }
        } catch (_: Exception) { null }
    }

    private fun localV4(): Inet4Address? {
        val cm = ctx.getSystemService(ConnectivityManager::class.java)
        val lp: LinkProperties = cm.getLinkProperties(cm.activeNetwork) ?: return null
        return lp.linkAddresses.map { it.address }.filterIsInstance<Inet4Address>().firstOrNull { it.isSiteLocalAddress }
    }

    private suspend fun sweep(): List<FoundBridge> = coroutineScope {
        val me = localV4() ?: return@coroutineScope emptyList()
        val p = me.address
        (1..254).filter { it != (p[3].toInt() and 255) }.map { last ->
            async(Dispatchers.IO) { config("${p[0].toInt() and 255}.${p[1].toInt() and 255}.${p[2].toInt() and 255}.$last") }
        }.awaitAll().filterNotNull()
    }

    private suspend fun mdns(): List<FoundBridge> {
        val nsd = ctx.getSystemService(NsdManager::class.java) ?: return emptyList()
        val ips = mutableSetOf<String>()
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(t: String) {}
            override fun onDiscoveryStopped(t: String) {}
            override fun onStartDiscoveryFailed(t: String, e: Int) {}
            override fun onStopDiscoveryFailed(t: String, e: Int) {}
            override fun onServiceLost(s: NsdServiceInfo) {}
            @Suppress("DEPRECATION")
            override fun onServiceFound(s: NsdServiceInfo) {
                nsd.resolveService(s, object : NsdManager.ResolveListener {
                    override fun onResolveFailed(s: NsdServiceInfo, e: Int) {}
                    override fun onServiceResolved(s: NsdServiceInfo) {
                        (s.host as? Inet4Address)?.hostAddress?.let { synchronized(ips) { ips.add(it) } }
                    }
                })
            }
        }
        return try {
            nsd.discoverServices("_hue._tcp", NsdManager.PROTOCOL_DNS_SD, listener)
            delay(3500)
            nsd.stopServiceDiscovery(listener)
            synchronized(ips) { ips.toList() }.mapNotNull { config(it) }
        } catch (_: Exception) { emptyList() }
    }
}
