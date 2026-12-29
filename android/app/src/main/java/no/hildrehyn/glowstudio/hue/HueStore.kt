package no.hildrehyn.glowstudio.hue

import android.app.Application
import android.content.Context
import android.content.SharedPreferences
import androidx.compose.ui.graphics.Color
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

data class Room(
    val id: String, val name: String, val archetype: String, val grouped: String?,
    val lightIds: List<String>, val isZone: Boolean = false, val idV1: String? = null
)

data class Light(
    val id: String, val name: String, val on: Boolean, val brightness: Double, val color: Color,
    val hasColor: Boolean = true, val hasCT: Boolean = true, val mirekMin: Double = 153.0, val mirekMax: Double = 500.0,
    val archetype: String = "", val effects: List<String> = emptyList(), val device: String = "",
    val gradientPoints: Int = 0, val gradient: List<Color> = emptyList(), val powerup: Boolean = false,
    val reachable: Boolean = true,     // false når lampen ikke svarer (strømmen av på veggbryteren) – «Ikke tilkoblet»
    val powerupPreset: String = ""     // hva lampen gjør når strømmen kommer tilbake: safety, powerfail, last_on_state, custom
)

data class Scene(val id: String, val name: String, val group: String, val colors: List<Color>, val lastUsed: Long = 0, val idV1: String? = null,
                 val dynamic: Boolean = false,      // fargene ruller (dynamisk modus) akkurat nå
                 val active: Boolean = false)       // scenen er på akkurat nå (statisk eller dynamisk)

/** Sist brukte scener først, så alfabetisk. */
fun List<Scene>.byLastUsed() = sortedWith(compareByDescending<Scene> { it.lastUsed }.thenBy { it.name.lowercase() })
/** Alfabetisk overalt – sist brukte (byLastUsed) vises bare på Hjem, likt i alle appene. */
fun List<Scene>.byName() = sortedBy { it.name.lowercase() }

data class HueState(
    val rooms: List<Room> = emptyList(),
    val lights: Map<String, Light> = emptyMap(),
    val groupOn: Map<String, Boolean> = emptyMap(),
    val groupBri: Map<String, Double> = emptyMap(),
    val scenes: List<Scene> = emptyList(),
    val error: String? = null,
) {
    fun lightsIn(r: Room) = r.lightIds.mapNotNull { lights[it] }
    /** På hvis minst én lampe er på – lampene oppdateres med en gang (også via en sone), gruppens status kommer senere. */
    fun roomOn(r: Room) = lightsIn(r).let { ls -> if (ls.isNotEmpty()) ls.any { it.on } else r.grouped?.let { groupOn[it] } == true }
    /** Lysstyrken ut fra lampene som er på (samme tall som inne i rommet) – gruppens verdi kom ikke alltid når rommet ble skrudd på. */
    fun roomBri(r: Room): Double {
        val lit = lightsIn(r).filter { it.on }
        return if (lit.isNotEmpty()) lit.map { it.brightness }.average() else r.grouped?.let { groupBri[it] } ?: 0.0
    }
    /** Sist satte scene på rommet – også fra en sone/et rom som rommet ligger helt inni («Slapp av» i Første etasje vises på Stue). */
    fun currentScene(r: Room): Scene? {
        val mine = r.lightIds.toSet()
        val parents = rooms.filter { it.id != r.id && mine.isNotEmpty() && it.lightIds.toSet().containsAll(mine) }.map { it.id }.toSet()
        return scenes.filter { (it.group == r.id || it.group in parents) && it.lastUsed > 0 }.maxByOrNull { it.lastUsed }
    }
    /** Rommets egen scene som skal ha ring: sist brukte, eller den med samme navn som scenen satt fra sonen. */
    fun activeSceneId(r: Room): String? {
        val cur = currentScene(r) ?: return null
        if (cur.group == r.id) return cur.id
        return scenes.firstOrNull { it.group == r.id && it.name.equals(cur.name, ignoreCase = true) }?.id
    }
}

/** Alt appen vet om Bridgen og lysene. Endringer vises med en gang (hendelser fra Bridge). */
const val MAX_BRIDGES = 5

class HueStore(app: Application) : AndroidViewModel(app) {
    private val prefs: SharedPreferences = run {
        val key = MasterKey.Builder(app).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build()
        EncryptedSharedPreferences.create(app, "bridge", key,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV, EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM)
    }

    private val usage: SharedPreferences = app.getSharedPreferences("scene_usage", Context.MODE_PRIVATE)
    val state = MutableStateFlow(HueState())
    val connected = MutableStateFlow(false)
    val demo = MutableStateFlow(false)
    var demoVacation: List<String> = emptyList()      // ferie-modus i demomodus (lagres ikke)
    val away = MutableStateFlow(false)            // kommandoene går via Philips' sky nå
    /** Liten statuslinje nederst: «Kobler til Hue Bridge …», «Tilkoblet …» (forsvinner av seg selv) eller «Får ikke kontakt …». */
    data class Link(val text: String, val problem: Boolean = false, val busy: Boolean = false)
    val link = MutableStateFlow<Link?>(null)
    private var linkHide: Job? = null
    private fun setLink(l: Link?, hideAfterMs: Long? = null) {
        linkHide?.cancel(); link.value = l
        if (hideAfterMs != null) linkHide = viewModelScope.launch { delay(hideAfterMs); link.value = null }
    }
    val remoteLinked = MutableStateFlow(false)
    val remoteError = MutableStateFlow<String?>(null)
    var client: HueClient? = null; private set
    private var events: Job? = null
    private val touched = mutableMapOf<String, Long>()
    /** Lagrede Bridger (opptil fem). Må stå før init, fordi init kobler til. */
    val savedBridges = MutableStateFlow(loadBridges())
    /** Brukeren legger til en Bridge til – den gamle er husket og kan velges igjen. */
    val adding = MutableStateFlow(false)
    // scener med samme navn holdes like (må stå før init)
    private var rawScenes: List<JSONObject> = emptyList()
    private var alikeBusy = false
    private val alike: SharedPreferences = app.getSharedPreferences("glow_scene_alike", Context.MODE_PRIVATE)
    /** Av/på i Innstillinger (standard på) – som på PC-en og iPhone. */
    val keepAlike = MutableStateFlow(alike.getBoolean("on", true))

    init {
        val ip = prefs.getString("ip", null)
        val key = prefs.getString("key", null)
        remoteLinked.value = savedRemote() != null
        // Musikk-synk: vis på skjermen det samme som lampene gjør
        viewModelScope.launch {
            no.hildrehyn.glowstudio.music.MusicEngine.colors.collect { m ->
                if (m.isEmpty()) return@collect
                val st = state.value
                state.value = st.copy(lights = st.lights.mapValues { (k, v) -> m[k]?.let { (hex, b) -> v.copy(on = true, color = ColorMath.hex(hex), brightness = b) } ?: v })
            }
        }
        if (ip != null && key != null) connect(BridgeInfo(ip, key, prefs.getString("client", null), prefs.getString("pin", null)))
    }

    // ------------------------------------------------------------ hjemme eller borte
    private fun savedRemote(): RemoteAuth? {
        val a = prefs.getString("r_access", null) ?: return null
        return RemoteAuth(a, prefs.getString("r_refresh", "")!!, prefs.getLong("r_expires", 0), prefs.getString("r_appkey", null))
    }

    private fun saveRemote(a: RemoteAuth?) {
        val e = prefs.edit()
        if (a == null) e.remove("r_access").remove("r_refresh").remove("r_expires").remove("r_appkey")
        else e.putString("r_access", a.access).putString("r_refresh", a.refresh).putLong("r_expires", a.expires).putString("r_appkey", a.appKey)
        e.apply()
        remoteLinked.value = a != null
    }

