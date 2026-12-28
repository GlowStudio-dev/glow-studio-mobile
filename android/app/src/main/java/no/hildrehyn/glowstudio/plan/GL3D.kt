package no.hildrehyn.glowstudio.plan

import android.content.Context
import android.opengl.EGL14
import android.opengl.GLES30
import android.opengl.GLSurfaceView
import android.opengl.Matrix
import androidx.compose.ui.graphics.Color
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.nio.IntBuffer
import javax.microedition.khronos.egl.EGL10
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.egl.EGLDisplay
import javax.microedition.khronos.opengles.GL10
import kotlin.math.atan
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Ekte 3D for «Min bolig» på skjermkortet (OpenGL ES 3): lyset fra hver lampe faller på gulv, vegger og møbler
 * (per piksel, avtar med avstanden), lampene gløder, og rom med grundig scanning fra iPhone vises som det ekte rommet.
 * Samme kamera som den gamle tegnede visningen (Camera3D), så trykk og dra treffer det samme.
 * Planen: x mot høyre, y nedover, z opp  ->  GL: (x, z, -y)
 */
class GLPlanView(context: Context) : GLSurfaceView(context) {
    val r = PlanRenderer()

    init {
        setEGLContextClientVersion(3)
        setEGLConfigChooser(MsaaChooser())
        setRenderer(r)
        renderMode = RENDERMODE_WHEN_DIRTY
    }

    /** Ny tilstand fra skjermen: kamera, etasje og lys. Tegnes på nytt én gang. */
    fun show(floor: Floor, cam: Camera3D, lamps: List<PlanRenderer.LampLight>, texDir: File) {
        r.pending = PlanRenderer.Frame(floor, cam.eyePos(), cam.dir(), cam.walking, lamps, texDir)
        requestRender()
    }

