package no.hildrehyn.glowstudio.hue

import android.content.Context
import kotlinx.coroutines.delay
import no.hildrehyn.glowstudio.tr
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

/**
 * Tidsplaner lagret på selve Hue Bridge (v1 /schedules) i samme format som PC- og iPhone-appen,
 * så de vises likt overalt og virker selv om telefonen er av.
 */
enum class ScheduleKind(val key: String, val en: String) {
    SCENE("scene", "Scene"), WAKE("wake", "Wake-up"), SLEEP("sleep", "Wind down"), ON("on", "Turn on"), OFF("off", "Turn off"),
    TIMER("timer", "Timer");
    /** Lagres som Hue-automasjon (vises i Hue-appen). */
    val isHueAutomation get() = this == WAKE || this == SLEEP
    companion object { val editable = listOf(SCENE, WAKE, SLEEP, ON, OFF) }
}

data class GlowSchedule(
    val id: String = "", val name: String = "", val kind: ScheduleKind = ScheduleKind.SCENE,
    val hour: Int = 7, val minute: Int = 0, val days: Set<Int> = (0..6).toSet(),   // 0 = mandag
    val minutes: Int = 20, val enabled: Boolean = true, val group: String? = null, val scene: String? = null,
    val api: String = "v1",                 // "v1" = Bridge-tidsplan, "v2" = Hue-automasjon
    val rawConfig: String? = null,          // v2: konfigurasjonen slik Bridgen har den, så Hue-appens valg beholdes
    val groups: Int = 1, val lastError: String = "", val once: Boolean = false
) {
    val timeText get() = "%02d:%02d".format(hour, minute)
}

object ScheduleCodec {
    const val TAG = "Glow Studio"
    private val bits = listOf(64, 32, 16, 8, 4, 2, 1)
    const val MAX_FADE = 60

    fun mask(d: Set<Int>) = d.sumOf { bits[it] }
    fun days(m: Int) = bits.indices.filter { m and bits[it] != 0 }.toSet()
    fun v1Number(idV1: String?) = idV1?.split("/")?.lastOrNull()

    private fun body(s: GlowSchedule, sceneV1: String?): JSONObject {
        val fade = s.minutes.coerceIn(0, MAX_FADE)
        return when (s.kind) {
            ScheduleKind.SCENE -> JSONObject().put("scene", sceneV1 ?: "").also { if (fade > 0) it.put("transitiontime", fade * 600) }
            ScheduleKind.WAKE -> JSONObject().put("on", true).put("bri", 254).put("ct", 300).put("transitiontime", maxOf(1, fade) * 600)
            ScheduleKind.SLEEP -> JSONObject().put("on", false).put("transitiontime", maxOf(1, fade) * 600)
            ScheduleKind.ON -> JSONObject().put("on", true)
            ScheduleKind.OFF, ScheduleKind.TIMER -> JSONObject().put("on", false)
        }
    }

    /** Oppvåkning starter `minutes` før ønsket tid (kan flytte dagene én dag bakover). */
    private fun start(s: GlowSchedule): Triple<Int, Int, Set<Int>> {
        if (s.kind != ScheduleKind.WAKE) return Triple(s.hour, s.minute, s.days)
        var total = s.hour * 60 + s.minute - s.minutes.coerceIn(1, MAX_FADE)
        var shift = 0
        while (total < 0) { total += 1440; shift -= 1 }
        return Triple(total / 60, total % 60, s.days.map { ((it + shift) % 7 + 7) % 7 }.toSet())
    }

    fun toV1(s: GlowSchedule, groupV1: String, sceneV1: String?, key: String): JSONObject {
        val (h, m, d) = start(s)
        return JSONObject()
            .put("name", (s.name.ifEmpty { TAG }).take(32))
            .put("description", TAG)
            .put("command", JSONObject().put("address", "/api/$key/groups/$groupV1/action").put("method", "PUT").put("body", body(s, sceneV1)))
            .put("localtime", "W%d/T%02d:%02d:00".format(mask(d), h, m))
            .put("status", if (s.enabled) "enabled" else "disabled")
            .put("autodelete", false)
    }

    private val re = Regex("""^W(\d+)/T(\d{2}):(\d{2}):\d{2}$""")