    /** Hjemme: rett til Bridgen (også om den har fått ny IP-adresse). Borte: via Hue-kontoen, hvis den er koblet til. */
    suspend fun chooseRoute() {
        val c = client ?: return
        if (demo.value) return
        if (c.copyLocal().reachableLocally()) { c.remote = null; away.value = false; return }
        // Kanskje Bridgen har fått ny adresse på hjemmenettet?
        val found = runCatching { Discovery(getApplication()).scan() }.getOrDefault(emptyList())
        for (b in found) {
            if (b.ip == c.info.ip) continue
            val test = HueClient(c.info.copy(ip = b.ip))
            if (runCatching { test.get("bridge") }.isSuccess) {
                val oldIp = c.info.ip
                c.info = c.info.copy(ip = b.ip); prefs.edit().putString("ip", b.ip).apply()
                savedBridges.value = savedBridges.value.map { if (it.ip == oldIp) it.copy(ip = b.ip) else it }
                remember()
                c.remote = null; away.value = false; return
            }
        }
        val saved = savedRemote()
        if (saved?.appKey != null) {
            val a = runCatching { HueRemote.fresh(saved) }.getOrNull()
            if (a != null) { if (a != saved) { saveRemote(a); remember() }; c.remote = a }
        }
        away.value = c.isRemote
    }

    /** Når appen kommer fram igjen: finn riktig vei og hent alt på nytt. */
    fun resume() {
        if (demo.value || client == null) return
        viewModelScope.launch { chooseRoute(); refresh(); startEvents() }
    }

    fun signInRemote(ctx: android.content.Context) {
        remoteError.value = null
        try { HueRemote.start(ctx, prefs) } catch (e: Exception) { remoteError.value = e.message }
    }

    fun finishRemote(uri: android.net.Uri) {
        viewModelScope.launch {
            try {
                val a = HueRemote.finish(uri, prefs)
                saveRemote(a); remoteError.value = null; remember()
                chooseRoute(); refresh()
            } catch (e: Exception) { remoteError.value = e.message ?: "?" }
        }
    }

    fun unlinkRemote() {
        saveRemote(null); client?.remote = null; away.value = false; remember()
        resume()
    }

    fun connect(info: BridgeInfo) {
        if (savedBridges.value.none { it.ip == info.ip } && savedBridges.value.size >= MAX_BRIDGES)
            throw HueException(tr0("You already have %lld Bridges. Forget one in Settings before you add a new one.").replace("%lld", "$MAX_BRIDGES"))
        client = HueClient(info) { pin -> prefs.edit().putString("pin", pin).apply(); remember() }
        prefs.edit().putString("ip", info.ip).putString("key", info.key).putString("client", info.clientKey)
            .putString("pin", info.pin).apply()
        demo.value = false
        connected.value = true
        adding.value = false
        remember()
        setLink(Link(tr0("Connecting to the Hue Bridge …"), busy = true))
        viewModelScope.launch {
            chooseRoute(); refresh(); startEvents()
            // Navnet på Bridgen (f.eks. «Hytta») så det er lett å velge riktig
            runCatching { (client?.v1("GET", "/config") as? JSONObject)?.optString("name") }.getOrNull()
                ?.takeIf { it.isNotEmpty() }?.let { remember(name = it) }
        }
    }

    /** Glemmer Bridgen som er i bruk. Har du flere, bytter appen til neste. */
    fun forget() {
        events?.cancel(); events = null
        if (demo.value) {   // «Avslutt demomodus»: tilbake til Bridgen du hadde, om du har en
            demo.value = false; state.value = HueState(); client = null; connected.value = false
            val ip = prefs.getString("ip", null)
            (savedBridges.value.firstOrNull { it.ip == ip } ?: savedBridges.value.firstOrNull())?.let { switchTo(it) }
            return
        }
        val cur = prefs.getString("ip", null)
        val rest = savedBridges.value.filter { it.ip != cur }
        val e = prefs.edit()
        for (k in listOf("ip", "key", "client", "pin", "r_access", "r_refresh", "r_expires", "r_appkey")) e.remove(k)
        e.putString("bridges", JSONArray(rest.map { it.json() }).toString()).apply()
        savedBridges.value = rest
        remoteLinked.value = false
        client = null; connected.value = false; demo.value = false; state.value = HueState()
        rest.firstOrNull()?.let { switchTo(it) }
    }

    // ------------------------------------------------------------ flere Bridger (opptil fem, f.eks. hjemme og på hytta)
    data class SavedBridge(val ip: String, val key: String, val client: String?, val pin: String?, val name: String,
                           val remote: JSONObject? = null) {
        fun json(): JSONObject = JSONObject().put("ip", ip).put("key", key).put("client", client).put("pin", pin).put("name", name)
            .also { if (remote != null) it.put("remote", remote) }
        val title get() = name.ifEmpty { "Hue Bridge" }
    }

    private fun loadBridges(): List<SavedBridge> {
        val a = runCatching { JSONArray(prefs.getString("bridges", "[]")) }.getOrDefault(JSONArray())
        val list = a.objs().map { SavedBridge(it.optString("ip"), it.optString("key"), it.optString("client").ifEmpty { null },
            it.optString("pin").ifEmpty { null }, it.optString("name"), it.optJSONObject("remote")) }.toMutableList()
        // Eldre versjoner husket bare én Bridge
        val ip = prefs.getString("ip", null); val key = prefs.getString("key", null)
        if (ip != null && key != null && list.none { it.ip == ip }) list.add(0, SavedBridge(ip, key, prefs.getString("client", null), prefs.getString("pin", null), ""))
        return list.take(MAX_BRIDGES)
    }

    private fun currentRemoteJson(): JSONObject? = savedRemote()?.let {
        JSONObject().put("access", it.access).put("refresh", it.refresh).put("expires", it.expires).put("appKey", it.appKey) }

    /** Lagrer Bridgen som er i bruk i lista (med navn og hjemmefra-innlogging). */
    private fun remember(name: String? = null) {
        val ip = prefs.getString("ip", null) ?: return
        val key = prefs.getString("key", null) ?: return
        val list = savedBridges.value.toMutableList()
        val i = list.indexOfFirst { it.ip == ip }
        val old = list.getOrNull(i)
        val b = SavedBridge(ip, key, prefs.getString("client", null), prefs.getString("pin", null), name ?: old?.name ?: "", currentRemoteJson())
        if (i >= 0) list[i] = b else list.add(b)
        savedBridges.value = list.take(MAX_BRIDGES)
        prefs.edit().putString("bridges", JSONArray(savedBridges.value.map { it.json() }).toString()).apply()
    }

    val currentBridgeIp get() = prefs.getString("ip", null)

    fun switchTo(b: SavedBridge) {
        if (b.ip == currentBridgeIp && connected.value && !demo.value) { adding.value = false; return }
        no.hildrehyn.glowstudio.hue.LiveFx.stop()
        remember()
        events?.cancel(); events = null
        saveRemote(b.remote?.let { RemoteAuth(it.optString("access"), it.optString("refresh"), it.optLong("expires"), it.optString("appKey").ifEmpty { null }) })
        state.value = HueState()
        connect(BridgeInfo(b.ip, b.key, b.client, b.pin))
    }

    fun forgetSaved(b: SavedBridge) {
        if (b.ip == currentBridgeIp) { forget(); return }
        savedBridges.value = savedBridges.value.filter { it.ip != b.ip }
        prefs.edit().putString("bridges", JSONArray(savedBridges.value.map { it.json() }).toString()).apply()
    }

    /** Vis tilkoblingssiden for å legge til en Bridge til. Den som er i bruk nå, er husket. */
    fun addBridge() {
        if (savedBridges.value.size >= MAX_BRIDGES) return
        remember()
        adding.value = true
    }

    fun cancelAdding() { adding.value = false }

