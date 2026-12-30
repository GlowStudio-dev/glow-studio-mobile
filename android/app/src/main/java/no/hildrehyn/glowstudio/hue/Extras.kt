package no.hildrehyn.glowstudio.hue

import android.content.Context
import android.graphics.Bitmap
import androidx.compose.ui.graphics.Color
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.launch
import no.hildrehyn.glowstudio.plan.PlanJson
import no.hildrehyn.glowstudio.tr
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.math.*

/**
 * Ekstrafunksjoner – samme som PC- og iPhone-appen: ferie-modus, scene fra bilde, smart fargefordeling,
 * lampeveiviser (oppstart, bytt ut lampe, hvitt lys, finn lamper), gradient-lamper, Hue-appens automasjoner,
 * kopiering av scener mellom rom og nytt navn på lamper.
 */
object Extras {
    const val VACATION_TAG = "Glow Studio ferie"

    fun randomLocaltime(h: Int, m: Int, spread: Int): String {
        val s = spread.coerceIn(0, 90)
        var out = "W127/T%02d:%02d:00".format(h, m)
        if (s > 0) out += "A%02d:%02d:00".format(s / 60, s % 60)
        return out
    }

    fun vacationBodies(groups: List<String>, key: String, on: Pair<Int, Int>, off: Pair<Int, Int>, spread: Int): List<JSONObject> =
        groups.flatMapIndexed { i, g ->
            val start = (on.first * 60 + on.second + (i * 7) % 40) % 1440        // hvert rom litt forskjellig
            val stop = (off.first * 60 + off.second + (i * 11) % 45) % 1440
            listOf(
                json("name" to "Ferie på ${i + 1}", "description" to VACATION_TAG, "status" to "enabled", "autodelete" to false,
                    "command" to json("address" to "/api/$key/groups/$g/action", "method" to "PUT",
                        "body" to json("on" to true, "bri" to 178, "ct" to 370, "transitiontime" to 20)),
                    "localtime" to randomLocaltime(start / 60, start % 60, spread)),
                json("name" to "Ferie av ${i + 1}", "description" to VACATION_TAG, "status" to "enabled", "autodelete" to false,
                    "command" to json("address" to "/api/$key/groups/$g/action", "method" to "PUT",
                        "body" to json("on" to false, "transitiontime" to 30)),
                    "localtime" to randomLocaltime(stop / 60, stop % 60, spread)))
        }

    fun vacationIds(s: JSONObject): List<String> = s.keys().asSequence().filter { s.optJSONObject(it)?.optString("description") == VACATION_TAG }.toList()

    fun vacationGroups(s: JSONObject): List<String> = vacationIds(s).mapNotNull { id ->
        val addr = s.optJSONObject(id)?.optJSONObject("command")?.optString("address") ?: return@mapNotNull null
        Regex("/groups/(\\w+)/action").find(addr)?.groupValues?.get(1)
    }.distinct()

    // ---- scene fra bilde
    fun imagePalette(src: Bitmap, n: Int = 5): List<String> {
        val bmp = Bitmap.createScaledBitmap(src, 64, 64, true)
        val px = ArrayList<DoubleArray>()
        for (y in 0 until bmp.height) for (x in 0 until bmp.width) {
            val c = bmp.getPixel(x, y)
            val r = (c shr 16 and 255).toDouble(); val g = (c shr 8 and 255).toDouble(); val b = (c and 255).toDouble()
            if (maxOf(r, g, b) / 255 < 0.12) continue
            px += doubleArrayOf(r, g, b)
        }
        return palette(px, n)
    }

    private fun d(a: DoubleArray, b: DoubleArray) = (a[0] - b[0]).pow(2) + (a[1] - b[1]).pow(2) + (a[2] - b[2]).pow(2)

