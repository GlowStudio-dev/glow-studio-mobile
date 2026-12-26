package no.hildrehyn.glowstudio.plan

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import no.hildrehyn.glowstudio.hue.HueState
import no.hildrehyn.glowstudio.hue.Light
import no.hildrehyn.glowstudio.hue.ColorMath
import no.hildrehyn.glowstudio.hue.Room
import no.hildrehyn.glowstudio.tr
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** Samme format som «Min bolig» i PC- og iPhone-appen (home_plan.json), så planen kan flyttes mellom dem. */
data class Furniture(val type: String, val x: Double, val y: Double, val w: Double, val d: Double, val h: Double, val rot: Double = 0.0)
data class PlanRoom(val id: String = newId(), val name: String, val gid: String? = null, val x: Double, val y: Double, val w: Double, val h: Double,
                    val outdoor: Boolean = false, val poly: List<Pair<Double, Double>>? = null, val height: Double? = null, val extra: JSONObject = JSONObject(),
                    val gids: List<String>? = null) {
    /** Hue-rommene rommet hører til (flere hvis f.eks. stue og kjøkken er i samme rom). */
    val allGids: List<String> get() = gids?.filter { it.isNotEmpty() }?.takeIf { it.isNotEmpty() } ?: listOfNotNull(gid)

    fun withGids(list: List<String>): PlanRoom { val o = list.filter { it.isNotEmpty() }.distinct(); return copy(gid = o.firstOrNull(), gids = o.takeIf { it.size > 1 }) }

    /** Hjørnene: egen form eller rektangelet. */
    val points: List<Pair<Double, Double>> get() = poly?.takeIf { it.size >= 3 } ?: listOf(x to y, x + w to y, x + w to y + h, x to y + h)

    fun withPoints(pts: List<Pair<Double, Double>>): PlanRoom {
        val r = pts.map { (a, b) -> Math.round(a * 1000) / 1000.0 to Math.round(b * 1000) / 1000.0 }
        val xs = r.map { it.first }; val ys = r.map { it.second }
        return copy(poly = r, x = xs.min(), y = ys.min(), w = max(0.5, xs.max() - xs.min()), h = max(0.5, ys.max() - ys.min()))
    }

    fun contains(px: Double, py: Double): Boolean {
        if (px < x || px > x + w || py < y || py > y + h) return false
        val p = poly?.takeIf { it.size >= 3 } ?: return true
        var inside = false; var j = p.size - 1
        for (i in p.indices) {
            val (xi, yi) = p[i]; val (xj, yj) = p[j]
            if ((yi > py) != (yj > py) && px < (xj - xi) * (py - yi) / (if (yj - yi == 0.0) 1e-9 else yj - yi) + xi) inside = !inside
            j = i
        }
        return inside
    }

    /** L-form: et hjørne skjæres bort. */
    fun lShape(): PlanRoom {
        val cw = max(0.5, Math.round(w / 3 * 10) / 10.0); val ch = max(0.5, Math.round(h / 3 * 10) / 10.0)
        return withPoints(listOf(x to y, x + w - cw to y, x + w - cw to y + ch, x + w to y + ch, x + w to y + h, x to y + h))
    }
}
data class PlanLamp(val lid: String, val x: Double, val y: Double, val z: Double? = null, val virtual: JSONObject? = null)   // virtual: planlagt lampe (finnes ikke på Bridgen)
data class Wall(val x1: Double, val y1: Double, val x2: Double, val y2: Double, val kind: String = "wall", val tex: String? = null)
data class Floor(val id: String = newId(), val name: String, val rooms: List<PlanRoom> = emptyList(), val lamps: List<PlanLamp> = emptyList(),
                 val walls: List<Wall> = emptyList(), val furniture: List<Furniture> = emptyList(), val extra: JSONObject = JSONObject()) {
    /** Ytterkantene til alt på etasjen (meter): minX, minY, maxX, maxY. */
    val bounds: DoubleArray get() {
        var a = doubleArrayOf(Double.MAX_VALUE, Double.MAX_VALUE, -Double.MAX_VALUE, -Double.MAX_VALUE)
        fun add(x: Double, y: Double) { a = doubleArrayOf(min(a[0], x), min(a[1], y), max(a[2], x), max(a[3], y)) }
        rooms.forEach { add(it.x, it.y); add(it.x + it.w, it.y + it.h) }
        walls.forEach { add(it.x1, it.y1); add(it.x2, it.y2) }
        lamps.forEach { add(it.x, it.y) }
        return if (a[0] > a[2]) doubleArrayOf(0.0, 0.0, 8.0, 6.0) else a
    }
}
data class HomePlan(val type: String = "apartment", val floors: List<Floor> = emptyList(), val extra: JSONObject = JSONObject())

