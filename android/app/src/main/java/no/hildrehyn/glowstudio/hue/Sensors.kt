package no.hildrehyn.glowstudio.hue

import no.hildrehyn.glowstudio.tr
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import kotlin.math.pow

/**
 * Sensorer og brytere – samme logikk som PC-appen (sensors.py):
 * bevegelse, temperatur, lysnivå, batteri, dør/vindu og knapper. Knappeoppsett lagres som regler (v1 /rules)
 * med navn «GS <sensor> <knapp> <handling>», så alle appene leser og skriver det samme.
 */
enum class SensorKind { MOTION, CONTACT, SWITCH }

data class HueButton(val id: String, val control: Int, val event: String?, val updated: String?)

data class HueSensor(
    val device: String, val name: String, val model: String, val product: String, val kind: SensorKind,
    val battery: Int? = null, val batteryLow: Boolean = false, val temp: Double? = null, val lux: Double? = null,
    val motionId: String? = null, val contactId: String? = null, val enabled: Boolean = true, val motion: Boolean = false,
    val changed: String? = null, val sensitivity: Int? = null, val sensMax: Int? = null, val open: Boolean = false,
    val idV1: String? = null, val buttons: List<HueButton> = emptyList()
) {
    val v1Num get() = idV1?.substringAfterLast('/')?.takeIf { it.all(Char::isDigit) && it.isNotEmpty() }
}

/** Det knappen gjør i dag (lest fra Bridge-reglene). */
data class ButtonRule(val action: String, val group: String?, val scene: String?, val ruleIds: List<String>)

object Sensors {
    val actions = listOf("toggle", "scene", "up", "down", "off", "alloff")
    val actionText = linkedMapOf("hue" to "As in the Hue app", "toggle" to "Toggle the room", "scene" to "Pick a scene",
        "up" to "Brighter (hold for more)", "down" to "Dimmer (hold for more)", "off" to "Turn the room off", "alloff" to "Turn off all lights")
    private val buttonNames = mapOf(
        "RWL020" to listOf("On", "Brighter", "Dimmer", "Off"), "RWL021" to listOf("On", "Brighter", "Dimmer", "Off"),
        "RWL022" to listOf("On/off", "Brighter", "Dimmer", "Hue button"), "ROM001" to listOf("The button"))

    fun lux(level: Int?): Double? = level?.let { Math.round(10.0.pow((maxOf(1, it) - 1) / 10000.0) * 10) / 10.0 }

    fun lightWord(lx: Double?): String = tr(when {
        lx == null -> "–"; lx < 5 -> "Dark"; lx < 50 -> "Dim"; lx < 300 -> "Indoor light"; lx < 2000 -> "Bright"; else -> "Daylight" })

    fun sensitivityWord(n: Int?, max: Int?): String {
        if (n == null || max == null || max == 0) return "–"
        val t = n.toDouble() / max
        return tr(when { t <= .25 -> "Low"; t <= .5 -> "Medium"; t <= .75 -> "High"; else -> "Very high" })
    }

    fun buttonLabel(model: String, control: Int): String =
        buttonNames[model]?.getOrNull(control - 1)?.let { tr(it) } ?: tr("Button %lld", control)

    fun ago(iso: String?, now: Instant = Instant.now()): String? {
        val t = runCatching { Instant.parse(iso) }.getOrNull() ?: return null
        val s = maxOf(0L, now.epochSecond - t.epochSecond)
        return when {
            s < 60 -> tr("just now")
            s < 3600 -> tr("%lld min ago", s / 60)
            s < 86400 -> tr("%lld h ago", s / 3600)
            else -> tr("%lld d ago", s / 86400)
        }
    }

    private fun owner(o: JSONObject) = o.optJSONObject("owner")?.optString("rid")

