package no.hildrehyn.glowstudio.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import no.hildrehyn.glowstudio.hue.*
import no.hildrehyn.glowstudio.tr

/** Av/på-bryter som i Hue-appen. */
@Composable
fun GlowSwitch(on: Boolean, tint: Color = Glow.accent, onChange: (Boolean) -> Unit) {
    val view = LocalView.current
    val x by animateDpAsState(if (on) 26.dp else 0.dp, spring(dampingRatio = 0.75f), label = "knob")
    val bg by animateColorAsState(if (on) tint.copy(alpha = 0.55f) else Color.White.copy(alpha = 0.16f), label = "bg")
    Box(Modifier.size(62.dp, 36.dp).clip(CircleShape).background(bg)
        .semantics { contentDescription = if (on) tr("On") else tr("Off") }
        .clickable { Haptics.toggle(view, !on); onChange(!on) }) {
        Box(Modifier.padding(4.dp).offset(x = x).size(28.dp).shadow(3.dp, CircleShape).clip(CircleShape).background(Color.White))
    }
}

/** Bred lysstyrkeglider med knott – bare sidelengs dra, så siden ruller som vanlig opp/ned. */
@Composable
fun CardSlider(value: Double, on: Boolean, dark: Boolean = false, onChange: (Double) -> Unit) {
    val view = LocalView.current
    var dragging by remember { mutableStateOf<Double?>(null) }
    val v = dragging ?: if (on) value else 0.0
    val track = if (dark) Color.Black else Color.White
    BoxWithConstraints(Modifier.fillMaxWidth().height(30.dp)
        .pointerInput(Unit) {
            detectHorizontalDragGestures(
                onDragStart = { p -> dragging = (p.x / size.width * 100).toDouble().coerceIn(1.0, 100.0) },
                onDragEnd = { dragging = null }, onDragCancel = { dragging = null }) { ch, _ ->
                val nv = (ch.position.x / size.width * 100).toDouble().coerceIn(1.0, 100.0)
                Haptics.step(view, dragging, nv); dragging = nv; onChange(nv); ch.consume()
            }
        }
        .pointerInput(Unit) { detectTapGestures { p -> Haptics.tap(view); onChange((p.x / size.width * 100).toDouble().coerceIn(1.0, 100.0)) } },
        contentAlignment = Alignment.CenterStart) {
        val w = maxWidth
        val x = (w * (v / 100).toFloat()).coerceIn(14.dp, w - 14.dp)
        Box(Modifier.fillMaxWidth().height(8.dp).clip(CircleShape).background(track.copy(alpha = 0.18f)))
        if (on) Box(Modifier.width(x).height(8.dp).clip(CircleShape).background(track.copy(alpha = 0.55f)))
        if (on || dragging != null) Box(Modifier.offset(x = x - 14.dp).size(28.dp).shadow(4.dp, CircleShape).clip(CircleShape).background(Color.White))
    }
}

/** Bredt romkort: hele kortet i lysets farger, bryter, glider, prosent og sist brukte scene. */
@Composable
fun RoomCard(store: HueStore, st: HueState, r: Room, onClick: () -> Unit) {
    val lights = st.lightsIn(r)
    val lit = lights.filter { it.on }
    val on = st.roomOn(r)
    val cols = lit.map { it.color }.take(4)
    val blend = ColorMath.blend(cols)
    val dark = on && blend.luminance() > 0.62f
    val fg = if (dark) Color.Black.copy(alpha = 0.85f) else Color.White
    val bri = st.roomBri(r)
    val last = st.scenes.filter { it.group == r.id && it.lastUsed > 0 }.maxByOrNull { it.lastUsed }
    val bg = if (on) Brush.linearGradient(if (cols.size > 1) cols else listOf(blend, blend.copy(alpha = 0.7f))) else Brush.linearGradient(listOf(Color(0x14FFFFFF), Color(0x14FFFFFF)))
    Column(Modifier.fillMaxWidth().shadow(if (on) 10.dp else 0.dp, RoundedCornerShape(24.dp), ambientColor = blend, spotColor = blend)
        .clip(RoundedCornerShape(24.dp)).background(bg)
        .then(if (on) Modifier.background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = if (dark) 0.08f else 0.28f)))) else Modifier)
        .border(1.dp, Color.White.copy(alpha = if (on) 0.15f else 0.08f), RoundedCornerShape(24.dp))
        .clickable { onClick() }.padding(horizontal = 18.dp, vertical = 16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Symbols.room(r.archetype, r.isZone), null, tint = fg, modifier = Modifier.size(28.dp))
            Spacer(Modifier.width(16.dp))
            Column(Modifier.weight(1f)) {
                Text(r.name, color = fg, fontSize = 19.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val sub = if (!on) (if (lights.isEmpty()) tr("No lights") else tr("Off"))
                          else listOfNotNull(last?.name, "${bri.toInt()} %", if (lit.size < lights.size) tr("%lld of %lld on", lit.size, lights.size) else null).joinToString(" · ")
                Text(sub, color = fg.copy(alpha = 0.75f), fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            GlowSwitch(on, if (dark) Color.Black else Color.White) { store.setRoom(r, it) }
        }
        Spacer(Modifier.height(12.dp))
        CardSlider(bri, on, dark) { store.setRoom(r, it) }
    }
}

/** Scene som rund boble med fargene sine, som i Hue – sist brukte får en ring. */
@Composable
fun SceneBubble(s: Scene, active: Boolean, onClick: () -> Unit, onLong: (() -> Unit)? = null) {
    val cols = s.colors.ifEmpty { listOf(Glow.warm) }
    Column(Modifier.fillMaxWidth().glassCard(tint = if (active) cols[0].copy(alpha = 0.18f) else null, corner = 20.dp)
        .pointerInput(s.id) { detectTapGestures(onTap = { onClick() }, onLongPress = { onLong?.invoke() }) }
        .padding(vertical = 14.dp, horizontal = 6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(66.dp).then(if (active) Modifier.border(3.dp, Color.White, CircleShape) else Modifier).padding(4.dp)
            .clip(CircleShape).background(Brush.sweepGradient(cols + cols[0])))
        Spacer(Modifier.height(8.dp))
        Text(s.name, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 2,
            overflow = TextOverflow.Ellipsis, modifier = Modifier.height(36.dp))
    }
}