fun newId() = UUID.randomUUID().toString().replace("-", "").take(10)

// ------------------------------------------------------------------ JSON (ukjente felt tas vare på)
private fun JSONObject.strip(vararg keys: String) = JSONObject(toString()).also { o -> keys.forEach { o.remove(it) } }
private fun JSONArray?.list() = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }

object PlanJson {
    fun parse(text: String): HomePlan {
        val o = JSONObject(text)
        val floors = o.optJSONArray("floors").list().map { f ->
            Floor(
                f.optString("id", newId()), f.optString("name"),
                f.optJSONArray("rooms").list().map { r ->
                    val poly = r.optJSONArray("poly")?.let { a -> (0 until a.length()).mapNotNull { i -> a.optJSONArray(i)?.let { it.optDouble(0) to it.optDouble(1) } } }
                    val gids = r.optJSONArray("gids")?.let { a -> (0 until a.length()).map { a.optString(it) }.filter { it.isNotEmpty() } }
                    PlanRoom(r.optString("id", newId()), r.optString("name"), r.optString("gid").ifEmpty { null }, r.optDouble("x"), r.optDouble("y"),
                        r.optDouble("w"), r.optDouble("h"), r.optBoolean("outdoor"), poly, r.optDouble("height").takeIf { !it.isNaN() },
                        r.strip("id", "name", "gid", "gids", "x", "y", "w", "h", "outdoor", "poly", "height"), gids?.takeIf { it.size > 1 })
                },
                f.optJSONArray("lamps").list().map { PlanLamp(it.optString("lid"), it.optDouble("x"), it.optDouble("y"), it.optDouble("z").takeIf { z -> !z.isNaN() }, it.optJSONObject("virtual")) },
                f.optJSONArray("walls")?.let { a -> (0 until a.length()).mapNotNull { i -> a.optJSONArray(i)?.let {
                    Wall(it.optDouble(0), it.optDouble(1), it.optDouble(2), it.optDouble(3), it.optString(4, "wall"), it.optString(5).ifEmpty { null }) } } } ?: emptyList(),
                f.optJSONArray("furniture").list().map { Furniture(it.optString("type"), it.optDouble("x"), it.optDouble("y"), it.optDouble("w"), it.optDouble("d"), it.optDouble("h"), it.optDouble("rot", 0.0)) },
                f.strip("id", "name", "rooms", "lamps", "walls", "furniture"))
        }
        return HomePlan(o.optString("type", "apartment"), floors, o.strip("type", "floors"))
    }

    fun write(p: HomePlan): String {
        val o = JSONObject(p.extra.toString()).put("type", p.type).put("version", 1).put("updated", System.currentTimeMillis() / 1000).put("source", "android")
        val fa = JSONArray()
        for (f in p.floors) {
            val fo = JSONObject(f.extra.toString()).put("id", f.id).put("name", f.name)
            fo.put("rooms", JSONArray(f.rooms.map { r ->
                JSONObject(r.extra.toString()).put("id", r.id).put("name", r.name).put("x", r.x).put("y", r.y).put("w", r.w).put("h", r.h).also {
                    if (r.gid != null) it.put("gid", r.gid)
                    r.gids?.takeIf { g -> g.size > 1 }?.let { g -> it.put("gids", JSONArray(g)) }
                    if (r.outdoor) it.put("outdoor", true)
                    if (r.height != null) it.put("height", r.height)
                    r.poly?.let { pl -> it.put("poly", JSONArray(pl.map { (a, b) -> JSONArray(listOf(a, b)) })) }
                }
            }))
            fo.put("lamps", JSONArray(f.lamps.map { l -> JSONObject().put("lid", l.lid).put("x", l.x).put("y", l.y).also { if (l.z != null) it.put("z", l.z); if (l.virtual != null) it.put("virtual", l.virtual) } }))
            fo.put("walls", JSONArray(f.walls.map { w -> JSONArray(listOfNotNull(w.x1, w.y1, w.x2, w.y2, w.kind, w.tex)) }))
            fo.put("furniture", JSONArray(f.furniture.map { m -> JSONObject().put("type", m.type).put("x", m.x).put("y", m.y).put("w", m.w).put("d", m.d).put("h", m.h).put("rot", m.rot) }))
            fa.put(fo)
        }
        return o.put("floors", fa).toString(1)
    }
}