    fun collect(res: Map<String, List<JSONObject>>): List<HueSensor> {
        val parts = HashMap<String, HashMap<String, MutableList<JSONObject>>>()
        for (k in listOf("motion", "temperature", "light_level", "device_power", "button", "contact"))
            for (o in res[k].orEmpty()) owner(o)?.let { parts.getOrPut(it) { HashMap() }.getOrPut(k) { mutableListOf() }.add(o) }
        val out = mutableListOf<HueSensor>()
        for (dev in res["device"].orEmpty()) {
            val p = parts[dev.optString("id")] ?: continue
            if (listOf("motion", "button", "contact").none { it in p }) continue
            val pd = dev.optJSONObject("product_data") ?: JSONObject()
            var s = HueSensor(dev.optString("id"), dev.optJSONObject("metadata")?.optString("name")?.takeIf { it.isNotEmpty() } ?: pd.optString("product_name", "?"),
                pd.optString("model_id"), pd.optString("product_name"),
                when { "motion" in p -> SensorKind.MOTION; "contact" in p -> SensorKind.CONTACT; else -> SensorKind.SWITCH })
            p["device_power"]?.firstOrNull()?.optJSONObject("power_state")?.let { ps ->
                val lvl = if (ps.has("battery_level")) ps.optInt("battery_level") else null
                s = s.copy(battery = lvl, batteryLow = ps.optString("battery_state") in listOf("low", "critical") || (lvl ?: 100) <= 15)
            }
            p["motion"]?.firstOrNull()?.let { m ->
                val mo = m.optJSONObject("motion") ?: JSONObject()
                val rep = mo.optJSONObject("motion_report")
                val sens = m.optJSONObject("sensitivity")
                s = s.copy(motionId = m.optString("id"), enabled = m.optBoolean("enabled", true),
                    motion = rep?.optBoolean("motion") ?: mo.optBoolean("motion"), changed = rep?.optString("changed"),
                    sensitivity = sens?.let { if (it.has("sensitivity")) it.optInt("sensitivity") else null },
                    sensMax = sens?.let { if (it.has("sensitivity_max")) it.optInt("sensitivity_max") else null },
                    idV1 = m.optString("id_v1").ifEmpty { null })
            }
            p["temperature"]?.firstOrNull()?.optJSONObject("temperature")?.let { te ->
                val v = te.optJSONObject("temperature_report")?.optDouble("temperature") ?: te.optDouble("temperature")
                if (!v.isNaN() && te.optBoolean("temperature_valid", true)) s = s.copy(temp = Math.round(v * 10) / 10.0)
            }
            p["light_level"]?.firstOrNull()?.optJSONObject("light")?.let { lv ->
                val v = lv.optJSONObject("light_level_report")?.let { if (it.has("light_level")) it.optInt("light_level") else null }
                    ?: if (lv.has("light_level")) lv.optInt("light_level") else null
                if (lv.optBoolean("light_level_valid", true)) s = s.copy(lux = lux(v))
            }
            p["contact"]?.firstOrNull()?.let { c ->
                val rep = c.optJSONObject("contact_report")
                s = s.copy(contactId = c.optString("id"), open = rep?.optString("state") == "no_contact", changed = rep?.optString("changed"),
                    enabled = c.optBoolean("enabled", true))
            }
            val btns = p["button"].orEmpty().map { b ->
                val bb = b.optJSONObject("button") ?: JSONObject()
                val rep = bb.optJSONObject("button_report")
                HueButton(b.optString("id"), b.optJSONObject("metadata")?.optInt("control_id") ?: 0,
                    rep?.optString("event")?.ifEmpty { null } ?: bb.optString("last_event").ifEmpty { null }, rep?.optString("updated")?.ifEmpty { null }) to
                    b.optString("id_v1")
            }.sortedBy { it.first.control }
            if (btns.isNotEmpty()) s = s.copy(buttons = btns.map { it.first }, idV1 = s.idV1 ?: btns.first().second.ifEmpty { null })
            out += s
        }
        return out.sortedWith(compareBy({ it.kind.ordinal }, { it.name.lowercase() }))
    }

