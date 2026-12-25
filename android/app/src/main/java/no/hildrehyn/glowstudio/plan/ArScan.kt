package no.hildrehyn.glowstudio.plan

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.opengl.GLSurfaceView
import android.opengl.Matrix
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Undo
import androidx.compose.material.icons.rounded.AddLocationAlt
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import com.google.ar.core.ArCoreApk
import com.google.ar.core.Config
import com.google.ar.core.Frame
import com.google.ar.core.Plane
import com.google.ar.core.Session
import com.google.ar.core.TrackingState
import com.google.ar.core.Coordinates2d
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import no.hildrehyn.glowstudio.tr
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10
import kotlin.math.abs
import kotlin.math.hypot

/**
 * Scanning på Android med Google ARCore: pek midt på skjermen mot hvert hjørne av rommet på gulvet og trykk «Hjørne».
 * Gulvet finnes automatisk (og med dybde på telefoner som har det), og målene blir like nøyaktige som et målebånd.
 * Rommet lagres i «Min bolig» med riktig form, og kan sendes til PC-en som de scannede rommene fra iPhone.
 */
object ArScanSupport {
    fun available(ctx: Context): Boolean = runCatching {
        val a = ArCoreApk.getInstance().checkAvailability(ctx)
        a.isSupported || a.isTransient
    }.getOrDefault(false)
}

class ArScanState {
    val corners = MutableStateFlow<List<FloatArray>>(emptyList())     // (x, z) i ARCore-verdenen, på gulvet
    private val _hint = MutableStateFlow("")
    val hint = _hint.asStateFlow()
    val live = MutableStateFlow<FloatArray?>(null)                     // punktet midt på skjermen, på gulvet
    @Volatile var floorY: Float? = null
    fun setHint(s: String) { if (_hint.value != s) _hint.value = s }
    fun add() { live.value?.let { corners.value = corners.value + floatArrayOf(it[0], it[1]) } }
    fun undo() { corners.value = corners.value.dropLast(1) }
}