/** Hvordan en lampe ser ut og lyser i 3D, ut fra arketypen Bridge oppgir (samme regler som PC og iPhone). */
object LampStyle {
    enum class Shape { CEILING, PENDANT, FLOOR, TABLE, WALL, STRIP, BAR, ORB, SPOT, GROUND }
    enum class Beam { OMNI, DOWN, UP }

    /** Opp-og-ned-lamper (Ensis, Ingo …): Bridge kaller dem ofte bare «pendant_long» – navnet sier om det er opp eller ned. */
    fun resolve(a: String, name: String): String {
        if (a.startsWith("up_and_down_")) return a
        val n = " " + name.lowercase() + " "
        if (!(a == "up_and_down" || a == "pendant_long" || "ensis" in n || "ingo" in n)) return a
        return when { " up " in n || " opp " in n -> "up_and_down_up"; " down " in n || " ned " in n -> "up_and_down_down"; else -> a }
    }

    /** Høyden lyset regnes fra: opp-lyset sitter mot taket (taket får fargen), ned-lyset under armaturen. */
    fun lightZ(a: String, z: Double, ceiling: Double) = when (a) {
        "up_and_down_up" -> minOf(ceiling - 0.12, z + 0.45)
        "up_and_down_down" -> z - 0.08
        else -> z
    }

    fun shape(a: String) = when (a) {
        "ceiling_round", "ceiling_square", "ceiling_horizontal", "ceiling_tube", "recessed_ceiling", "hue_centris" -> Shape.CEILING
        "pendant_round", "pendant_long", "pendant_spot", "up_and_down", "up_and_down_up", "up_and_down_down" -> Shape.PENDANT
        "floor_shade", "floor_lantern", "hue_signe", "hue_tube" -> Shape.FLOOR
        "table_shade", "table_wash", "desk_lamp", "flexible_lamp" -> Shape.TABLE
        "wall_spot", "wall_lantern", "wall_washer" -> Shape.WALL
        "hue_lightstrip", "string_light", "christmas_tree" -> Shape.STRIP
        "hue_play" -> Shape.BAR
        "hue_go", "hue_bloom", "hue_iris" -> Shape.ORB
        "single_spot", "double_spot", "spot_bulb" -> Shape.SPOT
        "recessed_floor", "ground_spot", "bollard" -> Shape.GROUND
        else -> Shape.TABLE
    }

    fun beam(a: String) = when (a) {
        "up_and_down_up", "wall_washer" -> Beam.UP
        "up_and_down_down", "pendant_spot", "recessed_ceiling", "single_spot", "double_spot", "spot_bulb", "ceiling_round",
        "ceiling_square", "ceiling_horizontal", "hue_centris" -> Beam.DOWN
        else -> Beam.OMNI
    }

    /** Standardhøyde i meter når lampen ikke har fått egen høyde. */
    fun height(a: String, ceiling: Double = 2.5) = when (shape(a)) {
        Shape.CEILING -> ceiling - 0.05; Shape.PENDANT -> ceiling - 0.75; Shape.FLOOR -> 1.5; Shape.TABLE -> 0.8
        Shape.WALL -> 1.8; Shape.STRIP -> 0.5; Shape.BAR -> 0.55; Shape.ORB -> 0.35; Shape.SPOT -> ceiling - 0.1; Shape.GROUND -> 0.05
    }
}

