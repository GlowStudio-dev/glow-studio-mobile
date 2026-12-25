package no.hildrehyn.glowstudio.hue

import android.content.Context
import android.util.Base64
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.launch
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.zip.Deflater
import java.util.zip.Inflater

/**
 * Det som manglet på telefonen i forhold til PC-appen: favoritter, scenekoder (GLOW1:…, samme som PC),
 * nytt navn og redigering av scener, dynamisk avspilling, kopier til alle rom, og lamper og rom
 * (flytt lampe, soner, nye rom og soner, slett).
 */
object Favorites {
    private fun p(ctx: Context) = ctx.getSharedPreferences("glow_favorites", Context.MODE_PRIVATE)
    // Compose-tilstand: Hjem oppdateres med en gang du stjernemerker en scene
    private var cache by androidx.compose.runtime.mutableStateOf<List<String>?>(null)
    fun ids(ctx: Context): List<String> = cache ?: p(ctx).getString("ids", "")!!.split(',').filter { it.isNotEmpty() }.also { cache = it }
    fun has(ctx: Context, id: String) = id in ids(ctx)
    fun toggle(ctx: Context, id: String) {
        val l = ids(ctx).toMutableList(); if (!l.remove(id)) l += id
        p(ctx).edit().putString("ids", l.joinToString(",")).apply(); cache = l
    }
}

object SceneShare {
    const val PREFIX = "GLOW1:"
    data class Lamp(val on: Boolean, val bri: Double, val hex: String?, val mirek: Double?)