    fun fromV1(id: String, raw: JSONObject, rooms: List<Room>, scenes: List<Scene>): GlowSchedule? {
        if (raw.optString("description").startsWith(TAG).not()) return null
        val cmd = raw.optJSONObject("command") ?: return null
        val body = cmd.optJSONObject("body") ?: return null
        val m = re.find(raw.optString("localtime")) ?: return null
        var h = m.groupValues[2].toInt(); var mi = m.groupValues[3].toInt()
        val fade = (body.optDouble("transitiontime", 0.0) / 600).toInt()
        val kind = when {
            body.has("scene") -> ScheduleKind.SCENE
            body.has("on") && body.optBoolean("on") -> if (body.has("transitiontime")) ScheduleKind.WAKE else ScheduleKind.ON
            body.has("on") -> if (body.has("transitiontime")) ScheduleKind.SLEEP else ScheduleKind.OFF
            else -> return null
        }
        var days = days(m.groupValues[1].toInt())
        if (kind == ScheduleKind.WAKE) {
            var total = h * 60 + mi + fade
            val shift = total / 1440; total %= 1440
            h = total / 60; mi = total % 60
            days = days.map { (it + shift) % 7 }.toSet()
        }
        val gnum = cmd.optString("address").split("/").dropLast(1).lastOrNull()
        val group = rooms.firstOrNull { v1Number(it.idV1) == gnum && it.idV1?.contains("/groups/") == true }?.id
        val scene = body.optString("scene").takeIf { it.isNotEmpty() }?.let { sv -> scenes.firstOrNull { v1Number(it.idV1) == sv }?.id }
        return GlowSchedule(id, raw.optString("name"), kind, h, mi, days, fade, raw.optString("status", "enabled") == "enabled", group, scene)
    }
}

/**
 * Vekking, leggetid og tidtaker som Bridgens egne automasjoner (behavior_instance) – samme format som Hue-appen,
 * så de vises og kan endres der også. Scene/lys på/lys av til fast tid har ingen offentlig mal og bruker v1.
 */
object HueAutomation {
    val week = listOf("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")
    const val WAKE_SCRIPT = "ff8957e3-2eb9-4699-a0c8-ad2cb3ede704"
    const val TIMER_SCRIPT = "e73bc72d-96b1-46f8-aa57-729861f80c78"
    @Volatile var cache: Map<ScheduleKind, String> = emptyMap()

    fun scripts(list: List<JSONObject>): Map<ScheduleKind, String> {
        val out = mutableMapOf(ScheduleKind.WAKE to WAKE_SCRIPT, ScheduleKind.TIMER to TIMER_SCRIPT)
        for (s in list) {
            val id = s.optString("id")
            if (id.isEmpty()) continue
            val name = s.optJSONObject("metadata")?.optString("name").orEmpty().lowercase()
            when {
                "wake" in name -> out[ScheduleKind.WAKE] = id
                "sleep" in name -> out[ScheduleKind.SLEEP] = id
                name.startsWith("timer") -> out[ScheduleKind.TIMER] = id
            }
        }
        return out
    }

    fun where(r: Room) = JSONArray().put(JSONObject().put("group", JSONObject().put("rid", r.id).put("rtype", if (r.isZone) "zone" else "room")))

    fun config(s: GlowSchedule, r: Room): JSONObject {
        val cfg = s.rawConfig?.let { runCatching { JSONObject(it) }.getOrNull() } ?: JSONObject()
        val whenObj = cfg.optJSONObject("when") ?: JSONObject()
        whenObj.put("recurrence_days", JSONArray(s.days.sorted().map { week[it] }))
        whenObj.put("time_point", JSONObject().put("type", "time").put("time", JSONObject().put("hour", s.hour).put("minute", s.minute)))
        cfg.put("when", whenObj)
        val oldRid = cfg.optJSONArray("where")?.optJSONObject(0)?.optJSONObject("group")?.optString("rid")
        if (oldRid != r.id) cfg.put("where", where(r))
        val fade = s.minutes.coerceIn(1, ScheduleCodec.MAX_FADE) * 60
        if (s.kind == ScheduleKind.WAKE) {
            cfg.put("fade_in_duration", JSONObject().put("seconds", fade))
            if (!cfg.has("end_brightness")) cfg.put("end_brightness", 100.0)
            if (!cfg.has("style")) cfg.put("style", "sunrise")
        } else {
            cfg.put("fade_out_duration", JSONObject().put("seconds", fade))
            if (!cfg.has("end_state")) cfg.put("end_state", "turn_off")
            if (!cfg.has("style")) cfg.put("style", "basic")
        }
        return cfg
    }