/** «Min bolig»: lagres i appen som home_plan.json. */
class HomeStore(ctx: Context) {
    private val file = File(ctx.filesDir, "home_plan.json")
    /** Bilder av vegger og gulv (fra scanning eller kamerarullen). */
    val texDir = File(ctx.filesDir, "scans").apply { mkdirs() }
    private val resolver = ctx.contentResolver
    val plan = MutableStateFlow(runCatching { PlanJson.parse(file.readText()) }.getOrDefault(HomePlan()))
    val floorIndex = MutableStateFlow(0)
    private var demo = false

    val floor: Floor? get() = plan.value.floors.getOrNull(floorIndex.value)

    fun save() { if (!demo) runCatching { file.writeText(PlanJson.write(plan.value)) } }

    fun replace(p: HomePlan) { plan.value = p; floorIndex.value = 0; save() }

    /** Sletter hele boligen (alle etasjer, rom og lampeplasser) på denne enheten. */
    fun deleteAll() {
        plan.value = HomePlan(); floorIndex.value = 0
        if (!demo) runCatching { file.delete() }
    }

    private fun updateFloor(f: (Floor) -> Floor) {
        val fl = plan.value.floors.toMutableList()
        if (fl.isEmpty()) fl += Floor(name = tr("Apartment"))
        val i = floorIndex.value.coerceIn(0, fl.size - 1)
        fl[i] = f(fl[i])
        plan.value = plan.value.copy(floors = fl)
        save()
    }

    /** Eksempelbolig for demomodus (lagres ikke). */
    fun loadDemo() {
        demo = true
        val f = Floor(name = tr("Apartment"),
            rooms = listOf(PlanRoom(name = tr("Living room"), gid = "r1", x = 0.0, y = 0.0, w = 5.2, h = 4.2, height = 2.5),
                PlanRoom(name = tr("Kitchen"), gid = "r2", x = 5.2, y = 0.0, w = 3.2, h = 3.0, height = 2.5),
                PlanRoom(name = tr("Bedroom"), gid = "r3", x = 5.2, y = 3.0, w = 3.2, h = 3.4, height = 2.5),
                PlanRoom(name = tr("Balcony"), x = 0.0, y = 4.2, w = 5.2, h = 1.4, outdoor = true)),
            walls = listOf(Wall(0.0, 0.0, 8.4, 0.0), Wall(8.4, 0.0, 8.4, 6.4), Wall(8.4, 6.4, 5.2, 6.4), Wall(5.2, 6.4, 5.2, 4.2),
                Wall(5.2, 4.2, 0.0, 4.2), Wall(0.0, 4.2, 0.0, 0.0), Wall(5.2, 0.0, 5.2, 4.2), Wall(5.2, 3.0, 8.4, 3.0),
                Wall(1.2, 0.0, 3.4, 0.0, "window"), Wall(1.0, 4.2, 2.4, 4.2, "door"), Wall(5.2, 1.0, 5.2, 2.0, "opening"),
                Wall(6.0, 3.0, 6.9, 3.0, "door"), Wall(8.4, 4.0, 8.4, 5.4, "window")),
            furniture = listOf(Furniture("sofa", 1.6, 3.4, 2.4, 0.9, 0.8), Furniture("table", 1.7, 2.2, 1.2, 0.7, 0.45),
                Furniture("television", 4.9, 2.2, 0.1, 1.3, 0.7), Furniture("bed", 6.8, 5.0, 1.6, 2.0, 0.5), Furniture("storage", 6.8, 0.4, 3.0, 0.6, 0.9)),
            lamps = listOf(PlanLamp("l1", 2.6, 2.0), PlanLamp("l2", 0.5, 3.6), PlanLamp("l3", 1.7, 2.2, 1.8), PlanLamp("l4", 1.7, 2.2, 1.8),
                PlanLamp("l5", 6.8, 1.6), PlanLamp("l6", 6.8, 0.7), PlanLamp("l7", 4.8, 1.6), PlanLamp("l8", 5.7, 4.0), PlanLamp("l9", 7.9, 4.0)))
        plan.value = HomePlan(floors = listOf(f)); floorIndex.value = 0
    }