    fun palette(px: List<DoubleArray>, n: Int): List<String> {
        if (px.isEmpty()) return listOf("FFC46B")
        val rnd = java.util.Random(1)
        val centers = mutableListOf(px[0])
        while (centers.size < minOf(n, px.size)) {
            val dist = px.map { p -> centers.minOf { d(p, it) } }
            var x = rnd.nextDouble() * maxOf(1.0, dist.sum())
            var pick = px.last()
            for ((p, dd) in px.zip(dist)) { x -= dd; if (x <= 0) { pick = p; break } }
            centers += pick
        }
        var groups = List(centers.size) { mutableListOf<DoubleArray>() }
        repeat(12) {
            groups = List(centers.size) { mutableListOf() }
            for (p in px) groups[centers.indices.minBy { d(p, centers[it]) }].add(p)
            for (i in centers.indices) if (groups[i].isNotEmpty())
                centers[i] = DoubleArray(3) { j -> groups[i].sumOf { it[j] } / groups[i].size }
        }
        val scored = centers.indices.map { i ->
            val c = centers[i]
            val hsv = FloatArray(3)
            android.graphics.Color.RGBToHSV(c[0].toInt(), c[1].toInt(), c[2].toInt(), hsv)
            val s = hsv[1].toDouble()
            val col = android.graphics.Color.HSVToColor(floatArrayOf(hsv[0], minOf(1f, (s * 1.25 + 0.1).toFloat()), 1f))
            (groups[i].size * (0.35 + s)) to "%06X".format(col and 0xFFFFFF)
        }.sortedByDescending { it.first }
        val out = mutableListOf<String>()
        for ((_, hx) in scored) { val v = rgb(hx); if (out.all { d(rgb(it), v) > 1600 }) out += hx }
        return out.take(n)
    }

    fun rgb(h: String): DoubleArray { val v = h.take(6).toLong(16); return doubleArrayOf((v shr 16 and 255).toDouble(), (v shr 8 and 255).toDouble(), (v and 255).toDouble()) }

    fun lerp(a: String, b: String, t: Double): String {
        val x = rgb(a); val y = rgb(b); val k = t.coerceIn(0.0, 1.0)
        return "%02X%02X%02X".format((x[0] + (y[0] - x[0]) * k).roundToInt(), (x[1] + (y[1] - x[1]) * k).roundToInt(), (x[2] + (y[2] - x[2]) * k).roundToInt())
    }

    private fun hue(h: String): Float { val c = rgb(h); val hsv = FloatArray(3); android.graphics.Color.RGBToHSV(c[0].toInt(), c[1].toInt(), c[2].toInt(), hsv); return hsv[0] }

    /** {lampe: (farge, lysstyrke)} fra en fargeliste. */
    fun paletteDrafts(lights: List<Light>, colors: List<String>, brightness: Double = 70.0): Map<String, Pair<String, Double>> {
        val cols = colors.ifEmpty { listOf("FFC46B") }
        return lights.sortedBy { it.name }.mapIndexed { i, l -> l.id to (cols[i % cols.size] to brightness) }.toMap()
    }

    // ---- smart fargefordeling (etter Min bolig)
    fun lampPositions(ctx: Context): Map<String, Pair<Double, Double>> = runCatching {
        val p = PlanJson.parse(File(ctx.filesDir, "home_plan.json").readText())
        p.floors.flatMap { f -> f.lamps.map { it.lid to (it.x to it.y) } }.toMap()
    }.getOrDefault(emptyMap())

    fun spatial(drafts: Map<String, Pair<String, Double>>, pos: Map<String, Pair<Double, Double>>): Map<String, Pair<String, Double>> {
        val placed = drafts.keys.filter { it in pos }
        if (placed.size < 2) return drafts
        val xs = placed.map { pos[it]!!.first }; val ys = placed.map { pos[it]!!.second }
        val cx = xs.average(); val cy = ys.average()
        var sxx = 0.0; var syy = 0.0; var sxy = 0.0
        for ((x, y) in xs.zip(ys)) { sxx += (x - cx).pow(2); syy += (y - cy).pow(2); sxy += (x - cx) * (y - cy) }
        val ang = 0.5 * atan2(2 * sxy, sxx - syy)
        val proj = placed.associateWith { (pos[it]!!.first - cx) * cos(ang) + (pos[it]!!.second - cy) * sin(ang) }
        val lo = proj.values.min(); val hi = proj.values.max()
        val cols = placed.map { drafts[it]!!.first }.distinct().sortedBy { hue(it) }
        val out = drafts.toMutableMap()
        for (l in placed) {
            val t = if (hi == lo) 0.0 else (proj[l]!! - lo) / (hi - lo)
            val hx = if (cols.size == 1) cols[0] else {
                val p = t * (cols.size - 1); val i = minOf(cols.size - 2, p.toInt()); lerp(cols[i], cols[i + 1], p - i)
            }
            out[l] = hx to drafts[l]!!.second
        }
        return out
    }