class ArScanRenderer(private val ctx: Context, private val st: ArScanState) : GLSurfaceView.Renderer {
    var session: Session? = null
    private var tex = 0
    private var bgProg = 0; private var lineProg = 0
    private var w = 1; private var h = 1
    private var rotation = 0
    private val quad: FloatBuffer = buf(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f))
    private val uv: FloatBuffer = buf(FloatArray(8))
    private val view = FloatArray(16); private val proj = FloatArray(16); private val vp = FloatArray(16)

    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) {
        val t = IntArray(1); GLES30.glGenTextures(1, t, 0); tex = t[0]
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, tex)
        GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_LINEAR)
        GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_LINEAR)
        bgProg = prog(BG_VS, BG_FS); lineProg = prog(LINE_VS, LINE_FS)
        session?.setCameraTextureName(tex)
    }

    override fun onSurfaceChanged(gl: GL10?, width: Int, height: Int) {
        w = width; h = height
        GLES30.glViewport(0, 0, w, h)
        @Suppress("DEPRECATION")
        rotation = (ctx.getSystemService(Context.WINDOW_SERVICE) as android.view.WindowManager).defaultDisplay.rotation
        session?.setDisplayGeometry(rotation, w, h)
    }

    override fun onDrawFrame(gl: GL10?) {
        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT or GLES30.GL_DEPTH_BUFFER_BIT)
        val s = session ?: return
        s.setCameraTextureName(tex)
        val frame: Frame = runCatching { s.update() }.getOrNull() ?: return
        drawBackground(frame)
        val cam = frame.camera
        if (cam.trackingState != TrackingState.TRACKING) { st.setHint(tr("Move the phone slowly so it can see the room.")); st.live.value = null; return }
        cam.getViewMatrix(view, 0); cam.getProjectionMatrix(proj, 0, 0.05f, 50f)
        Matrix.multiplyMM(vp, 0, proj, 0, view, 0)
        // finn gulvet: det laveste vannrette planet ARCore har sett
        if (st.floorY == null) {
            val floor = s.getAllTrackables(Plane::class.java)
                .filter { it.trackingState == TrackingState.TRACKING && it.type == Plane.Type.HORIZONTAL_UPWARD_FACING }
                .minByOrNull { it.centerPose.ty() }
            if (floor != null) st.floorY = floor.centerPose.ty()
            else for (hit in frame.hitTest(w / 2f, h / 2f)) {
                val tk = hit.trackable
                if (tk is Plane && tk.type == Plane.Type.HORIZONTAL_UPWARD_FACING) { st.floorY = hit.hitPose.ty(); break }
            }
        }
        val fy = st.floorY
        if (fy == null) { st.setHint(tr("Point the phone at the floor and move it slowly until the floor is found.")); st.live.value = null; return }
        // midten av skjermen -> stråle fra kameraet -> treffpunkt på gulvet
        val p = cam.displayOrientedPose
        val o = floatArrayOf(p.tx(), p.ty(), p.tz())
        val z = p.zAxis
        val d = floatArrayOf(-z[0], -z[1], -z[2])
        if (d[1] > -0.05f) { st.setHint(tr("Tilt the phone down towards the corner on the floor.")); st.live.value = null }
        else {
            val t = (fy - o[1]) / d[1]
            st.live.value = floatArrayOf(o[0] + d[0] * t, o[2] + d[2] * t)
            st.setHint(if (st.corners.value.isEmpty()) tr("Aim the dot at a corner of the room on the floor and tap Corner.")
                       else tr("Go to the next corner. Tap Done when you have been round the whole room."))
        }
        drawLines(fy)
    }

    private fun drawBackground(frame: Frame) {
        if (frame.hasDisplayGeometryChanged()) {
            frame.transformCoordinates2d(Coordinates2d.OPENGL_NORMALIZED_DEVICE_COORDINATES, quad, Coordinates2d.TEXTURE_NORMALIZED, uv)
        }
        if (frame.timestamp == 0L) return
        GLES30.glDisable(GLES30.GL_DEPTH_TEST)
        GLES30.glUseProgram(bgProg)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, tex)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(bgProg, "uTex"), 0)
        val ap = GLES30.glGetAttribLocation(bgProg, "aPos"); val at = GLES30.glGetAttribLocation(bgProg, "aUv")
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, 0)
        quad.position(0); uv.position(0)
        GLES30.glEnableVertexAttribArray(ap); GLES30.glVertexAttribPointer(ap, 2, GLES30.GL_FLOAT, false, 0, quad)
        GLES30.glEnableVertexAttribArray(at); GLES30.glVertexAttribPointer(at, 2, GLES30.GL_FLOAT, false, 0, uv)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
    }

    /** Hjørnene, linjene mellom dem og et sikte der du peker – tegnet på gulvet. */
    private fun drawLines(fy: Float) {
        val pts = st.corners.value.toMutableList()
        val live = st.live.value
        val v = ArrayList<Float>()
        fun seg(a: FloatArray, b: FloatArray) { v += listOf(a[0], fy, a[1], b[0], fy, b[1]) }
        for (i in 1 until pts.size) seg(pts[i - 1], pts[i])
        if (live != null && pts.isNotEmpty()) seg(pts.last(), live)
        if (live != null && pts.size >= 2) seg(live, pts.first())
        // kryss for hvert hjørne og siktet
        for (c in pts + listOfNotNull(live)) { val r = 0.06f; seg(floatArrayOf(c[0] - r, c[1]), floatArrayOf(c[0] + r, c[1])); seg(floatArrayOf(c[0], c[1] - r), floatArrayOf(c[0], c[1] + r)) }
        if (v.isEmpty()) return
        GLES30.glUseProgram(lineProg)
        GLES30.glUniformMatrix4fv(GLES30.glGetUniformLocation(lineProg, "uVP"), 1, false, vp, 0)
        GLES30.glUniform4f(GLES30.glGetUniformLocation(lineProg, "uColor"), 0.55f, 0.8f, 1f, 1f)
        val b = buf(v.toFloatArray())
        val ap = GLES30.glGetAttribLocation(lineProg, "aPos")
        GLES30.glEnableVertexAttribArray(ap); GLES30.glVertexAttribPointer(ap, 3, GLES30.GL_FLOAT, false, 0, b)
        GLES30.glLineWidth(6f)
        GLES30.glDrawArrays(GLES30.GL_LINES, 0, v.size / 3)
    }

    private fun buf(a: FloatArray): FloatBuffer = ByteBuffer.allocateDirect(a.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().apply { put(a); position(0) }
    private fun prog(vs: String, fs: String): Int {
        fun sh(t: Int, src: String) = GLES30.glCreateShader(t).also { GLES30.glShaderSource(it, src); GLES30.glCompileShader(it) }
        return GLES30.glCreateProgram().also { GLES30.glAttachShader(it, sh(GLES30.GL_VERTEX_SHADER, vs)); GLES30.glAttachShader(it, sh(GLES30.GL_FRAGMENT_SHADER, fs)); GLES30.glLinkProgram(it) }
    }

    companion object {
        const val BG_VS = "attribute vec2 aPos; attribute vec2 aUv; varying vec2 vUv; void main(){ vUv = aUv; gl_Position = vec4(aPos, 0.0, 1.0); }"
        const val BG_FS = "#extension GL_OES_EGL_image_external : require\nprecision mediump float; varying vec2 vUv; uniform samplerExternalOES uTex; void main(){ gl_FragColor = texture2D(uTex, vUv); }"
        const val LINE_VS = "attribute vec3 aPos; uniform mat4 uVP; void main(){ gl_Position = uVP * vec4(aPos, 1.0); }"
        const val LINE_FS = "precision mediump float; uniform vec4 uColor; void main(){ gl_FragColor = uColor; }"
    }
}