    // ------------------------------------------------------------ henting
    suspend fun refresh() {
        val c = client ?: return
        try {
            coroutineScope {
                val r = async { c.get("room") }; val z = async { c.get("zone") }; val l = async { c.get("light") }
                val g = async { c.get("grouped_light") }; val s = async { c.get("scene") }; val d = async { c.get("device") }
                val zc = async { runCatching { c.get("zigbee_connectivity") }.getOrDefault(emptyList()) }
                val byDevice = d.await().associate { dv ->
                    dv.optString("id") to (dv.optJSONArray("services") ?: JSONArray()).objs()
                        .filter { it.optString("rtype") == "light" }.map { it.optString("rid") }
                }
                fun parse(o: JSONObject, zone: Boolean): Room {
                    val ids = (o.optJSONArray("children") ?: JSONArray()).objs().flatMap { ch ->
                        when (ch.optString("rtype")) { "device" -> byDevice[ch.optString("rid")] ?: emptyList(); "light" -> listOf(ch.optString("rid")); else -> emptyList() }
                    }
                    val gl = (o.optJSONArray("services") ?: JSONArray()).objs().firstOrNull { it.optString("rtype") == "grouped_light" }?.optString("rid")
                    val meta = o.optJSONObject("metadata") ?: JSONObject()
                    return Room(o.optString("id"), meta.optString("name"), meta.optString("archetype"), gl, ids, zone, o.optString("id_v1").ifEmpty { null })
                }
                val rooms = r.await().map { parse(it, false) }.sortedBy { it.name } + z.await().map { parse(it, true) }.sortedBy { it.name }
                // Hue-appen gir navnet til enheten; lyset beholder ofte fabrikknavnet. Enheter med ett lys bruker enhetens navn.
                val devName = d.await().mapNotNull { dv ->
                    val ls = byDevice[dv.optString("id")] ?: emptyList()
                    val n = dv.optJSONObject("metadata")?.optString("name").orEmpty()
                    if (ls.size == 1 && n.isNotEmpty()) ls[0] to n else null
                }.toMap()
                // enheter som ikke svarer (strøm av på bryteren e.l.) – vises som «Ikke tilkoblet», som i Hue-appen
                val offline = zc.await().filter { it.optString("status", "connected") != "connected" }
                    .mapNotNull { it.optJSONObject("owner")?.optString("rid") }.toSet()
                offlineDevices = offline
                lightV1 = l.await().associate { it.optString("id") to it.optString("id_v1") }.filterValues { it.isNotEmpty() }
                val lights = l.await().associate { it.optString("id") to parseLight(it).let { pl -> devName[pl.id]?.let { n -> pl.copy(name = n) } ?: pl }
                    .let { pl -> if (pl.device in offline) pl.copy(reachable = false) else pl } }
                val gOn = mutableMapOf<String, Boolean>(); val gBri = mutableMapOf<String, Double>()
                for (x in g.await()) {
                    gOn[x.optString("id")] = x.optJSONObject("on")?.optBoolean("on") == true
                    gBri[x.optString("id")] = x.optJSONObject("dimming")?.optDouble("brightness") ?: 0.0
                }
                val scenes = s.await().mapNotNull { x ->
                    val grp = x.optJSONObject("group")?.optString("rid") ?: return@mapNotNull null
                    val cols = (x.optJSONArray("actions") ?: JSONArray()).objs().take(5).mapNotNull { a ->
                        val act = a.optJSONObject("action") ?: return@mapNotNull null
                        act.optJSONObject("color")?.optJSONObject("xy")?.let { xy -> ColorMath.xy(xy.optDouble("x"), xy.optDouble("y")) }
                            ?: act.optJSONObject("color_temperature")?.optDouble("mirek")?.takeIf { !it.isNaN() }?.let { ColorMath.mirek(it) }
                    }
                    val sid = x.optString("id")
                    // Bridge husker når scenen sist ble slått på (også fra Philips Hue-appen); vi bruker det nyeste av det og vår egen tid.
                    val bridgeUsed = runCatching { java.time.Instant.parse(x.optJSONObject("status")?.optString("last_recall") ?: "").toEpochMilli() }.getOrDefault(0L)
                    Scene(sid, x.optJSONObject("metadata")?.optString("name") ?: "", grp, cols.ifEmpty { listOf(Color(0xFFFFA040)) },
                        max(bridgeUsed, usage.getLong(sid, 0L)), x.optString("id_v1").ifEmpty { null },
                        x.optJSONObject("status")?.optString("active") == "dynamic_palette",
                        x.optJSONObject("status")?.optString("active") in setOf("static", "dynamic_palette"))
                }.byName()
                sceneActions = s.await().associate { x ->
                    x.optString("id") to (x.optJSONArray("actions") ?: JSONArray()).objs().mapNotNull { a ->
                        val lid = a.optJSONObject("target")?.optString("rid") ?: return@mapNotNull null
                        val act = a.optJSONObject("action") ?: return@mapNotNull null
                        lid to act
                    }.toMap()
                }
                // det du nettopp har endret selv beholdes (Bridge kan svare med eldre verdier et øyeblikk), så glidere ikke hopper
                val prev = state.value
                val keptLights = lights.mapValues { (k, v) -> if (recentlyTouched(k)) prev.lights[k] ?: v else v }
                val keptOn = gOn.mapValues { (k, v) -> if (recentlyTouched(k)) prev.groupOn[k] ?: v else v }
                val keptBri = gBri.mapValues { (k, v) -> if (recentlyTouched(k)) prev.groupBri[k] ?: v else v }
                // StateFlow sender bare videre når noe faktisk er endret – da tegnes ikke skjermene på nytt for ingenting
                state.value = HueState(rooms, keptLights, keptOn, keptBri, scenes, null)
                val conflicts = findConflicts(scenes)
                if (conflicts != sceneConflicts.value) sceneConflicts.value = conflicts
                rawScenes = s.await()
            }
            viewModelScope.launch { keepScenesAlike(rawScenes) }
            if (System.currentTimeMillis() - dimmerSyncedAt > 30_000) {
                dimmerSyncedAt = System.currentTimeMillis()
                viewModelScope.launch { syncDimmersFromBridge() }
            }
            if (link.value != null) {
                val name = savedBridges.value.firstOrNull { it.ip == currentBridgeIp }?.title ?: "Hue Bridge"
                setLink(Link(if (away.value) tr0("Connected to %@ via Philips Hue (away from home)").replace("%@", name)
                             else tr0("Connected to %@").replace("%@", name)), 2500)
            }
        } catch (e: Exception) {
            state.value = state.value.copy(error = e.message)
            setLink(Link(tr0("Can't reach the Hue Bridge – trying again"), problem = true))
        }
    }

    private fun parseLight(o: JSONObject): Light {
        val ct = o.optJSONObject("color_temperature")
        val xy = o.optJSONObject("color")?.optJSONObject("xy")
        val col = if (xy != null && ct?.optBoolean("mirek_valid") != true) ColorMath.xy(xy.optDouble("x"), xy.optDouble("y"))
                  else ct?.optDouble("mirek")?.takeIf { !it.isNaN() }?.let { ColorMath.mirek(it) } ?: Color(0xFFFFD199)
        val sch = ct?.optJSONObject("mirek_schema")
        return Light(o.optString("id"), o.optJSONObject("metadata")?.optString("name") ?: "",
            o.optJSONObject("on")?.optBoolean("on") == true, o.optJSONObject("dimming")?.optDouble("brightness") ?: 100.0, col,
            o.has("color"), ct != null, sch?.optDouble("mirek_minimum") ?: 153.0, sch?.optDouble("mirek_maximum") ?: 500.0,
            o.optJSONObject("metadata")?.optString("archetype") ?: "",
            (o.optJSONObject("effects")?.optJSONArray("effect_values") ?: JSONArray()).let { a -> (0 until a.length()).map { a.getString(it) } },
            o.optJSONObject("owner")?.optString("rid") ?: "",
            o.optJSONObject("gradient")?.optInt("points_capable") ?: 0,
            (o.optJSONObject("gradient")?.optJSONArray("points") ?: JSONArray()).objs().mapNotNull { p ->
                p.optJSONObject("color")?.optJSONObject("xy")?.let { ColorMath.xy(it.optDouble("x"), it.optDouble("y")) }
            },
            o.has("powerup"), powerupPreset = o.optJSONObject("powerup")?.optString("preset") ?: "")
    }