    fun code(raw: JSONObject, name: String): String? {
        val lamps = JSONArray()
        for (a in (raw.optJSONArray("actions") ?: JSONArray()).objs().take(50)) {
            val act = a.optJSONObject("action") ?: JSONObject()
            val item = json("on" to (act.optJSONObject("on")?.optBoolean("on", true) ?: true),
                "bri" to Math.round(act.optJSONObject("dimming")?.optDouble("brightness", 70.0) ?: 70.0))
            val xy = act.optJSONObject("color")?.optJSONObject("xy")
            val mk = act.optJSONObject("color_temperature")?.optDouble("mirek")?.takeIf { !it.isNaN() }
            when {
                xy != null -> item.put("hex", ColorMath.toHex(ColorMath.xy(xy.optDouble("x"), xy.optDouble("y"))))
                mk != null -> item.put("mirek", mk.toInt())
                else -> item.put("hex", "FFD6A0")
            }
            lamps.put(item)
        }
        if (lamps.length() == 0) return null
        val obj = json("format" to "glowscene", "version" to 1, "name" to name.take(32), "speed" to raw.optDouble("speed", 0.4), "lamps" to lamps)
        val d = Deflater(9); d.setInput(obj.toString().toByteArray()); d.finish()
        val out = ByteArrayOutputStream(); val buf = ByteArray(4096)
        while (!d.finished()) out.write(buf, 0, d.deflate(buf))
        return PREFIX + Base64.encodeToString(out.toByteArray(), Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
    }

    fun decode(text: String): Pair<String, List<Lamp>>? = runCatching {
        val s = text.filter { !it.isWhitespace() }
        require(s.startsWith(PREFIX))
        val z = Base64.decode(s.removePrefix(PREFIX), Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
        val inf = Inflater(); inf.setInput(z)
        val out = ByteArrayOutputStream(); val buf = ByteArray(4096)
        while (!inf.finished()) { val n = inf.inflate(buf); if (n == 0 && (inf.needsInput() || inf.needsDictionary())) break; out.write(buf, 0, n) }
        val o = JSONObject(out.toString("UTF-8"))
        require(o.optString("format") == "glowscene")
        val lamps = (o.optJSONArray("lamps") ?: JSONArray()).objs().take(50).map { l ->
            Lamp(l.optBoolean("on", true), l.optDouble("bri", 70.0).coerceIn(1.0, 100.0),
                l.optString("hex").takeIf { it.length >= 6 }?.take(6)?.uppercase(), l.optDouble("mirek").takeIf { !it.isNaN() })
        }
        require(lamps.isNotEmpty())
        (o.optString("name").take(32).ifBlank { "Scene" }) to lamps
    }.getOrNull()
}

/** Én lampes innstilling i en scene (brukes av scene-redigering). */
data class SceneLamp(val hex: String, val bri: Double, val on: Boolean)

fun HueStore.rawScene(id: String, done: (JSONObject?) -> Unit) {
    val c = client ?: return done(null)
    viewModelScope.launch { done(runCatching { c.get("scene").first { it.optString("id") == id } }.getOrNull()) }
}

fun HueStore.recallDynamic(s: Scene) {
    recall(s)
    val c = client ?: return
    if (!demo.value) viewModelScope.launch { runCatching { c.put("scene", s.id, json("recall" to json("action" to "dynamic_palette"))) } }
}

fun HueStore.renameScene(s: Scene, name: String, done: (Boolean) -> Unit) {
    val clean = name.trim().take(32)
    if (clean.isEmpty()) return done(false)
    state.value = state.value.copy(scenes = state.value.scenes.map { if (it.id == s.id) it.copy(name = clean) else it })
    if (demo.value) return done(true)
    val c = client ?: return done(false)
    viewModelScope.launch { done(runCatching { c.put("scene", s.id, json("metadata" to json("name" to clean))) }.isSuccess) }
}

fun HueStore.copySceneEverywhere(s: Scene, done: (Int) -> Unit) {
    val st = state.value
    val here = st.scenes.filter { SceneSync.fold(it.name) == SceneSync.fold(s.name) }.map { it.group }.toSet()
    val targets = st.rooms.filter { it.id != s.group && it.id !in here && it.lightIds.isNotEmpty() }
    if (targets.isEmpty()) return done(0)
    var left = targets.size; var n = 0
    targets.forEach { r -> copyScene(s, r) { ok -> if (ok) n++; if (--left == 0) done(n) } }
}

fun HueStore.importShared(code: String, r: Room, done: (String?) -> Unit) {
    val (name, lamps) = SceneShare.decode(code) ?: return done(null)
    val drafts = state.value.lightsIn(r).sortedBy { it.name }.mapIndexed { i, l ->
        val src = lamps[i % lamps.size]
        l.id to ((src.hex ?: ColorMath.toHex(ColorMath.mirek(src.mirek ?: 370.0))) to (if (src.on) src.bri else 1.0))
    }.toMap()
    saveDrafts(r, name, drafts) { ok -> done(if (ok) name else null) }
}

/** Lagrer scene-redigeringen (lampe for lampe) på Bridgen. */
fun HueStore.saveSceneEdit(s: Scene, name: String, lamps: Map<String, SceneLamp>, done: (Boolean) -> Unit) {
    val clean = name.trim().take(32).ifEmpty { s.name }
    state.value = state.value.copy(scenes = state.value.scenes.map {
        if (it.id == s.id) it.copy(name = clean, colors = lamps.values.filter { l -> l.on }.map { l -> ColorMath.hex(l.hex) }.ifEmpty { it.colors }) else it
    })
    if (demo.value) return done(true)
    val c = client ?: return done(false)
    val st = state.value
    val acts = JSONArray()
    for ((id, d) in lamps) {
        val l = st.lights[id] ?: continue
        val a = json("on" to json("on" to d.on))
        if (d.on) {
            a.put("dimming", json("brightness" to d.bri.coerceIn(1.0, 100.0)))
            if (l.hasColor) { val (x, y) = ColorMath.hexToXy(d.hex); a.put("color", json("xy" to json("x" to x, "y" to y))) }
        }
        acts.put(json("target" to json("rid" to id, "rtype" to "light"), "action" to a))
    }
    viewModelScope.launch {
        val ok = runCatching { c.put("scene", s.id, json("metadata" to json("name" to clean), "actions" to acts)) }.isSuccess
        done(ok); refresh()      // svar med en gang – oppdater etterpå
    }
}

/** Forhåndsviser en lampe mens du redigerer en scene. */
fun HueStore.previewLamp(id: String, d: SceneLamp) {
    if (!d.on) { if (state.value.lights[id]?.on == true) toggleLight(id); return }
    if (state.value.lights[id]?.on == false) toggleLight(id)
    setLightHex(id, d.hex); setLight(id, d.bri)
}

// ---------------------------------------------------------------- lamper og rom
private fun JSONObject.kids(): List<JSONObject> = (optJSONArray("children") ?: JSONArray()).objs()
    .map { json("rid" to it.optString("rid"), "rtype" to it.optString("rtype")) }

fun HueStore.moveLight(id: String, target: String?, done: (Boolean) -> Unit) {
    val st = state.value
    val l = st.lights[id] ?: return done(false)
    if (demo.value) {
        state.value = st.copy(rooms = st.rooms.map { r ->
            when {
                r.isZone -> r
                r.id == target -> r.copy(lightIds = r.lightIds - id + id)
                else -> r.copy(lightIds = r.lightIds - id)
            }
        }); return done(true)
    }
    val c = client ?: return done(false)
    viewModelScope.launch {
        val ok = runCatching {
            val raw = c.get("room"); val ids = setOf(l.device, id)
            for (r in raw) {
                val rid = r.optString("id"); if (rid == target) continue
                val kids = r.kids()
                if (kids.any { it.optString("rid") in ids }) c.put("room", rid, json("children" to JSONArray(kids.filter { it.optString("rid") !in ids })))
            }
            if (target != null) raw.firstOrNull { it.optString("id") == target }?.let { r ->
                val kids = r.kids().filter { it.optString("rid") !in ids } +
                    (if (l.device.isEmpty()) json("rid" to id, "rtype" to "light") else json("rid" to l.device, "rtype" to "device"))
                c.put("room", target, json("children" to JSONArray(kids)))
            }
        }.isSuccess
        done(ok); refresh()      // svar med en gang – oppdater etterpå
    }
}

fun HueStore.setInZone(id: String, zone: String, member: Boolean, done: (Boolean) -> Unit) {
    val st = state.value
    if (demo.value) {
        state.value = st.copy(rooms = st.rooms.map { if (it.id == zone) it.copy(lightIds = (it.lightIds - id) + (if (member) listOf(id) else emptyList())) else it })
        return done(true)
    }
    val c = client ?: return done(false)
    viewModelScope.launch {
        val ok = runCatching {
            val z = c.get("zone").first { it.optString("id") == zone }
            val kids = z.kids().filter { it.optString("rid") != id } + (if (member) listOf(json("rid" to id, "rtype" to "light")) else emptyList())
            require(kids.isNotEmpty())
            c.put("zone", zone, json("children" to JSONArray(kids)))
        }.isSuccess
        done(ok); refresh()      // svar med en gang – oppdater etterpå
    }
}

fun HueStore.createGroup(zone: Boolean, name: String, archetype: String, lightIds: List<String>, done: (Boolean) -> Unit) {
    val clean = name.trim().take(32)
    if (clean.isEmpty() || (zone && lightIds.isEmpty())) return done(false)
    val st = state.value
    if (demo.value) {
        val base = if (zone) st.rooms else st.rooms.map { if (it.isZone) it else it.copy(lightIds = it.lightIds - lightIds.toSet()) }
        state.value = st.copy(rooms = base + Room("g" + System.nanoTime(), clean, archetype, null, lightIds, zone)); return done(true)
    }
    val c = client ?: return done(false)
    viewModelScope.launch {
        val ok = runCatching {
            val kids = JSONArray()
            if (zone) lightIds.forEach { kids.put(json("rid" to it, "rtype" to "light")) }
            else {
                // en lampe kan bare være i ett rom: ta den ut av det gamle først
                val ids = lightIds.flatMap { listOf(it, st.lights[it]?.device ?: "") }.filter { it.isNotEmpty() }.toSet()
                for (r in c.get("room")) {
                    val k = r.kids()
                    if (k.any { it.optString("rid") in ids }) c.put("room", r.optString("id"), json("children" to JSONArray(k.filter { it.optString("rid") !in ids })))
                }
                lightIds.mapNotNull { st.lights[it] }.map { l -> if (l.device.isEmpty()) "light" to l.id else "device" to l.device }.distinct()
                    .forEach { (t, rid) -> kids.put(json("rid" to rid, "rtype" to t)) }
            }
            c.post(if (zone) "zone" else "room", json("type" to if (zone) "zone" else "room", "metadata" to json("name" to clean, "archetype" to archetype), "children" to kids))
        }.isSuccess
        done(ok); refresh()      // svar med en gang – oppdater etterpå
    }
}

fun HueStore.renameGroup(r: Room, name: String, archetype: String, done: (Boolean) -> Unit) {
    val clean = name.trim().take(32)
    if (clean.isEmpty()) return done(false)
    state.value = state.value.copy(rooms = state.value.rooms.map { if (it.id == r.id) it.copy(name = clean, archetype = archetype) else it })
    if (demo.value) return done(true)
    val c = client ?: return done(false)
    viewModelScope.launch { done(runCatching { c.put(if (r.isZone) "zone" else "room", r.id, json("metadata" to json("name" to clean, "archetype" to archetype))) }.isSuccess) }
}

fun HueStore.deleteGroup(r: Room, done: (Boolean) -> Unit) {
    state.value = state.value.copy(rooms = state.value.rooms.filter { it.id != r.id }, scenes = state.value.scenes.filter { it.group != r.id })
    if (demo.value) return done(true)
    val c = client ?: return done(false)
    viewModelScope.launch { val ok = runCatching { c.delete(if (r.isZone) "zone" else "room", r.id) }.isSuccess; refresh(); done(ok) }
}

// ---------------------------------------------------------------- fargeharmoni i scenestudioet (som PC og iPhone)
enum class Harmony(val en: String) {
    STYLE("Style colours"), ANALOGOUS("Analogous"), COMPLEMENTARY("Complementary"), TRIAD("Triad"), MONO("Monochrome"), SURPRISE("Surprise me");

    companion object {
        private fun hsv(hex: String): FloatArray { val a = FloatArray(3); android.graphics.Color.colorToHSV(ColorMath.hex(hex).let { android.graphics.Color.rgb((it.red * 255).toInt(), (it.green * 255).toInt(), (it.blue * 255).toInt()) }, a); return a }
        private fun hex(h: Double, s: Double, v: Double = 1.0): String {
            val hh = (((h % 1.0) + 1.0) % 1.0 * 360).toFloat()
            val c = android.graphics.Color.HSVToColor(floatArrayOf(hh, s.coerceIn(0.0, 1.0).toFloat(), v.coerceIn(0.0, 1.0).toFloat()))
            return "%02X%02X%02X".format(c shr 16 and 255, c shr 8 and 255, c and 255)
        }

        fun palette(h: Harmony, mood: Mood, rnd: kotlin.random.Random): List<String> {
            val b = hsv(mood.colors.first()); val hue = b[0] / 360.0; val s = maxOf(b[1].toDouble(), 0.55)
            return when (h) {
                Harmony.STYLE -> mood.colors
                Harmony.ANALOGOUS -> listOf(-40.0, -20.0, 0.0, 20.0, 40.0).map { hex(hue + it / 360, s) }
                Harmony.COMPLEMENTARY -> listOf(hex(hue, s), hex(hue + 0.5, s), hex(hue + 0.04, s * 0.7), hex(hue + 0.54, s * 0.8), hex(hue - 0.04, s))
                Harmony.TRIAD -> (0 until 2).flatMap { j -> (0 until 3).map { k -> hex(hue + k / 3.0 + j * 0.03, s * (1 - j * 0.2)) } }.take(5)
                Harmony.MONO -> listOf(1.0, 0.85, 0.7, 0.55, 0.4).map { hex(hue, it) }
                Harmony.SURPRISE -> { val start = rnd.nextDouble(); val step = listOf(0.08, 0.15, 0.33, 0.5, 0.62).random(rnd)
                    (0 until 5).map { hex(start + it * step, 0.6 + rnd.nextDouble() * 0.4) } }
            }
        }

        /** Ett fargeutkast per lampe: (hex, lysstyrke). */
        fun drafts(lights: List<Light>, h: Harmony, mood: Mood, seed: Long): Map<String, Pair<String, Double>> {
            val rnd = kotlin.random.Random(seed)
            val cols = palette(h, mood, rnd).shuffled(rnd)
            val (lo, hi) = if (h == Harmony.STYLE) mood.briMin.toDouble() to mood.briMax.toDouble() else 25.0 to 90.0
            return lights.sortedBy { it.name }.mapIndexed { i, l ->
                l.id to (cols[i % cols.size] to (lo + (hi - lo) * rnd.nextDouble()).coerceIn(3.0, 100.0))
            }.toMap()
        }
    }
}


// ---------------------------------------------------------------- fargene ruller (dynamisk scene)
fun paletteFromActions(raw: JSONObject): JSONArray {
    val out = JSONArray()
    for (a in (raw.optJSONArray("actions") ?: JSONArray()).objs()) {
        val act = a.optJSONObject("action") ?: continue
        val xy = act.optJSONObject("color")?.optJSONObject("xy") ?: continue
        out.put(json("color" to json("xy" to xy), "dimming" to json("brightness" to (act.optJSONObject("dimming")?.optDouble("brightness", 70.0) ?: 70.0))))
        if (out.length() == 9) break
    }
    return out
}

/** Spiller av / stopper at fargene i scenen ruller. Har scenen ingen fargepalett, lages den av fargene i scenen. */
fun HueStore.toggleDynamic(s: Scene) {
    val play = !s.dynamic
    state.value = state.value.let { st -> st.copy(scenes = st.scenes.map { if (it.id == s.id) it.copy(dynamic = play) else if (it.group == s.group) it.copy(dynamic = false) else it }) }
    if (demo.value) return
    val c = client ?: return
    viewModelScope.launch {
        runCatching {
            if (play) {
                val raw = c.get("scene").first { it.optString("id") == s.id }
                if ((raw.optJSONObject("palette")?.optJSONArray("color")?.length() ?: 0) == 0) {
                    val pal = paletteFromActions(raw)
                    if (pal.length() > 0) c.put("scene", s.id, json("palette" to json("color" to pal, "dimming" to JSONArray(), "color_temperature" to JSONArray())))
                }
            }
            c.put("scene", s.id, json("recall" to json("action" to if (play) "dynamic_palette" else "active")))
        }
    }
}

data class DynamicSettings(val colors: List<String>, val speed: Double, val brightness: Double, val auto: Boolean)

fun HueStore.loadDynamic(s: Scene, done: (DynamicSettings) -> Unit) {
    val fallback = DynamicSettings(s.colors.map { ColorMath.toHex(it) }.let { if (it.size < 2) it + "8B5CF6" else it }, 0.4, 70.0, false)
    rawScene(s.id) { raw ->
        if (raw == null) return@rawScene done(fallback)
        val pal = raw.optJSONObject("palette")?.optJSONArray("color")?.takeIf { it.length() > 0 } ?: paletteFromActions(raw)
        val cols = pal.objs().mapNotNull { p -> p.optJSONObject("color")?.optJSONObject("xy")?.let { ColorMath.toHex(ColorMath.xy(it.optDouble("x"), it.optDouble("y"))) } }
        done(DynamicSettings(if (cols.size >= 2) cols else fallback.colors, raw.optDouble("speed", 0.4),
            pal.objs().firstOrNull()?.optJSONObject("dimming")?.optDouble("brightness", 70.0) ?: 70.0, raw.optBoolean("auto_dynamic", false)))
    }
}

/** Lagrer fargene som ruller, farten og om de skal rulle av seg selv når scenen velges. */
fun HueStore.saveDynamic(s: Scene, d: DynamicSettings, done: (Boolean) -> Unit) {
    state.value = state.value.copy(scenes = state.value.scenes.map { if (it.id == s.id) it.copy(colors = d.colors.map { h -> ColorMath.hex(h) }) else it })
    if (demo.value) return done(true)
    val c = client ?: return done(false)
    viewModelScope.launch {
        done(runCatching {
            val pal = JSONArray()
            d.colors.take(9).forEach { h -> val (x, y) = ColorMath.hexToXy(h); pal.put(json("color" to json("xy" to json("x" to x, "y" to y)), "dimming" to json("brightness" to d.brightness.coerceIn(1.0, 100.0)))) }
            c.put("scene", s.id, json("palette" to json("color" to pal, "dimming" to JSONArray(), "color_temperature" to JSONArray()),
                "speed" to d.speed.coerceIn(0.0, 1.0), "auto_dynamic" to d.auto))
            if (s.dynamic) c.put("scene", s.id, json("recall" to json("action" to "dynamic_palette")))
        }.isSuccess)
    }
}
