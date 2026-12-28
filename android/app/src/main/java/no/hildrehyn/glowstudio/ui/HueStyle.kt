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
import androidx.compose.ui.draw.alpha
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
    if (!Glow.glow) {
        // Dempet: fylt i lysets farge med hvit knott. Ren: lys bryter med mørk knott.
        val w = if (Glow.muted) 52.dp else 48.dp; val h = if (Glow.muted) 30.dp else 28.dp
        val k = h - 6.dp
        val xs by animateDpAsState(if (on) w - h else 0.dp, spring(dampingRatio = 0.75f), label = "knob")
        val track = if (Glow.muted) (if (on) tint else Color.White.copy(alpha = 0.14f)) else (if (on) Color(0xFFF2F2F2) else Color.White.copy(alpha = 0.12f))
        val knobC = if (Glow.muted) (if (on) Color.White else Color.White.copy(alpha = 0.5f)) else (if (on) Color(0xFF111111) else Color(0xFF6E6A70))
        Box(Modifier.size(w, h).clip(CircleShape).background(track)
            .semantics { contentDescription = if (on) tr("On") else tr("Off") }
            .clickable { Haptics.toggle(view, !on); onChange(!on) }) {
            Box(Modifier.padding(3.dp).offset(x = xs).size(k).clip(CircleShape).background(knobC))
        }
        return
    }
    // Glow-bryter: mørk renne der knotten selv lyser i lysets farge når den er på
    val x by animateDpAsState(if (on) 24.dp else 0.dp, spring(dampingRatio = 0.75f), label = "knob")
    val knob by animateColorAsState(if (on) tint else Color.White.copy(alpha = 0.55f), label = "knob")
    Box(Modifier.size(58.dp, 34.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.35f))
        .border(1.5.dp, if (on) tint.copy(alpha = 0.9f) else Color.White.copy(alpha = 0.18f), CircleShape)
        .semantics { contentDescription = if (on) tr("On") else tr("Off") }
        .clickable { Haptics.toggle(view, !on); onChange(!on) }) {
        Box(Modifier.padding(5.dp).offset(x = x).size(24.dp)
            .clip(CircleShape)
            .background(Brush.radialGradient(listOf(Color.White.copy(alpha = if (on) 0.7f else 0.3f), knob))))
    }
}

