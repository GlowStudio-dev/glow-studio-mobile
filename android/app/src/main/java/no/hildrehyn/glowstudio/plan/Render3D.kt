package no.hildrehyn.glowstudio.plan

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.nativeCanvas
import no.hildrehyn.glowstudio.hue.ColorMath
import no.hildrehyn.glowstudio.hue.HueState
import kotlin.math.*

/** Liten 3D-motor for «Min bolig»: tegner gulv, vegger, møbler og lys med perspektiv rett i Compose. */
data class V3(val x: Double, val y: Double, val z: Double) {
    operator fun minus(o: V3) = V3(x - o.x, y - o.y, z - o.z)
    operator fun plus(o: V3) = V3(x + o.x, y + o.y, z + o.z)
    operator fun times(k: Double) = V3(x * k, y * k, z * k)
    infix fun dot(o: V3) = x * o.x + y * o.y + z * o.z
    infix fun cross(o: V3) = V3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x)
    fun norm(): V3 { val l = sqrt(this dot this).coerceAtLeast(1e-9); return V3(x / l, y / l, z / l) }
}

/** Kamera: orbit (sett utenfra) eller gange (inne i boligen). Plan-x mot høyre, plan-y nedover, z opp. */
class Camera3D {
    var target = V3(4.0, 3.0, 0.0)
    var yaw = -PI / 2 + 0.6           // retning kameraet ser
    var pitch = 0.85                  // ned mot gulvet (radianer)
    var dist = 11.0
    var walking = false
    var eye = V3(2.0, 2.0, 1.6)

    fun eyePos(): V3 = if (walking) eye else target - dir() * dist
    fun dir(): V3 = if (walking) V3(cos(yaw) * cos(pitch), sin(yaw) * cos(pitch), sin(pitch)).norm()
                    else V3(cos(yaw) * cos(pitch), sin(yaw) * cos(pitch), -sin(pitch)).norm()
}

private class Face(val pts: List<V3>, val color: Color, val depth: Double, val tex: android.graphics.Bitmap? = null, val surface: Surface3D? = null)

/** En flate du kan legge et bilde på (hold fingeren på den i 3D). */
sealed class Surface3D {
    data class WallS(val x1: Double, val y1: Double, val x2: Double, val y2: Double) : Surface3D()
    data class FloorS(val roomId: String) : Surface3D()
}
private class Glow(val p: V3, val color: Color, val radius: Double, val alpha: Float, val depth: Double, val lid: String, val beam: LampStyle.Beam, val ceil: Double)

object Render3D {
    /** Projiserer et punkt; null bak kameraet. Returnerer også dybden. */
    private class Proj(val eye: V3, f: V3, val w: Float, val h: Float) {
        val fw = f; val r = (f cross V3(0.0, 0.0, 1.0)).norm(); val u = r cross f
        val focal = h * 0.95
        fun cam(p: V3): V3 { val d = p - eye; return V3(d dot r, d dot u, d dot fw) }
        fun screen(c: V3) = Offset((w / 2 + c.x / c.z * focal).toFloat(), (h / 2 - c.y / c.z * focal).toFloat())
    }

    private const val NEAR = 0.08

    /** Klipper en polygon mot nærplanet (Sutherland–Hodgman) i kamerarom. */
    private fun clip(cs: List<V3>): List<V3> {
        val out = mutableListOf<V3>()
        for (i in cs.indices) {
            val a = cs[i]; val b = cs[(i + 1) % cs.size]
            val ain = a.z >= NEAR; val bin = b.z >= NEAR
            if (ain) out += a
            if (ain != bin) { val t = (NEAR - a.z) / (b.z - a.z); out += a + (b - a) * t }
        }
        return out
    }

    /** Forhåndsvisning av en scene: farge, lysstyrke, på – brukes i stedet for lampenes ekte lys. */
    var preview: Map<String, Triple<Color, Double, Boolean>>? = null
    /** Henter et bilde (vegg/gulv) fra filnavn. */
    var texture: (String) -> android.graphics.Bitmap? = { null }
    /** Flatene som ble tegnet sist (skjermhjørner), forfra til slutt – for å finne hvilken flate fingeren holder på. */
    var surfaces: List<Pair<List<Offset>, Surface3D>> = emptyList()

    fun lightColorOf(st: HueState, lid: String): Pair<Color, Float> {
        preview?.let { pv ->
            val p = pv[lid] ?: return Color(0xFF555866) to 0f
            return if (p.third) p.first to (p.second / 100).toFloat().coerceIn(0.08f, 1f) else Color(0xFF555866) to 0f
        }
        val l = st.lights[lid] ?: return Color.Gray to 0f
        return if (l.on) l.color to (l.brightness / 100).toFloat().coerceIn(0.08f, 1f) else Color(0xFF555866) to 0f
    }