    companion object {
        private var probed: Boolean? = null

        /** Ekte 3D bare når skjermkortet faktisk klarer det: OpenGL ES 3, og begge grafikkprogrammene virker.
         *  Prøves én gang i et lite usynlig vindu – ellers ville en feil gitt svart skjerm eller krasj. */
        fun supported(ctx: Context): Boolean {
            probed?.let { return it }
            val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as? android.app.ActivityManager
            val ok = am != null && am.deviceConfigurationInfo.reqGlEsVersion >= 0x30000 && runCatching { probe() }.getOrDefault(false)
            probed = ok
            return ok
        }

        private fun probe(): Boolean {
            val dpy = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            if (dpy == EGL14.EGL_NO_DISPLAY || !EGL14.eglInitialize(dpy, IntArray(2), 0, IntArray(2), 1)) return false
            var ctx = EGL14.EGL_NO_CONTEXT; var surf = EGL14.EGL_NO_SURFACE
            try {
                val attrs = intArrayOf(EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_DEPTH_SIZE, 16,
                    EGL14.EGL_RENDERABLE_TYPE, 0x40 /* ES3 */, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT, EGL14.EGL_NONE)
                val cfgs = arrayOfNulls<android.opengl.EGLConfig>(1); val n = IntArray(1)
                if (!EGL14.eglChooseConfig(dpy, attrs, 0, cfgs, 0, 1, n, 0) || n[0] == 0) return false
                ctx = EGL14.eglCreateContext(dpy, cfgs[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0)
                if (ctx == EGL14.EGL_NO_CONTEXT) return false
                surf = EGL14.eglCreatePbufferSurface(dpy, cfgs[0], intArrayOf(EGL14.EGL_WIDTH, 4, EGL14.EGL_HEIGHT, 4, EGL14.EGL_NONE), 0)
                if (surf == EGL14.EGL_NO_SURFACE || !EGL14.eglMakeCurrent(dpy, surf, surf, ctx)) return false
                return PlanRenderer.programWorks(PlanRenderer.VS, PlanRenderer.FS) && PlanRenderer.programWorks(PlanRenderer.GLOW_VS, PlanRenderer.GLOW_FS)
            } finally {
                EGL14.eglMakeCurrent(dpy, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
                if (surf != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(dpy, surf)
                if (ctx != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(dpy, ctx)
            }
        }
    }

    /** Glatte kanter (4× MSAA) når skjermkortet har det, ellers vanlig. */
    private class MsaaChooser : EGLConfigChooser {
        override fun chooseConfig(egl: EGL10, display: EGLDisplay): EGLConfig {
            val ES3 = 0x40
            fun pick(samples: Int): EGLConfig? {
                val attrs = intArrayOf(EGL10.EGL_RED_SIZE, 8, EGL10.EGL_GREEN_SIZE, 8, EGL10.EGL_BLUE_SIZE, 8, EGL10.EGL_DEPTH_SIZE, 16,
                    EGL10.EGL_RENDERABLE_TYPE, ES3, EGL10.EGL_SAMPLE_BUFFERS, if (samples > 0) 1 else 0, EGL10.EGL_SAMPLES, samples, EGL10.EGL_NONE)
                val n = IntArray(1)
                val cfgs = arrayOfNulls<EGLConfig>(1)
                return if (egl.eglChooseConfig(display, attrs, cfgs, 1, n) && n[0] > 0) cfgs[0] else null
            }
            return pick(4) ?: pick(0) ?: throw IllegalStateException("No EGL config")   // nås ikke: supported() har allerede prøvd
        }
    }
}

class PlanRenderer : GLSurfaceView.Renderer {
    /** Én lampe: posisjon i planen (x, y, høyde), farge, styrke 0–1 (0 = av). */
    data class LampLight(val x: Double, val y: Double, val z: Double, val color: Color, val power: Float)
    data class Frame(val floor: Floor, val eye: V3, val dir: V3, val walking: Boolean, val lamps: List<LampLight>, val texDir: File)

    @Volatile var pending: Frame? = null
    private var frame: Frame? = null
    private var builtFor: Floor? = null
    private var w = 1; private var h = 1

    private var prog = 0; private var glowProg = 0
    private class Mesh(val vbo: Int, val ibo: Int, val count: Int)
    private class WallPart(val mesh: Mesh, val nx: Float, val nz: Float, val mx: Float, val mz: Float, val side: Float)
    private var statics: Mesh? = null
    private val walls = mutableListOf<WallPart>()
    private val scans = mutableListOf<Pair<Mesh, FloatArray>>()       // ekte rom + forskyvning (x, z)
    private var sphere: Mesh? = null
    private var quad: Mesh? = null
    private val proj = FloatArray(16); private val view = FloatArray(16); private val vp = FloatArray(16)
    private val model = FloatArray(16); private val mvp = FloatArray(16)

    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) {
        prog = program(VS, FS)
        glowProg = program(GLOW_VS, GLOW_FS)
        sphere = sphereMesh()
        quad = upload(floatArrayOf(-1f, -1f, 0f, 0f, 0f, 1f, 1f, 1f, 1f, 1f, 1f, -1f, 0f, 0f, 0f, 1f, 1f, 1f, 1f, 1f,
                                   1f, 1f, 0f, 0f, 0f, 1f, 1f, 1f, 1f, 1f, -1f, 1f, 0f, 0f, 0f, 1f, 1f, 1f, 1f, 1f), intArrayOf(0, 1, 2, 0, 2, 3))
        builtFor = null
        GLES30.glEnable(GLES30.GL_DEPTH_TEST)
    }

    override fun onSurfaceChanged(gl: GL10?, width: Int, height: Int) {
        w = max(1, width); h = max(1, height)
        GLES30.glViewport(0, 0, w, h)
        // samme brennvidde som den tegnede visningen (focal = 0,95 × høyden), så trykk treffer riktig
        val fovy = Math.toDegrees(2 * atan(0.5 / 0.95)).toFloat()
        Matrix.perspectiveM(proj, 0, fovy, w.toFloat() / h, 0.08f, 300f)
    }

    override fun onDrawFrame(gl: GL10?) {
        pending?.let { frame = it }
        val f = frame
        GLES30.glClearColor(0.051f, 0.059f, 0.082f, 1f)
        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT or GLES30.GL_DEPTH_BUFFER_BIT)
        if (f == null) return
        if (builtFor !== f.floor) build(f)
        val e = gl3(f.eye); val d = gl3(f.dir)
        Matrix.setLookAtM(view, 0, e[0], e[1], e[2], e[0] + d[0], e[1] + d[1], e[2] + d[2], 0f, 1f, 0f)
        Matrix.multiplyMM(vp, 0, proj, 0, view, 0)

        // lys: de sterkeste 16 lampene
        val lit = f.lamps.filter { it.power > 0f }.sortedByDescending { it.power }.take(16)
        val lpos = FloatArray(16 * 3); val lcol = FloatArray(16 * 3)
        lit.forEachIndexed { i, l ->
            val p = gl3(V3(l.x, l.y, l.z)); System.arraycopy(p, 0, lpos, i * 3, 3)
            val k = 0.35f + 2.4f * l.power
            lcol[i * 3] = l.color.red * k; lcol[i * 3 + 1] = l.color.green * k; lcol[i * 3 + 2] = l.color.blue * k
        }
        GLES30.glUseProgram(prog)
        GLES30.glUniform3fv(u(prog, "uLPos"), 16, lpos, 0)
        GLES30.glUniform3fv(u(prog, "uLCol"), 16, lcol, 0)
        GLES30.glUniform1i(u(prog, "uN"), lit.size)
        val amb = if (lit.isEmpty()) 0.32f else 0.11f
        GLES30.glUniform3f(u(prog, "uAmb"), amb, amb * 1.05f, amb * 1.2f)
        GLES30.glUniform3f(u(prog, "uEye"), e[0], e[1], e[2])
        GLES30.glUniform3f(u(prog, "uEmit"), 0f, 0f, 0f)

        GLES30.glDisable(GLES30.GL_BLEND)
        GLES30.glDepthMask(true)
        Matrix.setIdentityM(model, 0)
        statics?.let { draw(it, model, 1f) }
        GLES30.glEnable(GLES30.GL_CULL_FACE)                  // ekte rom: tak og yttervegger borte sett utenfra
        GLES30.glCullFace(GLES30.GL_BACK)
        for ((m, off) in scans) {
            Matrix.setIdentityM(model, 0); Matrix.translateM(model, 0, off[0], 0f, off[1])
            draw(m, model, 1f)
        }
        GLES30.glDisable(GLES30.GL_CULL_FACE)
        // lampene som små lysende kuler
        for (l in f.lamps) {
            val p = gl3(V3(l.x, l.y, l.z))
            Matrix.setIdentityM(model, 0); Matrix.translateM(model, 0, p[0], p[1], p[2]); Matrix.scaleM(model, 0, 0.065f, 0.065f, 0.065f)
            val on = l.power > 0f
            val k = 1.2f + 2.5f * l.power
            GLES30.glUniform3f(u(prog, "uEmit"), if (on) l.color.red * k else 0f, if (on) l.color.green * k else 0f, if (on) l.color.blue * k else 0f)
            sphere?.let { draw(it, model, 1f) }
        }
        GLES30.glUniform3f(u(prog, "uEmit"), 0f, 0f, 0f)
        // vegger: de som står mellom deg og rommet blir nesten borte (som et dukkehus)
        Matrix.setIdentityM(model, 0)
        val opaque = walls.filter { f.walking || !facingAway(it, e) }
        val faded = walls - opaque.toSet()
        for (wp in opaque) draw(wp.mesh, model, 1f)
        GLES30.glEnable(GLES30.GL_BLEND)
        GLES30.glBlendFunc(GLES30.GL_SRC_ALPHA, GLES30.GL_ONE_MINUS_SRC_ALPHA)
        GLES30.glDepthMask(false)
        for (wp in faded) draw(wp.mesh, model, 0.07f)
        // glød rundt lampene som er på
        GLES30.glBlendFunc(GLES30.GL_SRC_ALPHA, GLES30.GL_ONE)
        GLES30.glUseProgram(glowProg)
        for (l in f.lamps) {
            if (l.power <= 0f) continue
            val p = gl3(V3(l.x, l.y, l.z))
            GLES30.glUniformMatrix4fv(u(glowProg, "uVP"), 1, false, vp, 0)
            GLES30.glUniform3f(u(glowProg, "uCenter"), p[0], p[1], p[2])
            GLES30.glUniform3f(u(glowProg, "uRight"), view[0], view[4], view[8])
            GLES30.glUniform3f(u(glowProg, "uUp"), view[1], view[5], view[9])
            GLES30.glUniform1f(u(glowProg, "uSize"), 0.25f + 0.45f * l.power)
            GLES30.glUniform4f(u(glowProg, "uColor"), l.color.red, l.color.green, l.color.blue, 0.55f + 0.4f * l.power)
            quad?.let { bind(it, glowProg); GLES30.glDrawElements(GLES30.GL_TRIANGLES, it.count, GLES30.GL_UNSIGNED_INT, 0) }
        }
        GLES30.glDepthMask(true)
        GLES30.glDisable(GLES30.GL_BLEND)
    }

    private fun facingAway(wp: WallPart, eye: FloatArray): Boolean {
        val tx = eye[0] - wp.mx; val tz = eye[2] - wp.mz
        val l = hypot(tx, tz).coerceAtLeast(0.01f)
        val facing = (wp.nx * tx + wp.nz * tz) / l
        return kotlin.math.abs(facing) > 0.3f && facing * wp.side < 0
    }

    private fun draw(m: Mesh, mdl: FloatArray, alpha: Float) {
        Matrix.multiplyMM(mvp, 0, vp, 0, mdl, 0)
        GLES30.glUniformMatrix4fv(u(prog, "uMVP"), 1, false, mvp, 0)
        GLES30.glUniformMatrix4fv(u(prog, "uModel"), 1, false, mdl, 0)
        GLES30.glUniform1f(u(prog, "uAlpha"), alpha)
        bind(m, prog)
        GLES30.glDrawElements(GLES30.GL_TRIANGLES, m.count, GLES30.GL_UNSIGNED_INT, 0)
    }

    private fun bind(m: Mesh, p: Int) {
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, m.vbo)
        GLES30.glBindBuffer(GLES30.GL_ELEMENT_ARRAY_BUFFER, m.ibo)
        val stride = 10 * 4
        for ((name, size, off) in listOf(Triple("aPos", 3, 0), Triple("aNrm", 3, 12), Triple("aCol", 4, 24))) {
            val loc = GLES30.glGetAttribLocation(p, name)
            if (loc < 0) continue
            GLES30.glEnableVertexAttribArray(loc)
            GLES30.glVertexAttribPointer(loc, size, GLES30.GL_FLOAT, false, stride, off)
        }
    }

    // ------------------------------------------------------------------ bygging av geometri
    private class Builder {
        val v = ArrayList<Float>(4096); val i = ArrayList<Int>(4096)
        fun tri(a: FloatArray, b: FloatArray, c: FloatArray, col: Color, n: FloatArray? = null) {
            val nn = n ?: run {
                val ux = b[0] - a[0]; val uy = b[1] - a[1]; val uz = b[2] - a[2]
                val wx = c[0] - a[0]; val wy = c[1] - a[1]; val wz = c[2] - a[2]
                var x = uy * wz - uz * wy; var y = uz * wx - ux * wz; var z = ux * wy - uy * wx
                val l = sqrt(x * x + y * y + z * z).coerceAtLeast(1e-6f); x /= l; y /= l; z /= l
                floatArrayOf(x, y, z)
            }
            val base = v.size / 10
            for (p in listOf(a, b, c)) { v += p[0]; v += p[1]; v += p[2]; v += nn[0]; v += nn[1]; v += nn[2]; v += col.red; v += col.green; v += col.blue; v += 1f }
            i += base; i += base + 1; i += base + 2
        }
        fun quad(a: FloatArray, b: FloatArray, c: FloatArray, d: FloatArray, col: Color) { tri(a, b, c, col); tri(a, c, d, col) }
        fun box(cx: Float, cy: Float, cz: Float, sx: Float, sy: Float, sz: Float, rot: Float, col: Color) {
            val cs = cos(rot); val sn = sin(rot)
            fun p(dx: Float, dy: Float, dz: Float): FloatArray {
                val x = dx * cs - dz * sn; val z = dx * sn + dz * cs
                return floatArrayOf(cx + x, cy + dy, cz + z)
            }
            val hx = sx / 2; val hy = sy / 2; val hz = sz / 2
            val c = arrayOf(p(-hx, -hy, -hz), p(hx, -hy, -hz), p(hx, -hy, hz), p(-hx, -hy, hz), p(-hx, hy, -hz), p(hx, hy, -hz), p(hx, hy, hz), p(-hx, hy, hz))
            for (q in arrayOf(intArrayOf(0, 1, 2, 3), intArrayOf(7, 6, 5, 4), intArrayOf(0, 4, 5, 1), intArrayOf(1, 5, 6, 2), intArrayOf(2, 6, 7, 3), intArrayOf(3, 7, 4, 0)))
                quad(c[q[0]], c[q[1]], c[q[2]], c[q[3]], col)
        }
        fun mesh(r: PlanRenderer) = if (i.isEmpty()) null else r.upload(v.toFloatArray(), i.toIntArray())
    }

    private fun build(f: Frame) {
        builtFor = f.floor
        walls.clear(); scans.clear(); statics = null
        val fl = f.floor
        // rom med grundig scanning (3D-nett fra iPhone)
        val meshRooms = mutableListOf<FloatArray>()
        for (r in fl.rooms) {
            val file = r.extra.optString("mesh").takeIf { it.isNotEmpty() } ?: continue
            val ref = r.extra.optJSONArray("mesh_ref") ?: continue
            if (ref.length() < 2) continue
            val m = loadGlm(File(f.texDir, File(file).name)) ?: continue
            val dx = (r.x - ref.optDouble(0)).toFloat(); val dy = (r.y - ref.optDouble(1)).toFloat()
            scans += m to floatArrayOf(dx, -dy)
            meshRooms += floatArrayOf((r.x - 0.3).toFloat(), (r.y - 0.3).toFloat(), (r.x + r.w + 0.3).toFloat(), (r.y + r.h + 0.3).toFloat())
        }
        fun inMesh(x: Double, y: Double) = meshRooms.any { x >= it[0] && x <= it[2] && y >= it[1] && y <= it[3] }
        val meshIds = fl.rooms.filter { r -> scans.isNotEmpty() && inMesh(r.x + r.w / 2, r.y + r.h / 2) && r.extra.optString("mesh").isNotEmpty() }.map { it.id }.toSet()

        val b = Builder()
        for (r in fl.rooms) {
            if (r.id in meshIds) continue
            val pts = r.poly ?: listOf(r.x to r.y, (r.x + r.w) to r.y, (r.x + r.w) to (r.y + r.h), r.x to (r.y + r.h))
            val col = if (r.outdoor) Color(0.10f, 0.17f, 0.12f) else Color(0.30f, 0.29f, 0.28f)
            for (t in triangulate(pts)) {
                val (a, c2, d) = t.map { pts[it] }
                b.tri(gl3f(a.first, a.second, 0.0), gl3f(d.first, d.second, 0.0), gl3f(c2.first, c2.second, 0.0), col, floatArrayOf(0f, 1f, 0f))
            }
        }
        for (m in fl.furniture) {
            if (inMesh(m.x, m.y)) continue
            for (p in FurnitureParts.of(m.type, m.w, m.d, m.h)) {
                // møbelets egne mål -> plan (rotert), så GL (x, høyde, -y)
                val c = cos(m.rot); val s = sin(m.rot)
                val px = m.x + p.x * c - p.z * s; val py = m.y + p.x * s + p.z * c
                b.box(px.toFloat(), p.y.toFloat(), (-py).toFloat(), p.w.toFloat(), p.h.toFloat(), p.d.toFloat(), (-m.rot).toFloat(), p.color)
            }
        }
        statics = b.mesh(this)
        // vegger (dører og vinduer har vegg over/under seg)
        val bnd = fl.bounds
        val cx = (bnd[0] + bnd[2]) / 2; val cy = (bnd[1] + bnd[3]) / 2
        val hmax = fl.rooms.mapNotNull { it.height }.maxOrNull() ?: 2.5
        for (wl in fl.walls) {
            val mx = (wl.x1 + wl.x2) / 2; val my = (wl.y1 + wl.y2) / 2
            if (inMesh(mx, my) || wl.kind == "opening") continue
            val ln = hypot(wl.x2 - wl.x1, wl.y2 - wl.y1); if (ln < 0.02) continue
            val ang = kotlin.math.atan2(wl.y2 - wl.y1, wl.x2 - wl.x1)
            // normal i GL (x, -y): planens venstre-normal (-dy, dx) -> GL (-dy, -dx)
            val pnx = -(wl.y2 - wl.y1) / ln; val pny = (wl.x2 - wl.x1) / ln
            val side = if ((cx - mx) * pnx + (cy - my) * pny > 0) 1f else -1f
            val parts = when (wl.kind) { "door" -> listOf(2.05 to hmax); "window" -> listOf(0.0 to 0.9, 2.1 to hmax); else -> listOf(0.0 to hmax) }
            val wb = Builder()
            for ((lo, hi) in parts) {
                if (hi - lo < 0.02) continue
                wb.box(mx.toFloat(), ((lo + hi) / 2).toFloat(), (-my).toFloat(), ln.toFloat(), (hi - lo).toFloat(), 0.08f, (-ang).toFloat(), Color(0.79f, 0.77f, 0.74f))
            }
            if (wl.kind == "window") wb.box(mx.toFloat(), 1.5f, (-my).toFloat(), ln.toFloat(), 1.2f, 0.02f, (-ang).toFloat(), Color(0.55f, 0.72f, 0.88f))
            wb.mesh(this)?.let { walls += WallPart(it, pnx.toFloat(), (-pny).toFloat(), mx.toFloat(), (-my).toFloat(), side) }
        }
    }

    /** Øre-klipping for (gjerne konkave) rom. */
    private fun triangulate(p: List<Pair<Double, Double>>): List<List<Int>> {
        val n = p.size; if (n < 3) return emptyList()
        var area = 0.0
        for (k in 0 until n) { val a = p[k]; val c = p[(k + 1) % n]; area += a.first * c.second - c.first * a.second }
        val idx = (0 until n).toMutableList().let { if (area > 0) it else it.asReversed().toMutableList() }
        fun cross(o: Pair<Double, Double>, a: Pair<Double, Double>, b: Pair<Double, Double>) = (a.first - o.first) * (b.second - o.second) - (a.second - o.second) * (b.first - o.first)
        val out = mutableListOf<List<Int>>()
        var guard = 0
        while (idx.size > 3 && guard++ < 4 * n) {
            var cut = false
            for (k in idx.indices) {
                val i = idx[(k - 1 + idx.size) % idx.size]; val j = idx[k]; val l = idx[(k + 1) % idx.size]
                if (cross(p[i], p[j], p[l]) <= 1e-9) continue
                if (idx.any { m -> m != i && m != j && m != l && cross(p[i], p[j], p[m]) >= 0 && cross(p[j], p[l], p[m]) >= 0 && cross(p[l], p[i], p[m]) >= 0 }) continue
                out += listOf(i, j, l); idx.removeAt(k); cut = true; break
            }
            if (!cut) break
        }
        if (idx.size == 3) out += listOf(idx[0], idx[1], idx[2])
        return out
    }

    /** 3D-nett fra grundig scanning på iPhone («GLM1»). */
    private fun loadGlm(f: File): Mesh? = runCatching {
        val d = ByteBuffer.wrap(f.readBytes()).order(ByteOrder.LITTLE_ENDIAN)
        if (d.get(0) != 'G'.code.toByte() || d.get(1) != 'L'.code.toByte() || d.get(2) != 'M'.code.toByte() || d.get(3) != '1'.code.toByte()) return null
        val nv = d.getInt(4); val ni = d.getInt(8)
        var o = 16
        val v = FloatArray(nv * 10)
        for (k in 0 until nv) { v[k * 10] = d.getFloat(o + k * 12); v[k * 10 + 1] = d.getFloat(o + k * 12 + 4); v[k * 10 + 2] = -d.getFloat(o + k * 12 + 8) }
        o += nv * 12
        for (k in 0 until nv) { v[k * 10 + 3] = d.getFloat(o + k * 12); v[k * 10 + 4] = d.getFloat(o + k * 12 + 4); v[k * 10 + 5] = -d.getFloat(o + k * 12 + 8) }
        o += nv * 12
        for (k in 0 until nv) {
            v[k * 10 + 6] = (d.get(o + k * 3).toInt() and 255) / 255f; v[k * 10 + 7] = (d.get(o + k * 3 + 1).toInt() and 255) / 255f
            v[k * 10 + 8] = (d.get(o + k * 3 + 2).toInt() and 255) / 255f; v[k * 10 + 9] = 1f
        }
        o += nv * 3
        // iPhone-nettet er i ARKit-koordinater (x, y opp, z) = plan (x, høyde, y); speilingen z -> -z snur trekantene
        val idx = IntArray(ni) { d.getInt(o + it * 4) }
        for (t in 0 until ni / 3) { val a = idx[t * 3 + 1]; idx[t * 3 + 1] = idx[t * 3 + 2]; idx[t * 3 + 2] = a }
        upload(v, idx)
    }.getOrNull()

    private fun sphereMesh(): Mesh {
        val v = ArrayList<Float>(); val i = ArrayList<Int>()
        val st = 12; val sl = 16
        for (a in 0..st) for (b in 0..sl) {
            val th = Math.PI * a / st; val ph = 2 * Math.PI * b / sl
            val x = (sin(th) * cos(ph)).toFloat(); val y = cos(th).toFloat(); val z = (sin(th) * sin(ph)).toFloat()
            v += listOf(x, y, z, x, y, z, 0.25f, 0.26f, 0.3f, 1f)
        }
        for (a in 0 until st) for (b in 0 until sl) {
            val p = a * (sl + 1) + b; val q = p + sl + 1
            i += listOf(p, q, p + 1, p + 1, q, q + 1)
        }
        return upload(v.toFloatArray(), i.toIntArray())
    }

    private fun upload(v: FloatArray, idx: IntArray): Mesh {
        val ids = IntArray(2); GLES30.glGenBuffers(2, ids, 0)
        val fb: FloatBuffer = ByteBuffer.allocateDirect(v.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().apply { put(v); position(0) }
        val ib: IntBuffer = ByteBuffer.allocateDirect(idx.size * 4).order(ByteOrder.nativeOrder()).asIntBuffer().apply { put(idx); position(0) }
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, ids[0]); GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER, v.size * 4, fb, GLES30.GL_STATIC_DRAW)
        GLES30.glBindBuffer(GLES30.GL_ELEMENT_ARRAY_BUFFER, ids[1]); GLES30.glBufferData(GLES30.GL_ELEMENT_ARRAY_BUFFER, idx.size * 4, ib, GLES30.GL_STATIC_DRAW)
        return Mesh(ids[0], ids[1], idx.size)
    }

