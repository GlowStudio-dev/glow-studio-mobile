package no.hildrehyn.glowstudio.plan

import android.content.Context
import android.net.Uri
import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.withContext
import no.hildrehyn.glowstudio.hue.HueDirect
import no.hildrehyn.glowstudio.tr
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.InetSocketAddress
import java.net.Socket
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Glow Sync v1 – samme protokoll som glowsync.py på PC-en og GlowSync.swift på iPhone.
 * Kropp: base64( nonce[12] || chiffertekst || tag[16] ), AES-256-GCM, AAD «glow1:<kommando>» (svar: «glow1:reply:<kommando>»).
 * Alt er kryptert med nøkkelen fra QR-koden, så forbindelsen går rett over vanlig HTTP i hjemmenettet (egen liten
 * klient på en socket – appens regel om «ingen klartekst» gjelder fortsatt for alt annet).
 */
data class SyncPeer(val host: String, val port: Int, val key: ByteArray, val name: String) {
    companion object {
        /** glowstudio://pair?v=1&h=192.168.1.20&p=47821&k=<base64url>&n=<navn> */
        fun parse(text: String): SyncPeer? = runCatching {
            val u = Uri.parse(text.trim())
            if (u.scheme != "glowstudio" || u.host != "pair" || u.getQueryParameter("v") != "1") return null
            val k = Base64.decode(u.getQueryParameter("k") ?: return null, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP)
            if (k.size != 32) return null
            SyncPeer(u.getQueryParameter("h") ?: return null, (u.getQueryParameter("p") ?: return null).toInt(), k, u.getQueryParameter("n") ?: "PC")
        }.getOrNull()
    }
}

object GlowSync {
    /** En sammenkoblingslenke som kom inn fra kamera/QR (MainActivity) og venter på å bli brukt. */
    val pendingPair = MutableStateFlow<String?>(null)
    val status = MutableStateFlow<String?>(null)
    val busy = MutableStateFlow(false)
    private val rnd = SecureRandom()

    fun peer(ctx: Context): SyncPeer? {
        val p = HueDirect.prefs(ctx)
        val h = p.getString("sync_host", null) ?: return null
        val k = p.getString("sync_key", null) ?: return null
        return SyncPeer(h, p.getInt("sync_port", 47821), Base64.decode(k, Base64.NO_WRAP), p.getString("sync_name", "PC") ?: "PC")
    }

    private fun savePeer(ctx: Context, s: SyncPeer?) {
        val e = HueDirect.prefs(ctx).edit()
        if (s == null) e.remove("sync_host").remove("sync_key").remove("sync_port").remove("sync_name")
        else e.putString("sync_host", s.host).putInt("sync_port", s.port).putString("sync_key", Base64.encodeToString(s.key, Base64.NO_WRAP)).putString("sync_name", s.name)
        e.apply()
    }

    fun forget(ctx: Context) = savePeer(ctx, null)

    private fun seal(key: ByteArray, command: String, obj: JSONObject): ByteArray {
        val nonce = ByteArray(12).also(rnd::nextBytes)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
        c.updateAAD("glow1:$command".toByteArray())
        val ct = c.doFinal(obj.toString().toByteArray())
        return Base64.encode(nonce + ct, Base64.NO_WRAP)
    }