    // ------------------------------------------------------------ hendelser (endringer med en gang)
    private fun startEvents() {
        events?.cancel()
        val c = client ?: return
        events = viewModelScope.launch(Dispatchers.IO) {
            val http = c.http.newBuilder().readTimeout(0, TimeUnit.SECONDS).build()
            while (isActive) {
                if (c.isRemote) {          // hendelser finnes bare på hjemmenettet; borte henter vi hvert 15. sekund
                    delay(60000); refresh(); continue   // Signify: maks 50 000 skykall i døgnet
                }
                try {
                    val req = Request.Builder().url("https://${c.info.ip}/eventstream/clip/v2")
                        .header("hue-application-key", c.info.key).header("Accept", "text/event-stream").build()
                    http.newCall(req).execute().use { r ->
                        val src = r.body?.source() ?: return@use
                        while (isActive) {
                            val line = src.readUtf8Line() ?: break
                            if (!line.startsWith("data:")) continue
                            val arr = JSONArray(line.removePrefix("data:").trim())
                            withContext(Dispatchers.Main) { for (ev in arr.objs()) applyEvent(ev) }
                        }
                    }
                } catch (_: Exception) {}
                if (isActive) withContext(Dispatchers.Main) { setLink(Link(tr0("Reconnecting to the Hue Bridge …"), busy = true)) }
                delay(3000)
                refresh()
            }
        }
    }

    /** Det du nettopp har endret: så lenge en beskjed står i kø (og 2,5 s etterpå) vises din verdi, ikke en eldre fra Bridgen. */
    private fun recentlyTouched(id: String) = id in lightBusy || id in lightPending || id in equalizing ||
        System.currentTimeMillis() - (touched[id] ?: 0) < 2500
    private val equalizing = java.util.Collections.synchronizedSet(mutableSetOf<String>())
    /** lampens gamle (v1) adresse, f.eks. «/lights/3» – til hovedbryter-valget som deles via Bridge */
    @Volatile var lightV1: Map<String, String> = emptyMap()
    private var dimmerSyncedAt = 0L

    // ---- hovedbryter-valget deles via Bridge (en «lenke» i Bridgen), så alle enheter viser det samme
    private val dimmerPrefix = "GlowDimmer "
    private suspend fun dimmerLinks(): Map<String, JSONObject> {
        val c = client ?: return emptyMap()
        if (demo.value || c.isRemote) return emptyMap()
        val raw = runCatching { c.v1("GET", "/resourcelinks") as? JSONObject }.getOrNull() ?: return emptyMap()
        val out = mutableMapOf<String, JSONObject>()
        raw.keys().forEach { k ->
            val o = raw.optJSONObject(k) ?: return@forEach
            val n = o.optString("name")
            if (n.startsWith(dimmerPrefix)) out[n.removePrefix(dimmerPrefix)] = o.put("_id", k)
        }
        return out
    }

    /** Leser valget fra Bridge. Har Bridge ikke noe for et rom, men telefonen har det fra før, sendes det opp. */
    suspend fun syncDimmersFromBridge() {
        val links = dimmerLinks()
        if (client == null || demo.value) return
        val byV1 = lightV1.entries.associate { (k, v) -> v to k }
        for (r in state.value.rooms) {
            val gv1 = r.idV1 ?: continue
            val o = links[gv1]
            if (o != null) {
                val arr = o.optJSONArray("links") ?: JSONArray()
                val ids = (0 until arr.length()).mapNotNull { byV1[arr.optString(it)] }.filter { it in r.lightIds }
                if (ids.toSet() != (LampStacks.dimmerIds(r) ?: emptyList()).toSet()) LampStacks.setDimmer(ids, r.id)
            } else LampStacks.dimmerIds(r)?.let { saveDimmerToBridge(it, r) }
        }
    }

    /** Lagrer valget på Bridge (tomt/alle = lenken fjernes). */
    suspend fun saveDimmerToBridge(ids: List<String>, r: Room) {
        val c = client ?: return
        val gv1 = r.idV1 ?: return
        if (demo.value || c.isRemote) return
        val existing = dimmerLinks()[gv1]
        val paths = ids.mapNotNull { lightV1[it] }
        runCatching {
            val id = existing?.optString("_id")?.takeIf { it.isNotEmpty() }
            when {
                paths.isEmpty() || paths.size >= r.lightIds.size -> if (id != null) c.v1("DELETE", "/resourcelinks/$id")
                id != null -> c.v1("PUT", "/resourcelinks/$id", JSONObject().put("links", JSONArray(listOf(gv1) + paths)))
                else -> c.v1("POST", "/resourcelinks", JSONObject().put("name", dimmerPrefix + gv1).put("description", "Glow Studio")
                    .put("type", "Link").put("classid", 20101).put("recycle", false).put("links", JSONArray(listOf(gv1) + paths)))
            }
        }
    }
    fun saveDimmer(ids: List<String>, r: Room) { viewModelScope.launch { saveDimmerToBridge(ids, r) } }
    private fun touch(ids: List<String>) {
        val now = System.currentTimeMillis()
        ids.forEach { touched[it] = now }
        if (touched.size > 200) touched.entries.removeAll { now - it.value > 5000 }   // ikke la listen vokse for alltid
    }

    private var refreshSoon: Job? = null
    // Bridge sender mange små oppdateringer i sekundet (dynamiske scener, effekter). Vi samler dem og
    // oppdaterer skjermen maks ca. 6 ganger i sekundet, så Hjem ikke hakker mens lysene endrer seg.
    private val bufLights = mutableMapOf<String, Light>()
    private val bufOn = mutableMapOf<String, Boolean>()
    private val bufBri = mutableMapOf<String, Double>()
    private var flushJob: Job? = null
    private fun scheduleFlush() {
        if (flushJob?.isActive == true) return
        flushJob = viewModelScope.launch { delay(250); flush() }
    }
    /** Bare endringer du kan se: dynamiske scener sender små fargeendringer hele tiden, og hver av dem tegnet Hjem på nytt. */
    private fun visiblyDifferent(a: Light, b: Light): Boolean {
        if (a.on != b.on || a.reachable != b.reachable || a.name != b.name) return true
        if (kotlin.math.abs(a.brightness - b.brightness) >= 1) return true
        fun q(c: Color) = (c.red * 40).toInt() * 10_000 + (c.green * 40).toInt() * 100 + (c.blue * 40).toInt()
        return q(a.color) != q(b.color)
    }
    private fun flush() {
        val st = state.value
        val nl = bufLights.filter { (k, v) -> st.lights[k]?.let { it != v && visiblyDifferent(it, v) } == true && !recentlyTouched(k) }
        val no = bufOn.filter { (k, v) -> st.groupOn[k] != v && !recentlyTouched(k) }
        val nb = bufBri.filter { (k, v) -> kotlin.math.abs((st.groupBri[k] ?: -1.0) - v) > 0.5 && !recentlyTouched(k) }
        bufLights.clear(); bufOn.clear(); bufBri.clear()
        if (nl.isEmpty() && no.isEmpty() && nb.isEmpty()) return
        state.value = st.copy(lights = if (nl.isEmpty()) st.lights else st.lights + nl,
            groupOn = if (no.isEmpty()) st.groupOn else st.groupOn + no,
            groupBri = if (nb.isEmpty()) st.groupBri else st.groupBri + nb)
    }

    @Volatile var offlineDevices: Set<String> = emptySet()

