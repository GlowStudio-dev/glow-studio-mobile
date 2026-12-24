package no.hildrehyn.glowstudio.plan

import android.content.Intent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material.icons.automirrored.rounded.DirectionsWalk
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import no.hildrehyn.glowstudio.hue.*
import no.hildrehyn.glowstudio.tr
import no.hildrehyn.glowstudio.ui.*
import kotlin.math.*

/** «Min bolig»: planløsningen ovenfra og i 3D, med lyset i hvert rom – samme plan som PC og iPhone. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlanScreen(store: HueStore, home: HomeStore, start3D: Boolean = false, startWalk: Boolean = false) {
    val ctx = LocalContext.current
    val st by store.state.collectAsState()
    val plan by home.plan.collectAsState()
    val fi by home.floorIndex.collectAsState()
    val floor = plan.floors.getOrNull(fi)
    var show3D by remember { mutableStateOf(start3D) }
    var selected by remember { mutableStateOf<String?>(null) }
    var roomMenu by remember { mutableStateOf<PlanRoom?>(null) }
    var adding by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var msg by remember { mutableStateOf<String?>(null) }
    val cam = remember { Camera3D() }
    var walking by remember { mutableStateOf(startWalk) }

    val importer = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) msg = try {
            val txt = ctx.contentResolver.openInputStream(uri)!!.bufferedReader().readText()
            home.replace(PlanJson.parse(txt)); tr("The plan was imported.")
        } catch (e: Exception) { tr("That file isn’t a Glow Studio plan.") }
    }
    val exporter = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        if (uri != null) msg = try {
            ctx.contentResolver.openOutputStream(uri)!!.use { it.write(PlanJson.write(home.plan.value).toByteArray()) }; tr("Saved.")
        } catch (e: Exception) { e.message }
    }

    GlowBackground(st.lights.values.filter { it.on }.map { it.color }) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(tr("My home"), fontSize = 34.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                Box {
                    IconButton({ menu = true }) { Icon(Icons.Rounded.MoreVert, tr("More")) }
                    DropdownMenu(menu, { menu = false }) {
                        DropdownMenuItem({ Text(tr("Add room")) }, { menu = false; adding = true }, leadingIcon = { Icon(Icons.Rounded.Add, null) })
                        DropdownMenuItem({ Text(tr("Import plan from PC or iPhone")) }, { menu = false; importer.launch(arrayOf("application/json", "*/*")) },
                            leadingIcon = { Icon(Icons.Rounded.FolderOpen, null) })
                        if (floor != null) DropdownMenuItem({ Text(tr("Save plan as file")) }, { menu = false; exporter.launch("home_plan.json") },
                            leadingIcon = { Icon(Icons.Rounded.Save, null) })
                    }
                }
            }
            if (floor == null) {
                Column(Modifier.fillMaxWidth().padding(16.dp).glassCard().padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(Icons.Rounded.Straighten, null, tint = Glow.accent, modifier = Modifier.size(40.dp))
                    Text(tr("Measure your rooms"), fontWeight = FontWeight.SemiBold, fontSize = 18.sp, modifier = Modifier.padding(top = 8.dp))
                    Text(tr("Add each room with its width and length (a tape measure is enough), then put the lamps where they are. Or import the plan you scanned on iPhone or made on the PC."),
                        fontSize = 13.sp, color = Color.White.copy(alpha = 0.65f), modifier = Modifier.padding(vertical = 8.dp))
                    Button({ adding = true }) { Icon(Icons.Rounded.Add, null); Spacer(Modifier.width(6.dp)); Text(tr("Add room")) }
                    TextButton({ importer.launch(arrayOf("application/json", "*/*")) }) { Text(tr("Import plan from PC or iPhone")) }
                }
                msg?.let { Text(it, color = Glow.warm, modifier = Modifier.padding(16.dp)) }
                return@Column
            }
            Row(Modifier.padding(horizontal = 16.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                SingleChoiceSegmentedButtonRow {
                    SegmentedButton(!show3D, { show3D = false; walking = false; cam.walking = false }, SegmentedButtonDefaults.itemShape(0, 2), colors = glowSeg(), icon = {}) { Text("2D") }
                    SegmentedButton(show3D, { show3D = true }, SegmentedButtonDefaults.itemShape(1, 2), colors = glowSeg(), icon = {}) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("3D")
                            // 3D-visningen er fortsatt under arbeid
                            Text("BETA", fontSize = 9.sp, fontWeight = FontWeight.Black, color = Color.Black,
                                modifier = Modifier.padding(start = 5.dp).background(Color(0xFFFFA040), RoundedCornerShape(50)).padding(horizontal = 5.dp, vertical = 1.dp))
                        }
                    }
                }
                Spacer(Modifier.weight(1f))
                if (show3D) FilledTonalButton({
                    walking = !walking
                }) {
                    Icon(if (walking) Icons.Rounded.ZoomOutMap else Icons.AutoMirrored.Rounded.DirectionsWalk, null); Spacer(Modifier.width(6.dp))
                    Text(if (walking) tr("Overview") else tr("Walk in"))
                }
            }
            if (plan.floors.size > 1) LazyRow(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(plan.floors.size) { i -> FilterChip(i == fi, { home.floorIndex.value = i }, { Text(plan.floors[i].name) }) }
            }
            Box(Modifier.weight(1f).fillMaxWidth().padding(8.dp).clip(RoundedCornerShape(22.dp)).background(Color(0x66000000))) {
                if (show3D) Plan3D(store, home, floor, st, cam, walking, selected) { selected = it }
                else Plan2D(store, home, floor, st, selected, { selected = it }, { roomMenu = it })
                if (show3D && walking) WalkStick(cam, Modifier.align(Alignment.BottomStart).padding(18.dp))
            }
            selected?.let { lid -> HeightPanel(store, home, floor, st, lid) { selected = null } }
            msg?.let { Text(it, color = Glow.warm, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) }
            val unplaced = floor.rooms.filter { r -> r.gid != null && st.rooms.firstOrNull { it.id == r.gid }?.lightIds?.any { l -> plan.floors.none { f -> f.lamps.any { it.lid == l } } } == true }
            if (unplaced.isNotEmpty() && selected == null) {
                Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp).glassCard().clickable {
                    unplaced.forEach { r -> st.rooms.firstOrNull { it.id == r.gid }?.let { home.spreadLamps(it, r.id, st) } }
                }.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Lightbulb, null, tint = Glow.warm); Spacer(Modifier.width(10.dp))
                    Text(tr("Put the lamps in the rooms"), Modifier.weight(1f), fontWeight = FontWeight.Medium)
                    Icon(Icons.Rounded.ChevronRight, null)
                }
            }
            Text(if (show3D) tr("Drag to turn, pinch to zoom. Tap a lamp to choose it.") else tr("Drag the lamps to where they are. Tap a room to link it to a Hue room."),
                fontSize = 11.sp, color = Color.White.copy(alpha = 0.45f), modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
        }
    }

    if (adding) AddRoomDialog(st, { adding = false }) { name, w, h, ch, gid -> home.addRoom(name, w, h, ch, gid); adding = false }
    roomMenu?.let { r -> RoomMenu(store, home, r, st) { roomMenu = null } }
}