    /** Nytt rom ved siden av det som finnes: målt med målebånd (bredde × lengde i meter). */
    fun addRoom(name: String, w: Double, h: Double, height: Double, gids: List<String>) = updateFloor { f ->
        val b = f.bounds
        val x = if (f.rooms.isEmpty() && f.walls.isEmpty()) 0.0 else b[2]
        val y = if (f.rooms.isEmpty() && f.walls.isEmpty()) 0.0 else b[1]
        val walls = listOf(Wall(x, y, x + w, y), Wall(x + w, y, x + w, y + h), Wall(x + w, y + h, x, y + h), Wall(x, y + h, x, y))
        f.copy(rooms = f.rooms + PlanRoom(name = name, x = x, y = y, w = w, h = h, height = height).withGids(gids), walls = f.walls + walls)
    }

    /** Rom målt opp med kameraet (ARCore): hjørnene i meter. Legges ved siden av de andre rommene. */
    fun addScannedRoom(name: String, pts0: List<Pair<Double, Double>>, height: Double, gids: List<String>) = updateFloor { f ->
        val minX = pts0.minOf { it.first }; val minY = pts0.minOf { it.second }
        val b = f.bounds
        val empty = f.rooms.isEmpty() && f.walls.isEmpty()
        val ox = (if (empty) 0.0 else b[2] + 0.5) - minX; val oy = (if (empty) 0.0 else b[1]) - minY
        val pts = pts0.map { (it.first + ox) to (it.second + oy) }
        val xs = pts.map { it.first }; val ys = pts.map { it.second }
        val walls = pts.indices.map { i -> val a = pts[i]; val c = pts[(i + 1) % pts.size]; Wall(a.first, a.second, c.first, c.second) }
        val r = PlanRoom(name = name, x = xs.min(), y = ys.min(), w = (xs.max() - xs.min()).coerceAtLeast(0.5), h = (ys.max() - ys.min()).coerceAtLeast(0.5),
            height = height, poly = pts).withGids(gids)
        f.copy(rooms = f.rooms + r, walls = f.walls + walls)
    }

    fun removeRoom(id: String) = updateFloor { f ->
        val r = f.rooms.firstOrNull { it.id == id } ?: return@updateFloor f
        fun inside(x: Double, y: Double) = x >= r.x - 0.01 && x <= r.x + r.w + 0.01 && y >= r.y - 0.01 && y <= r.y + r.h + 0.01
        f.copy(rooms = f.rooms - r, lamps = f.lamps.filterNot { inside(it.x, it.y) },
            walls = f.walls.filterNot { inside(it.x1, it.y1) && inside(it.x2, it.y2) && f.rooms.none { o -> o.id != r.id && o.x <= it.x1 && it.x1 <= o.x + o.w && o.y <= it.y1 && it.y1 <= o.y + o.h } })
    }

    /** Lagrer et bilde fra kamerarullen nedskalert (maks 1600 px) og gir filnavnet. */
    private fun savePhoto(uri: android.net.Uri, prefix: String): String? = runCatching {
        val bmp = resolver.openInputStream(uri)?.use { android.graphics.BitmapFactory.decodeStream(it) } ?: return null
        val k = minOf(1f, 1600f / maxOf(bmp.width, bmp.height))
        val small = android.graphics.Bitmap.createScaledBitmap(bmp, (bmp.width * k).toInt().coerceAtLeast(1), (bmp.height * k).toInt().coerceAtLeast(1), true)
        val name = "$prefix-photo-${newId()}.jpg"
        File(texDir, name).outputStream().use { small.compress(android.graphics.Bitmap.CompressFormat.JPEG, 82, it) }
        name
    }.getOrNull()

    private fun near(a: Double, b: Double) = kotlin.math.abs(a - b) < 0.02
    private fun sameWall(w: Wall, x1: Double, y1: Double, x2: Double, y2: Double) =
        (near(w.x1, x1) && near(w.y1, y1) && near(w.x2, x2) && near(w.y2, y2)) || (near(w.x1, x2) && near(w.y1, y2) && near(w.x2, x1) && near(w.y2, y1))