    private fun applyEvent(ev: JSONObject) {
        val type = ev.optString("type")
        for (d in (ev.optJSONArray("data") ?: JSONArray()).objs()) {
            val id = d.optString("id")
            if (recentlyTouched(id)) continue
            val st = state.value
            when (d.optString("type")) {
                "zigbee_connectivity" -> if (type == "update") {
                    // en lampe mistet eller fikk tilbake strømmen (veggbryteren)
                    val dev = d.optJSONObject("owner")?.optString("rid") ?: continue
                    val ok = d.optString("status") == "connected"
                    offlineDevices = if (ok) offlineDevices - dev else offlineDevices + dev
                    st.lights.values.filter { it.device == dev }.forEach { l0 ->
                        val l = bufLights[l0.id] ?: l0
                        bufLights[l0.id] = l.copy(reachable = ok)
                    }
                    scheduleFlush()
                    if (ok) { refreshSoon?.cancel(); refreshSoon = viewModelScope.launch { delay(800); refresh() } }
                }
                "light" -> if (type == "update") (bufLights[id] ?: st.lights[id])?.let { l ->
                    var n = l
                    d.optJSONObject("on")?.let { n = n.copy(on = it.optBoolean("on")) }
                    d.optJSONObject("dimming")?.let { n = n.copy(brightness = it.optDouble("brightness")) }
                    d.optJSONObject("color")?.optJSONObject("xy")?.let { n = n.copy(color = ColorMath.xy(it.optDouble("x"), it.optDouble("y"))) }
                    d.optJSONObject("color_temperature")?.let { ct -> if (ct.optBoolean("mirek_valid", true) && ct.has("mirek")) n = n.copy(color = ColorMath.mirek(ct.optDouble("mirek"))) }
                    bufLights[id] = n; scheduleFlush()
                }
                "grouped_light" -> if (type == "update") {
                    d.optJSONObject("on")?.let { bufOn[id] = it.optBoolean("on") }
                    d.optJSONObject("dimming")?.let { bufBri[id] = it.optDouble("brightness") }
                    scheduleFlush()
                }
                "scene" -> if (type == "update" && d.keys().asSequence().all { it in setOf("id", "id_v1", "type", "status") }) {
                    // en scene ble satt (her, i Hue-appen eller av en automasjon): bare «sist brukt» endres –
                    // oppdater den ene scenen i stedet for å hente alt fra Bridgen på nytt
                    val i = st.scenes.indexOfFirst { it.id == id }
                    val status = d.optJSONObject("status")
                    if (i >= 0 && status != null) {
                        var sc = st.scenes[i]
                        status.optString("active").takeIf { it.isNotEmpty() }?.let { a -> sc = sc.copy(active = a == "static" || a == "dynamic_palette", dynamic = a == "dynamic_palette") }
                        val t = runCatching { java.time.Instant.parse(status.optString("last_recall")).toEpochMilli() }.getOrDefault(0L)
                        if (t > sc.lastUsed) sc = sc.copy(lastUsed = t)
                        if (sc != st.scenes[i]) state.value = st.copy(scenes = st.scenes.toMutableList().also { it[i] = sc })
                    }
                } else {
                    refreshSoon?.cancel()
                    refreshSoon = viewModelScope.launch { delay(800); refresh() }
                }
                "room", "zone", "device" -> {
                    refreshSoon?.cancel()
                    refreshSoon = viewModelScope.launch { delay(800); refresh() }
                }
            }
        }
    }

    // ------------------------------------------------------------ handlinger
    fun setRoom(r: Room, on: Boolean) {
        val g = r.grouped ?: return
        touch(listOf(g) + r.lightIds)
        val st = state.value
        state.value = st.copy(groupOn = st.groupOn + (g to on), lights = st.lights.mapValues { (k, v) -> if (k in r.lightIds) v.copy(on = on) else v })
        val fxWasRunning = LiveFx.interrupt()
        val c = client ?: return
        viewModelScope.launch {
            if (fxWasRunning) delay(LiveFx.interruptWaitMs)
            runCatching { c.put("grouped_light", g, json("on" to json("on" to on))) }
        }
    }

    private val groupPending = mutableMapOf<String, Double>()
    private val groupBusy = mutableSetOf<String>()

    /** Bridge tar ca. én gruppekommando i sekundet: første med en gang, så høyst én per 0,8 s med myk overgang. */
    fun setRoom(r: Room, brightness: Double) {
        // du har valgt at hovedbryteren bare skal dimme noen av lampene
        LampStacks.dimmerIds(r)?.let { only ->
            // skjermen følger fingeren; lampene får én samlet runde med siste verdi når du stopper/slipper
            touch(only)
            val st0 = state.value
            state.value = st0.copy(lights = st0.lights.mapValues { (k, v) -> if (k in only) v.copy(brightness = brightness, on = true) else v })
            val c = client ?: return
            equalizeJobs[r.id]?.cancel()
            equalizeJobs[r.id] = viewModelScope.launch {
                delay(250)
                val body = json("dimming" to json("brightness" to max(1.0, brightness)), "on" to json("on" to true))
                equalizing += only
                try { for (id in only) runCatching { c.put("light", id, body) } } finally { equalizing -= only.toSet(); touch(only) }
            }
            return
        }
        val g = r.grouped ?: return
        touch(listOf(g) + r.lightIds)
        val st = state.value
        state.value = st.copy(groupBri = st.groupBri + (g to brightness), groupOn = st.groupOn + (g to true),
            lights = st.lights.mapValues { (k, v) -> if (k in r.lightIds) v.copy(brightness = brightness, on = true) else v })
        val c = client ?: return
        // Små rom (opptil 4 lys): send til hver lampe, så lyset følger fingeren (Bridge tar ca. 10 lampekommandoer i sekundet).
        val ids = r.lightIds.filter { it in st.lights }
        if (ids.isNotEmpty() && ids.size <= 4 && !c.isRemote) {
            ids.forEach { sendLight(it, json("dimming" to json("brightness" to max(1.0, brightness)), "on" to json("on" to true)), 100L * ids.size) }
            return
        }
        groupPending[g] = brightness
        if (g in groupBusy) return
        groupBusy += g
        viewModelScope.launch {
            var last = brightness
            while (true) {
                val b = groupPending.remove(g) ?: break
                last = b
                runCatching { c.put("grouped_light", g, json("dimming" to json("brightness" to max(1.0, b)), "on" to json("on" to true), "dynamics" to json("duration" to 400))) }
                delay(500)
            }
            groupBusy -= g
        }
        // Som i Hue-appen: én beskjed til hele gruppen – Bridgen skalerer lampene og forskjellene mellom dem blir stående.
    }
    private val equalizeJobs = mutableMapOf<String, kotlinx.coroutines.Job>()

    fun toggleLight(id: String) {
        val l = state.value.lights[id] ?: return
        touch(listOf(id))
        state.value = state.value.copy(lights = state.value.lights + (id to l.copy(on = !l.on)))
        val c = client ?: return
        viewModelScope.launch { runCatching { c.put("light", id, json("on" to json("on" to !l.on))) } }
    }

    private val lightPending = mutableMapOf<String, JSONObject>()
    private val lightBusy = mutableSetOf<String>()
    private val recentIds = mutableMapOf<String, Long>()
    private var nextSlot = 0L
    private fun sendLight(id: String, body: JSONObject, every: Long = 110L) {
        touch(listOf(id))
        val c = client ?: return
        lightPending[id] = body
        // flere lamper samtidig (stabel / «still inn flere»): del Bridgens ca. 10 kommandoer i sekundet mellom dem
        val now = System.currentTimeMillis()
        recentIds[id] = now
        recentIds.entries.removeAll { now - it.value > 600 }
        if (id in lightBusy) return
        lightBusy += id
        viewModelScope.launch {
            while (true) {
                val b = lightPending.remove(id) ?: break
                // felles kø for alle lamper: høyst ca. 10 beskjeder i sekundet, jevnt fordelt (før gikk mange ut samtidig
                // og Bridgen avviste noen). Prøv igjen hvis en likevel avvises.
                for (attempt in 0 until 4) {
                    val now = System.currentTimeMillis()
                    val slot = maxOf(now, nextSlot); nextSlot = slot + 100
                    if (slot > now) delay(slot - now)
                    if (runCatching { c.put("light", id, b) }.isSuccess) break
                    delay(300L * (attempt + 1))
                    if (id in lightPending) break
                }
                delay(maxOf(every, 100L * recentIds.size.coerceIn(1, 8)))
            }
            lightBusy -= id; touch(listOf(id))
        }
    }