    /** Tegner hele etasjen. Returnerer skjermposisjonen til hver lampe (for trykk og dra). */
    fun draw(ds: DrawScope, floor: Floor, st: HueState, cam: Camera3D, selected: String?, overlay: Boolean = false): Map<String, Offset> {
        // overlay: skjermkortet (GLPlanView) tegner rommet – her bare trykkflater, navn og valgt lampe
        val w = ds.size.width; val h = ds.size.height
        val pr = Proj(cam.eyePos(), cam.dir(), w, h)
        val hitmap = mutableMapOf<String, Offset>()
        val walkAlpha = if (cam.walking) 1f else 0.62f

        // Lys per rom (gjennomsnitt av lampene som står i rommet)
        fun roomOf(x: Double, y: Double) = floor.rooms.lastOrNull { it.contains(x, y) } ?: floor.rooms.lastOrNull { x >= it.x && x <= it.x + it.w && y >= it.y && y <= it.y + it.h }
        val roomLight = floor.rooms.associate { r ->
            val ls = floor.lamps.filter { roomOf(it.x, it.y)?.id == r.id }.map { lightColorOf(st, it.lid) }.filter { it.second > 0 }
            r.id to if (ls.isEmpty()) null else ColorMath.blend(ls.map { it.first }) to ls.map { it.second }.average().toFloat()
        }
        fun mix(base: Color, tint: Pair<Color, Float>?, k: Float): Color {
            if (tint == null) return base
            val a = (tint.second * k).coerceIn(0f, 1f)
            return Color(base.red + (tint.first.red - base.red) * a, base.green + (tint.first.green - base.green) * a, base.blue + (tint.first.blue - base.blue) * a, base.alpha)
        }

        val surf = mutableListOf<Pair<List<Offset>, Surface3D>>()
        /** Tegner et bilde på en firkant med perspektiv (bare når hele firkanten er foran kameraet). */
        fun texQuad(q: List<V3>, bmp: android.graphics.Bitmap, alpha: Float) {
            if (overlay) return
            val cs = q.map(pr::cam); if (cs.any { it.z <= NEAR }) return
            val sc = cs.map(pr::screen)
            val src = floatArrayOf(0f, bmp.height.toFloat(), bmp.width.toFloat(), bmp.height.toFloat(), bmp.width.toFloat(), 0f, 0f, 0f)
            val dst = floatArrayOf(sc[0].x, sc[0].y, sc[1].x, sc[1].y, sc[2].x, sc[2].y, sc[3].x, sc[3].y)
            val m = android.graphics.Matrix(); if (!m.setPolyToPoly(src, 0, dst, 0, 4)) return
            val paint = android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG).apply { this.alpha = (alpha * 255).toInt() }
            ds.drawContext.canvas.nativeCanvas.drawBitmap(bmp, m, paint)
        }
        fun poly(pts: List<V3>, color: Color, stroke: Color? = null) {
            if (overlay) return
            val cs = clip(pts.map(pr::cam)); if (cs.size < 3) return
            val path = Path().apply { cs.forEachIndexed { i, c -> val s = pr.screen(c); if (i == 0) moveTo(s.x, s.y) else lineTo(s.x, s.y) }; close() }
            ds.drawPath(path, color)
            if (stroke != null) ds.drawPath(path, stroke, style = androidx.compose.ui.graphics.drawscope.Stroke(1.2f))
        }

        // 1) gulv
        val floorBase = Color(0xFF1C1E27)
        for (r in floor.rooms) {
            val pts = r.poly?.map { V3(it.first, it.second, 0.0) } ?: listOf(V3(r.x, r.y, 0.0), V3(r.x + r.w, r.y, 0.0), V3(r.x + r.w, r.y + r.h, 0.0), V3(r.x, r.y + r.h, 0.0))
            poly(pts, if (r.outdoor) Color(0xFF16231C) else mix(floorBase, roomLight[r.id], 0.32f), Color(0x22FFFFFF))
            val ft = r.extra.optString("floorTex").takeIf { it.isNotEmpty() }?.let(texture)
            val quad = listOf(V3(r.x, r.y, 0.005), V3(r.x + r.w, r.y, 0.005), V3(r.x + r.w, r.y + r.h, 0.005), V3(r.x, r.y + r.h, 0.005))
            if (ft != null) texQuad(quad, ft, 0.9f)
            quad.map(pr::cam).takeIf { cs -> cs.all { it.z > NEAR } }?.let { cs -> surf += cs.map(pr::screen) to Surface3D.FloorS(r.id) }
        }
        // 2) lyskjegler på gulvet
        for (l in floor.lamps) {
            if (overlay) break
            val (c, a) = lightColorOf(st, l.lid); if (a <= 0f) continue
            val cc = pr.cam(V3(l.x, l.y, 0.01)); if (cc.z < NEAR) continue
            val s = pr.screen(cc); val rad = (1.8 / cc.z * pr.focal).toFloat()
            ds.drawCircle(Brush.radialGradient(listOf(c.copy(alpha = 0.45f * a), Color.Transparent), s, rad.coerceAtLeast(1f)), rad, s)
        }