    /** Legger et bilde på en vegg i 3D. */
    fun setWallPhoto(x1: Double, y1: Double, x2: Double, y2: Double, uri: android.net.Uri) {
        val name = savePhoto(uri, "wall") ?: return
        updateFloor { f -> f.copy(walls = f.walls.map { if (sameWall(it, x1, y1, x2, y2)) it.copy(tex = name) else it }) }
    }

    /** Legger et bilde på gulvet i et rom. */
    fun setFloorPhoto(roomId: String, uri: android.net.Uri) {
        val name = savePhoto(uri, "floor") ?: return
        updateRoom(roomId) { it.copy(extra = JSONObject(it.extra.toString()).put("floorTex", name)) }
    }

    fun removeSurfacePhoto(wall: DoubleArray?, roomId: String?) {
        if (roomId != null) updateRoom(roomId) { it.copy(extra = JSONObject(it.extra.toString()).apply { remove("floorTex") }) }
        if (wall != null) updateFloor { f -> f.copy(walls = f.walls.map { if (sameWall(it, wall[0], wall[1], wall[2], wall[3])) it.copy(tex = null) else it }) }
    }

    fun linkRoom(id: String, gids: List<String>) = updateFloor { f -> f.copy(rooms = f.rooms.map { if (it.id == id) it.withGids(gids) else it }) }

    fun updateRoom(id: String, change: (PlanRoom) -> PlanRoom) = updateFloor { f -> f.copy(rooms = f.rooms.map { if (it.id == id) change(it) else it }) }

    /** Holder lampene inne i et tegnet rom som hører til Hue-rommet de er i (stue-lamper i stua osv.).
     *  Er ingen tegnede rom koblet til Hue-rommet, får lampen stå fritt. */
    fun keepInRoom(f: Floor, x: Double, y: Double, gids: List<String>): Pair<Double, Double>? {
        val rooms = f.rooms.filter { r -> r.allGids.any { it in gids } }
        if (rooms.isEmpty() || rooms.any { it.contains(x, y) }) return null
        return rooms.map { r ->
            val m = minOf(0.25, r.w / 4, r.h / 4)
            var nx = x.coerceIn(r.x + m, r.x + r.w - m); var ny = y.coerceIn(r.y + m, r.y + r.h - m)
            if (!r.contains(nx, ny)) {
                val pts = r.points; val cx = pts.sumOf { it.first } / pts.size; val cy = pts.sumOf { it.second } / pts.size
                val hit = (1..20).map { it / 20.0 }.map { t -> nx + (cx - nx) * t to ny + (cy - ny) * t }.firstOrNull { (a, b) -> r.contains(a, b) }
                nx = hit?.first ?: cx; ny = hit?.second ?: cy
            }
            Triple((nx - x) * (nx - x) + (ny - y) * (ny - y), nx, ny)
        }.minBy { it.first }.let { it.second to it.third }
    }

    fun lampGids(st: HueState): Map<String, List<String>> {
        val out = mutableMapOf<String, MutableList<String>>()
        st.rooms.filter { !it.isZone }.forEach { r -> r.lightIds.forEach { out.getOrPut(it) { mutableListOf() }.add(r.id) } }
        return out
    }

    /** Flytter lamper som står utenfor rommet sitt inn igjen (alle etasjer). */
    // ---- planlagte lamper: for deg uten Hue (ennå), eller for å prøve nye lamper i boligen
    fun addVirtual(kind: String, name: String, roomId: String?) = updateFloor { f ->
        val r = f.rooms.firstOrNull { it.id == roomId } ?: f.rooms.firstOrNull()
        val v = JSONObject().put("name", name.take(32)).put("archetype", kind).put("color", "FFC68A").put("bri", 80).put("on", true)
        f.copy(lamps = f.lamps + PlanLamp("virt-" + newId(), (r?.x ?: 0.0) + (r?.w ?: 4.0) / 2, (r?.y ?: 0.0) + (r?.h ?: 4.0) / 2, null, v))
    }