    // ---- Hue-appens automasjoner
    data class HueAutomation(val id: String, val name: String, val kind: String?, val enabled: Boolean, val group: String?, val time: String,
                             val groups: Int = 1, val days: Set<Int> = (0..6).toSet(), val sun: Boolean = false,
                             val refs: Map<String, Set<String>> = emptyMap(), val sunEditable: Boolean = false)

    /** Alt automasjonen peker på: rtype -> id-er (rom, soner, lamper, scener). */
    fun references(v: Any?, out: MutableMap<String, MutableSet<String>> = mutableMapOf()): MutableMap<String, MutableSet<String>> {
        when (v) {
            is JSONObject -> {
                if (v.has("rid") && v.has("rtype")) out.getOrPut(v.optString("rtype")) { mutableSetOf() } += v.optString("rid")
                v.keys().forEach { references(v.opt(it), out) }
            }
            is JSONArray -> for (i in 0 until v.length()) references(v.opt(i), out)
        }
        return out
    }

    /** Hue-appens egne typenavn, oversatt. null = intern eller ukjent (vises ikke som type). */
    fun scriptName(raw: String) = when (raw.lowercase()) {
        "basic goto scene" -> tr("Scene at a set time")
        "schedule" -> tr("Schedule")
        "natural light" -> tr("Natural light")
        "coming home" -> tr("Coming home")
        "leaving home" -> tr("Leaving home")
        "timers", "countdown timer" -> tr("Timer")
        "lights out" -> tr("Lights off")
        else -> null
    }

    /** Hue sine interne automasjoner som ikke skal vises (f.eks. lyset etter Entertainment-strømming). */
    fun isInternal(script: String, name: String): Boolean {
        val s = script.lowercase(); val n = name.lowercase()
        return "streaming" in s || "streaming" in n || ("_" in n && " " !in n)
    }

    fun timeText(tp: JSONObject?): String = when (tp?.optString("type")) {
        "time" -> tp.optJSONObject("time")?.let { "%02d:%02d".format(it.optInt("hour"), it.optInt("minute")) } ?: ""
        "sunset", "sunrise" -> {
            val off = tp.optJSONObject("offset")?.optInt("minutes") ?: 0
            (if (tp.optString("type") == "sunset") tr("Sunset") else tr("Sunrise")) + if (off != 0) " ${if (off > 0) "+" else "−"}${abs(off)} min" else ""
        }
        else -> ""
    }

    private val weekdays = listOf("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")

    fun hueAutomations(inst: List<JSONObject>, scripts: List<JSONObject>): List<HueAutomation> = inst.mapNotNull { i ->
        val cfg = i.optJSONObject("configuration") ?: JSONObject()
        if (cfg.has("device") || cfg.has("source") || cfg.has("motion_sensor")) return@mapNotNull null
        val sname = scripts.firstOrNull { it.optString("id") == i.optString("script_id") }?.optJSONObject("metadata")?.optString("name") ?: ""
        val ln = sname.lowercase()
        if ("wake" in ln || "sleep" in ln || ln.startsWith("timer")) return@mapNotNull null
        val iname = i.optJSONObject("metadata")?.optString("name") ?: ""
        if (isInternal(sname, iname)) return@mapNotNull null
        val groups = (cfg.optJSONArray("where") ?: JSONArray()).objs().mapNotNull { it.optJSONObject("group")?.optString("rid") }
        val wh = cfg.optJSONObject("when") ?: cfg.optJSONObject("when_extended") ?: JSONObject()
        val start = wh.optJSONObject("time_point") ?: wh.optJSONObject("start_at")?.optJSONObject("time_point")
        val end = wh.optJSONObject("end_at")?.optJSONObject("time_point")
        var time = timeText(start)
        val et = timeText(end)
        if (et.isNotEmpty()) time += (if (time.isEmpty()) "" else " – ") + et
        val days = (wh.optJSONArray("recurrence_days") ?: JSONArray()).let { a -> (0 until a.length()).mapNotNull { weekdays.indexOf(a.optString(it)).takeIf { d -> d >= 0 } } }.toSet()
        val sun = listOf(start, end).any { it?.optString("type") in setOf("sunset", "sunrise") }
        HueAutomation(i.optString("id"), iname.ifEmpty { scriptName(sname) ?: tr("Hue automation") }, scriptName(sname), i.optBoolean("enabled", true),
            groups.firstOrNull(), time, maxOf(1, groups.size), days.ifEmpty { (0..6).toSet() }, sun, references(cfg),
            sunEditable = ln == "schedule" && cfg.has("when_extended") && cfg.has("what"))
    }