    private fun updateLight(id: String, f: (Light) -> Light) {
        val l = state.value.lights[id] ?: return
        state.value = state.value.copy(lights = state.value.lights + (id to f(l)))
    }

    fun setLight(id: String, brightness: Double) {
        updateLight(id) { it.copy(brightness = brightness, on = true) }
        sendLight(id, json("dimming" to json("brightness" to max(1.0, brightness)), "on" to json("on" to true)))
    }

    fun setLightHex(id: String, hex: String) {
        updateLight(id) { it.copy(color = ColorMath.hex(hex), on = true) }
        val (x, y) = ColorMath.hexToXy(hex)
        val body = json("color" to json("xy" to json("x" to x, "y" to y)), "on" to json("on" to true))
        // gradient-lamper (lysstriper o.l.) beholder ellers de gamle fargene sine – gi alle punktene samme farge
        val gp = state.value.lights[id]?.gradientPoints ?: 0
        if (gp >= 2) body.put("gradient", json("points" to JSONArray(List(minOf(5, gp)) { json("color" to json("xy" to json("x" to x, "y" to y))) })))
        sendLight(id, body)
    }

    fun setLightMirek(id: String, mirek: Double) {
        val l = state.value.lights[id] ?: return
        val m = min(l.mirekMax, max(l.mirekMin, mirek))
        updateLight(id) { it.copy(color = ColorMath.mirek(m), on = true) }
        sendLight(id, json("color_temperature" to json("mirek" to m.toInt()), "on" to json("on" to true)))
    }

    fun identify(id: String) {
        val c = client ?: return
        viewModelScope.launch { runCatching { c.put("light", id, json("identify" to json("action" to "identify"))) } }
    }

    fun recall(s: Scene) {
        val now = System.currentTimeMillis()
        usage.edit().putLong(s.id, now).apply()
        // en vanlig scene stopper fargene som ruller
        state.value = state.value.let { st -> st.copy(scenes = st.scenes.map { if (it.id == s.id) it.copy(lastUsed = now, dynamic = false) else if (it.group == s.group) it.copy(dynamic = false) else it }) }
        if (demo.value) {
            val st = state.value
            val r = st.rooms.firstOrNull { it.id == s.group } ?: return
            state.value = st.copy(lights = st.lights.mapValues { (k, v) ->
                val i = r.lightIds.indexOf(k)
                if (i >= 0) v.copy(on = true, color = s.colors[i % s.colors.size]) else v
            }, groupOn = st.groupOn + ((r.grouped ?: "") to true))
            return
        }
        val c = client ?: return
        // Vis scenen med en gang (slik Bridge har den lagret), så appen ikke venter på svar fra Bridge.
        sceneActions[s.id]?.takeIf { it.isNotEmpty() }?.let { acts ->
            touch(acts.keys.toList())
            val st = state.value
            val r = st.rooms.firstOrNull { it.id == s.group }
            val lights = st.lights.mapValues { (k, v) ->
                val a = acts[k] ?: return@mapValues v
                val on = a.optJSONObject("on")?.optBoolean("on", true) ?: true
                val bri = a.optJSONObject("dimming")?.optDouble("brightness")?.takeIf { !it.isNaN() } ?: v.brightness
                val xy = a.optJSONObject("color")?.optJSONObject("xy")
                val mk = a.optJSONObject("color_temperature")?.optDouble("mirek")?.takeIf { !it.isNaN() }
                val col = when { xy != null -> ColorMath.xy(xy.optDouble("x"), xy.optDouble("y")); mk != null -> ColorMath.mirek(mk); else -> v.color }
                v.copy(on = on, brightness = bri, color = col)
            }
            val lit = acts.keys.mapNotNull { lights[it] }.filter { it.on }
            state.value = st.copy(lights = lights,
                groupOn = r?.grouped?.let { st.groupOn + (it to lit.isNotEmpty()) } ?: st.groupOn,
                groupBri = r?.grouped?.takeIf { lit.isNotEmpty() }?.let { st.groupBri + (it to lit.map { l -> l.brightness }.average()) } ?: st.groupBri)
        }
        val fxWasRunning = LiveFx.interrupt()
        viewModelScope.launch {
            if (fxWasRunning) delay(LiveFx.interruptWaitMs)   // en levende effekt kan ha en siste kommando på vei
            runCatching { c.put("scene", s.id, json("recall" to json("action" to "active"))) }; delay(600); refresh()
        }
    }

    fun allOff() {
        state.value.rooms.filter { !it.isZone }.forEach { setRoom(it, false) }
    }

    // ------------------------------------------------------------ like scener
    /** scene-ID → lampe-ID → innstilling, slik Bridge har det lagret. */
    private var sceneActions: Map<String, Map<String, JSONObject>> = emptyMap()
    data class SceneConflict(val name: String, val scenes: List<Scene>, val suggested: Scene)
    /** Scener med samme navn i flere rom/soner som setter de samme lampene ulikt. */
    val sceneConflicts = MutableStateFlow<List<SceneConflict>>(emptyList())

    private fun fold(s: String) = java.text.Normalizer.normalize(s.trim().lowercase(), java.text.Normalizer.Form.NFD).replace(Regex("\\p{Mn}+"), "")

    private fun sameAction(a: JSONObject, b: JSONObject): Boolean {
        val onA = a.optJSONObject("on")?.optBoolean("on", true) ?: true
        val onB = b.optJSONObject("on")?.optBoolean("on", true) ?: true
        if (onA != onB) return false
        if (!onA) return true
        val ba = a.optJSONObject("dimming")?.optDouble("brightness"); val bb = b.optJSONObject("dimming")?.optDouble("brightness")
        if (ba != null && bb != null && !ba.isNaN() && !bb.isNaN() && kotlin.math.abs(ba - bb) > 3) return false
        val xa = a.optJSONObject("color")?.optJSONObject("xy"); val xb = b.optJSONObject("color")?.optJSONObject("xy")
        if ((xa == null) != (xb == null)) return false
        if (xa != null && xb != null && (kotlin.math.abs(xa.optDouble("x") - xb.optDouble("x")) > 0.012 || kotlin.math.abs(xa.optDouble("y") - xb.optDouble("y")) > 0.012)) return false
        val ma = a.optJSONObject("color_temperature")?.optDouble("mirek"); val mb = b.optJSONObject("color_temperature")?.optDouble("mirek")
        if ((ma == null) != (mb == null)) return false
        if (ma != null && mb != null && kotlin.math.abs(ma - mb) > 8) return false
        return true
    }

    private fun findConflicts(scenes: List<Scene>): List<SceneConflict> =
        scenes.groupBy { fold(it.name) }.values.filter { it.size > 1 }.mapNotNull { list ->
            val differs = list.indices.any { i -> list.indices.any { j -> j > i && run {
                val a = sceneActions[list[i].id].orEmpty(); val b = sceneActions[list[j].id].orEmpty()
                a.any { (lid, act) -> b[lid]?.let { !sameAction(act, it) } ?: false }
            } } }
            if (!differs) null
            else SceneConflict(list[0].name, list, list.maxWith(compareBy<Scene>({ sceneActions[it.id]?.size ?: 0 }, { it.lastUsed })))
        }.sortedBy { it.name.lowercase() }

