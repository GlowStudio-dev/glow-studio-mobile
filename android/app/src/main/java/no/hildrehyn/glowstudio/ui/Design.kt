package no.hildrehyn.glowstudio.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.platform.LocalView
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import android.os.Build
import android.view.HapticFeedbackConstants

/** Felles utseende: samme Glow Studio-stil som iPhone-appen, med Androids egne vaner (Material 3). */
object Glow {
    /** Aksentfargen kan velges under Innstillinger → Utseende (som på PC-en). */
    var accent by mutableStateOf(Color(0xFF8C78FF))
    /** Stil: "glow" (Glød), "muted" (Dempet) eller "clean" (Ren) – velges under Innstillinger → Utseende. */
    var look by mutableStateOf("glow")
    val glow get() = look == "glow"
    val muted get() = look == "muted"
    val clean get() = look == "clean"
    val warm = Color(0xFFFFC773)
    val bg = Color(0xFF090A0F)
    val card = Color(0x14FFFFFF)
    val cardBorder = Color(0x14FFFFFF)
}

val GlowColors get() = darkColorScheme(
    primary = Glow.accent, onPrimary = Color.White, background = Glow.bg, surface = Color(0xFF14151C),
    onBackground = Color.White, onSurface = Color.White, surfaceVariant = Color(0xFF1E2029), secondary = Glow.warm
)

@Composable
fun GlowTheme(content: @Composable () -> Unit) = MaterialTheme(colorScheme = GlowColors) {
    Surface(color = Glow.bg, contentColor = Color.White, content = content)
}

/** Mørk bakgrunn med myke fargeskyer fra lyset som er på. */
@Composable
fun GlowBackground(colors: List<Color>, modifier: Modifier = Modifier, content: @Composable BoxScope.() -> Unit) {
    val c = if (colors.isEmpty()) listOf(Glow.accent, Color(0xFF3366E6)) else colors.take(3)
    val c0 by animateColorAsState(c[0], tween(800), label = "c0")
    val c1 by animateColorAsState(c[minOf(1, c.size - 1)], tween(800), label = "c1")
    Box(modifier.fillMaxSize().background(Glow.bg)) {
        Canvas(Modifier.fillMaxSize().blur(110.dp)) {
            val k = if (Glow.glow) 1f else if (Glow.muted) 0.5f else 0.25f
            drawCircle(c0.copy(alpha = 0.34f * k), radius = size.width * 0.6f, center = Offset(size.width * 0.15f, size.height * 0.1f))
            drawCircle(c1.copy(alpha = 0.24f * k), radius = size.width * 0.5f, center = Offset(size.width * 0.95f, size.height * 0.4f))
        }
        content()
    }
}

/** Glasskort med avrundede hjørner, valgfritt farget av lyset. */
fun Modifier.glassCard(tint: Color? = null, corner: Dp = 22.dp): Modifier = this
    .clip(RoundedCornerShape(corner))
    .background(Glow.card)
    .then(if (tint != null) Modifier.background(tint.copy(alpha = tint.alpha * (if (Glow.glow) 1f else if (Glow.muted) 0.6f else 0.4f))) else Modifier)
    .border(1.dp, Glow.cardBorder, RoundedCornerShape(corner))

@Composable
fun SectionTitle(text: String) = Text(text, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 4.dp))

/** Tydelig vibrasjon bare når brukeren gjør noe (Androids egne mønstre for brytere og glidere). */
object Haptics {
    private fun fire(v: android.view.View, c: Int) { v.performHapticFeedback(c) }
    fun toggle(v: android.view.View, on: Boolean) = fire(v, when {
        Build.VERSION.SDK_INT >= 34 -> if (on) HapticFeedbackConstants.TOGGLE_ON else HapticFeedbackConstants.TOGGLE_OFF
        Build.VERSION.SDK_INT >= 30 -> HapticFeedbackConstants.CONFIRM
        else -> HapticFeedbackConstants.VIRTUAL_KEY })
    fun tick(v: android.view.View) = fire(v, if (Build.VERSION.SDK_INT >= 34) HapticFeedbackConstants.SEGMENT_FREQUENT_TICK else HapticFeedbackConstants.CLOCK_TICK)
    fun edge(v: android.view.View) = fire(v, if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.GESTURE_END else HapticFeedbackConstants.LONG_PRESS)
    fun tap(v: android.view.View) = fire(v, HapticFeedbackConstants.VIRTUAL_KEY)
    fun success(v: android.view.View) = fire(v, if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.LONG_PRESS)
    /** Vibrer når et nytt 10 %-trinn nås (kantene kjennes kraftigere). */
    fun step(v: android.view.View, old: Double?, new: Double) {
        val a = old?.let { if (it <= 1) -1 else (it / 10).toInt() } ?: return
        val b = if (new <= 1) -1 else (new / 10).toInt()
        if (a != b) { if (new <= 1 || new >= 100) edge(v) else tick(v) }
    }
}

/** Rundt ikon som lyser når noe er på. */
@Composable
fun LightGlyph(icon: ImageVector, on: Boolean, color: Color, size: Dp = 42.dp, onClick: (() -> Unit)? = null) {
    val view = LocalView.current
    val onNow by rememberUpdatedState(on)
    Box(
        Modifier.size(size).clip(CircleShape)
            .background(if (on) Brush.linearGradient(listOf(color, if (Glow.glow) color.copy(alpha = 0.75f) else color)) else Brush.linearGradient(listOf(Color(0x26FFFFFF), Color(0x26FFFFFF))))
            .then(if (onClick != null) Modifier.pointerInput(Unit) { detectTapGestures { Haptics.toggle(view, !onNow); onClick() } } else Modifier),
        contentAlignment = Alignment.Center
    ) { Icon(icon, null, tint = if (on) Color.Black.copy(alpha = 0.75f) else Color.White.copy(alpha = 0.85f), modifier = Modifier.size(size * 0.5f)) }
}

