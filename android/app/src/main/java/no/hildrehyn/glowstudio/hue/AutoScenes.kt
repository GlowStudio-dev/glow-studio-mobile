package no.hildrehyn.glowstudio.hue

import androidx.compose.ui.graphics.Color
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.launch
import org.json.JSONArray
import java.security.MessageDigest

/**
 * Autogenerator – samme regler som PC-appen (autoscenes.py) og iPhone: hvite scener for hele døgnet
 * (samme navn som Philips Hue bruker) og fargestemninger som passer rommet, pluss én for årstiden.
 */
object AutoScenes {
    data class Item(val id: String, val name: String, val white: Boolean, val mirek: Double = 366.0, val bri: Double = 100.0, val mood: String? = null)

    val whites = listOf(Triple("Bright", 366.0, 100.0), Triple("Concentrate", 233.0, 100.0), Triple("Read", 346.0, 100.0),
        Triple("Relax", 447.0, 56.0), Triple("Dimmed", 366.0, 30.0), Triple("Nightlight", 500.0, 1.0))

    private val roomMoods = mapOf(
        "living" to listOf("Solnedgang", "Peiskos", "Nordlys", "Rolig kveld"),
        "bedroom" to listOf("Rolig kveld", "Romantisk", "Hav", "Midnattssol"),
        "kids" to listOf("Kirsebærblomst", "Under vann", "Galakse", "8-bit eventyr"),
        "kitchen" to listOf("God morgen", "Fokus", "Tropisk", "Skog"),
        "office" to listOf("Fokus", "Skog", "Hav", "Gaming"),
        "bathroom" to listOf("Hav", "Under vann", "Midnattssol"),
        "outdoor" to listOf("Solnedgang", "Tropisk", "Fest"),
        "other" to listOf("Solnedgang", "Nordlys", "Rolig kveld", "Fest"))

    fun kind(a: String) = when (a) {
        "living_room", "lounge", "tv", "dining", "man_cave", "recreation", "reading", "music", "home", "downstairs", "upstairs", "top_floor", "attic" -> "living"
        "bedroom", "guest_room" -> "bedroom"
        "kids_bedroom", "nursery" -> "kids"
        "kitchen" -> "kitchen"
        "office", "studio", "computer", "gym" -> "office"
        "bathroom", "toilet" -> "bathroom"
        "terrace", "garden", "balcony", "porch", "driveway", "carport", "pool", "barbecue", "front_door", "garage" -> "outdoor"
        else -> "other"
    }

    fun seasonMood(month: Int) = when (month) { 12 -> "Juletre"; 10 -> "Halloween"; 3, 4 -> "Påskemorgen"; 9, 11 -> "Høstløv"; 6, 7 -> "Midnattssol"; else -> null }

    fun plan(archetype: String, month: Int, existing: List<String>, tr: (String) -> String): List<Item> {
        val have = existing.map { SceneSync.fold(it) }.toSet()
        val out = whites.map { (en, m, b) -> Item(en, tr(en), true, m, b) }.toMutableList()
        val moods = roomMoods[kind(archetype)]!!.toMutableList()
        seasonMood(month)?.let { if (it !in moods) moods += it }
        for (id in moods) MOODS.firstOrNull { it.id == id }?.let { m -> out += Item(id, tr(m.en), false, mood = id) }
        return out.filter { item ->
            val names = listOf(item.id, item.name) + listOfNotNull(MOODS.firstOrNull { m -> m.id == item.id }?.en)
            names.none { n -> SceneSync.fold(n) in have }
        }
    }

    fun seed(group: String, key: String): Long =
        MessageDigest.getInstance("SHA-256").digest("$group:$key".toByteArray()).take(8).fold(0L) { a, b -> (a shl 8) or (b.toLong() and 255) }

    fun preview(it: Item): List<Color> = if (it.white) listOf(ColorMath.mirek(it.mirek))
        else (MOODS.firstOrNull { m -> m.id == it.mood }?.colors ?: emptyList()).take(5).map { ColorMath.hex(it) }
}

fun HueStore.createAutoScenes(items: List<AutoScenes.Item>, r: Room, done: (Int) -> Unit) {
    val st = state.value
    val ls = st.lightsIn(r)
    if (ls.isEmpty() || items.isEmpty()) return done(0)
    if (demo.value) {
        state.value = st.copy(scenes = st.scenes + items.map { Scene("s" + System.nanoTime() + it.id, it.name, r.id, AutoScenes.preview(it)) })
        return done(items.size)
    }
    val c = client ?: return done(0)
    viewModelScope.launch {
        var n = 0
        for (item in items) {
            val it = item
            val acts = JSONArray()
            if (it.white) ls.forEach { l ->
                val a = json("on" to json("on" to true), "dimming" to json("brightness" to it.bri))
                when {
                    l.hasCT -> a.put("color_temperature", json("mirek" to it.mirek.coerceIn(l.mirekMin, l.mirekMax).toInt()))
                    l.hasColor -> { val (x, y) = ColorMath.hexToXy(ColorMath.toHex(ColorMath.mirek(it.mirek))); a.put("color", json("xy" to json("x" to x, "y" to y))) }
                }
                acts.put(json("target" to json("rid" to l.id, "rtype" to "light"), "action" to a))
            } else {
                val m = MOODS.firstOrNull { m -> m.id == it.mood } ?: continue
                Harmony.drafts(ls, Harmony.STYLE, m, AutoScenes.seed(r.id, it.id)).forEach { (id, d) ->
                    val l = st.lights[id] ?: return@forEach
                    val a = json("on" to json("on" to true), "dimming" to json("brightness" to d.second))
                    if (l.hasColor) { val (x, y) = ColorMath.hexToXy(d.first); a.put("color", json("xy" to json("x" to x, "y" to y))) }
                    else if (l.hasCT) a.put("color_temperature", json("mirek" to 370))
                    acts.put(json("target" to json("rid" to id, "rtype" to "light"), "action" to a))
                }
            }
            val ok = runCatching {
                c.post("scene", json("type" to "scene", "metadata" to json("name" to it.name.take(32)),
                    "group" to json("rid" to r.id, "rtype" to if (r.isZone) "zone" else "room"), "actions" to acts))
            }.isSuccess
            if (ok) n++
        }
        refresh(); done(n)
    }
}
