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
import kotlinx.coroutines.launch
import no.hildrehyn.glowstudio.tr
import no.hildrehyn.glowstudio.ui.*
import kotlin.math.*

/** «Min bolig»: planløsningen ovenfra og i 3D, med lyset i hvert rom – samme plan som PC og iPhone. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlanScreen(store: HueStore, home: HomeStore, start3D: Boolean = false, startWalk: Boolean = false) {
    val ctx = LocalContext.current
    val st0 by store.state.collectAsState()
    val plan by home.plan.collectAsState()
    // planlagte lamper (finnes ikke på Bridgen) tegnes og lyser som ekte lamper
    val st = remember(st0, plan) { st0.copy(lights = st0.lights + home.virtualLights()) }
    val fi by home.floorIndex.collectAsState()
    val floor = plan.floors.getOrNull(fi)
    var show3D by remember { mutableStateOf(start3D) }
    var selected by remember { mutableStateOf<String?>(null) }
    var roomMenu by remember { mutableStateOf<PlanRoom?>(null) }
    var shapeRoom by remember { mutableStateOf<String?>(null) }       // rom som viser hjørnene (endre form)
    LaunchedEffect(plan, st.rooms) { home.keepLampsInRooms(st) }      // stue-lamper i stua, kjøkken-lamper i kjøkkenet
    var adding by remember { mutableStateOf(false) }
    var arScan by remember { mutableStateOf(false) }
    var virtMenu by remember { mutableStateOf(false) }
    var scanned by remember { mutableStateOf<List<Pair<Double, Double>>?>(null) }
    val canScan = remember { ArScanSupport.available(ctx) }
    var menu by remember { mutableStateOf(false) }
    var confirmDeleteHome by remember { mutableStateOf(false) }
    var msg by remember { mutableStateOf<String?>(null) }
    // Glow Sync med PC-en: koble til med QR-koden (kameraet åpner lenken) eller lim inn lenken
    var pairing by remember { mutableStateOf(false) }
    var pairText by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    val syncStatus by GlowSync.status.collectAsState()
    val syncBusy by GlowSync.busy.collectAsState()
    val pending by GlowSync.pendingPair.collectAsState()
    LaunchedEffect(pending) {
        val link = pending ?: return@LaunchedEffect
        GlowSync.pendingPair.value = null
        if (GlowSync.pair(ctx, link)) GlowSync.fetch(ctx, home)
    }
    LaunchedEffect(syncStatus) { syncStatus?.let { msg = it; GlowSync.status.value = null } }
    val cam = remember { Camera3D() }
    var walking by remember { mutableStateOf(startWalk) }
    var previewScene by remember { mutableStateOf<Scene?>(null) }        // scenen som forhåndsvises i 3D
    var photoTarget by remember { mutableStateOf<Surface3D?>(null) }      // veggen/gulvet som skal få et bilde
    var pickFor by remember { mutableStateOf<Surface3D?>(null) }
    val photoPicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        val t = pickFor; pickFor = null
        if (uri != null && t != null) {
            when (t) {
                is Surface3D.WallS -> home.setWallPhoto(t.x1, t.y1, t.x2, t.y2, uri)
                is Surface3D.FloorS -> home.setFloorPhoto(t.roomId, uri)
            }
        }
    }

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
        if (pairing) AlertDialog(onDismissRequest = { pairing = false }, title = { Text(tr("Connect to PC")) },
            text = { Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(tr("On the PC: open Glow Studio → Settings → Mobile app → Connect a phone …. Scan the QR code with the camera on this phone – or paste the link here."), fontSize = 13.sp)
                OutlinedTextField(pairText, { pairText = it }, singleLine = true, placeholder = { Text("glowstudio://pair?…") }, modifier = Modifier.fillMaxWidth())
                if (syncBusy) LinearProgressIndicator(Modifier.fillMaxWidth())
            } },
            confirmButton = { TextButton({ scope.launch { if (GlowSync.pair(ctx, pairText)) { pairing = false; GlowSync.fetch(ctx, home) } } }, enabled = pairText.isNotBlank() && !syncBusy) { Text(tr("Connect")) } },
            dismissButton = { TextButton({ pairing = false }) { Text(tr("Cancel")) } })
        if (confirmDeleteHome) AlertDialog(onDismissRequest = { confirmDeleteHome = false }, title = { Text(tr("Delete my home?")) },
            text = { Text(tr("All floors, rooms and lamp positions in My home are deleted from this device. Your lights, rooms and scenes on the Hue Bridge are not affected.")) },
            confirmButton = { TextButton({ confirmDeleteHome = false; home.deleteAll() }) { Text(tr("Delete my home"), color = Color(0xFFFF8A80)) } },
            dismissButton = { TextButton({ confirmDeleteHome = false }) { Text(tr("Cancel")) } })
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(tr("My home"), fontSize = 34.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                Box {
                    IconButton({ menu = true }) { Icon(Icons.Rounded.MoreVert, tr("More")) }
                    DropdownMenu(menu, { menu = false }) {
                        DropdownMenuItem({ Text(tr("Add room")) }, { menu = false; adding = true }, leadingIcon = { Icon(Icons.Rounded.Add, null) })
                        DropdownMenuItem({ Text(tr("Add a planned light")) }, { menu = false; virtMenu = true }, leadingIcon = { Icon(Icons.Rounded.Lightbulb, null) })
                        if (canScan) DropdownMenuItem({ Text(tr("Scan a room with the camera")) }, { menu = false; arScan = true },
                            leadingIcon = { Icon(Icons.Rounded.CameraAlt, null) })
                        DropdownMenuItem({ Text(tr("Import plan from PC or iPhone")) }, { menu = false; importer.launch(arrayOf("application/json", "*/*")) },
                            leadingIcon = { Icon(Icons.Rounded.FolderOpen, null) })
                        HorizontalDivider()
                        if (GlowSync.peer(ctx) == null) DropdownMenuItem({ Text(tr("Connect to PC …")) }, { menu = false; pairing = true },
                            leadingIcon = { Icon(Icons.Rounded.Computer, null) })
                        else {
                            DropdownMenuItem({ Text(tr("Send to PC")) }, { menu = false; scope.launch { GlowSync.send(ctx, home) } },
                                leadingIcon = { Icon(Icons.Rounded.CloudUpload, null) })
                            DropdownMenuItem({ Text(tr("Fetch from PC")) }, { menu = false; scope.launch { GlowSync.fetch(ctx, home) } },
                                leadingIcon = { Icon(Icons.Rounded.CloudDownload, null) })
                            DropdownMenuItem({ Text(tr("Disconnect from PC")) }, { menu = false; GlowSync.forget(ctx); msg = tr("Disconnected.") },
                                leadingIcon = { Icon(Icons.Rounded.LinkOff, null) })
                        }
                        HorizontalDivider()
                        if (floor != null) DropdownMenuItem({ Text(tr("Save plan as file")) }, { menu = false; exporter.launch("home_plan.json") },
                            leadingIcon = { Icon(Icons.Rounded.Save, null) })
                        if (floor != null) DropdownMenuItem({ Text(tr("Delete my home"), color = Color(0xFFFF8A80)) }, { menu = false; confirmDeleteHome = true },
                            leadingIcon = { Icon(Icons.Rounded.Delete, null, tint = Color(0xFFFF8A80)) })
                    }
                }
            }
            if (floor == null) {
                Column(Modifier.fillMaxWidth().padding(16.dp).glassCard().padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(Icons.Rounded.Straighten, null, tint = Glow.accent, modifier = Modifier.size(40.dp))
                    Text(tr("Measure your rooms"), fontWeight = FontWeight.SemiBold, fontSize = 18.sp, modifier = Modifier.padding(top = 8.dp))
                    Text(tr("Add each room with its width and length (a tape measure is enough), then put the lamps where they are. Or import the plan you scanned on iPhone or made on the PC."),
                        fontSize = 13.sp, color = Color.White.copy(alpha = 0.65f), modifier = Modifier.padding(vertical = 8.dp))
                    if (canScan) Button({ arScan = true }) { Icon(Icons.Rounded.CameraAlt, null); Spacer(Modifier.width(6.dp)); Text(tr("Scan a room with the camera")) }
                    if (canScan) OutlinedButton({ adding = true }) { Icon(Icons.Rounded.Add, null); Spacer(Modifier.width(6.dp)); Text(tr("Add room")) }
                    else Button({ adding = true }) { Icon(Icons.Rounded.Add, null); Spacer(Modifier.width(6.dp)); Text(tr("Add room")) }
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
                if (show3D) Plan3D(store, home, floor, st, cam, walking, selected,
                    preview = previewScene?.let { store.sceneLook(it) }, onSurface = { photoTarget = it }) { selected = it }
                if (show3D && !walking) ScenePreviewBar(store, st, previewScene, { previewScene = it }, Modifier.align(Alignment.TopStart).padding(10.dp))
                if (!show3D) Plan2D(store, home, floor, st, selected, { selected = it }, { roomMenu = it }, shapeRoom)   // ikke oppå 3D når du går inn
                if (show3D && walking) WalkStick(cam, Modifier.align(Alignment.BottomStart).padding(18.dp))
            }
            selected?.let { lid -> HeightPanel(store, home, floor, st, lid) { selected = null } }
            val sr = floor.rooms.firstOrNull { it.id == shapeRoom }
            if (sr != null && !show3D) {
                LazyRow(Modifier.padding(horizontal = 16.dp, vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    item { AssistChip({ home.updateRoom(sr.id) { it.lShape() } }, { Text(tr("L shape")) }) }
                    if (sr.poly != null) item { AssistChip({ home.updateRoom(sr.id) { it.copy(poly = null) } }, { Text(tr("Rectangle")) }) }
                    item { FilledTonalButton({ shapeRoom = null; home.keepLampsInRooms(st) }) { Text(tr("Done")) } }
                }
                Text(tr("Drag a corner, tap + in the middle of a wall to add one, and hold a corner to remove it."),
                    fontSize = 11.sp, color = Color.White.copy(alpha = 0.6f), modifier = Modifier.padding(horizontal = 16.dp))
            }
            msg?.let { Text(it, color = Glow.warm, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) }
            val unplaced = floor.rooms.filter { r -> r.allGids.any { g -> st.rooms.firstOrNull { it.id == g }?.lightIds?.any { l -> plan.floors.none { f -> f.lamps.any { it.lid == l } } } == true } }
            if (unplaced.isNotEmpty() && selected == null) {
                Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp).glassCard().clickable {
                    unplaced.forEach { r -> r.allGids.forEach { g -> st.rooms.firstOrNull { it.id == g }?.let { home.spreadLamps(it, r.id, st) } } }
                }.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Lightbulb, null, tint = Glow.warm); Spacer(Modifier.width(10.dp))
                    Text(tr("Put the lamps in the rooms"), Modifier.weight(1f), fontWeight = FontWeight.Medium)
                    Icon(Icons.Rounded.ChevronRight, null)
                }
            }
            if (show3D && !walking) Text(tr("Tip: hold your finger on a wall or floor to put your own photo on it."),
                fontSize = 11.sp, color = Color.White.copy(alpha = 0.45f), modifier = Modifier.padding(horizontal = 16.dp))
            Text(if (show3D) tr("Drag to turn, pinch to zoom. Tap a lamp to turn it on or off, hold it to choose it.") else tr("Tap a lamp to turn it on or off, drag it to move it, and hold it for more. Tap a room to link it to a Hue room."),
                fontSize = 11.sp, color = Color.White.copy(alpha = 0.45f), modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
        }
    }

    photoTarget?.let { t ->
        AlertDialog(onDismissRequest = { photoTarget = null },
            title = { Text(if (t is Surface3D.FloorS) tr("Photo on the floor") else tr("Photo on the wall")) },
            text = { Text(tr("Use a photo you took with the camera, so the 3D view looks like your home.")) },
            confirmButton = { TextButton({ pickFor = t; photoTarget = null
                photoPicker.launch(androidx.activity.result.PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }) { Text(tr("Choose photo …")) } },
            dismissButton = { TextButton({
                when (t) { is Surface3D.WallS -> home.removeSurfacePhoto(doubleArrayOf(t.x1, t.y1, t.x2, t.y2), null); is Surface3D.FloorS -> home.removeSurfacePhoto(null, t.roomId) }
                photoTarget = null
            }) { Text(tr("Remove photo"), color = Color(0xFFFF8A80)) } })
    }

    // scanning med kameraet (ARCore): fullskjerm, så navn og Hue-rom
    if (arScan) ArScanScreen(onCancel = { arScan = false }) { pts -> arScan = false; scanned = cleanCorners(pts).takeIf { it.size >= 3 } }
    scanned?.let { pts ->
        val sw = pts.maxOf { it.first } - pts.minOf { it.first }; val sh = pts.maxOf { it.second } - pts.minOf { it.second }
        AddRoomDialog(st, { scanned = null }, initW = sw, initH = sh, measured = true) { name, _, _, ch, gids ->
            home.addScannedRoom(name, pts, ch, gids)
            home.floor?.rooms?.lastOrNull()?.let { r -> gids.forEach { g -> st.rooms.firstOrNull { it.id == g }?.let { home.spreadLamps(it, r.id, st) } } }
            scanned = null
            msg = tr("The room is scanned. Drag the lamps to where they are.")
        }
    }
    if (virtMenu) AlertDialog(onDismissRequest = { virtMenu = false }, title = { Text(tr("Add a planned light")) },
        text = { Column {
            Text(tr("Planned lights don't exist on the Bridge. Use them to see how new lights would look in your home – or if you don't have Hue yet."), fontSize = 13.sp)
            listOf("ceiling_round" to "Ceiling light", "pendant_round" to "Pendant", "floor_shade" to "Floor lamp", "table_shade" to "Table lamp",
                "wall_lantern" to "Wall light", "single_spot" to "Spotlight", "hue_lightstrip" to "Light strip", "hue_play" to "Light bar", "hue_go" to "Portable lamp")
                .forEach { (k, n) -> TextButton({ home.addVirtual(k, tr(n), null); virtMenu = false }) { Text(tr(n)) } }
        } },
        confirmButton = {}, dismissButton = { TextButton({ virtMenu = false }) { Text(tr("Cancel")) } })
    if (adding) AddRoomDialog(st, { adding = false }) { name, w, h, ch, gids ->
        home.addRoom(name, w, h, ch, gids)
        home.floor?.rooms?.lastOrNull()?.let { r -> gids.forEach { g -> st.rooms.firstOrNull { it.id == g }?.let { home.spreadLamps(it, r.id, st) } } }
        adding = false
    }
    roomMenu?.let { r -> RoomMenu(store, home, r, st, { shapeRoom = r.id; show3D = false }) { roomMenu = null } }
}