    val powerupPresets = listOf("powerfail" to "As before the power cut (same colour and brightness)", "last_on_state" to "Off or on as before", "safety" to "Normal white light (Hue default)")

    fun replacePlan(scenes: List<JSONObject>, old: String, new: String): List<Pair<String, JSONArray>> = scenes.mapNotNull { s ->
        val acts = (s.optJSONArray("actions") ?: JSONArray()).objs()
        val o = acts.firstOrNull { it.optJSONObject("target")?.optString("rid") == old } ?: return@mapNotNull null
        val out = JSONArray()
        acts.filter { val r = it.optJSONObject("target")?.optString("rid"); r != old && r != new }.forEach { out.put(it) }
        out.put(json("target" to json("rid" to new, "rtype" to "light"), "action" to (o.optJSONObject("action") ?: JSONObject())))
        s.optString("id") to out
    }

    fun serials(text: String) = Regex("[0-9A-Fa-f]{6}").findAll(text).map { it.value.uppercase() }.distinct().take(10).toList()
}

// ------------------------------------------------------------ HueStore: handlingene
fun HueStore.vacationStatus(done: (List<String>) -> Unit) {
    if (demo.value) { done(demoVacation); return }
    val c = client ?: return done(emptyList())
    viewModelScope.launch { done(runCatching { Extras.vacationGroups(c.v1("GET", "/schedules") as JSONObject) }.getOrDefault(emptyList())) }
}

fun HueStore.startVacation(rooms: List<Room>, on: Pair<Int, Int>, off: Pair<Int, Int>, spread: Int, done: (Boolean) -> Unit) {
    val nums = rooms.mapNotNull { it.idV1?.substringAfterLast('/') }
    if (demo.value) { demoVacation = nums; done(true); return }
    val c = client ?: return done(false)
    val key = c.info.key
    viewModelScope.launch {
        val ok = runCatching {
            (c.v1("GET", "/schedules") as? JSONObject)?.let { s -> Extras.vacationIds(s).forEach { c.v1("DELETE", "/schedules/$it") } }
            Extras.vacationBodies(nums, key, on, off, spread).forEach { c.v1("POST", "/schedules", it) }
        }.isSuccess
        done(ok)
    }
}

fun HueStore.stopVacation(done: () -> Unit) {
    if (demo.value) { demoVacation = emptyList(); done(); return }
    val c = client ?: return done()
    viewModelScope.launch {
        runCatching { (c.v1("GET", "/schedules") as? JSONObject)?.let { s -> Extras.vacationIds(s).forEach { c.v1("DELETE", "/schedules/$it") } } }
        done()
    }
}

fun HueStore.loadHueAutomations(done: (List<Extras.HueAutomation>) -> Unit) {
    if (demo.value) {
        done(listOf(Extras.HueAutomation("demo-ute", tr("Outdoor lights"), tr("Scene at a set time"), true, state.value.rooms.firstOrNull()?.id, tr("Sunset") + " −15 min")))
        return
    }
    val c = client ?: return done(emptyList())
    viewModelScope.launch {
        done(runCatching { Extras.hueAutomations(c.get("behavior_instance"), runCatching { c.get("behavior_script") }.getOrDefault(emptyList())) }.getOrDefault(emptyList()))
    }
}

fun HueStore.setHueAutomation(id: String, enabled: Boolean) {
    val c = client ?: return
    if (!demo.value) viewModelScope.launch { runCatching { c.put("behavior_instance", id, json("enabled" to enabled)) } }
}

// ------------------------------------------------------------ sol opp / ned (Hue-skriptet «Schedule», som Utelys)
data class SunPoint(val kind: String = "sunset", val hour: Int = 22, val minute: Int = 0, val offset: Int = 0)
data class SunPlan(val name: String = "", val groupId: String = "", val sceneId: String = "", val start: SunPoint = SunPoint(),
                   val end: SunPoint? = SunPoint("sunrise"), val days: Set<Int> = (0..6).toSet())

/** Øker når en automasjon er lagret – listene henter på nytt. */
object HueAutoTick { val tick = kotlinx.coroutines.flow.MutableStateFlow(0) }