    // ------------------------------------------------------------ scener med samme navn holdes like
    fun setKeepAlike(on: Boolean) {
        keepAlike.value = on; alike.edit().putBoolean("on", on).apply()
        if (on) viewModelScope.launch { refresh() }
    }

    /** Kjøres etter hver oppdatering: gjør scener med samme navn like og lagrer det på Bridgen. */
    private suspend fun keepScenesAlike(raw: List<JSONObject>) {
        val c = client ?: return
        if (demo.value || !keepAlike.value || alikeBusy || raw.isEmpty()) return
        // bremse: høyst én runde i minuttet, så to apper aldri kan rette på hverandre i ring
        val last = alike.getLong("last", 0L); val now = System.currentTimeMillis()
        val mine = SceneSaveMark.at > last && now - SceneSaveMark.at < 60_000     // du lagret nettopp en scene her: med en gang
        if (!mine && now - last < 60_000) return
        // tell også runder uten endringer – ellers sammenlignes alle scenene på nytt ved hver henting (små hakk)
        alike.edit().putLong("last", now).apply()
        val snap = runCatching { JSONObject(alike.getString("snap", "{}") ?: "{}") }.getOrDefault(JSONObject())
        val snapshot = snap.keys().asSequence().associateWith { snap.optString(it) }
        val used = state.value.scenes.associate { it.id to it.lastUsed }
        val caps = state.value.lights.mapValues { (_, l) -> l.hasColor to l.hasCT }
        val todo = SceneSync.plan(raw, snapshot, used, caps, if (mine) SceneSaveMark.savedId else null)
        if (mine) SceneSaveMark.savedId = null
        fun save(list: List<JSONObject>) {
            val o = JSONObject(); list.forEach { o.put(it.optString("id"), SceneSync.fingerprint(it)) }
            alike.edit().putString("snap", o.toString()).apply()
        }
        if (todo.isEmpty()) { save(raw); return }
        alikeBusy = true
        alike.edit().putLong("last", System.currentTimeMillis()).apply()
        try {
            SceneSaveMark.syncing = true
            try { for (ch in todo) runCatching { c.put("scene", ch.id, ch.body) } } finally { SceneSaveMark.syncing = false }
            runCatching { c.get("scene") }.getOrNull()?.let { save(it) }
            setLink(Link(tr0("%lld scenes with the same name were made alike.").replace("%lld", todo.size.toString())), 3000)
            refresh()
        } finally { alikeBusy = false }
    }

    /** Hvordan hver lampe ser ut i en scene (farge, lysstyrke, på) – til forhåndsvisning i 3D uten å endre lyset. */
    fun sceneLook(s: Scene): Map<String, Triple<Color, Double, Boolean>> {
        val acts = sceneActions[s.id]
        if (acts.isNullOrEmpty()) {
            val r = state.value.rooms.firstOrNull { it.id == s.group } ?: return emptyMap()
            return r.lightIds.mapIndexed { i, id -> id to Triple(s.colors[i % s.colors.size], 70.0, true) }.toMap()
        }
        return acts.mapValues { (lid, a) ->
            val on = a.optJSONObject("on")?.optBoolean("on", true) ?: true
            val bri = a.optJSONObject("dimming")?.optDouble("brightness")?.takeIf { !it.isNaN() } ?: 70.0
            val xy = a.optJSONObject("color")?.optJSONObject("xy")
            val mk = a.optJSONObject("color_temperature")?.optDouble("mirek")?.takeIf { !it.isNaN() }
            val c = when { xy != null -> ColorMath.xy(xy.optDouble("x"), xy.optDouble("y")); mk != null -> ColorMath.mirek(mk)
                           else -> state.value.lights[lid]?.color ?: Color.White }
            Triple(c, bri, on)
        }
    }

    fun otherScenes(s: Scene) = state.value.scenes.filter { it.id != s.id && fold(it.name) == fold(s.name) }

    /** Gjør alle scener med samme navn like `source` for lampene de har felles – lagres på Bridgen, så det er likt i alle apper. */
    suspend fun makeScenesLike(source: Scene): Int {
        val c = client ?: return 0
        if (demo.value) return 0
        val src = sceneActions[source.id] ?: return 0
        var changed = 0
        for (t in otherScenes(source)) {
            val acts = sceneActions[t.id]?.toMutableMap() ?: continue
            var diff = false
            for ((lid, act) in acts.toMap()) { val sa = src[lid]; if (sa != null && !sameAction(act, sa)) { acts[lid] = sa; diff = true } }
            if (!diff) continue
            val arr = JSONArray(acts.map { (lid, a) -> json("target" to json("rid" to lid, "rtype" to "light"), "action" to a) })
            if (runCatching { c.put("scene", t.id, json("actions" to arr)) }.isSuccess) changed++
        }
        refresh()
        return changed
    }

    // ------------------------------------------------------------ scenestudio
    /** Fargelegger rommet med en stemning: lampene får hver sin farge fra paletten. */
    fun applyMood(r: Room, m: Mood) {
        val ids = r.lightIds.filter { state.value.lights[it]?.hasColor == true }
        ids.forEachIndexed { i, id ->
            val hex = m.colors[i % m.colors.size]
            val bri = m.briMin + (m.briMax - m.briMin) * ((i * 37) % 100) / 100.0
            updateLight(id) { it.copy(color = ColorMath.hex(hex), on = true, brightness = bri) }
            if (!demo.value) {
                val (x, y) = ColorMath.hexToXy(hex)
                sendLight(id, json("on" to json("on" to true), "dimming" to json("brightness" to bri), "color" to json("xy" to json("x" to x, "y" to y))))
            }
        }
    }

    /** Lagrer lysene i rommet akkurat nå som en Hue-scene på Bridgen (vises også i Philips Hue-appen). */
    fun saveScene(r: Room, name: String, done: (Boolean) -> Unit) {
        val st = state.value
        if (demo.value) {
            state.value = st.copy(scenes = st.scenes + Scene("s" + System.nanoTime(), name, r.id, st.lightsIn(r).filter { it.on }.map { it.color }.ifEmpty { listOf(Color.White) }))
            done(true); return
        }
        val c = client ?: return done(false)
        val actions = JSONArray()
        for (l in st.lightsIn(r)) {
            val act = json("on" to json("on" to l.on))
            if (l.on) {
                act.put("dimming", json("brightness" to max(1.0, l.brightness)))
                if (l.hasColor) { val (x, y) = ColorMath.hexToXy(ColorMath.toHex(l.color)); act.put("color", json("xy" to json("x" to x, "y" to y))) }
            }
            actions.put(json("target" to json("rid" to l.id, "rtype" to "light"), "action" to act))
        }
        val body = json("metadata" to json("name" to name.take(32)), "group" to json("rid" to r.id, "rtype" to if (r.isZone) "zone" else "room"), "actions" to actions)
        viewModelScope.launch {
            val ok = runCatching { c.post("scene", body) }.isSuccess
            done(ok); refresh()      // svar med en gang – oppdater etterpå
        }
    }

    /** Scenehandlinger ut fra hvordan lampene i rommet faktisk står nå (leses fra Bridge, så farge/hvittone blir riktig). */
    private suspend fun currentActions(r: Room, c: HueClient): JSONArray {
        val ids = r.lightIds.toSet()
        val out = JSONArray()
        for (l in c.get("light")) {
            val id = l.optString("id"); if (id !in ids) continue
            val isOn = l.optJSONObject("on")?.optBoolean("on") ?: false
            val act = json("on" to json("on" to isOn))
            if (isOn) {
                l.optJSONObject("dimming")?.let { act.put("dimming", json("brightness" to max(1.0, it.optDouble("brightness", 100.0)))) }
                val ct = l.optJSONObject("color_temperature")
                val xy = l.optJSONObject("color")?.optJSONObject("xy")
                if (ct != null && ct.optBoolean("mirek_valid") && ct.has("mirek")) act.put("color_temperature", json("mirek" to ct.optInt("mirek")))
                else if (xy != null) act.put("color", json("xy" to json("x" to xy.optDouble("x"), "y" to xy.optDouble("y"))))
            }
            out.put(json("target" to json("rid" to id, "rtype" to "light"), "action" to act))
        }
        return out
    }