    /** Regler for én knapp – samme format som PC-appen. */
    fun rulesFor(sensor: String, control: Int, action: String, group: String?, scene: String?): List<JSONObject> {
        require(action in actions)
        require(action == "alloff" || !group.isNullOrEmpty())
        require(action != "scene" || !scene.isNullOrEmpty())
        val path = "/sensors/$sensor/state"
        fun cond(addr: String, op: String, v: String? = null) = JSONObject().put("address", addr).put("operator", op).also { if (v != null) it.put("value", v) }
        val short = listOf(cond("$path/buttonevent", "eq", "${control}002"), cond("$path/lastupdated", "dx"))
        val hold = listOf(cond("$path/buttonevent", "eq", "${control}001"), cond("$path/lastupdated", "dx"))
        val name = "GS $sensor $control $action"
        fun rule(cs: List<JSONObject>, body: JSONObject, suffix: String = "", addr: String = "/groups/$group/action") = JSONObject()
            .put("name", (name + suffix).take(32)).put("conditions", JSONArray(cs))
            .put("actions", JSONArray().put(JSONObject().put("address", addr).put("method", "PUT").put("body", body)))
        return when (action) {
            "toggle" -> listOf(
                rule(short + cond("/groups/$group/state/any_on", "eq", "true"), JSONObject().put("on", false), " a"),
                rule(short + cond("/groups/$group/state/any_on", "eq", "false"), JSONObject().put("on", true), " b"))
            "scene" -> listOf(rule(short, JSONObject().put("scene", scene)))
            "up", "down" -> { val inc = if (action == "up") 30 else -30
                listOf(rule(short, JSONObject().put("bri_inc", inc).put("transitiontime", 4), " a"),
                       rule(hold, JSONObject().put("bri_inc", inc).put("transitiontime", 8), " b")) }
            "off" -> listOf(rule(short, JSONObject().put("on", false)))
            else -> listOf(rule(short, JSONObject().put("on", false), addr = "/groups/0/action"))
        }
    }

    private val ruleName = Regex("GS (\\d+) (\\d+) (toggle|scene|up|down|off|alloff)(?: [ab])?")

    fun parseRules(rules: JSONObject?): Map<Pair<String, Int>, ButtonRule> {
        val out = LinkedHashMap<Pair<String, Int>, ButtonRule>()
        rules ?: return out
        for (rid in rules.keys()) {
            val r = rules.optJSONObject(rid) ?: continue
            val m = ruleName.matchEntire(r.optString("name")) ?: continue
            val key = m.groupValues[1] to m.groupValues[2].toInt()
            val act = r.optJSONArray("actions")?.optJSONObject(0)
            val g = act?.optString("address")?.let { Regex("/groups/(\\d+)/action").find(it)?.groupValues?.get(1) }
            val prev = out[key]
            out[key] = prev?.copy(ruleIds = prev.ruleIds + rid)
                ?: ButtonRule(m.groupValues[3], g, act?.optJSONObject("body")?.optString("scene")?.ifEmpty { null }, listOf(rid))
        }
        return out
    }

    /** Hue-appens eget oppsett for bryteren: (id, på). */
    fun hueBehaviors(list: List<JSONObject>, device: String) = list.filter { b ->
        b.optJSONObject("configuration")?.optJSONObject("device")?.optString("rid") == device
    }.map { it.optString("id") to it.optBoolean("enabled") }

    // ------------------------------------------------------------ demo (samme hjem som PC-appens demo)
    var demoRules = JSONObject()
    var demoHueOn = true
    var demoMotion = JSONObject().put("enabled", true).put("sensitivity", 2)

    fun demo(): List<HueSensor> {
        val now = Instant.now()
        return listOf(
            HueSensor("dm", tr("Hallway motion"), "SML003", "Hue motion sensor", SensorKind.MOTION, 86, false, 21.4, lux(18062),
                motionId = "m1", enabled = demoMotion.optBoolean("enabled"), changed = now.minusSeconds(240).toString(),
                sensitivity = demoMotion.optInt("sensitivity"), sensMax = 4, idV1 = "/sensors/12"),
            HueSensor("dc", tr("Front door"), "SOC001", "Hue secure contact sensor", SensorKind.CONTACT, 100, contactId = "c1",
                changed = now.minusSeconds(5700).toString()),
            HueSensor("ds", tr("Living room dimmer"), "RWL022", "Hue dimmer switch", SensorKind.SWITCH, 14, true, idV1 = "/sensors/14",
                buttons = (1..4).map { HueButton("b$it", it, if (it == 1) "short_release" else null, if (it == 1) now.minusSeconds(2100).toString() else null) }))
    }
}

/** Alt Sensorer-delen trenger på én gang. */
data class SensorSnapshot(val sensors: List<HueSensor>, val rules: Map<Pair<String, Int>, ButtonRule>, val behaviors: List<JSONObject>)