    fun from(inst: JSONObject, scripts: Map<ScheduleKind, String>): GlowSchedule? {
        val id = inst.optString("id").ifEmpty { return null }
        val kind = scripts.entries.firstOrNull { it.value == inst.optString("script_id") }?.key ?: return null
        val cfg = inst.optJSONObject("configuration") ?: JSONObject()
        val wh = cfg.optJSONArray("where") ?: JSONArray()
        val base = GlowSchedule(id = id, name = inst.optJSONObject("metadata")?.optString("name").orEmpty(), kind = kind,
            enabled = inst.optBoolean("enabled", true), group = wh.optJSONObject(0)?.optJSONObject("group")?.optString("rid"),
            api = "v2", rawConfig = cfg.toString(), groups = maxOf(1, wh.length()),
            lastError = inst.optString("last_error").takeIf { it != "null" }.orEmpty())
        if (kind == ScheduleKind.TIMER) {
            val secs = cfg.optJSONObject("duration")?.optInt("seconds") ?: 0
            return base.copy(hour = 0, minute = 0, days = emptySet(), minutes = maxOf(1, Math.round(secs / 60.0).toInt()))
        }
        val w = cfg.optJSONObject("when") ?: return null
        val t = w.optJSONObject("time_point")?.optJSONObject("time") ?: return null
        if (!t.has("hour")) return null
        val rd = w.optJSONArray("recurrence_days")
        val days = (0 until (rd?.length() ?: 0)).mapNotNull { week.indexOf(rd!!.optString(it)).takeIf { i -> i >= 0 } }.toSet()
        val secs = cfg.optJSONObject(if (kind == ScheduleKind.WAKE) "fade_in_duration" else "fade_out_duration")?.optInt("seconds") ?: 0
        return base.copy(hour = t.optInt("hour"), minute = t.optInt("minute"), days = days.ifEmpty { (0..6).toSet() },
            once = days.isEmpty(), minutes = maxOf(1, Math.round(secs / 60.0).toInt()))
    }
}

private suspend fun HueStore.scriptId(kind: ScheduleKind): String {
    val c = client ?: throw HueException(tr("Could not reach the Bridge."))
    if (HueAutomation.cache.isEmpty()) HueAutomation.cache = HueAutomation.scripts(runCatching { c.get("behavior_script") }.getOrDefault(emptyList()))
    return HueAutomation.cache[kind] ?: throw HueException(tr("The Bridge doesn't have this automation. Update the Bridge in the Hue app."))
}

suspend fun HueStore.setScheduleEnabled(s: GlowSchedule, on: Boolean) {
    if (demo.value || s.id.isEmpty()) return
    val c = client ?: throw HueException(tr("Could not reach the Bridge."))
    if (s.api == "v2") c.put("behavior_instance", s.id, JSONObject().put("enabled", on))
    else c.v1("PUT", "/schedules/${s.id}", JSONObject().put("status", if (on) "enabled" else "disabled"))
}

suspend fun HueStore.loadSchedules(): List<GlowSchedule> {
    val st = state.value
    if (demo.value) return listOf(
        GlowSchedule("d1", tr("Wake-up"), ScheduleKind.WAKE, 7, 0, (0..4).toSet(), 20, true, st.rooms.firstOrNull()?.id),
        GlowSchedule("d2", tr("Evening glow"), ScheduleKind.SCENE, 19, 30, (0..6).toSet(), 0, true, st.rooms.firstOrNull()?.id, st.scenes.firstOrNull()?.id))
    val c = client ?: return emptyList()
    val out = mutableListOf<GlowSchedule>()
    runCatching {
        val sc = HueAutomation.scripts(c.get("behavior_script"))
        HueAutomation.cache = sc
        out += c.get("behavior_instance").mapNotNull { HueAutomation.from(it, sc) }
    }
    runCatching { c.v1("GET", "/schedules") as? JSONObject }.getOrNull()?.let { obj ->
        out += obj.keys().asSequence().mapNotNull { k -> obj.optJSONObject(k)?.let { ScheduleCodec.fromV1(k, it, st.rooms, st.scenes) } }
    }
    return out.sortedBy { if (it.kind == ScheduleKind.TIMER) -1 else it.hour * 60 + it.minute }
}

