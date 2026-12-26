package no.hildrehyn.glowstudio.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import no.hildrehyn.glowstudio.hue.ColorMath
import no.hildrehyn.glowstudio.hue.HueStore
import no.hildrehyn.glowstudio.tr
import kotlin.math.*

/** Ark for én lampe: lysstyrke, fargehjul, hvitt lys, faste farger. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LightSheet(store: HueStore, id: String, roomId: String? = null, onDismiss: () -> Unit) = LightSheet(store, listOf(id), roomId, onDismiss)

/** Samme ark for flere lamper samtidig (en stabel eller lamper du har valgt): alt du gjør, gjelder alle. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LightSheet(store: HueStore, stackIds: List<String>, roomId: String? = null, onDismiss: () -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    val st by store.state.collectAsState()
    // I en stabel (f.eks. Ensis opp + ned) kan du velge å styre bare én av lampene
    var only by remember { mutableStateOf<String?>(null) }
    val ids = only?.let { listOf(it) } ?: stackIds
    fun shortName(x: no.hildrehyn.glowstudio.hue.Light): String {
        val a = x.archetype.lowercase(); val n = x.name.lowercase()
        return when { a.endsWith("_up") || " up" in n -> tr("Up"); a.endsWith("_down") || " down" in n -> tr("Down"); else -> x.name }
    }
    val all = ids.mapNotNull { st.lights[it] }
    val first = all.firstOrNull() ?: return
    val many = all.size > 1
    val l = if (!many) first else first.copy(
        name = tr("%lld lights together", all.size), on = all.any { it.on },
        brightness = all.filter { it.on }.map { it.brightness }.average().takeIf { !it.isNaN() } ?: first.brightness,
        hasColor = all.any { it.hasColor }, hasCT = all.any { it.hasCT })
    fun toggle() { val on = !l.on; all.filter { it.on != on }.forEach { store.toggleLight(it.id) } }
    var mode by remember { mutableIntStateOf(if (l.hasColor) 0 else 1) }
    var renaming by remember { mutableStateOf(false) }
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = Color(0xFF14151C)) {
        Column(Modifier.fillMaxWidth().verticalScroll(androidx.compose.foundation.rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            if (stackIds.size > 1) {
                Row(Modifier.fillMaxWidth().padding(bottom = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(only == null, { only = null }, label = { Text(tr("All")) })
                    stackIds.mapNotNull { st.lights[it] }.forEach { x -> FilterChip(only == x.id, { only = x.id }, label = { Text(shortName(x)) }) }
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                LightGlyph(Symbols.light(l.archetype), l.on, l.color) { toggle() }
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(l.name, fontSize = 20.sp, fontWeight = FontWeight.Bold,
                        modifier = if (!many) Modifier.clickable { renaming = true } else Modifier)
                    Text(if (l.on) "${l.brightness.toInt()} %" else tr("Off"), color = Color.White.copy(alpha = 0.6f))
                }
                Switch(l.on, { Haptics.toggle(view, it); toggle() })
            }
            Spacer(Modifier.height(16.dp))
            Text(tr("Brightness"), Modifier.fillMaxWidth(), fontWeight = FontWeight.Medium)
            Slider(value = l.brightness.toFloat(), onValueChange = { v -> ids.forEach { store.setLight(it, v.toDouble()) } }, valueRange = 1f..100f)
            if (l.hasColor && l.hasCT) {
                SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
                    SegmentedButton(mode == 0, { mode = 0 }, SegmentedButtonDefaults.itemShape(0, 2), colors = glowSeg()) { Text(tr("Color")) }
                    SegmentedButton(mode == 1, { mode = 1 }, SegmentedButtonDefaults.itemShape(1, 2), colors = glowSeg()) { Text(tr("White")) }
                }
            }
            Spacer(Modifier.height(8.dp))
            if (mode == 0 && l.hasColor) {
                ColorWheel(l.color, Modifier.size(260.dp)) { c -> all.filter { it.hasColor }.forEach { store.setLightHex(it.id, ColorMath.toHex(c)) } }
                Spacer(Modifier.height(14.dp))
                val presets = listOf("FF2D55", "FF9500", "FFCC00", "34C759", "5AC8FA", "007AFF", "AF52DE", "FF4FA3")
                LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    items(presets) { h -> Box(Modifier.size(38.dp).clip(CircleShape).background(ColorMath.hex(h)).clickable { all.filter { it.hasColor }.forEach { store.setLightHex(it.id, h) } }) }
                }
            } else if (l.hasCT) {
                var m by remember(ids) { mutableFloatStateOf(366f) }
                Box(Modifier.fillMaxWidth().height(56.dp).clip(RoundedCornerShape(16.dp))
                    .background(Brush.horizontalGradient(listOf(ColorMath.mirek(153.0), ColorMath.mirek(500.0)))))
                Slider(value = m, onValueChange = { v -> m = v; all.filter { it.hasCT }.forEach { store.setLightMirek(it.id, v.toDouble()) } }, valueRange = l.mirekMin.toFloat()..l.mirekMax.toFloat())
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    listOf(tr("Cool") to 170.0, tr("Daylight") to 250.0, tr("Warm") to 370.0, tr("Candle") to 480.0).forEach { (n, v) ->
                        AssistChip(onClick = { m = v.toFloat(); all.filter { it.hasCT }.forEach { store.setLightMirek(it.id, v) } }, label = { Text(n) })
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(onClick = { ids.forEach { store.identify(it) } }) { Text(tr("Blink to find")) }
                if (!many) TextButton(onClick = { renaming = true }) { Text(tr("Rename")) }
            }
            // Gradient-lamper (Play-lysstripe, Festavia …): flere farger i samme lampe
            if (!many && first.gradientPoints >= 2) { Spacer(Modifier.height(8.dp)); GradientEditor(store, first) }
            // Lagre det du har stilt inn i en scene på Bridge
            Spacer(Modifier.height(12.dp))
            LightSheetSave(store, ids, roomId)
        }
    }
    if (renaming) RenameLightDialog(store, first.id) { renaming = false }
}

@Composable
fun ColorWheel(current: Color, modifier: Modifier = Modifier, onPick: (Color) -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    val haptic = LocalHapticFeedback.current
    var knob by remember { mutableStateOf<Offset?>(null) }
    var wheel by remember { mutableFloatStateOf(1f) }
    fun pick(p: Offset) {
        val c = Offset(wheel / 2, wheel / 2); val d = p - c
        val r = min(d.getDistance(), wheel / 2); val a = atan2(d.y, d.x)
        knob = c + Offset(cos(a) * r, sin(a) * r)
        val hue = ((Math.toDegrees(a.toDouble()) + 360) % 360).toFloat()
        onPick(Color.hsv(hue, (r / (wheel / 2)).coerceIn(0f, 1f), 1f))
    }
    Canvas(modifier.pointerInput(Unit) {
        wheel = this.size.width.toFloat()
        detectTapGestures { Haptics.tap(view); pick(it) }
    }.pointerInput(Unit) { detectDragGestures { ch, _ -> pick(ch.position) } }) {
        wheel = this.size.width
        val hues = (0..12).map { Color.hsv((it * 30f) % 360f, 1f, 1f) }
        drawCircle(Brush.sweepGradient(hues))
        drawCircle(Brush.radialGradient(listOf(Color.White, Color.White.copy(alpha = 0f))))
        val k = knob ?: center
        drawCircle(Color.Black.copy(alpha = 0.35f), 18.dp.toPx(), k)
        drawCircle(current, 14.dp.toPx(), k)
        drawCircle(Color.White, 15.dp.toPx(), k, style = Stroke(3.dp.toPx()))
    }
}