private val sunWeek = listOf("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")
private fun timePoint(p: SunPoint): JSONObject =
    if (p.kind == "time") JSONObject().put("type", "time").put("time", JSONObject().put("hour", p.hour).put("minute", p.minute))
    else JSONObject().put("type", p.kind).also { if (p.offset != 0) it.put("offset", JSONObject().put("minutes", p.offset)) }
private fun sunPoint(tp: JSONObject?): SunPoint? = tp?.optString("type")?.takeIf { it.isNotEmpty() }?.let { k ->
    val t = tp.optJSONObject("time") ?: JSONObject()
    SunPoint(k, t.optInt("hour", 22), t.optInt("minute", 0), tp.optJSONObject("offset")?.optInt("minutes", 0) ?: 0)
}

fun HueStore.loadSunPlan(id: String, done: (SunPlan?) -> Unit) {
    val c = client ?: return done(null)
    viewModelScope.launch {
        done(runCatching {
            val inst = c.get("behavior_instance").first { it.optString("id") == id }
            val cfg = inst.optJSONObject("configuration") ?: JSONObject()
            val what = cfg.optJSONArray("what")?.optJSONObject(0) ?: JSONObject()
            val w = cfg.optJSONObject("when_extended") ?: JSONObject()
            val rd = w.optJSONArray("recurrence_days") ?: JSONArray()
            val days = (0 until rd.length()).mapNotNull { sunWeek.indexOf(rd.optString(it)).takeIf { d -> d >= 0 } }.toSet()
            SunPlan(inst.optJSONObject("metadata")?.optString("name")?.trim() ?: "",
                what.optJSONObject("group")?.optString("rid") ?: "", what.optJSONObject("recall")?.optString("rid") ?: "",
                sunPoint(w.optJSONObject("start_at")?.optJSONObject("time_point")) ?: SunPoint(),
                sunPoint(w.optJSONObject("end_at")?.optJSONObject("time_point")), days.ifEmpty { (0..6).toSet() })
        }.getOrNull())
    }
}

/** Lagrer på Bridge (virker selv om telefonen er av, og vises i Hue-appen). id = null: ny. */
fun HueStore.saveSunPlan(p: SunPlan, id: String?, done: (String?) -> Unit) {
    val c = client ?: return done(tr("Could not save"))
    val g = state.value.rooms.firstOrNull { it.id == p.groupId } ?: return done(tr("Could not save"))
    viewModelScope.launch {
        val r = runCatching {
            val cfg = if (id != null) c.get("behavior_instance").first { it.optString("id") == id }.optJSONObject("configuration") ?: JSONObject() else JSONObject()
            val ref = JSONObject().put("rid", g.id).put("rtype", if (g.isZone) "zone" else "room")
            cfg.put("where", JSONArray().put(JSONObject().put("group", ref)))
            cfg.put("what", JSONArray().put(JSONObject().put("group", JSONObject(ref.toString()))
                .put("recall", JSONObject().put("rid", p.sceneId).put("rtype", "scene"))))
            val w = cfg.optJSONObject("when_extended") ?: JSONObject()
            w.put("start_at", JSONObject().put("time_point", timePoint(p.start)))
            if (p.end != null) w.put("end_at", JSONObject().put("time_point", timePoint(p.end))) else w.remove("end_at")
            w.put("recurrence_days", JSONArray(p.days.sorted().map { sunWeek[it] }))
            cfg.put("when_extended", w); cfg.remove("when")
            val meta = JSONObject().put("name", p.name)
            if (id != null) c.put("behavior_instance", id, JSONObject().put("configuration", cfg).put("metadata", meta))
            else {
                val sid = c.get("behavior_script").firstOrNull { it.optJSONObject("metadata")?.optString("name")?.lowercase() == "schedule" }?.optString("id")
                    ?: error(tr("Could not find the Hue schedule on the Bridge."))
                c.post("behavior_instance", JSONObject().put("type", "behavior_instance").put("script_id", sid).put("enabled", true)
                    .put("metadata", meta).put("configuration", cfg))
            }
        }
        if (r.isSuccess) HueAutoTick.tick.value++
        done(r.exceptionOrNull()?.let { it.message ?: tr("Could not save") })
    }
}