suspend fun HueStore.saveSchedule(s: GlowSchedule) {
    if (demo.value) return
    val c = client ?: throw HueException(tr("Could not reach the Bridge."))
    val st = state.value
    val room = st.rooms.firstOrNull { it.id == s.group } ?: throw HueException(tr("Choose a room."))
    if (s.kind.isHueAutomation) {
        val cfg = HueAutomation.config(s, room)
        val name = s.name.ifEmpty { ScheduleCodec.TAG }.take(32)
        if (s.api == "v2" && s.id.isNotEmpty()) {
            c.put("behavior_instance", s.id, JSONObject().put("enabled", s.enabled).put("metadata", JSONObject().put("name", name)).put("configuration", cfg))
        } else {
            c.post("behavior_instance", JSONObject().put("type", "behavior_instance").put("script_id", scriptId(s.kind))
                .put("enabled", s.enabled).put("metadata", JSONObject().put("name", name)).put("configuration", cfg))
            if (s.api == "v1" && s.id.isNotEmpty()) runCatching { c.v1("DELETE", "/schedules/${s.id}") }
        }
        return
    }
    val g = ScheduleCodec.v1Number(room.idV1) ?: throw HueException(tr("Choose a room."))
    var sceneV1: String? = null
    if (s.kind == ScheduleKind.SCENE) {
        sceneV1 = ScheduleCodec.v1Number(st.scenes.firstOrNull { it.id == s.scene }?.idV1) ?: throw HueException(tr("Choose a scene."))
    }
    val body = ScheduleCodec.toV1(s, g, sceneV1, c.info.key)
    if (s.id.isEmpty() || s.api == "v2") {
        c.v1("POST", "/schedules", body)
        if (s.api == "v2" && s.id.isNotEmpty()) runCatching { c.delete("behavior_instance", s.id) }
    } else { body.remove("autodelete"); c.v1("PUT", "/schedules/${s.id}", body) }
}

/** Tidtaker: slår rommet av om `minutes` minutter. Kjører på Bridgen og sletter seg selv etterpå. */
suspend fun HueStore.startTimer(r: Room, minutes: Int) {
    if (demo.value) return
    val c = client ?: throw HueException(tr("Could not reach the Bridge."))
    val m = minutes.coerceIn(1, 23 * 60)
    // Hue-automasjon først (vises i Hue-appen), ellers Bridgens enkle tidsplan.
    val ok = runCatching {
        c.post("behavior_instance", JSONObject().put("type", "behavior_instance").put("script_id", scriptId(ScheduleKind.TIMER))
            .put("enabled", true).put("metadata", JSONObject().put("name", (tr("Timer") + " · " + r.name).take(32)))
            .put("configuration", JSONObject().put("duration", JSONObject().put("seconds", m * 60)).put("end_state", "turn_off")
                .put("where", HueAutomation.where(r))))
    }.isSuccess
    if (ok) return
    val g = ScheduleCodec.v1Number(r.idV1) ?: throw HueException(tr("Choose a room."))
    c.v1("POST", "/schedules", JSONObject()
        .put("name", (tr("Timer") + " · " + r.name).take(32))
        .put("description", ScheduleCodec.TAG + " timer")
        .put("command", JSONObject().put("address", "/api/${c.info.key}/groups/$g/action").put("method", "PUT")
            .put("body", JSONObject().put("on", false).put("transitiontime", 50)))
        .put("localtime", "PT%02d:%02d:00".format(m / 60, m % 60))
        .put("autodelete", true))
}

suspend fun HueStore.deleteSchedule(s: GlowSchedule) {
    if (demo.value || s.id.isEmpty()) return
    runCatching { if (s.api == "v2") client?.delete("behavior_instance", s.id) else client?.v1("DELETE", "/schedules/${s.id}") }
}

fun nextRun(s: GlowSchedule): Long? {
    if (!s.enabled || s.days.isEmpty()) return null
    val now = Calendar.getInstance()
    for (add in 0..7) {
        val c = (now.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, add); set(Calendar.HOUR_OF_DAY, s.hour); set(Calendar.MINUTE, s.minute); set(Calendar.SECOND, 0) }
        val wd = (c.get(Calendar.DAY_OF_WEEK) + 5) % 7      // 0 = mandag
        if (wd in s.days && c.after(now)) return c.timeInMillis
    }
    return null
}