    private val uniforms = HashMap<String, Int>()
    private fun u(p: Int, name: String) = uniforms.getOrPut("$p:$name") { GLES30.glGetUniformLocation(p, name) }

    private fun program(vs: String, fs: String): Int {
        fun sh(type: Int, src: String) = GLES30.glCreateShader(type).also { GLES30.glShaderSource(it, src); GLES30.glCompileShader(it) }
        val p = GLES30.glCreateProgram()
        GLES30.glAttachShader(p, sh(GLES30.GL_VERTEX_SHADER, vs)); GLES30.glAttachShader(p, sh(GLES30.GL_FRAGMENT_SHADER, fs))
        GLES30.glLinkProgram(p)
        uniforms.clear()
        return p
    }

    private fun gl3(p: V3) = floatArrayOf(p.x.toFloat(), p.z.toFloat(), (-p.y).toFloat())
    private fun gl3f(x: Double, y: Double, z: Double) = floatArrayOf(x.toFloat(), z.toFloat(), (-y).toFloat())

    companion object {
        /** Lar grafikkprogrammet seg lage på dette skjermkortet? (brukes av testen før ekte 3D slås på) */
        fun programWorks(vs: String, fs: String): Boolean {
            val st = IntArray(1)
            fun sh(type: Int, src: String): Int {
                val id = GLES30.glCreateShader(type); GLES30.glShaderSource(id, src); GLES30.glCompileShader(id)
                GLES30.glGetShaderiv(id, GLES30.GL_COMPILE_STATUS, st, 0)
                return if (st[0] == 0) { GLES30.glDeleteShader(id); 0 } else id
            }
            val v = sh(GLES30.GL_VERTEX_SHADER, vs); val f = sh(GLES30.GL_FRAGMENT_SHADER, fs)
            if (v == 0 || f == 0) return false
            val p = GLES30.glCreateProgram(); GLES30.glAttachShader(p, v); GLES30.glAttachShader(p, f); GLES30.glLinkProgram(p)
            GLES30.glGetProgramiv(p, GLES30.GL_LINK_STATUS, st, 0)
            GLES30.glDeleteProgram(p); GLES30.glDeleteShader(v); GLES30.glDeleteShader(f)
            return st[0] != 0
        }

        const val VS = """#version 300 es
in vec3 aPos; in vec3 aNrm; in vec4 aCol;
uniform mat4 uMVP; uniform mat4 uModel;
out vec3 vPos; out vec3 vNrm; out vec4 vCol;
void main() {
    vec4 wp = uModel * vec4(aPos, 1.0);
    vPos = wp.xyz; vNrm = mat3(uModel) * aNrm; vCol = aCol;
    gl_Position = uMVP * vec4(aPos, 1.0);
}"""
        const val FS = """#version 300 es
precision mediump float;
in vec3 vPos; in vec3 vNrm; in vec4 vCol;
uniform vec3 uLPos[16]; uniform vec3 uLCol[16]; uniform int uN;
uniform vec3 uAmb; uniform vec3 uEye; uniform vec3 uEmit; uniform float uAlpha;
out vec4 frag;
void main() {
    vec3 n = normalize(vNrm);
    vec3 toEye = normalize(uEye - vPos);
    if (dot(n, toEye) < 0.0) n = -n;                 // vegger og møbler lyses fra begge sider
    vec3 base = vCol.rgb;
    vec3 c = base * uAmb * (0.6 + 0.4 * max(n.y, 0.0));
    for (int i = 0; i < 16; i++) {
        if (i >= uN) break;
        vec3 L = uLPos[i] - vPos;
        float d2 = dot(L, L);
        vec3 l = L * inversesqrt(max(d2, 1e-4));
        float att = 1.0 / (1.0 + 0.9 * d2);
        float diff = max(dot(n, l), 0.0);
        float spec = pow(max(dot(n, normalize(l + toEye)), 0.0), 24.0) * 0.12;
        c += (base * diff + spec) * uLCol[i] * att;
    }
    c += uEmit;
    c = c / (1.0 + c);                                // myk tonekurve: sterkt lys blir ikke hvitt med en gang
    frag = vec4(pow(c, vec3(1.0 / 1.6)), vCol.a * uAlpha);
}"""
        const val GLOW_VS = """#version 300 es
in vec3 aPos;
uniform mat4 uVP; uniform vec3 uCenter; uniform vec3 uRight; uniform vec3 uUp; uniform float uSize;
out vec2 vUv;
void main() {
    vUv = aPos.xy;
    vec3 p = uCenter + (uRight * aPos.x + uUp * aPos.y) * uSize;
    gl_Position = uVP * vec4(p, 1.0);
}"""
        const val GLOW_FS = """#version 300 es
precision mediump float;
in vec2 vUv; uniform vec4 uColor;
out vec4 frag;
void main() {
    float r = length(vUv);
    float a = exp(-r * r * 4.0) * (1.0 - smoothstep(0.85, 1.0, r));
    frag = vec4(mix(uColor.rgb, vec3(1.0), exp(-r * r * 30.0) * 0.8), a * uColor.a);
}"""
    }
}