/** Bred lysstyrkeglider med knott – bare sidelengs dra, så siden ruller som vanlig opp/ned. */
@Composable
fun CardSlider(value: Double, on: Boolean, dark: Boolean = false, colors: List<Color> = emptyList(), onChange: (Double) -> Unit) {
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
        val x = (w * (v / 100).toFloat()).coerceIn(12.dp, w - 12.dp)
        val fill = when { colors.isEmpty() -> listOf(Glow.warm, Glow.warm); colors.size == 1 -> colors + colors; else -> colors }
        if (Glow.glow) {
            Box(Modifier.fillMaxWidth().height(12.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.35f)).border(1.dp, Color.White.copy(alpha = 0.1f), CircleShape))
            if (on) Box(Modifier.width(x).height(12.dp).clip(CircleShape).background(Brush.horizontalGradient(fill)))
            // ring-knott i lysets farge
            if (on || dragging != null) Box(Modifier.offset(x = x - 12.dp).size(24.dp).clip(CircleShape).background(fill.last()).border(3.dp, Color.White, CircleShape))
        } else {
            // Dempet og Ren: renne fylt med lysets farge, knotten vises bare mens du drar
            val th = if (Glow.muted) 8.dp else 5.dp
            Box(Modifier.fillMaxWidth().height(th).clip(CircleShape).background(Color.White.copy(alpha = if (Glow.muted) 0.10f else 0.08f)))
            if (on) Box(Modifier.width(x).height(th).clip(CircleShape).background(Brush.horizontalGradient(fill)))
            if (dragging != null) Box(Modifier.offset(x = x - 11.dp).size(22.dp).clip(CircleShape).background(Color.White))
        }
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
    val bri = st.roomBri(r)
    val last = st.currentScene(r)
    if (!Glow.glow) { CalmRoomCard(store, st, r, onClick); return }
    // Glow-kort: mørkt glass der lyset gløder inn fra hjørnene, og kanten får lysets farger
    val c0 = cols.firstOrNull() ?: blend; val c1 = cols.lastOrNull() ?: blend
    val border = if (on) Brush.linearGradient((if (cols.size > 1) cols else listOf(blend, blend.copy(alpha = 0.3f))).map { it.copy(alpha = 0.85f) })
                 else Brush.linearGradient(listOf(Color.White.copy(alpha = 0.1f), Color.White.copy(alpha = 0.1f)))
    Column(Modifier.fillMaxWidth()
        .clip(RoundedCornerShape(26.dp)).background(Color(0xFF15161E))
        .then(if (on) Modifier.background(Brush.radialGradient(listOf(c0.copy(alpha = 0.55f), Color.Transparent), center = androidx.compose.ui.geometry.Offset(0f, 0f), radius = 900f))
                           .background(Brush.radialGradient(listOf(c1.copy(alpha = 0.32f), Color.Transparent), center = androidx.compose.ui.geometry.Offset(1400f, 400f), radius = 700f))
              else Modifier.background(Color(0x0FFFFFFF)))
        .border(if (on) 1.5.dp else 1.dp, border, RoundedCornerShape(26.dp))
        .clickable { onClick() }.padding(horizontal = 18.dp, vertical = 16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            LightGlyph(Symbols.room(r.archetype, r.isZone), on, blend, size = 44.dp)
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) {
                Text(r.name, color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val gone = lights.count { !it.reachable }      // strøm av på bryteren → «Ikke tilkoblet», som i Hue-appen
                val sub = if (lights.isNotEmpty() && gone == lights.size) tr("Unreachable")
                          else if (!on) (if (lights.isEmpty()) tr("No lights") else if (gone > 0) tr("Off") + " · " + tr("%lld unreachable", gone) else tr("Off"))
                          else listOfNotNull(last?.name, "${bri.toInt()} %", if (lit.size < lights.size) tr("%lld of %lld on", lit.size, lights.size) else null).joinToString(" · ")
                Text(sub, color = Color.White.copy(alpha = 0.65f), fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            GlowSwitch(on, blend) { store.setRoom(r, it) }
        }
        Spacer(Modifier.height(12.dp))
        CardSlider(bri, on, colors = cols) { store.setRoom(r, it) }
    }
}

/** Romkort i stilene Dempet og Ren: rolig, men lysets farge synes tydelig (rødt nattlys gir rødt kort i Dempet). */
@Composable
private fun CalmRoomCard(store: HueStore, st: HueState, r: Room, onClick: () -> Unit) {
    val lights = st.lightsIn(r)
    val lit = lights.filter { it.on }
    val gone = lights.count { !it.reachable }
    val allGone = lights.isNotEmpty() && gone == lights.size
    val on = st.roomOn(r) && !allGone
    val cols = lit.map { it.color }.take(4)
    val blend = ColorMath.blend(cols)
    val bri = st.roomBri(r)
    val last = st.currentScene(r)
    val c0 = cols.firstOrNull() ?: blend; val c1 = cols.lastOrNull() ?: blend
    val corner = if (Glow.muted) 22.dp else 18.dp
    Column(Modifier.fillMaxWidth().alpha(if (on) 1f else 0.78f)
        .clip(RoundedCornerShape(corner))
        .background(if (Glow.muted) Color(0xD91A1A1A) else Color(0xFF1C1A1D))
        .then(if (Glow.muted && on) Modifier.background(Brush.linearGradient(listOf(c0.copy(alpha = 0.40f), c1.copy(alpha = 0.18f), Color.White.copy(alpha = 0.03f)))) else Modifier)
        .then(if (Glow.muted) Modifier.border(1.dp, if (on) blend.copy(alpha = 0.55f) else Color.White.copy(alpha = 0.06f), RoundedCornerShape(corner)) else Modifier)
        .clickable { onClick() }.padding(horizontal = 18.dp, vertical = 16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (Glow.clean) {
                Box(Modifier.size(12.dp).clip(CircleShape)
                    .then(if (on) Modifier.background(blend) else Modifier.border(1.5.dp, Color.White.copy(alpha = 0.35f), CircleShape)))
                Spacer(Modifier.width(12.dp))
            } else {
                LightGlyph(Symbols.room(r.archetype, r.isZone), on, blend, size = 44.dp)
                Spacer(Modifier.width(14.dp))
            }
            Column(Modifier.weight(1f)) {
                Text(r.name, color = Color.White.copy(alpha = if (on) 1f else 0.75f), fontSize = 19.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val sub = if (allGone) tr("Unreachable")
                          else if (!on) (if (lights.isEmpty()) tr("No lights") else if (gone > 0) tr("Off") + " · " + tr("%lld unreachable", gone) else tr("Off"))
                          else listOfNotNull(last?.name, "${bri.toInt()} %", if (lit.size < lights.size) tr("%lld of %lld on", lit.size, lights.size) else null).joinToString(" · ")
                Text(sub, color = if (allGone) Color(0xFFFFB37A) else Color.White.copy(alpha = 0.6f), fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            GlowSwitch(on, blend) { store.setRoom(r, it) }
        }
        Spacer(Modifier.height(12.dp))
        CardSlider(bri, on, colors = cols) { store.setRoom(r, it) }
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