// ------------------------------------------------------------------ 2D
@Composable
private fun Plan2D(store: HueStore, home: HomeStore, floor: Floor, st: HueState, selected: String?, onSelect: (String?) -> Unit, onRoom: (PlanRoom) -> Unit) {
    val haptic = LocalHapticFeedback.current
    var dragging by remember { mutableStateOf<Pair<String, Offset>?>(null) }
    val fl by rememberUpdatedState(floor)
    val stt by rememberUpdatedState(st)
    var geo by remember { mutableStateOf(floatArrayOf(0f, 0f, 1f)) }      // offsetX, offsetY, scale (px per meter)
    fun toScreen(x: Double, y: Double) = Offset(geo[0] + x.toFloat() * geo[2], geo[1] + y.toFloat() * geo[2])
    fun toPlan(o: Offset) = ((o.x - geo[0]) / geo[2]).toDouble() to ((o.y - geo[1]) / geo[2]).toDouble()
    fun lampAt(o: Offset) = fl.lamps.minByOrNull { (toScreen(it.x, it.y) - o).getDistance() }?.takeIf { (toScreen(it.x, it.y) - o).getDistance() < 34f }

    Canvas(Modifier.fillMaxSize()
        .pointerInput(Unit) {
            detectTapGestures { o ->
                val l = lampAt(o)
                if (l != null) { haptic.performHapticFeedback(HapticFeedbackType.LongPress); onSelect(l.lid) }
                else { val (x, y) = toPlan(o); home.roomAt(x, y)?.let(onRoom) ?: onSelect(null) }
            }
        }
        .pointerInput(Unit) {
            detectDragGestures(
                onDragStart = { o -> lampAt(o)?.let { dragging = it.lid to toScreen(it.x, it.y); onSelect(it.lid); haptic.performHapticFeedback(HapticFeedbackType.LongPress) } },
                onDragEnd = { dragging?.let { (lid, p) -> val (x, y) = toPlan(p); home.moveLamp(lid, x, y, null, stt) }; dragging = null },
                onDragCancel = { dragging = null }
            ) { ch, d -> dragging = dragging?.let { it.first to it.second + d }; ch.consume() }
        }) {
        val b = fl.bounds
        val pad = 28f
        val sc = min((size.width - pad * 2) / (b[2] - b[0]).toFloat().coerceAtLeast(1f), (size.height - pad * 2) / (b[3] - b[1]).toFloat().coerceAtLeast(1f))
        val ox = (size.width - (b[2] - b[0]).toFloat() * sc) / 2 - b[0].toFloat() * sc
        val oy = (size.height - (b[3] - b[1]).toFloat() * sc) / 2 - b[1].toFloat() * sc
        geo = floatArrayOf(ox, oy, sc)
        fun S(x: Double, y: Double) = Offset(ox + x.toFloat() * sc, oy + y.toFloat() * sc)
        fun roomOf(x: Double, y: Double) = fl.rooms.lastOrNull { x >= it.x && x <= it.x + it.w && y >= it.y && y <= it.y + it.h }

        for (r in fl.rooms) {
            val lit = fl.lamps.filter { roomOf(it.x, it.y)?.id == r.id }.map { Render3D.lightColorOf(stt, it.lid) }.filter { it.second > 0 }
            val tint = if (lit.isEmpty()) Color(0x14FFFFFF) else ColorMath.blend(lit.map { it.first }).copy(alpha = 0.16f + 0.2f * lit.map { it.second }.average().toFloat())
            val path = androidx.compose.ui.graphics.Path().apply {
                val pts = r.poly ?: listOf(r.x to r.y, r.x + r.w to r.y, r.x + r.w to r.y + r.h, r.x to r.y + r.h)
                pts.forEachIndexed { i, (x, y) -> val s = S(x, y); if (i == 0) moveTo(s.x, s.y) else lineTo(s.x, s.y) }; close()
            }
            drawPath(path, if (r.outdoor) Color(0x2234C759) else tint)
            drawPath(path, Color(0x22FFFFFF), style = Stroke(1f))
        }
        for (m in fl.furniture) {
            val c = cos(m.rot).toFloat(); val s = sin(m.rot).toFloat()
            val pts = listOf(-1f to -1f, 1f to -1f, 1f to 1f, -1f to 1f).map { (a, bb) ->
                val dx = a * m.w.toFloat() / 2; val dy = bb * m.d.toFloat() / 2
                S(m.x + (dx * c - dy * s), m.y + (dx * s + dy * c))
            }
            val path = androidx.compose.ui.graphics.Path().apply { pts.forEachIndexed { i, p -> if (i == 0) moveTo(p.x, p.y) else lineTo(p.x, p.y) }; close() }
            drawPath(path, Color(0x18FFFFFF)); drawPath(path, Color(0x40FFFFFF), style = Stroke(1.2f))
        }
        for (w in fl.walls) {
            val a = S(w.x1, w.y1); val e = S(w.x2, w.y2)
            when (w.kind) {
                "window" -> drawLine(Color(0xFF6FB4FF), a, e, 5f)
                "door" -> drawLine(Color(0x66FFFFFF), a, e, 2f, pathEffect = PathEffect.dashPathEffect(floatArrayOf(6f, 6f)))
                "opening" -> {}
                else -> drawLine(Color(0xDDE6E8F0), a, e, 4f)
            }
        }
        // romnavn
        val paint = android.graphics.Paint().apply { color = android.graphics.Color.argb(170, 255, 255, 255); textSize = 30f; isAntiAlias = true; textAlign = android.graphics.Paint.Align.CENTER }
        for (r in fl.rooms) { val c = S(r.x + r.w / 2, r.y + 0.35); drawContext.canvas.nativeCanvas.drawText(r.name, c.x, c.y + 10, paint) }
        // lamper (lys i samme armatur tegnes én gang)
        val drawn = mutableSetOf<String>()
        for (l in fl.lamps) {
            val key = stt.lights[l.lid]?.device?.takeIf { it.isNotEmpty() } ?: l.lid
            val pos = if (dragging?.first != null && home.siblings(dragging!!.first, stt).contains(l.lid)) dragging!!.second else S(l.x, l.y)
            val (c, a) = Render3D.lightColorOf(stt, l.lid)
            if (a > 0f) drawCircle(Brush.radialGradient(listOf(c.copy(alpha = 0.7f * a), Color.Transparent), pos, 70f * (0.5f + a)), 70f * (0.5f + a), pos)
            if (!drawn.add(key)) continue
            drawCircle(Color(0xFF14151C), 15f, pos)
            drawCircle(if (a > 0f) c else Color(0xFF5A5D6A), 11f, pos)
            if (l.lid == selected || home.siblings(l.lid, stt).contains(selected)) drawCircle(Color.White, 19f, pos, style = Stroke(3f))
        }
    }
}