suspend fun HueStore.loadSensors(): SensorSnapshot {
    if (demo.value) {
        val beh = listOf(JSONObject().put("id", "hb").put("enabled", Sensors.demoHueOn)
            .put("configuration", JSONObject().put("device", JSONObject().put("rid", "ds"))))
        return SensorSnapshot(Sensors.demo(), Sensors.parseRules(Sensors.demoRules), beh)
    }
    val c = client ?: return SensorSnapshot(emptyList(), emptyMap(), emptyList())
    val res = listOf("device", "motion", "temperature", "light_level", "device_power", "button", "contact")
        .associateWith { runCatching { c.get(it) }.getOrDefault(emptyList()) }
    val rules = runCatching { c.v1("GET", "/rules") as? JSONObject }.getOrNull()
    val beh = runCatching { c.get("behavior_instance") }.getOrDefault(emptyList())
    return SensorSnapshot(Sensors.collect(res), Sensors.parseRules(rules), beh)
}

suspend fun HueStore.setSensorEnabled(s: HueSensor, on: Boolean) {
    if (demo.value) { if (s.kind == SensorKind.MOTION) Sensors.demoMotion.put("enabled", on); return }
    val c = client ?: throw HueException(tr("Could not reach the Bridge."))
    if (s.kind == SensorKind.MOTION) c.put("motion", s.motionId ?: return, JSONObject().put("enabled", on))
    else c.put("contact", s.contactId ?: return, JSONObject().put("enabled", on))
}

suspend fun HueStore.setSensitivity(s: HueSensor, n: Int) {
    if (demo.value) { Sensors.demoMotion.put("sensitivity", n); return }
    val c = client ?: throw HueException(tr("Could not reach the Bridge."))
    c.put("motion", s.motionId ?: return, JSONObject().put("sensitivity", JSONObject().put("sensitivity", n)))
}

/** choices: knapp -> (handling, rom-v1, scene-v1). «hue» = la Hue-appen bestemme. */
suspend fun HueStore.saveButtons(s: HueSensor, snap: SensorSnapshot, choices: Map<Int, Triple<String, String?, String?>>, pauseHue: Boolean) {
    val num = s.v1Num ?: throw HueException(tr("The Bridge doesn't support button setup for this switch."))
    val plan = mutableListOf<Pair<List<String>, List<JSONObject>>>()
    for ((control, ch) in choices) {
        val cur = snap.rules[num to control]
        if (ch.first == "hue") { if (cur != null) plan += cur.ruleIds to emptyList(); continue }
        if (cur != null && cur.action == ch.first && cur.group == ch.second && (ch.first != "scene" || cur.scene == ch.third)) continue
        plan += (cur?.ruleIds ?: emptyList()) to Sensors.rulesFor(num, control, ch.first, ch.second, ch.third)
    }
    if (demo.value) {
        for ((old, new) in plan) {
            old.forEach { Sensors.demoRules.remove(it) }
            new.forEach { r -> Sensors.demoRules.put(((Sensors.demoRules.keys().asSequence().mapNotNull { it.toIntOrNull() }.maxOrNull() ?: 0) + 1).toString(), r) }
        }
        if (pauseHue) Sensors.demoHueOn = false
        return
    }
    val c = client ?: throw HueException(tr("Could not reach the Bridge."))
    for ((old, new) in plan) {
        old.forEach { c.v1("DELETE", "/rules/$it") }
        new.forEach { c.v1("POST", "/rules", it) }
    }
    if (pauseHue) Sensors.hueBehaviors(snap.behaviors, s.device).filter { it.second }
        .forEach { c.put("behavior_instance", it.first, JSONObject().put("enabled", false)) }
}

suspend fun HueStore.restoreSwitch(s: HueSensor, snap: SensorSnapshot) {
    val num = s.v1Num
    val ids = snap.rules.filterKeys { it.first == num }.values.flatMap { it.ruleIds }
    if (demo.value) { ids.forEach { Sensors.demoRules.remove(it) }; Sensors.demoHueOn = true; return }
    val c = client ?: throw HueException(tr("Could not reach the Bridge."))
    ids.forEach { c.v1("DELETE", "/rules/$it") }
    Sensors.hueBehaviors(snap.behaviors, s.device).forEach { c.put("behavior_instance", it.first, JSONObject().put("enabled", true)) }
}