/** Møbler bygd av deler, som på iPhone og PC: (bredde, høyde, dybde, x, y, z, farge) i møbelets egne mål. */
object FurnitureParts {
    data class Part(val w: Double, val h: Double, val d: Double, val x: Double, val y: Double, val z: Double, val color: Color)

    fun of(kind: String, w: Double, d: Double, hh: Double): List<Part> {
        val wood = Color(0xFF8C6B4D); val fabric = Color(0xFF6B7390); val white = Color(0xFFE6E6E6); val steel = Color(0xFFBFC3C8)
        val out = mutableListOf<Part>()
        fun part(bw: Double, bh: Double, bd: Double, x: Double, y: Double, z: Double, c: Color) { out += Part(max(0.01, bw), max(0.01, bh), max(0.01, bd), x, y, z, c) }
        fun legs(lw: Double, ld: Double, lh: Double, c: Color, t: Double = 0.04) {
            for (sx in listOf(-1, 1)) for (sz in listOf(-1, 1)) part(t, lh, t, sx * (lw / 2 - t), lh / 2, sz * (ld / 2 - t), c)
        }
        when (kind) {
            "sofa" -> {
                val seat = min(0.45, hh * 0.55)
                part(w, seat * 0.6, d, 0.0, seat * 0.3, 0.0, fabric)
                part(w - 0.3, seat * 0.4, d * 0.75, 0.0, seat * 0.8, d * 0.1, fabric)
                part(w, hh - seat * 0.6, 0.2, 0.0, seat * 0.6 + (hh - seat * 0.6) / 2, -d / 2 + 0.1, fabric)
                for (sx in listOf(-1, 1)) part(0.16, seat + 0.15, d, sx * (w / 2 - 0.08), (seat + 0.15) / 2, 0.0, fabric)
            }
            "bed" -> {
                part(w, 0.3, d, 0.0, 0.15, 0.0, wood); part(w - 0.06, 0.22, d - 0.06, 0.0, 0.41, 0.0, white)
                part(w - 0.04, 0.05, d * 0.6, 0.0, 0.53, d * 0.18, Color(0xFFC7CCDB))
                val n = if (w > 1.2) 2 else 1
                for (k in 0 until n) part(min(0.6, w / n - 0.1), 0.12, 0.35, if (n == 1) 0.0 else (k - 0.5) * w / 2, 0.58, -d / 2 + 0.3, white)
                val hb = max(0.5, hh - 0.3); part(w, hb, 0.06, 0.0, hb / 2 + 0.3, -d / 2 + 0.03, wood)
            }
            "table" -> { part(w, 0.04, d, 0.0, hh - 0.02, 0.0, wood); legs(w, d, hh - 0.04, wood) }
            "chair" -> {
                val seat = min(0.46, hh * 0.55)
                part(w, 0.05, d, 0.0, seat, 0.0, wood); legs(w, d, seat, wood, 0.035)
                part(w, hh - seat, 0.04, 0.0, seat + (hh - seat) / 2, -d / 2 + 0.02, wood)
            }
            "television" -> part(w, hh, max(0.03, min(0.06, d)), 0.0, hh / 2, 0.0, Color(0xFF0D0D0D))
            "toilet" -> { part(w * 0.8, 0.4, d * 0.6, 0.0, 0.2, d * 0.15, white); part(w, max(0.3, hh - 0.4), 0.18, 0.0, 0.4 + max(0.3, hh - 0.4) / 2, -d / 2 + 0.09, white) }
            "sink" -> { part(w, hh, d, 0.0, hh / 2, 0.0, white); part(w * 0.7, 0.02, d * 0.6, 0.0, hh + 0.01, 0.0, steel) }
            else -> part(w, hh, d, 0.0, hh / 2, 0.0, Color(0xFF8A8F99))
        }
        return out
    }
}