// ------------------------------------------------------------------ 3D
@Composable
private fun Plan3D(store: HueStore, home: HomeStore, floor: Floor, st: HueState, cam: Camera3D, walking: Boolean, selected: String?, onSelect: (String?) -> Unit) {
    var frame by remember { mutableIntStateOf(0) }
    var hits by remember { mutableStateOf<Map<String, Offset>>(emptyMap()) }
    val b = floor.bounds
    LaunchedEffect(floor.id) { cam.target = V3((b[0] + b[2]) / 2, (b[1] + b[3]) / 2, 0.0); cam.dist = max(b[2] - b[0], b[3] - b[1]) * 1.35 + 2; frame++ }
    // Gå inn: stå i det første rommet og se innover. Oversikt: tilbake til fugleperspektiv.
    LaunchedEffect(walking, floor.id) {
        cam.walking = walking
        if (walking) {
            val r = floor.rooms.firstOrNull { !it.outdoor } ?: floor.rooms.firstOrNull()
            cam.eye = V3((r?.x ?: 0.0) + (r?.w ?: 4.0) / 2, (r?.y ?: 0.0) + (r?.h ?: 4.0) * 0.8, 1.6); cam.yaw = -PI / 2; cam.pitch = -0.12
        } else { cam.yaw = -PI / 2 + 0.6; cam.pitch = 0.85 }
        frame++
    }
    // gange: joysticken flytter kameraet jevnt
    LaunchedEffect(walking) {
        while (walking && isActive) {
            withFrameNanosCompat()
            val (jx, jy) = WalkState.stick
            if (jx != 0f || jy != 0f) {
                val f = V3(cos(cam.yaw), sin(cam.yaw), 0.0); val r = V3(-sin(cam.yaw), cos(cam.yaw), 0.0)
                cam.eye = cam.eye + f * (-jy * 0.045) + r * (jx * 0.035)
                frame++
            }
        }
    }
    Canvas(Modifier.fillMaxSize()
        .pointerInput(walking) {
            detectTransformGestures { _, pan, zoom, _ ->
                if (cam.walking) { cam.yaw += pan.x * 0.005; cam.pitch = (cam.pitch - pan.y * 0.004).coerceIn(-0.9, 0.9) }
                else {
                    cam.yaw -= pan.x * 0.006; cam.pitch = (cam.pitch + pan.y * 0.004).coerceIn(0.15, 1.45)
                    cam.dist = (cam.dist / zoom).coerceIn(2.5, 40.0)
                }
                frame++
            }
        }
        .pointerInput(Unit) {
            detectTapGestures { o -> onSelect(hits.minByOrNull { (it.value - o).getDistance() }?.takeIf { (it.value - o).getDistance() < 48f }?.key) }
        }) {
        frame.let { }
        hits = Render3D.draw(this, floor, st, cam, selected)
    }
}