/** Bytter scenen en Hue-automasjon slår på (f.eks. i Utelys) – overalt i oppsettet der den gamle står. */
fun HueStore.setHueAutomationScene(id: String, from: String, to: String, done: (Boolean) -> Unit) {
    val c = client ?: return done(false)
    if (demo.value) return done(true)
    viewModelScope.launch {
        done(runCatching {
            val inst = c.get("behavior_instance").first { it.optString("id") == id }
            fun swap(v: Any?): Any? = when (v) {
                is JSONObject -> {
                    if (v.optString("rtype") == "scene" && v.optString("rid") == from) JSONObject(v.toString()).put("rid", to)
                    else JSONObject().also { o -> v.keys().forEach { k -> o.put(k, swap(v.get(k))) } }
                }
                is JSONArray -> JSONArray().also { a -> for (i in 0 until v.length()) a.put(swap(v.get(i))) }
                else -> v
            }
            c.put("behavior_instance", id, JSONObject().put("configuration", swap(inst.getJSONObject("configuration"))))
        }.isSuccess)
    }
}

/** Kopierer en scene inn i et annet rom/en annen sone: fargene fordeles på lampene der. */
fun HueStore.copyScene(s: Scene, to: Room, done: (Boolean) -> Unit) {
    val targets = state.value.lightsIn(to).sortedBy { it.name }
    if (targets.isEmpty()) return done(false)
    if (demo.value) {
        state.value = state.value.copy(scenes = state.value.scenes + Scene("s" + System.nanoTime(), s.name, to.id, s.colors)); done(true); return
    }
    val c = client ?: return done(false)
    viewModelScope.launch {
        val ok = runCatching {
            val raw = c.get("scene").first { it.optString("id") == s.id }
            var src = (raw.optJSONArray("actions") ?: JSONArray()).objs().mapNotNull { it.optJSONObject("action") }
            if (src.isEmpty()) src = (raw.optJSONObject("palette")?.optJSONArray("color") ?: JSONArray()).objs().mapNotNull { p ->
                p.optJSONObject("color")?.let { json("on" to json("on" to true), "color" to it, "dimming" to (p.optJSONObject("dimming") ?: json("brightness" to 70))) }
            }
            require(src.isNotEmpty())
            // lamper som også er i kildescenen, beholder sin egen innstilling; lyser de fleste likt (Slapp av med
            // Ensis up i lilla), får de andre den fargen – den ene som skiller seg ut, kopieres ikke. Som på PC-en.
            val perLamp = (raw.optJSONArray("actions") ?: JSONArray()).objs().mapNotNull { x ->
                val rid = x.optJSONObject("target")?.optString("rid"); val a = x.optJSONObject("action")
                if (rid.isNullOrEmpty() || a == null) null else rid to a
            }.toMap()
            val main = SceneSync.mainAction(src)
            val actions = JSONArray()
            targets.forEachIndexed { i, l ->
                val a = JSONObject((perLamp[l.id] ?: main ?: src[i % src.size]).toString())
                if (a.has("color") && !l.hasColor) { a.remove("color"); if (l.hasCT) a.put("color_temperature", json("mirek" to 370)) }
                if (a.has("color_temperature") && !l.hasCT) a.remove("color_temperature")
                a.remove("gradient"); a.remove("effects")
                actions.put(json("target" to json("rid" to l.id, "rtype" to "light"), "action" to a))
            }
            val body = json("type" to "scene", "metadata" to json("name" to s.name.take(32)),
                "group" to json("rid" to to.id, "rtype" to if (to.isZone) "zone" else "room"), "actions" to actions)
            raw.optJSONObject("palette")?.let { cleanPalette(it) }?.let { p ->
                body.put("palette", p); body.put("speed", raw.optDouble("speed", 0.4))
            }
            c.post("scene", body)
        }.isSuccess
        refresh(); done(ok)
    }
}

/** Lagrer en scene fra fargeutkast (scene fra bilde). */
fun HueStore.saveDrafts(r: Room, name: String, drafts: Map<String, Pair<String, Double>>, done: (Boolean) -> Unit) {
    val st = state.value
    // vis fargene på lampene først, så lagres scenen ut fra dem
    drafts.forEach { (id, d) -> setLightHex(id, d.first); setLight(id, d.second) }
    if (demo.value) {
        state.value = state.value.copy(scenes = st.scenes + Scene("s" + System.nanoTime(), name, r.id, drafts.values.map { ColorMath.hex(it.first) }))
        done(true); return
    }
    val c = client ?: return done(false)
    val actions = JSONArray()
    for (l in st.lightsIn(r)) {
        val d = drafts[l.id] ?: continue
        val act = json("on" to json("on" to true), "dimming" to json("brightness" to d.second.coerceIn(1.0, 100.0)))
        if (l.hasColor) { val (x, y) = ColorMath.hexToXy(d.first); act.put("color", json("xy" to json("x" to x, "y" to y))) }
        else if (l.hasCT) act.put("color_temperature", json("mirek" to 370))
        actions.put(json("target" to json("rid" to l.id, "rtype" to "light"), "action" to act))
    }
    viewModelScope.launch {
        val ok = runCatching {
            val id = c.post("scene", json("type" to "scene", "metadata" to json("name" to name.take(32)),
                "group" to json("rid" to r.id, "rtype" to if (r.isZone) "zone" else "room"), "actions" to actions))
            c.put("scene", id, json("recall" to json("action" to "active")))
        }.isSuccess
        refresh(); done(ok)
    }
}