// ---------------------------------------------------------------- døgnrytme
/** Døgnrytme på Bridge: fire hvite scener og en smart scene som bytter mellom dem (som PC og iPhone). */
object Daylight {
    data class Slot(val key: String, val en: String, val mirek: Int, val bri: Int, val hour: Int?, val minute: Int)
    val slots = listOf(Slot("morning", "Morning", 300, 80, 6, 30), Slot("day", "Day", 233, 100, 9, 0),
        Slot("evening", "Evening", 400, 70, null, 0), Slot("night", "Night", 454, 25, 22, 30))
    private val week = listOf("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")

    fun smartBody(name: String, group: JSONObject, ids: Map<String, String>, sunsetFallback: Pair<Int, Int>?): JSONObject {
        val ts = JSONArray()
        for (s in slots) {
            val start = if (s.hour == null && sunsetFallback == null) JSONObject().put("kind", "sunset") else {
                val (h, m) = s.hour?.let { it to s.minute } ?: sunsetFallback!!
                JSONObject().put("kind", "time").put("time", JSONObject().put("hour", h).put("minute", m).put("second", 0))
            }
            ts.put(JSONObject().put("start_time", start).put("target", JSONObject().put("rid", ids[s.key] ?: "").put("rtype", "scene")))
        }
        return JSONObject().put("type", "smart_scene").put("metadata", JSONObject().put("name", name.take(32))).put("group", group)
            .put("week_timeslots", JSONArray().put(JSONObject().put("timeslots", ts).put("recurrence", JSONArray(week))))
            .put("transition_duration", 60000)
    }
}

private fun HueStore.daylightPrefs() = getApplication<android.app.Application>().getSharedPreferences("daylight", Context.MODE_PRIVATE)

fun HueStore.hasDaylight(r: Room) = daylightPrefs().contains(r.id)

suspend fun HueStore.saveDaylight(r: Room) {
    if (demo.value) { daylightPrefs().edit().putString(r.id, "{}").apply(); return }
    val c = client ?: throw HueException(tr("Could not reach the Bridge."))
    removeDaylight(r)
    val group = JSONObject().put("rid", r.id).put("rtype", if (r.isZone) "zone" else "room")
    val ls = state.value.lightsIn(r).filter { it.hasCT || it.hasColor }
    val ids = mutableMapOf<String, String>()
    for (s in Daylight.slots) {
        val actions = JSONArray()
        for (l in ls) {
            val a = JSONObject().put("on", JSONObject().put("on", true)).put("dimming", JSONObject().put("brightness", s.bri))
            if (l.hasCT) a.put("color_temperature", JSONObject().put("mirek", s.mirek.toDouble().coerceIn(l.mirekMin, l.mirekMax).toInt()))
            actions.put(JSONObject().put("target", JSONObject().put("rid", l.id).put("rtype", "light")).put("action", a))
        }
        ids[s.key] = c.post("scene", JSONObject().put("type", "scene")
            .put("metadata", JSONObject().put("name", tr("Rhythm") + " · " + tr(s.en))).put("group", group).put("actions", actions))
        delay(150)
    }
    val name = tr("Glow daylight")
    val smart = try { c.post("smart_scene", Daylight.smartBody(name, group, ids, null)) }
                catch (_: Exception) { c.post("smart_scene", Daylight.smartBody(name, group, ids, 19 to 30)) }
    runCatching { c.put("smart_scene", smart, JSONObject().put("recall", JSONObject().put("action", "activate"))) }
    val saved = JSONObject(ids as Map<*, *>).put("smart", smart)
    daylightPrefs().edit().putString(r.id, saved.toString()).apply()
}

suspend fun HueStore.removeDaylight(r: Room) {
    val p = daylightPrefs()
    val old = p.getString(r.id, null) ?: return
    val c = client
    if (c != null && !demo.value) {
        val o = JSONObject(old)
        for (k in o.keys()) runCatching { c.delete(if (k == "smart") "smart_scene" else "scene", o.getString(k)) }
    }
    p.edit().remove(r.id).apply()
}