private suspend fun withFrameNanosCompat() { delay(16) }

object WalkState { var stick = 0f to 0f }

/** Joystick for å gå rundt inne i boligen. */
@Composable
private fun WalkStick(cam: Camera3D, modifier: Modifier) {
    var knob by remember { mutableStateOf(Offset.Zero) }
    val radius = 110f
    Box(modifier.size(120.dp).clip(CircleShape).background(Color(0x33FFFFFF))
        .pointerInput(Unit) {
            awaitEachGesture {
                val down = awaitFirstDown()
                val c = Offset(size.width / 2f, size.height / 2f)
                fun set(p: Offset) {
                    var d = p - c; val l = d.getDistance(); if (l > radius) d = d * (radius / l)
                    knob = d; WalkState.stick = (d.x / radius) to (d.y / radius)
                }
                set(down.position)
                do {
                    val ev = awaitPointerEvent()
                    ev.changes.forEach { set(it.position); it.consume() }
                } while (ev.changes.any { it.pressed })
                knob = Offset.Zero; WalkState.stick = 0f to 0f
            }
        }, contentAlignment = Alignment.Center) {
        Box(Modifier.offset((knob.x / 3).dp, (knob.y / 3).dp).size(48.dp).clip(CircleShape).background(Color(0xCCFFFFFF)))
    }
}