        // 3) vegger, møbler og lamper sortert bakfra og fram
        val items = mutableListOf<Any>()
        fun face(pts: List<V3>, color: Color, tex: android.graphics.Bitmap? = null, surface: Surface3D? = null) {
            val d = pts.map { pr.cam(it).z }.average()
            items += Face(pts, color, d, tex, surface)
        }
        val wallBase = Color(0xFF2B2E3A)
        for (wl in floor.walls) {
            val H = (roomOf((wl.x1 + wl.x2) / 2, (wl.y1 + wl.y2) / 2)?.height ?: 2.5)
            val tint = roomOf((wl.x1 + wl.x2) / 2 + 0.05, (wl.y1 + wl.y2) / 2 + 0.05)?.let { roomLight[it.id] }
            // litt skygge etter retning, så veggene skiller seg fra hverandre
            val ang = atan2(wl.y2 - wl.y1, wl.x2 - wl.x1)
            val shade = 0.85f + 0.15f * cos(ang * 2).toFloat()
            val base = mix(Color(wallBase.red * shade, wallBase.green * shade, wallBase.blue * shade), tint, 0.25f).copy(alpha = walkAlpha)
            fun quad(z0: Double, z1: Double, c: Color, tex: android.graphics.Bitmap? = null, sf: Surface3D? = null) =
                face(listOf(V3(wl.x1, wl.y1, z0), V3(wl.x2, wl.y2, z0), V3(wl.x2, wl.y2, z1), V3(wl.x1, wl.y1, z1)), c, tex, sf)
            when (wl.kind) {
                "window" -> { quad(0.0, 0.9, base); quad(2.1, H, base); quad(0.9, 2.1, Color(0x553D7BFF)) }
                "door" -> quad(2.1, H, base)
                "opening" -> quad(2.2, H, base)
                else -> quad(0.0, H, base, wl.tex?.let(texture), Surface3D.WallS(wl.x1, wl.y1, wl.x2, wl.y2))
            }
        }
        for (m in floor.furniture) {
            val c = cos(m.rot); val s = sin(m.rot)
            fun pt(dx: Double, dy: Double, z: Double) = V3(m.x + dx * c - dy * s, m.y + dx * s + dy * c, z)
            val hw = m.w / 2; val hd = m.d / 2
            val corners = listOf(-hw to -hd, hw to -hd, hw to hd, -hw to hd)
            val col = when (m.type) { "sofa", "chair" -> Color(0xFF4A4F63); "bed" -> Color(0xFF5B5470); "television" -> Color(0xFF0E0F14); else -> Color(0xFF6B5A48) }
            for (i in 0 until 4) {
                val (ax, ay) = corners[i]; val (bx, by) = corners[(i + 1) % 4]
                face(listOf(pt(ax, ay, 0.0), pt(bx, by, 0.0), pt(bx, by, m.h), pt(ax, ay, m.h)), col.copy(alpha = 0.95f))
            }
            face(corners.map { (x, y) -> pt(x, y, m.h) }, Color(col.red * 1.25f, col.green * 1.25f, col.blue * 1.25f).copy(alpha = 0.95f))
        }
        for (l in floor.lamps) {
            val lt = st.lights[l.lid]
            val arch = LampStyle.resolve(lt?.archetype ?: "", lt?.name ?: "")
            val ceil = roomOf(l.x, l.y)?.height ?: 2.5
            val z = (l.z ?: LampStyle.height(arch, ceil)) + if (arch == "up_and_down_up") 0.06 else 0.0
            val (c, a) = lightColorOf(st, l.lid)
            val p = V3(l.x, l.y, z)
            items += Glow(p, c, 0.55, a, pr.cam(p).z - 0.01, l.lid, LampStyle.beam(arch), ceil)
        }
        items.sortByDescending { if (it is Face) it.depth else (it as Glow).depth }
        for (it in items) {
            if (it is Face) {
                poly(it.pts, it.color)
                if (it.tex != null) texQuad(it.pts, it.tex, walkAlpha)
                val sf = it.surface
                if (sf != null) it.pts.map(pr::cam).takeIf { cs -> cs.all { c -> c.z > NEAR } }?.let { cs -> surf += cs.map(pr::screen) to sf }
            }
            else if (it is Glow) {
                val cc = pr.cam(it.p); if (cc.z < NEAR) continue
                val s = pr.screen(cc)
                hitmap[it.lid] = s
                val rad = (it.radius / cc.z * pr.focal).toFloat().coerceIn(3f, 400f)
                val dot = (0.07 / cc.z * pr.focal).toFloat().coerceIn(3f, 18f)
                if (overlay) {
                    if (it.lid == selected) ds.drawCircle(Color.White, dot + 6f, s, style = androidx.compose.ui.graphics.drawscope.Stroke(3f))
                    continue
                }
                if (it.alpha > 0f) {
                    // Ensis og spotter: lyset går opp eller ned
                    if (it.beam != LampStyle.Beam.OMNI) {
                        val endZ = if (it.beam == LampStyle.Beam.UP) it.ceil else 0.0
                        val e = pr.cam(V3(it.p.x, it.p.y, endZ))
                        if (e.z > NEAR) {
                            val es = pr.screen(e); val spread = (0.9 / e.z * pr.focal).toFloat()
                            val path = Path().apply { moveTo(s.x - 4, s.y); lineTo(es.x - spread, es.y); lineTo(es.x + spread, es.y); lineTo(s.x + 4, s.y); close() }
                            ds.drawPath(path, Brush.verticalGradient(listOf(it.color.copy(alpha = 0.45f * it.alpha), it.color.copy(alpha = 0.05f)),
                                startY = s.y, endY = es.y))
                        }
                    }
                    val grad = if (preview == null) st.lights[it.lid]?.gradient.orEmpty() else emptyList()
                    if (grad.size > 1) {
                        // gradient-lamper (Play-lysstripe, Festavia …) viser alle fargene sine side om side
                        grad.forEachIndexed { i, gc ->
                            val off = (i - (grad.size - 1) / 2.0) * 0.35
                            val gp = pr.cam(V3(it.p.x + off, it.p.y, it.p.z)); if (gp.z < NEAR) return@forEachIndexed
                            val gs = pr.screen(gp); val gr = rad * 0.9f
                            ds.drawCircle(Brush.radialGradient(listOf(gc.copy(alpha = 0.9f * it.alpha), gc.copy(alpha = 0f)), gs, gr), gr, gs)
                        }
                    } else ds.drawCircle(Brush.radialGradient(listOf(it.color.copy(alpha = 0.9f * it.alpha), it.color.copy(alpha = 0f)), s, rad * 1.6f), rad * 1.6f, s)
                }
                ds.drawCircle(if (it.alpha > 0f) Color.White else Color(0xFF8A8D9A), dot, s)
                if (it.lid == selected) ds.drawCircle(Color.White, dot + 6f, s, style = androidx.compose.ui.graphics.drawscope.Stroke(3f))
            }
        }
        // navn over lampene (én lapp per armatur), tegnet til slutt så de alltid synes
        val paint = android.graphics.Paint().apply { color = android.graphics.Color.WHITE; textSize = 28f; isAntiAlias = true
            typeface = android.graphics.Typeface.create(android.graphics.Typeface.DEFAULT, android.graphics.Typeface.BOLD); textAlign = android.graphics.Paint.Align.CENTER }
        val bg = android.graphics.Paint().apply { color = android.graphics.Color.argb(160, 0, 0, 0); isAntiAlias = true }
        val shown = mutableSetOf<String>()
        for (l in floor.lamps) {
            val s = hitmap[l.lid] ?: continue
            val lt = st.lights[l.lid] ?: continue
            val key = lt.device.ifEmpty { l.lid }
            if (!shown.add(key)) continue
            val name = if (lt.device.isEmpty()) lt.name else floor.lamps.mapNotNull { st.lights[it.lid]?.takeIf { x -> x.device == lt.device }?.name }.distinct().joinToString(" + ")
            val tw = paint.measureText(name)
            val y = s.y - 30f
            ds.drawContext.canvas.nativeCanvas.drawRoundRect(s.x - tw / 2 - 14f, y - 30f, s.x + tw / 2 + 14f, y + 10f, 20f, 20f, bg)
            ds.drawContext.canvas.nativeCanvas.drawText(name, s.x, y, paint)
        }
        surfaces = surf.reversed()            // forreste flate først
        return hitmap
    }

    /** Flaten under fingeren (forreste først). */
    fun surfaceAt(o: Offset): Surface3D? = surfaces.firstOrNull { (pts, _) -> inside(o, pts) }?.second

    private fun inside(o: Offset, p: List<Offset>): Boolean {
        var c = false; var j = p.size - 1
        for (i in p.indices) {
            if ((p[i].y > o.y) != (p[j].y > o.y) && o.x < (p[j].x - p[i].x) * (o.y - p[i].y) / ((p[j].y - p[i].y).takeIf { it != 0f } ?: 1e-6f) + p[i].x) c = !c
            j = i
        }
        return c
    }
}