/** Lysstyrke som stripe: dra bortover. */
@Composable
fun MiniBrightness(value: Double, on: Boolean, color: Color, modifier: Modifier = Modifier, onChange: (Double) -> Unit) {
    var dragging by remember { mutableStateOf<Double?>(null) }
    val view = LocalView.current
    val v = dragging ?: if (on) value else 0.0
    Box(modifier.fillMaxWidth().height(24.dp).clip(RoundedCornerShape(12.dp)).background(Color(0x4D000000))
        // Bare sidelengs dra endrer lysstyrken – sveiper du opp/ned, ruller siden som vanlig.
        .pointerInput(Unit) {
            detectHorizontalDragGestures(
                onDragStart = { p -> dragging = (p.x / size.width * 100).toDouble().coerceIn(1.0, 100.0) },
                onDragEnd = { dragging = null }, onDragCancel = { dragging = null }) { ch, _ ->
                val nv = (ch.position.x / size.width * 100).toDouble().coerceIn(1.0, 100.0)
                Haptics.step(view, dragging, nv)
                dragging = nv; onChange(nv); ch.consume()
            }
        }
        .pointerInput(Unit) { detectTapGestures { p -> Haptics.tap(view); onChange((p.x / size.width * 100).toDouble().coerceIn(1.0, 100.0)) } }
    ) {
        Box(Modifier.fillMaxHeight().fillMaxWidth((v / 100).toFloat().coerceIn(0f, 1f)).background(Brush.horizontalGradient(listOf(color.copy(alpha = 0.75f), color))))
        Icon(Icons.Rounded.WbSunny, null, tint = Color.White.copy(alpha = 0.85f), modifier = Modifier.padding(start = 7.dp).size(12.dp).align(Alignment.CenterStart))
    }
}

/** Stor lysstyrkebryter som i Hurtiginnstillinger: dra opp og ned. */
@Composable
fun BrightnessPill(value: Double, on: Boolean, color: Color, modifier: Modifier = Modifier, onChange: (Double) -> Unit) {
    var local by remember(value) { mutableDoubleStateOf(value) }
    val view = LocalView.current
    Box(modifier.clip(RoundedCornerShape(34.dp)).background(Color(0x59000000)).border(1.dp, Glow.cardBorder, RoundedCornerShape(34.dp))
        .pointerInput(Unit) {
            detectVerticalDragGestures { ch, d ->
                val nv = (local - d / size.height * 100).coerceIn(1.0, 100.0)
                Haptics.step(view, local, nv)
                local = nv; onChange(nv); ch.consume()
            }
        }, contentAlignment = Alignment.BottomCenter) {
        Box(Modifier.fillMaxWidth().fillMaxHeight(if (on) (local / 100).toFloat().coerceIn(0.08f, 1f) else 0f)
            .background(Brush.verticalGradient(listOf(color, color.copy(alpha = 0.75f)))))
        Icon(if (on) Icons.Rounded.WbSunny else Icons.Rounded.LightMode, null, tint = if (on) Color.Black.copy(alpha = 0.55f) else Color.White.copy(alpha = 0.7f),
            modifier = Modifier.padding(bottom = 22.dp).size(28.dp))
    }
}

object Symbols {
    fun room(a: String, zone: Boolean = false): ImageVector = if (zone) Icons.Rounded.Layers else when (a) {
        "living_room", "lounge", "tv" -> Icons.Rounded.Weekend
        "kitchen" -> Icons.Rounded.Kitchen
        "dining" -> Icons.Rounded.Restaurant
        "bedroom", "kids_bedroom", "guest_room" -> Icons.Rounded.Bed
        "bathroom", "toilet" -> Icons.Rounded.Shower
        "office", "computer", "studio" -> Icons.Rounded.Computer
        "hallway", "staircase", "front_door" -> Icons.Rounded.MeetingRoom
        "garage", "carport" -> Icons.Rounded.DirectionsCar
        "garden", "terrace", "balcony", "porch" -> Icons.Rounded.Park
        "gym" -> Icons.Rounded.FitnessCenter
        else -> Icons.Rounded.Home
    }

    fun light(a: String): ImageVector = when {
        a.startsWith("ceiling") || a == "recessed_ceiling" -> Icons.Rounded.Lightbulb
        a.startsWith("pendant") || a.startsWith("up_and_down") -> Icons.Rounded.EmojiObjects
        a.startsWith("floor") || a == "hue_signe" -> Icons.Rounded.Highlight
        a.startsWith("table") || a == "desk_lamp" -> Icons.Rounded.WbIncandescent
        a == "hue_lightstrip" -> Icons.Rounded.LinearScale
        a == "hue_play" -> Icons.Rounded.ViewColumn
        a == "hue_go" -> Icons.Rounded.Circle
        else -> Icons.Rounded.Lightbulb
    }
}

/** Tydelig valgt knapp i segmenter (lilla = valgt). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun glowSeg() = SegmentedButtonDefaults.colors(
    activeContainerColor = Glow.accent, activeContentColor = Color.White, activeBorderColor = Glow.accent,
    inactiveContainerColor = Color(0x14FFFFFF), inactiveContentColor = Color.White.copy(alpha = 0.75f), inactiveBorderColor = Color(0x33FFFFFF))