// ------------------------------------------------------------------ høyde og valg av lampe
@Composable
private fun HeightPanel(store: HueStore, home: HomeStore, floor: Floor, st: HueState, lid: String, onClose: () -> Unit) {
    val lamp = floor.lamps.firstOrNull { it.lid == lid } ?: return
    val l = st.lights[lid]
    val ceil = home.roomAt(lamp.x, lamp.y)?.height ?: 2.5
    val z = lamp.z ?: LampStyle.height(l?.archetype ?: "", ceil)
    fun set(v: Double) = home.moveLamp(lid, lamp.x, lamp.y, v.coerceIn(0.0, ceil), st)
    Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp).glassCard().padding(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            LightGlyph(Symbols.light(l?.archetype ?: ""), l?.on == true, l?.color ?: Color.Gray, size = 38.dp) { store.toggleLight(lid) }
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(home.siblings(lid, st).mapNotNull { st.lights[it]?.name }.joinToString(" + ").ifEmpty { lid }, fontWeight = FontWeight.SemiBold, maxLines = 1)
                Text(tr("Height") + ": " + "%.2f m".format(z), fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f))
            }
            IconButton({ set(z - 0.1) }) { Icon(Icons.Rounded.KeyboardArrowDown, tr("Lower")) }
            IconButton({ set(z + 0.1) }) { Icon(Icons.Rounded.KeyboardArrowUp, tr("Higher")) }
            IconButton(onClose) { Icon(Icons.Rounded.Close, tr("Close")) }
        }
        LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            items(listOf("Floor" to 0.05, "Table" to 0.8, "Standing" to 1.5, "Hanging" to ceil - 0.75, "Ceiling" to ceil - 0.05)) { (n, v) ->
                AssistChip({ set(v) }, { Text(tr(n)) })
            }
            item { AssistChip({ home.removeLamp(lid, st); onClose() }, { Text(tr("Remove from plan")) }) }
        }
    }
}

