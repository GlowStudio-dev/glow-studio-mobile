package no.hildrehyn.glowstudio.music

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import no.hildrehyn.glowstudio.hue.HueClient
import no.hildrehyn.glowstudio.hue.objs
import org.bouncycastle.tls.*
import org.bouncycastle.tls.crypto.impl.bc.BcTlsCrypto
import org.json.JSONArray
import org.json.JSONObject
import java.net.DatagramSocket
import java.net.InetSocketAddress
import java.security.SecureRandom

/**
 * Hue Entertainment: én kryptert UDP-pakke (DTLS 1.2 med delt nøkkel) med fargen til alle lampene,
 * mange ganger i sekundet – det samme Hue-appen bruker. Samme oppsett som iPhone- og PC-appen.
 */
class EntertainmentStream private constructor(
    private val transport: DTLSTransport, private val socket: DatagramSocket,
    private val client: HueClient, private val configId: String, private val channels: List<Int>
) {
    private var seq = 0

    fun send(colors: List<Pair<String, Double>>) {
        if (colors.isEmpty()) return
        val out = java.io.ByteArrayOutputStream()
        out.write("HueStream".toByteArray())
        out.write(byteArrayOf(2, 0, (seq++ and 255).toByte(), 0, 0, 0, 0))
        out.write(configId.toByteArray())
        channels.take(20).forEachIndexed { i, ch ->
            val (hex, bri) = colors[i % colors.size]
            val v = hex.take(6).toLong(16)
            val k = (bri / 100).coerceIn(0.0, 1.0)
            out.write(ch)
            for (comp in listOf((v shr 16) and 255, (v shr 8) and 255, v and 255)) {
                val x = minOf(65535.0, comp * 257 * k).toInt()
                out.write(x shr 8); out.write(x and 255)
            }
        }
        val b = out.toByteArray()
        runCatching { transport.send(b, 0, b.size) }
    }

    suspend fun close() {
        withContext(Dispatchers.IO) { runCatching { transport.close() }; runCatching { socket.close() } }
        runCatching { client.put("entertainment_configuration", configId, JSONObject().put("action", "stop")) }
    }

    companion object {
        private fun hexBytes(s: String) = s.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

        /** Finner (eller lager) et Entertainment-område for rommet og kobler til. null hvis det ikke går. */
        suspend fun open(client: HueClient, roomName: String, lights: Set<String>): EntertainmentStream? {
            val psk = client.info.clientKey ?: return null
            if (client.isRemote) return null
            val confs = client.get("entertainment_configuration")
            val ents = client.get("entertainment")
            fun lightOf(entId: String) = ents.firstOrNull { it.optString("id") == entId }?.optJSONObject("renderer_reference")?.optString("rid")
            fun lightsIn(c: JSONObject): Set<String> = (c.optJSONArray("channels") ?: JSONArray()).objs().flatMap { ch ->
                (ch.optJSONArray("members") ?: JSONArray()).objs().mapNotNull { m -> m.optJSONObject("service")?.optString("rid")?.let(::lightOf) }
            }.toSet()
            val name = "Glow · $roomName".take(32)
            var best: JSONObject? = null; var bestN = 0
            for (c in confs) {
                val ids = lightsIn(c); val n = ids.intersect(lights).size
                if (ids.isNotEmpty() && lights.containsAll(ids) && n > bestN) { best = c; bestN = n }
            }
            if (best == null || bestN < lights.size * 0.6) {
                // lag «Glow · rom» med lampene fordelt fra venstre mot høyre
                val svc = ents.filter { it.optBoolean("renderer") && it.optJSONObject("renderer_reference")?.optString("rid") in lights }
                if (svc.isEmpty()) return null
                confs.firstOrNull { it.optJSONObject("metadata")?.optString("name") == name }?.let {
                    runCatching { client.delete("entertainment_configuration", it.optString("id")) }
                }
                val n = svc.size
                val locs = JSONArray()
                svc.forEachIndexed { i, e ->
                    val x = if (n == 1) 0.0 else -1 + 2.0 * i / (n - 1)
                    locs.put(JSONObject().put("service", JSONObject().put("rid", e.optString("id")).put("rtype", "entertainment"))
                        .put("positions", JSONArray().put(JSONObject().put("x", x).put("y", 0.8).put("z", 0.0))))
                }
                val cid = client.post("entertainment_configuration", JSONObject().put("type", "entertainment_configuration")
                    .put("metadata", JSONObject().put("name", name)).put("configuration_type", "screen")
                    .put("locations", JSONObject().put("service_locations", locs)))
                best = client.get("entertainment_configuration").firstOrNull { it.optString("id") == cid }
            }
            val conf = best ?: return null
            val cid = conf.optString("id")
            if (cid.length != 36) return null
            val chans = (conf.optJSONArray("channels") ?: JSONArray()).objs()
                .sortedBy { it.optJSONObject("position")?.optDouble("x") ?: 0.0 }.map { it.optInt("channel_id") }
            client.put("entertainment_configuration", cid, JSONObject().put("action", "start"))

            return withContext(Dispatchers.IO) {
                try {
                    val sock = DatagramSocket()
                    sock.connect(InetSocketAddress(client.info.ip, 2100))
                    sock.soTimeout = 6000
                    val crypto = BcTlsCrypto(SecureRandom())
                    val tlsClient = object : PSKTlsClient(crypto, BasicTlsPSKIdentity(client.info.key, hexBytes(psk))) {
                        override fun getSupportedVersions(): Array<ProtocolVersion> = ProtocolVersion.DTLSv12.only()
                        override fun getSupportedCipherSuites() = intArrayOf(CipherSuite.TLS_PSK_WITH_AES_128_GCM_SHA256)
                    }
                    val transport = DTLSClientProtocol().connect(tlsClient, UDPTransport(sock, 1400))
                    EntertainmentStream(transport, sock, client, cid, chans)
                } catch (e: Exception) {
                    runCatching { client.put("entertainment_configuration", cid, JSONObject().put("action", "stop")) }
                    null
                }
            }
        }
    }
}