fun HueStore.setPowerup(ids: List<String>, preset: String, done: (Boolean) -> Unit) {
    if (demo.value) return done(true)
    val c = client ?: return done(false)
    viewModelScope.launch {
        done(runCatching { ids.filter { state.value.lights[it]?.powerup == true }.forEach { c.put("light", it, json("powerup" to json("preset" to preset))) } }.isSuccess)
    }
}

fun HueStore.setWhite(ids: List<String>, daylight: Boolean) {
    for (id in ids) {
        val l = state.value.lights[id] ?: continue
        val m = (if (daylight) 182.0 else 454.0).coerceIn(l.mirekMin, l.mirekMax)
        val bri = if (daylight) 100.0 else 60.0
        val body = json("on" to json("on" to true), "dimming" to json("brightness" to bri))
        if (l.hasCT) body.put("color_temperature", json("mirek" to m.roundToInt()))
        viewModelScope.launch { runCatching { writeLight(id, body, ColorMath.mirek(m), bri) } }
    }
}

fun HueStore.replaceLight(old: String, new: String, done: (Boolean) -> Unit) {
    val st = state.value
    val o = st.lights[old] ?: return done(false); val n = st.lights[new] ?: return done(false)
    if (old == new) return done(false)
    if (demo.value) { state.value = st.copy(lights = st.lights + (new to n.copy(name = o.name))); done(true); return }
    val c = client ?: return done(false)
    viewModelScope.launch {
        val ok = runCatching {
            Extras.replacePlan(c.get("scene"), old, new).forEach { (sid, acts) -> c.put("scene", sid, json("actions" to acts)) }
            val room = st.rooms.firstOrNull { !it.isZone && old in it.lightIds }
            if (room != null && new !in room.lightIds && n.device.isNotEmpty()) {
                val raw = c.get("room").first { it.optString("id") == room.id }
                val ch = raw.optJSONArray("children") ?: JSONArray()
                if (ch.objs().none { it.optString("rid") == n.device }) { ch.put(json("rid" to n.device, "rtype" to "device")); c.put("room", room.id, json("children" to ch)) }
            }
            if (o.device.isNotEmpty()) runCatching { c.put("device", o.device, json("metadata" to json("name" to "${o.name} (${tr("old")})".take(32)))) }
            if (n.device.isNotEmpty()) c.put("device", n.device, json("metadata" to json("name" to o.name.take(32))))
        }.isSuccess
        refresh(); done(ok)
    }
}

/** QR-koden på Hue-produkter: «HUE:Z:<installasjonskode> M:<MAC> D:<serienummer> …». */
data class HueQR(val raw: String, val installCode: String?, val mac: String?, val serial: String?) { val key get() = mac ?: serial ?: raw }

fun parseHueQR(text: String): HueQR? {
    val t = text.uppercase()
    if (!t.startsWith("HUE:")) return null
    fun field(k: String) = Regex("(^|[ :])$k:([0-9A-F]+)").find(t)?.groupValues?.get(2)
    val q = HueQR(text, field("Z"), field("M"), field("D")?.takeIf { it.length == 6 })
    return if (q.installCode != null || q.serial != null) q else null
}