@Composable
private fun AddRoomDialog(st: HueState, onDismiss: () -> Unit, onAdd: (String, Double, Double, Double, String?) -> Unit) {
    var name by remember { mutableStateOf("") }
    var w by remember { mutableStateOf("4.0") }
    var h by remember { mutableStateOf("3.5") }
    var ch by remember { mutableStateOf("2.5") }
    var gid by remember { mutableStateOf<String?>(null) }
    fun num(s: String) = s.replace(',', '.').toDoubleOrNull()
    AlertDialog(onDismissRequest = onDismiss, title = { Text(tr("Add room")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(tr("Link it to a Hue room"), fontSize = 13.sp)
                LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(st.rooms.filter { !it.isZone }) { r -> FilterChip(gid == r.id, { gid = r.id; if (name.isEmpty() || st.rooms.any { it.name == name }) name = r.name }, { Text(r.name) }) }
                }
                OutlinedTextField(name, { name = it }, label = { Text(tr("Name")) }, singleLine = true)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(w, { w = it }, Modifier.weight(1f), label = { Text(tr("Width (m)")) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                    OutlinedTextField(h, { h = it }, Modifier.weight(1f), label = { Text(tr("Length (m)")) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                }
                OutlinedTextField(ch, { ch = it }, label = { Text(tr("Ceiling height (m)")) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
            }
        },
        confirmButton = {
            TextButton({ onAdd(name.ifBlank { tr("Room") }, num(w)!!.coerceIn(0.5, 30.0), num(h)!!.coerceIn(0.5, 30.0), (num(ch) ?: 2.5).coerceIn(1.8, 6.0), gid) },
                enabled = num(w) != null && num(h) != null) { Text(tr("Add")) }
        },
        dismissButton = { TextButton(onDismiss) { Text(tr("Cancel")) } })
}

@Composable
private fun RoomMenu(store: HueStore, home: HomeStore, r: PlanRoom, st: HueState, onDismiss: () -> Unit) {
    var confirmDelete by remember { mutableStateOf(false) }
    AlertDialog(onDismissRequest = onDismiss, title = { Text(r.name) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(tr("Link it to a Hue room"), fontSize = 13.sp)
                LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(st.rooms) { h -> FilterChip(r.gid == h.id, { home.linkRoom(r.id, h.id) ; onDismiss() }, { Text(h.name) }) }
                }
                val hr = st.rooms.firstOrNull { it.id == r.gid }
                if (hr != null) TextButton({ home.spreadLamps(hr, r.id, st); onDismiss() }) { Text(tr("Put the lamps in the room")) }
                TextButton({ confirmDelete = true }) { Text(tr("Delete room"), color = Color(0xFFFF8A80)) }
            }
        },
        confirmButton = { TextButton(onDismiss) { Text("OK") } })
    if (confirmDelete) AlertDialog(onDismissRequest = { confirmDelete = false }, title = { Text(tr("Delete room?")) }, text = { Text(r.name) },
        confirmButton = { TextButton({ home.removeRoom(r.id); confirmDelete = false; onDismiss() }) { Text(tr("Delete")) } },
        dismissButton = { TextButton({ confirmDelete = false }) { Text(tr("Cancel")) } })
}