// ------------------------------------------------------------------ 2D
@Composable
private fun Plan2D(store: HueStore, home: HomeStore, floor: Floor, st: HueState, selected: String?, onSelect: (String?) -> Unit, onRoom: (PlanRoom) -> Unit,
                   shapeRoom: String? = null) {
    val haptic = LocalHapticFeedback.current
    var dragging by remember { mutableStateOf<Pair<String, Offset>?>(null) }
    var corner by remember { mutableStateOf<Pair<Int, List<Pair<Double, Double>>>?>(null) }   // hjørne som dras + forhåndsvisning
    val shape by rememberUpdatedState(shapeRoom)
    val fl by rememberUpdatedState(floor)
    val stt by rememberUpdatedState(st)
    var geo by remember { mutableStateOf(floatArrayOf(0f, 0f, 1f)) }      // offsetX, offsetY, scale (px per meter)
    fun toScreen(x: Double, y: Double) = Offset(geo[0] + x.toFloat() * geo[2], geo[1] + y.toFloat() * geo[2])
    fun toPlan(o: Offset) = ((o.x - geo[0]) / geo[2]).toDouble() to ((o.y - geo[1]) / geo[2]).toDouble()
    fun lampAt(o: Offset) = fl.lamps.minByOrNull { (toScreen(it.x, it.y) - o).getDistance() }?.takeIf { (toScreen(it.x, it.y) - o).getDistance() < 34f }
    fun shapeOf() = fl.rooms.firstOrNull { it.id == shape }
    fun cornerAt(o: Offset) = shapeOf()?.points?.indexOfFirst { (x, y) -> (toScreen(x, y) - o).getDistance() < 40f }?.takeIf { it >= 0 }
    fun midAt(o: Offset): Int? {
        val pts = shapeOf()?.points ?: return null
        return pts.indices.firstOrNull { i ->
            val a = toScreen(pts[i].first, pts[i].second); val b = toScreen(pts[(i + 1) % pts.size].first, pts[(i + 1) % pts.size].second)
            (b - a).getDistance() > 90f && ((a + b) / 2f - o).getDistance() < 36f
        }
    }
    fun snap(v: Double) = Math.round(v * 10) / 10.0

    Canvas(Modifier.fillMaxSize()
        .pointerInput(Unit) {
            detectTapGestures(onLongPress = { o ->
                val sr = shapeOf(); val c = cornerAt(o)
                if (sr != null && c != null && sr.points.size > 3) {           // hold på et hjørne for å fjerne det
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    home.updateRoom(sr.id) { it.withPoints(it.points.filterIndexed { i, _ -> i != c }) }
                } else lampAt(o)?.let { haptic.performHapticFeedback(HapticFeedbackType.LongPress); onSelect(it.lid) }   // hold på en lampe: høyde m.m.
            }) { o ->
                val sr = shapeOf()
                if (sr != null) {
                    midAt(o)?.let { i ->                                     // + midt på veggen: nytt hjørne
                        val pts = sr.points.toMutableList(); val a = pts[i]; val b = pts[(i + 1) % pts.size]
                        pts.add(i + 1, snap((a.first + b.first) / 2) to snap((a.second + b.second) / 2))
                        home.updateRoom(sr.id) { it.withPoints(pts) }
                        return@detectTapGestures
                    }
                    if (cornerAt(o) != null) return@detectTapGestures
                }
                val l = lampAt(o)
                if (l != null) { haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove); togglePlanLamp(store, home, l.lid) }   // trykk: av/på i virkeligheten
                else { val (x, y) = toPlan(o); home.roomAt(x, y)?.let(onRoom) ?: onSelect(null) }
            }
        }
        .pointerInput(Unit) {
            detectDragGestures(
                onDragStart = { o ->
                    val sr = shapeOf()
                    val c = cornerAt(o) ?: midAt(o)?.let { i ->
                        val pts = sr!!.points.toMutableList(); val a = pts[i]; val b = pts[(i + 1) % pts.size]
                        pts.add(i + 1, snap((a.first + b.first) / 2) to snap((a.second + b.second) / 2))
                        home.updateRoom(sr.id) { it.withPoints(pts) }; i + 1
                    }
                    if (sr != null && c != null) {
                        corner = c to (fl.rooms.firstOrNull { it.id == sr.id } ?: sr).points
                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    } else lampAt(o)?.let { dragging = it.lid to toScreen(it.x, it.y); onSelect(it.lid); haptic.performHapticFeedback(HapticFeedbackType.LongPress) }
                },
                onDragEnd = {
                    corner?.let { (_, pts) -> shapeOf()?.let { sr -> home.updateRoom(sr.id) { it.withPoints(pts) }; home.keepLampsInRooms(stt) } }
                    corner = null
                    dragging?.let { (lid, p) -> val (x, y) = toPlan(p); home.moveLamp(lid, x, y, null, stt) }; dragging = null
                },
                onDragCancel = { dragging = null; corner = null }
            ) { ch, d ->
                corner?.let { (i, pts) ->
                    val (x0, y0) = pts[i]; val s0 = toScreen(x0, y0)
                    val (nx, ny) = toPlan(s0 + d)
                    corner = i to pts.mapIndexed { j, p -> if (j == i) snap(nx) to snap(ny) else p }
                }
                dragging = dragging?.let { it.first to it.second + d }; ch.consume()
            }
        }) {
        val b = fl.bounds
        val pad = 28f
        val sc = min((size.width - pad * 2) / (b[2] - b[0]).toFloat().coerceAtLeast(1f), (size.height - pad * 2) / (b[3] - b[1]).toFloat().coerceAtLeast(1f))
        val ox = (size.width - (b[2] - b[0]).toFloat() * sc) / 2 - b[0].toFloat() * sc
        val oy = (size.height - (b[3] - b[1]).toFloat() * sc) / 2 - b[1].toFloat() * sc
        geo = floatArrayOf(ox, oy, sc)
        fun S(x: Double, y: Double) = Offset(ox + x.toFloat() * sc, oy + y.toFloat() * sc)
        fun roomOf(x: Double, y: Double) = fl.rooms.lastOrNull { it.contains(x, y) }

        for (r in fl.rooms) {
            val lit = fl.lamps.filter { roomOf(it.x, it.y)?.id == r.id }.map { Render3D.lightColorOf(stt, it.lid) }.filter { it.second > 0 }
            val tint = if (lit.isEmpty()) Color(0x14FFFFFF) else ColorMath.blend(lit.map { it.first }).copy(alpha = 0.16f + 0.2f * lit.map { it.second }.average().toFloat())
            val path = androidx.compose.ui.graphics.Path().apply {
                val pts = if (r.id == shape && corner != null) corner!!.second else r.points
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
        // valgt rom: hjørner som kan dras og «+» midt på veggene
        shapeOf()?.let { sr ->
            val pts = (corner?.second ?: sr.points).map { (x, y) -> S(x, y) }
            val outline = androidx.compose.ui.graphics.Path().apply { pts.forEachIndexed { i, p -> if (i == 0) moveTo(p.x, p.y) else lineTo(p.x, p.y) }; close() }
            drawPath(outline, Glow.accent, style = Stroke(4f))
            for (i in pts.indices) {
                val a = pts[i]; val b = pts[(i + 1) % pts.size]
                if ((b - a).getDistance() <= 90f) continue
                val m = (a + b) / 2f
                drawCircle(Color(0xEE14151C), 22f, m); drawCircle(Glow.accent, 22f, m, style = Stroke(3f))
                drawLine(Color.White, m - Offset(10f, 0f), m + Offset(10f, 0f), 4f); drawLine(Color.White, m - Offset(0f, 10f), m + Offset(0f, 10f), 4f)
            }
            for ((i, p) in pts.withIndex()) {
                drawCircle(Color.White, if (corner?.first == i) 24f else 19f, p)
                drawCircle(Glow.accent, if (corner?.first == i) 19f else 15f, p)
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
private fun Plan3D(store: HueStore, home: HomeStore, floor: Floor, st: HueState, cam: Camera3D, walking: Boolean, selected: String?,
                   preview: Map<String, Triple<Color, Double, Boolean>>? = null, onSurface: (Surface3D) -> Unit = {}, onSelect: (String?) -> Unit) {
    var frame by remember { mutableIntStateOf(0) }
    // bilder av vegger og gulv lastes én gang (nedskalert)
    val texCache = remember { mutableMapOf<String, android.graphics.Bitmap?>() }
    Render3D.texture = { name -> texCache.getOrPut(name) {
        runCatching {
            val f = java.io.File(home.texDir, name)
            val o = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
            android.graphics.BitmapFactory.decodeFile(f.path, o)
            var k = 1; while (maxOf(o.outWidth, o.outHeight) / k > 1024) k *= 2
            android.graphics.BitmapFactory.decodeFile(f.path, android.graphics.BitmapFactory.Options().apply { inSampleSize = k })
        }.getOrNull()
    } }
    Render3D.preview = preview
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
    // Ekte 3D på skjermkortet når telefonen har OpenGL ES 3 (nesten alle) – ellers den tegnede visningen
    val ctx3d = androidx.compose.ui.platform.LocalContext.current
    val useGl = remember { GLPlanView.supported(ctx3d) }
    var glView by remember { mutableStateOf<GLPlanView?>(null) }
    if (useGl) androidx.compose.ui.viewinterop.AndroidView(factory = { GLPlanView(it).also { v -> glView = v } }, modifier = Modifier.fillMaxSize())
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
            detectTapGestures(onLongPress = { o ->
                val lid = hits.minByOrNull { (it.value - o).getDistance() }?.takeIf { (it.value - o).getDistance() < 48f }?.key
                if (lid == null) Render3D.surfaceAt(o)?.let(onSurface) else onSelect(lid)        // hold på vegg/gulv: legg på et bilde
            }) { o ->
                val lid = hits.minByOrNull { (it.value - o).getDistance() }?.takeIf { (it.value - o).getDistance() < 48f }?.key
                if (lid != null) togglePlanLamp(store, home, lid) else onSelect(null)            // trykk: av/på, hold: velg lampen
            }
        }) {
        frame.let { }
        hits = Render3D.draw(this, floor, st, cam, selected, overlay = useGl && glView != null)
        glView?.show(floor, cam, floor.lamps.map { l ->
            val (c, pw) = Render3D.lightColorOf(st, l.lid)
            val ceil = floor.rooms.firstOrNull { it.contains(l.x, l.y) }?.height ?: 2.5
            val lt = st.lights[l.lid]
            val arch = LampStyle.resolve(lt?.archetype ?: "", lt?.name ?: "")
            PlanRenderer.LampLight(l.x, l.y, LampStyle.lightZ(arch, l.z ?: LampStyle.height(arch, ceil), ceil), c, pw)
        }, home.texDir)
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
                try {
                    set(down.position)
                    do {
                        val ev = awaitPointerEvent()
                        ev.changes.forEach { set(it.position); it.consume() }
                    } while (ev.changes.any { it.pressed })
                } finally { knob = Offset.Zero; WalkState.stick = 0f to 0f }     // også når berøringen avbrytes – ellers gikk du videre av deg selv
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
            LightGlyph(Symbols.light(l?.archetype ?: ""), l?.on == true, l?.color ?: Color.Gray, size = 38.dp) { togglePlanLamp(store, home, lid) }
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
private fun AddRoomDialog(st: HueState, onDismiss: () -> Unit, initW: Double = 4.0, initH: Double = 3.5, measured: Boolean = false,
                          onAdd: (String, Double, Double, Double, List<String>) -> Unit) {
    var name by remember { mutableStateOf("") }
    var w by remember { mutableStateOf("%.1f".format(java.util.Locale.ROOT, initW)) }
    var h by remember { mutableStateOf("%.1f".format(java.util.Locale.ROOT, initH)) }
    var ch by remember { mutableStateOf("2.5") }
    var gids by remember { mutableStateOf(listOf<String>()) }
    fun num(s: String) = s.replace(',', '.').toDoubleOrNull()
    fun auto(l: List<String>) = l.mapNotNull { g -> st.rooms.firstOrNull { it.id == g }?.name }.joinToString(" / ")
    AlertDialog(onDismissRequest = onDismiss, title = { Text(tr("Add room")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(tr("Which Hue rooms is this? Choose several if e.g. the living room and kitchen share a room."), fontSize = 13.sp)
                LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(st.rooms.filter { !it.isZone }) { r -> FilterChip(r.id in gids, {
                        val old = auto(gids)
                        gids = if (r.id in gids) gids - r.id else gids + r.id
                        if (name.isEmpty() || name == old) name = auto(gids).take(32)
                    }, { Text(r.name) }) }
                }
                OutlinedTextField(name, { name = it }, label = { Text(tr("Name")) }, singleLine = true)
                if (measured) Text(tr("Measured with the camera: %@ × %@ m", w, h), fontSize = 13.sp, color = Glow.accent)
                else Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(w, { w = it }, Modifier.weight(1f), label = { Text(tr("Width (m)")) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                    OutlinedTextField(h, { h = it }, Modifier.weight(1f), label = { Text(tr("Length (m)")) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                }
                OutlinedTextField(ch, { ch = it }, label = { Text(tr("Ceiling height (m)")) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
            }
        },
        confirmButton = {
            TextButton({ onAdd(name.ifBlank { tr("Room") }, num(w)!!.coerceIn(0.5, 30.0), num(h)!!.coerceIn(0.5, 30.0), (num(ch) ?: 2.5).coerceIn(1.8, 6.0), gids) },
                enabled = num(w) != null && num(h) != null) { Text(tr("Add")) }
        },
        dismissButton = { TextButton(onDismiss) { Text(tr("Cancel")) } })
}

@Composable
private fun RoomMenu(store: HueStore, home: HomeStore, r: PlanRoom, st: HueState, onShape: () -> Unit, onDismiss: () -> Unit) {
    var confirmDelete by remember { mutableStateOf(false) }
    AlertDialog(onDismissRequest = onDismiss, title = { Text(r.name) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                var cur by remember { mutableStateOf(r.allGids) }
                Text(tr("Which Hue rooms is this? Choose several if e.g. the living room and kitchen share a room."), fontSize = 13.sp)
                LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(st.rooms.filter { !it.isZone }) { h -> FilterChip(h.id in cur, {
                        val old = cur.mapNotNull { g -> st.rooms.firstOrNull { it.id == g }?.name }.joinToString(" / ")
                        cur = if (h.id in cur) cur - h.id else cur + h.id
                        home.linkRoom(r.id, cur)
                        if (r.name.isEmpty() || r.name == old) home.updateRoom(r.id) { it.copy(name = cur.mapNotNull { g -> st.rooms.firstOrNull { x -> x.id == g }?.name }.joinToString(" / ").take(32)) }
                        home.keepLampsInRooms(st)
                    }, { Text(h.name) }) }
                }
                val hrs = cur.mapNotNull { g -> st.rooms.firstOrNull { it.id == g } }
                if (hrs.isNotEmpty()) TextButton({ hrs.forEach { home.spreadLamps(it, r.id, st) }; onDismiss() }) { Text(tr("Put the lamps in the room")) }
                TextButton({ onShape(); onDismiss() }) { Text(tr("Change the shape (corners)")) }
                TextButton({ confirmDelete = true }) { Text(tr("Delete room"), color = Color(0xFFFF8A80)) }
            }
        },
        confirmButton = { TextButton(onDismiss) { Text("OK") } })
    if (confirmDelete) AlertDialog(onDismissRequest = { confirmDelete = false }, title = { Text(tr("Delete room?")) }, text = { Text(r.name) },
        confirmButton = { TextButton({ home.removeRoom(r.id); confirmDelete = false; onDismiss() }) { Text(tr("Delete")) } },
        dismissButton = { TextButton({ confirmDelete = false }) { Text(tr("Cancel")) } })
}


/** Forhåndsvis en scene i 3D før du velger den – lampene i 3D viser scenen, de ekte lampene endres ikke. */
@Composable
private fun ScenePreviewBar(store: HueStore, st: HueState, current: Scene?, onChange: (Scene?) -> Unit, modifier: Modifier) {
    var open by remember { mutableStateOf(false) }
    Box(modifier) {
        if (current != null) {
            Row(Modifier.background(Color(0xCC14151C), RoundedCornerShape(50)).padding(start = 14.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.padding(end = 8.dp)) {
                    Text(tr("Preview"), fontSize = 10.sp, color = Color.White.copy(alpha = 0.6f))
                    Text(current.name, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, maxLines = 1)
                }
                Button({ store.recall(current); onChange(null) }, contentPadding = PaddingValues(horizontal = 12.dp)) { Text(tr("Use")) }
                IconButton({ onChange(null) }) { Icon(Icons.Rounded.Close, tr("Cancel")) }
            }
        } else {
            FilledTonalButton({ open = true }) { Icon(Icons.Rounded.Visibility, null); Spacer(Modifier.width(6.dp)); Text(tr("Preview scene")) }
            DropdownMenu(open, { open = false }) {
                st.rooms.forEach { r ->
                    val list = st.scenes.filter { it.group == r.id }
                    if (list.isNotEmpty()) {
                        Text(r.name.uppercase(), fontSize = 11.sp, color = Color.White.copy(alpha = 0.5f), modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp))
                        list.forEach { sc -> DropdownMenuItem({ Text(sc.name) }, { open = false; onChange(sc) }) }
                    }
                }
            }
        }
    }
}


/** Av/på for en lampe i planen: ekte Hue-lys på Bridgen, planlagte lamper bare i planen. */
fun togglePlanLamp(store: HueStore, home: HomeStore, lid: String) {
    if (lid.startsWith("virt-")) home.updateVirtual(lid) { it.put("on", !it.optBoolean("on", true)) } else store.toggleLight(lid)
}