fun HueStore.searchLights(serials: List<String>, qr: List<HueQR> = emptyList(), done: (Boolean) -> Unit) {
    if (demo.value) return done(true)
    val c = client ?: return done(false)
    viewModelScope.launch {
        done(runCatching {
            val d = c.get("zigbee_device_discovery").first()
            val codes = (serials + qr.mapNotNull { it.serial }).distinct().take(10)
            val action = json("action_type" to "search")
            if (codes.isNotEmpty()) action.put("search_codes", JSONArray(codes))
            val ics = qr.mapNotNull { q -> if (q.mac == null || q.installCode == null) null
                else JSONObject().put("mac_address", q.mac.lowercase().chunked(2).joinToString(":")).put("ic", q.installCode) }
            // Installasjonskoden fra QR-koden lar Bridge koble til produktet sikkert (Zigbee 3.0).
            // Eldre Bridge-programvare kjenner ikke feltet – da søker vi med serienumrene alene.
            val sentWithIc = ics.isNotEmpty() && runCatching {
                c.put("zigbee_device_discovery", d.optString("id"), json("action" to JSONObject(action.toString()).put("install_codes", JSONArray(ics))))
            }.isSuccess
            if (!sentWithIc) c.put("zigbee_device_discovery", d.optString("id"), json("action" to action))
        }.isSuccess)
    }
}

fun HueStore.touchlink(done: (Boolean) -> Unit) {
    if (demo.value) return done(true)
    val c = client ?: return done(false)
    viewModelScope.launch { done(runCatching { c.v1("PUT", "/config", json("touchlink" to true)) }.isSuccess) }
}

fun HueStore.setGradient(id: String, colors: List<Color>) {
    val l = state.value.lights[id] ?: return
    if (l.gradientPoints < 2 || colors.size < 2) return
    val cols = colors.take(l.gradientPoints)
    state.value = state.value.copy(lights = state.value.lights + (id to l.copy(gradient = cols, color = cols.first(), on = true)))
    val c = client ?: return
    if (demo.value) return
    val pts = JSONArray()
    cols.forEach { col -> val (x, y) = ColorMath.hexToXy(ColorMath.toHex(col)); pts.put(json("color" to json("xy" to json("x" to x, "y" to y)))) }
    viewModelScope.launch { runCatching { c.put("light", id, json("on" to json("on" to true), "gradient" to json("points" to pts))) } }
}

/** Nytt navn på en lampe – lagres på lampen, og på enheten når den bare har denne ene lampen. */
fun HueStore.renameLight(id: String, name: String, done: (Boolean) -> Unit) {
    val clean = name.trim().take(32)
    val st = state.value
    val l = st.lights[id] ?: return done(false)
    if (clean.isEmpty()) return done(false)
    state.value = st.copy(lights = st.lights + (id to l.copy(name = clean)))
    if (demo.value) return done(true)
    val c = client ?: return done(false)
    viewModelScope.launch {
        // Navnet eies av enheten (slik Hue-appen gjør det); nyere Bridger godtar ikke navn på selve lampen
        val single = l.device.isNotEmpty() && st.lights.values.count { it.device == l.device } <= 1
        val devOk = single && runCatching { c.put("device", l.device, json("metadata" to json("name" to clean))) }.isSuccess
        val lightOk = runCatching { c.put("light", id, json("metadata" to json("name" to clean))) }.isSuccess
        done(devOk || lightOk)
    }
}

fun HueState.roomOf(lightId: String) = rooms.firstOrNull { !it.isZone && lightId in it.lightIds }


/** Bridge krever at paletten har alle tre listene (farge, lysstyrke, hvit) – også når en er tom – og at hver farge
 *  har lysstyrke. Ellers avvises hele scenen («missing dimming, color_temperature»). */
fun cleanPalette(pal: JSONObject): JSONObject? {
    val colors = JSONArray(); val cts = JSONArray()
    pal.optJSONArray("color")?.let { a -> for (i in 0 until a.length()) a.optJSONObject(i)?.let { c ->
        c.opt("color")?.let { colors.put(JSONObject().put("color", it).put("dimming", c.optJSONObject("dimming") ?: JSONObject().put("brightness", 70.0))) } } }
    pal.optJSONArray("color_temperature")?.let { a -> for (i in 0 until a.length()) a.optJSONObject(i)?.let { c ->
        c.opt("color_temperature")?.let { cts.put(JSONObject().put("color_temperature", it).put("dimming", c.optJSONObject("dimming") ?: JSONObject().put("brightness", 70.0))) } } }
    if (colors.length() == 0 && cts.length() == 0) return null
    val dim = pal.optJSONArray("dimming")?.takeIf { it.length() > 0 } ?: JSONArray().put(JSONObject().put("brightness", 70.0))
    return JSONObject().put("color", colors).put("color_temperature", cts).put("dimming", dim)
}