/** Fullskjerm: scann et rom med kameraet. onDone får hjørnene i meter (planens x, y) og takhøyden. */
@Composable
fun ArScanScreen(onCancel: () -> Unit, onDone: (List<Pair<Double, Double>>) -> Unit) {
    val ctx = LocalContext.current
    var granted by remember { mutableStateOf(ContextCompat.checkSelfPermission(ctx, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted = it; if (!it) onCancel() }
    LaunchedEffect(Unit) { if (!granted) ask.launch(Manifest.permission.CAMERA) }
    var error by remember { mutableStateOf<String?>(null) }
    val state = remember { ArScanState() }
    val corners by state.corners.collectAsState()
    val hint by state.hint.collectAsState()
    val live by state.live.collectAsState()
    var session by remember { mutableStateOf<Session?>(null) }
    var install by remember { mutableStateOf(true) }

    if (granted && session == null && error == null) {
        LaunchedEffect(install) {
            error = runCatching {
                val act = ctx as Activity
                when (ArCoreApk.getInstance().requestInstall(act, install)) {
                    ArCoreApk.InstallStatus.INSTALL_REQUESTED -> { install = false; return@LaunchedEffect }
                    else -> {}
                }
                val s = Session(ctx)
                val cfg = Config(s).apply {
                    planeFindingMode = Config.PlaneFindingMode.HORIZONTAL_AND_VERTICAL
                    focusMode = Config.FocusMode.AUTO
                    if (s.isDepthModeSupported(Config.DepthMode.AUTOMATIC)) depthMode = Config.DepthMode.AUTOMATIC   // dybde: mer nøyaktig
                    updateMode = Config.UpdateMode.LATEST_CAMERA_IMAGE
                }
                s.configure(cfg)
                session = s
                null
            }.exceptionOrNull()?.let { tr("This phone can't scan with the camera (Google Play Services for AR is missing or not supported).") }
        }
    }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        val s = session
        if (s != null) {
            val renderer = remember(s) { ArScanRenderer(ctx, state).also { it.session = s } }
            AndroidView(factory = { c ->
                GLSurfaceView(c).apply {
                    preserveEGLContextOnPause = true
                    setEGLContextClientVersion(3)
                    setEGLConfigChooser(8, 8, 8, 8, 16, 0)
                    setRenderer(renderer)
                    renderMode = GLSurfaceView.RENDERMODE_CONTINUOUSLY
                }
            }, modifier = Modifier.fillMaxSize())
            DisposableEffect(s) {
                runCatching { s.resume() }
                onDispose { renderer.session = null; runCatching { s.pause() }; runCatching { s.close() } }
            }
            // siktet midt på skjermen
            Box(Modifier.align(Alignment.Center).size(18.dp).background(Color.White.copy(alpha = 0.9f), RoundedCornerShape(9.dp)))
        }
        Column(Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(16.dp).background(Color(0xAA000000), RoundedCornerShape(16.dp)).padding(14.dp)) {
            Text(error ?: hint.ifEmpty { tr("Starting the camera …") }, color = Color.White, fontSize = 14.sp)
            if (corners.size >= 2) {
                var len = 0.0
                for (i in 1 until corners.size) len += hypot((corners[i][0] - corners[i - 1][0]).toDouble(), (corners[i][1] - corners[i - 1][1]).toDouble())
                Text(tr("%lld corners · %@ m of wall", corners.size, "%.1f".format(len)), color = Color.White.copy(alpha = 0.75f), fontSize = 12.sp)
            }
            live?.let { lv -> corners.lastOrNull()?.let { c ->
                Text("%.2f m".format(hypot((lv[0] - c[0]).toDouble(), (lv[1] - c[1]).toDouble())), color = Color(0xFF9CC9FF), fontWeight = FontWeight.Bold, fontSize = 22.sp)
            } }
        }
        Row(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(16.dp).fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically) {
            FilledTonalIconButton(onCancel) { Icon(Icons.Rounded.Close, tr("Cancel")) }
            FilledTonalIconButton({ state.undo() }, enabled = corners.isNotEmpty()) { Icon(Icons.AutoMirrored.Rounded.Undo, tr("Undo")) }
            Button({ state.add() }, enabled = live != null) { Icon(Icons.Rounded.AddLocationAlt, null); Spacer(Modifier.width(6.dp)); Text(tr("Corner")) }
            Button({ onDone(corners.map { it[0].toDouble() to it[1].toDouble() }) }, enabled = corners.size >= 3) {
                Icon(Icons.Rounded.Check, null); Spacer(Modifier.width(6.dp)); Text(tr("Done"))
            }
        }
    }
}

/** Litt orden på hjørnene: fjern punkter som ligger nesten oppå hverandre. */
fun cleanCorners(pts: List<Pair<Double, Double>>): List<Pair<Double, Double>> {
    val out = mutableListOf<Pair<Double, Double>>()
    for (p in pts) if (out.none { abs(it.first - p.first) < 0.08 && abs(it.second - p.second) < 0.08 }) out += p
    return out
}