    private fun open(key: ByteArray, command: String, body: ByteArray): JSONObject {
        val raw = Base64.decode(body, Base64.DEFAULT)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, raw, 0, 12))
        c.updateAAD("glow1:reply:$command".toByteArray())
        return JSONObject(String(c.doFinal(raw, 12, raw.size - 12)))
    }

    /** POST /v1/<kommando> til PC-en og leser svaret. */
    private suspend fun request(peer: SyncPeer, command: String, payload: JSONObject, timeoutMs: Int = 30_000): JSONObject = withContext(Dispatchers.IO) {
        payload.put("ts", System.currentTimeMillis() / 1000)
        payload.put("id", java.util.UUID.randomUUID().toString().replace("-", "").take(16))
        val body = seal(peer.key, command, payload)
        Socket().use { s ->
            s.connect(InetSocketAddress(peer.host, peer.port), 6000)
            s.soTimeout = timeoutMs
            val head = "POST /v1/$command HTTP/1.1\r\nHost: ${peer.host}:${peer.port}\r\nContent-Type: application/octet-stream\r\n" +
                "Content-Length: ${body.size}\r\nConnection: close\r\n\r\n"
            s.getOutputStream().apply { write(head.toByteArray()); write(body); flush() }
            val all = s.getInputStream().readBytes()
            val split = indexOf(all, "\r\n\r\n".toByteArray())
            if (split < 0) throw IllegalStateException(tr("Could not read the answer from the PC."))
            val headers = String(all, 0, split)
            val code = headers.lineSequence().first().split(" ").getOrNull(1)?.toIntOrNull() ?: 0
            if (code != 200) throw IllegalStateException(tr("The PC refused the request (%lld). Connect again with the QR code.", code))
            var data = all.copyOfRange(split + 4, all.size)
            if (headers.contains("Transfer-Encoding: chunked", ignoreCase = true)) data = dechunk(data)
            open(peer.key, command, data)
        }
    }

    private fun indexOf(a: ByteArray, b: ByteArray): Int {
        outer@ for (i in 0..a.size - b.size) { for (j in b.indices) if (a[i + j] != b[j]) continue@outer; return i }
        return -1
    }

    private fun dechunk(d: ByteArray): ByteArray {
        val out = ByteArrayOutputStream(); var i = 0
        while (i < d.size) {
            val e = indexOf(d.copyOfRange(i, d.size), "\r\n".toByteArray()).takeIf { it >= 0 } ?: break
            val n = String(d, i, e).trim().toInt(16); i += e + 2
            if (n == 0) break
            out.write(d, i, n); i += n + 2
        }
        return out.toByteArray()
    }

    private fun deviceName() = "${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL}".trim()

    /** Kobler til PC-en med lenken fra QR-koden (eller limt inn). */
    suspend fun pair(ctx: Context, text: String): Boolean {
        val p = SyncPeer.parse(text) ?: run { status.value = tr("That is not a Glow Studio code."); return false }
        busy.value = true
        return try {
            val hello = request(p, "hello", JSONObject().put("device", deviceName()))
            val peer = p.copy(name = hello.optString("name").ifEmpty { p.name })
            savePeer(ctx, peer)
            status.value = tr("Connected to %@.", peer.name); true
        } catch (e: Exception) { status.value = e.message ?: e.toString(); false } finally { busy.value = false }
    }

    /** Filer planen viser til: 3D-modeller, vegg- og gulvbilder og ekte rom fra grundig scanning. */
    fun files(p: HomePlan): List<String> {
        val out = mutableSetOf<String>()
        for (f in p.floors) {
            f.extra.optString("model").takeIf { it.isNotEmpty() }?.let(out::add)
            for (r in f.rooms) listOf("model", "floorTex", "floor_tex", "mesh").forEach { k -> r.extra.optString(k).takeIf { it.isNotEmpty() }?.let(out::add) }
            for (w in f.walls) w.tex?.let(out::add)
        }
        return out.map { File(it).name }.sorted()
    }

    /** Sender planen og filene PC-en ikke har fått ennå. */
    suspend fun send(ctx: Context, home: HomeStore) {
        val peer = peer(ctx) ?: run { status.value = tr("Connect to Glow Studio on your PC first (Settings → Connect to PC)."); return }
        busy.value = true
        try {
            val prefs = ctx.getSharedPreferences("glow_sync", Context.MODE_PRIVATE)
            val sent = prefs.getStringSet("sent", emptySet())!!.toMutableSet()
            for (name in files(home.plan.value)) {
                if (name in sent) continue
                val f = File(home.texDir, name); if (!f.exists()) continue
                // store filer sendes i biter på 4 MB, så de aldri blir for store for PC-en
                val bytes = f.readBytes(); val chunk = 4 * 1024 * 1024; var off = 0
                do {
                    val end = minOf(bytes.size, off + chunk)
                    request(peer, "file.put", JSONObject().put("name", name)
                        .put("data", Base64.encodeToString(bytes.copyOfRange(off, end), Base64.NO_WRAP))
                        .put("offset", off).put("total", bytes.size), 120_000)
                    off = end
                } while (off < bytes.size)
                sent += name
            }
            prefs.edit().putStringSet("sent", sent).apply()
            request(peer, "plan.put", JSONObject().put("plan", JSONObject(PlanJson.write(home.plan.value))).put("device", deviceName()))
            status.value = tr("Sent to %@.", peer.name)
        } catch (e: Exception) { status.value = e.message ?: e.toString() } finally { busy.value = false }
    }

    /** Henter planen fra PC-en, med bilder og ekte rom (grundig scanning fra iPhone) som mangler her. */
    suspend fun fetch(ctx: Context, home: HomeStore) {
        val peer = peer(ctx) ?: run { status.value = tr("Connect to Glow Studio on your PC first (Settings → Connect to PC)."); return }
        busy.value = true
        try {
            val r = request(peer, "plan.get", JSONObject())
            val po = r.optJSONObject("plan") ?: run { status.value = tr("The PC has no floor plan yet."); return }
            val plan = PlanJson.parse(po.toString())
            for (name in files(plan)) {
                val f = File(home.texDir, name); if (f.exists()) continue
                runCatching {
                    val got = request(peer, "file.get", JSONObject().put("name", name), 120_000)
                    got.optString("data").takeIf { it.isNotEmpty() }?.let { f.writeBytes(Base64.decode(it, Base64.DEFAULT)) }
                }
            }
            withContext(Dispatchers.Main) { home.replace(plan) }
            status.value = tr("Floor plan fetched from %@.", peer.name)
        } catch (e: Exception) { status.value = e.message ?: e.toString() } finally { busy.value = false }
    }
}