    /** Lagrer slik lampene står nå inn i en scene du har (f.eks. etter at du har endret noen lamper). */
    fun updateScene(s: Scene, r: Room, done: (Boolean) -> Unit) {
        val st = state.value
        val cols = st.lightsIn(r).filter { it.on }.map { it.color }
        if (cols.isNotEmpty()) state.value = st.copy(scenes = st.scenes.map { if (it.id == s.id) it.copy(colors = cols) else it })
        if (demo.value) { done(true); return }
        val c = client ?: return done(false)
        viewModelScope.launch {
            val ok = runCatching {
                val acts = currentActions(r, c)
                val body = json("actions" to acts)
                // Har scenen en dynamisk palett (play-knappen), lages den av de nye fargene – ellers spilte den de gamle
                val old = runCatching { c.get("scene").firstOrNull { it.optString("id") == s.id } }.getOrNull()
                val pal = old?.optJSONObject("palette")
                if (pal != null && (pal.optJSONArray("color")?.length() ?: 0) > 0) {
                    val on = (0 until acts.length()).mapNotNull { acts.optJSONObject(it)?.optJSONObject("action") }
                        .filter { it.optJSONObject("on")?.optBoolean("on") == true }
                    // hver farge i paletten må ha sin egen lysstyrke (Bridge krever «dimming» per farge)
                    val xys = on.mapNotNull { a -> a.optJSONObject("color")?.optJSONObject("xy")?.let { xy ->
                        JSONObject().put("color", JSONObject().put("xy", xy))
                            .put("dimming", JSONObject().put("brightness", maxOf(1.0, a.optJSONObject("dimming")?.optDouble("brightness") ?: 100.0))) } }
                    val bris = on.mapNotNull { it.optJSONObject("dimming")?.optDouble("brightness") }
                    if (xys.size >= 2) {
                        val np = JSONObject(pal.toString())
                        np.put("color", JSONArray(xys.take(9)))
                        if (bris.isNotEmpty()) np.put("dimming", JSONArray().put(JSONObject().put("brightness", bris.average())))
                        body.put("palette", cleanPalette(np) ?: np)
                    }
                }
                c.put("scene", s.id, body)
                SceneSaveMark.mark(s.id)
            }.isSuccess
            done(ok); refresh()      // svar med en gang – oppdater etterpå
        }
    }

    /** Lagrer slik lampene står nå som en ny scene (med riktig hvittone, lest fra Bridge). */
    fun saveCurrentAsScene(r: Room, name: String, done: (Boolean) -> Unit) {
        if (demo.value || client == null) return saveScene(r, name, done)
        val c = client!!
        viewModelScope.launch {
            val ok = runCatching {
                c.post("scene", json("metadata" to json("name" to name.take(32)),
                    "group" to json("rid" to r.id, "rtype" to if (r.isZone) "zone" else "room"), "actions" to currentActions(r, c)))
            }.isSuccess
            done(ok); refresh()      // svar med en gang – oppdater etterpå
        }
    }

    fun deleteScene(s: Scene) {
        state.value = state.value.copy(scenes = state.value.scenes.filter { it.id != s.id })
        val c = client ?: return
        if (!demo.value) viewModelScope.launch { runCatching { c.delete("scene", s.id) } }
    }

    // ------------------------------------------------------------ demo
    fun startDemo() {
        demo.value = true; connected.value = true; adding.value = false
        val pal = listOf(0xFFFF4FA3, 0xFF8B5CF6, 0xFF3DDBD9, 0xFFFFA040, 0xFFFFE29A, 0xFF7CF5A8).map { Color(it) }
        val types = listOf("ceiling_round", "floor_shade", "up_and_down_up", "up_and_down_down", "pendant_round", "hue_lightstrip", "hue_play", "hue_go", "table_shade")
        val lights = (1..9).associate { i ->
            "l$i" to Light("l$i", if (i == 3) "Ensis ↑" else if (i == 4) "Ensis ↓" else "${tr0("Light")} $i", i <= 7, 70.0, pal[(i - 1) % pal.size], archetype = types[i - 1], device = if (i == 3 || i == 4) "demo-ensis" else "d$i")
        }
        state.value = HueState(
            rooms = listOf(Room("r1", tr0("Living room"), "living_room", "g1", listOf("l1", "l2", "l3", "l4")),
                           Room("r2", tr0("Kitchen"), "kitchen", "g2", listOf("l5", "l6", "l7")),
                           Room("r3", tr0("Bedroom"), "bedroom", "g3", listOf("l8", "l9"))),
            lights = lights, groupOn = mapOf("g1" to true, "g2" to true, "g3" to false), groupBri = mapOf("g1" to 70.0, "g2" to 60.0, "g3" to 40.0),
            scenes = listOf(Scene("s1", "Neon", "r1", listOf(pal[0], pal[1], pal[2])), Scene("s2", tr0("Relax"), "r1", listOf(pal[3], pal[4])),
                            Scene("s3", tr0("Concentrate"), "r2", listOf(Color.White, pal[2]))))
    }
}

private fun tr0(s: String) = no.hildrehyn.glowstudio.tr(s)

fun JSONArray.objs(): List<JSONObject> = (0 until length()).mapNotNull { optJSONObject(it) }

object ColorMath {
    fun xy(x: Double, y: Double): Color {
        val z = 1 - x - y; val Y = 1.0; val X = Y / max(y, 1e-4) * x; val Z = Y / max(y, 1e-4) * z
        var r = X * 1.656492 - Y * 0.354851 - Z * 0.255038
        var g = -X * 0.707196 + Y * 1.655397 + Z * 0.036152
        var b = X * 0.051713 - Y * 0.121364 + Z * 1.011530
        val m = maxOf(r, g, b, 1.0); r /= m; g /= m; b /= m
        fun gm(v: Double) = if (v <= 0.0031308) 12.92 * v else 1.055 * v.pow(1 / 2.4) - 0.055
        return Color(gm(r).coerceIn(0.0, 1.0).toFloat(), gm(g).coerceIn(0.0, 1.0).toFloat(), gm(b).coerceIn(0.0, 1.0).toFloat())
    }

    fun mirek(m: Double): Color {
        val t = ((m - 153) / (500 - 153)).coerceIn(0.0, 1.0)
        return Color(1f, (0.95 - 0.25 * t).toFloat(), (0.95 - 0.6 * t).toFloat())
    }

    fun hex(h: String): Color = Color(0xFF000000 or h.take(6).toLong(16))

    fun toHex(c: Color): String = "%02X%02X%02X".format((c.red * 255).toInt(), (c.green * 255).toInt(), (c.blue * 255).toInt())

    fun hexToXy(h: String): Pair<Double, Double> {
        val v = h.take(6).toLong(16)
        fun lin(c: Double) = if (c > 0.04045) ((c + 0.055) / 1.055).pow(2.4) else c / 12.92
        val r = lin(((v shr 16) and 255) / 255.0); val g = lin(((v shr 8) and 255) / 255.0); val b = lin((v and 255) / 255.0)
        val X = r * 0.664511 + g * 0.154324 + b * 0.162028
        val Y = r * 0.283881 + g * 0.668433 + b * 0.047685
        val Z = r * 0.000088 + g * 0.072310 + b * 0.986039
        val s = X + Y + Z
        return if (s > 0) Pair(X / s, Y / s) else Pair(0.3227, 0.329)
    }

    fun blend(cs: List<Color>): Color = if (cs.isEmpty()) Color(0xFFFFC773) else
        Color(cs.map { it.red }.average().toFloat(), cs.map { it.green }.average().toFloat(), cs.map { it.blue }.average().toFloat())
}