    fun updateVirtual(lid: String, change: (JSONObject) -> Unit) = updateFloor { f ->
        f.copy(lamps = f.lamps.map { l -> if (l.lid == lid && l.virtual != null) l.copy(virtual = JSONObject(l.virtual.toString()).also(change)) else l })
    }

    /** Planlagte lamper som «lys», så de tegnes og lyser som ekte i 2D og 3D. */
    fun virtualLights(): Map<String, Light> = plan.value.floors.flatMap { it.lamps }.mapNotNull { l ->
        val v = l.virtual ?: return@mapNotNull null
        l.lid to Light(l.lid, v.optString("name", tr("Planned light")), v.optBoolean("on", true), v.optDouble("bri", 80.0),
            ColorMath.hex(v.optString("color", "FFC68A")), archetype = v.optString("archetype"))
    }.toMap()

    fun keepLampsInRooms(st: HueState): Int {
        val lg = lampGids(st)
        if (lg.isEmpty()) return 0
        var n = 0
        val fl = plan.value.floors.map { f ->
            f.copy(lamps = f.lamps.map { l -> keepInRoom(f, l.x, l.y, lg[l.lid] ?: emptyList())?.let { (x, y) -> n++; l.copy(x = x, y = y) } ?: l })
        }
        if (n > 0) { plan.value = plan.value.copy(floors = fl); save() }
        return n
    }

    /** Lys i samme armatur (f.eks. Ensis: ett opp og ett ned) står på samme sted. */
    fun siblings(lid: String, st: HueState): List<String> {
        val d = st.lights[lid]?.device ?: return listOf(lid)
        if (d.isEmpty()) return listOf(lid)
        return st.lights.values.filter { it.device == d }.map { it.id }.ifEmpty { listOf(lid) }
    }

    /** Plasserer lampene i et Hue-rom jevnt utover i plan-rommet (dra dem på plass etterpå). */
    fun spreadLamps(hue: Room, roomId: String, st: HueState) = updateFloor { f ->
        val r = f.rooms.firstOrNull { it.id == roomId } ?: return@updateFloor f
        val placed = plan.value.floors.flatMap { fl -> fl.lamps.map { it.lid } }.toSet()
        val seen = mutableSetOf<String>()
        val ids = hue.lightIds.filter { it !in placed }.filter { lid -> st.lights[lid]?.device?.takeIf { it.isNotEmpty() }?.let { seen.add(it) } ?: true }
        if (ids.isEmpty()) return@updateFloor f
        val cols = max(1, ceil(sqrt(ids.size * r.w / max(r.h, 0.1))).toInt())
        val rows = ceil(ids.size / cols.toDouble()).toInt()
        val add = ids.flatMapIndexed { i, lid ->
            val x = r.x + r.w * ((i % cols) + 0.5) / cols; val y = r.y + r.h * ((i / cols) + 0.5) / rows
            siblings(lid, st).filter { it !in placed }.map { PlanLamp(it, x, y) }
        }
        f.copy(lamps = f.lamps + add)
    }

    /** Flytter en lampe (meter; z = høyde over gulvet). Lys i samme armatur følger med. */
    fun moveLamp(lid: String, x0: Double, y0: Double, z: Double?, st: HueState) = updateFloor { f ->
        val old = f.lamps.firstOrNull { it.lid == lid } ?: return@updateFloor f
        val (x, y) = keepInRoom(f, x0, y0, lampGids(st)[lid] ?: emptyList()) ?: (x0 to y0)
        val nz = z ?: old.z
        val group = siblings(lid, st).toSet()
        val moved = f.lamps.map { if (it.lid in group) it.copy(x = x, y = y, z = nz) else it }
        val missing = group.filter { g -> moved.none { it.lid == g } }.map { PlanLamp(it, x, y, nz) }
        f.copy(lamps = moved + missing)
    }

    fun removeLamp(lid: String, st: HueState) = updateFloor { f -> val g = siblings(lid, st).toSet(); f.copy(lamps = f.lamps.filterNot { it.lid in g }) }

    fun roomAt(x: Double, y: Double) = floor?.rooms?.lastOrNull { it.contains(x, y) }
}
