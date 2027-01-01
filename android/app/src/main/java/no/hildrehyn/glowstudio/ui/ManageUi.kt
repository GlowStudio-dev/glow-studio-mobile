package no.hildrehyn.glowstudio.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.BitmapFactory
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import no.hildrehyn.glowstudio.hue.*
import no.hildrehyn.glowstudio.tr
import java.io.File
import kotlinx.coroutines.launch

private val Dim = Color.White.copy(alpha = 0.55f)

// ------------------------------------------------------------ utseende (som på PC-en)
object Appearance {
    val accents = listOf(
        Triple("violet", "Violet", Color(0xFF8C78FF)), Triple("aurora", "Aurora", Color(0xFF2ED99E)),
        Triple("fjord", "Fjord", Color(0xFF3D9EFF)), Triple("midnight", "Midnight sun", Color(0xFFFFA838)),
        Triple("rose", "Rose", Color(0xFFFF5C99)))
    var accentKey by mutableStateOf("violet")
    var background by mutableStateOf<androidx.compose.ui.graphics.ImageBitmap?>(null)
    private fun p(ctx: Context) = ctx.getSharedPreferences("glow_appearance", Context.MODE_PRIVATE)
    fun bgFile(ctx: Context) = File(ctx.filesDir, "home_background.jpg")
    fun load(ctx: Context) {
        accentKey = p(ctx).getString("accent", "violet") ?: "violet"
        Glow.accent = accents.firstOrNull { it.first == accentKey }?.third ?: accents[0].third
        Glow.look = p(ctx).getString("look", "glow") ?: "glow"
        background = runCatching { BitmapFactory.decodeFile(bgFile(ctx).path)?.asImageBitmap() }.getOrNull()
    }
    fun setLook(ctx: Context, key: String) { p(ctx).edit().putString("look", key).apply(); Glow.look = key }
    fun setAccent(ctx: Context, key: String) { p(ctx).edit().putString("accent", key).apply(); load(ctx) }
    fun setBackground(ctx: Context, uri: android.net.Uri?) {
        if (uri == null) bgFile(ctx).delete()
        else runCatching {
            val bmp = ctx.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it) } ?: return@runCatching
            val scale = minOf(1f, 1600f / maxOf(bmp.width, bmp.height))
            val small = android.graphics.Bitmap.createScaledBitmap(bmp, (bmp.width * scale).toInt(), (bmp.height * scale).toInt(), true)
            bgFile(ctx).outputStream().use { small.compress(android.graphics.Bitmap.CompressFormat.JPEG, 82, it) }
        }
        load(ctx)
    }
}

/** Bakgrunnsbildet du har valgt for Hjem, nedtonet bak innholdet. */
@Composable
fun HomeBackgroundImage() {
    Appearance.background?.let { img ->
        Box(Modifier.fillMaxSize()) {
            Image(img, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, alpha = 0.35f)
            Box(Modifier.fillMaxSize().background(androidx.compose.ui.graphics.Brush.verticalGradient(listOf(Color(0x33000000), Color(0xCC000000)))))
        }
    }
}

@Composable
fun AppearanceCard(store: HueStore) {
    val ctx = LocalContext.current
    val keep by store.keepAlike.collectAsState()
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> if (uri != null) Appearance.setBackground(ctx, uri) }
    Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(tr("Style"), fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf("glow" to tr("Glow"), "muted" to tr("Muted"), "clean" to tr("Clean")).forEach { (k, t) ->
                if (Glow.look == k) Button({ Appearance.setLook(ctx, k) }) { Text(t) }
                else OutlinedButton({ Appearance.setLook(ctx, k) }) { Text(t) }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Appearance.accents.forEach { (k, _, c) ->
                Box(Modifier.size(32.dp).clip(CircleShape).background(c)
                    .then(if (Appearance.accentKey == k) Modifier.border(3.dp, Color.White, CircleShape) else Modifier)
                    .clickable { Appearance.setAccent(ctx, k) })
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton({ pick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }) { Text(tr("Background image on Home")) }
            if (Appearance.background != null) TextButton({ Appearance.setBackground(ctx, null) }) { Text(tr("Remove background image"), color = Color(0xFFFF8A80)) }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(tr("Keep scenes with the same name alike"), Modifier.weight(1f))
            Switch(keep, { store.setKeepAlike(it) })
        }
        Text(tr("If you have “Relax” in both “Ground floor” and “Living room”, the lights they share look the same. Change one – here, on the PC or in the Hue app – and the others follow."),
            fontSize = 12.sp, color = Dim)
    }
}

// ------------------------------------------------------------ scener: meny, redigering, import
/** Langt trykk på en scene: alt du kan gjøre med den (som på PC-en). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SceneActionsSheet(store: HueStore, s: Scene, onDismiss: () -> Unit, onNote: (String) -> Unit = {}) {
    val ctx = LocalContext.current
    val st by store.state.collectAsState()
    var edit by remember { mutableStateOf(false) }
    var rename by remember { mutableStateOf(false) }
    var copy by remember { mutableStateOf(false) }
    var del by remember { mutableStateOf(false) }
    var dyn by remember { mutableStateOf(false) }
    var fav by remember { mutableStateOf(Favorites.has(ctx, s.id)) }
    val room = st.rooms.firstOrNull { it.id == s.group }
    val scope = rememberCoroutineScope()
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = Color(0xFF14151C)) {
        Column(Modifier.padding(bottom = 24.dp)) {
            Text(s.name, Modifier.padding(horizontal = 20.dp, vertical = 6.dp), fontSize = 20.sp, fontWeight = FontWeight.Bold)
            room?.let { Text(it.name, Modifier.padding(horizontal = 20.dp), color = Dim) }
            SheetRow(if (fav) Icons.Rounded.StarBorder else Icons.Rounded.Star, if (fav) tr("Remove from favourites") else tr("Add to favourites")) {
                Favorites.toggle(ctx, s.id); fav = !fav
            }
            SheetRow(if (s.dynamic) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, if (s.dynamic) tr("Stop the colours") else tr("Let the colours roll")) { store.toggleDynamic(s); onDismiss() }
            SheetRow(Icons.Rounded.Palette, tr("Colours and speed …")) { dyn = true }
            SheetRow(Icons.Rounded.Tune, tr("Edit scene")) { edit = true }
            SheetRow(Icons.Rounded.Edit, tr("Rename")) { rename = true }
            if (room != null) SheetRow(Icons.Rounded.Save, tr("Save the lights as they are now")) {
                store.updateScene(s, room) { ok -> onNote(if (ok) tr("Saved «%@».", s.name) else tr("Could not save")) }; onDismiss()
            }
            SheetRow(Icons.Rounded.ContentCopy, tr("Copy to")) { copy = true }
            SheetRow(Icons.Rounded.Share, tr("Share scene")) {
                store.rawScene(s.id) { raw ->
                    val code = raw?.let { SceneShare.code(it, s.name) }
                    if (code != null) {
                        (ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Glow Studio", code))
                        val send = android.content.Intent(android.content.Intent.ACTION_SEND).setType("text/plain").putExtra(android.content.Intent.EXTRA_TEXT, tr("«%@» from Glow Studio. In Glow Studio: Scenes → Import scene, and paste this code:", s.name) + "\n\n" + code)
                        ctx.startActivity(android.content.Intent.createChooser(send, tr("Share scene")))
                        onNote(tr("The scene code is copied. Send it to someone with Glow Studio."))
                    } else onNote("⚠︎ " + tr("Couldn't share the scene. Check the connection to the Bridge and try again."))   // før: ingenting skjedde
                }
            }
            if (store.otherScenes(s).isNotEmpty()) SheetRow(Icons.Rounded.DragHandle, tr("Make all like this")) {
                scope.launch { val n = store.makeScenesLike(s); onNote(tr("%lld scenes updated on the Bridge – they are now the same in every app.", n)) }; onDismiss()
            }
            SheetRow(Icons.Rounded.Delete, tr("Delete scene"), Color(0xFFFF8A80)) { del = true }
        }
    }
    if (edit) SceneEditorDialog(store, s) { edit = false; onDismiss() }
    if (dyn) SceneDynamicDialog(store, s) { dyn = false; onDismiss() }
    if (rename) {
        var name by remember { mutableStateOf(s.name) }
        AlertDialog(onDismissRequest = { rename = false }, title = { Text(tr("Rename")) },
            text = { OutlinedTextField(name, { name = it.take(32) }, Modifier.fillMaxWidth(), label = { Text(tr("Name")) }, singleLine = true) },
            confirmButton = { TextButton({ store.renameScene(s, name) { ok -> if (!ok) onNote(tr("Could not save")) }; rename = false; onDismiss() }, enabled = name.isNotBlank()) { Text(tr("Save")) } },
            dismissButton = { TextButton({ rename = false }) { Text(tr("Cancel")) } })
    }
    if (copy) AlertDialog(onDismissRequest = { copy = false }, title = { Text(tr("Copy to")) },
        text = {
            LazyColumn(Modifier.heightIn(max = 360.dp)) {
                item { ListItem(headlineContent = { Text(tr("All rooms"), fontWeight = FontWeight.SemiBold) }, colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    modifier = Modifier.clickable { copy = false; onDismiss(); store.copySceneEverywhere(s) { n -> onNote(tr("Added to %lld rooms.", n)) } }) }
                items(st.rooms.filter { it.id != s.group }) { r ->
                    ListItem(headlineContent = { Text(r.name) }, leadingContent = { Icon(Symbols.room(r.archetype, r.isZone), null) },
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                        modifier = Modifier.clickable { copy = false; onDismiss(); store.copyScene(s, r) { ok -> onNote(if (ok) tr("«%@» was added to %@.", s.name, r.name) else tr("Could not save")) } })
                }
            }
        },
        confirmButton = { TextButton({ copy = false }) { Text(tr("Cancel")) } })
    if (del) AlertDialog(onDismissRequest = { del = false }, title = { Text(tr("Delete scene?")) }, text = { Text(s.name) },
        confirmButton = { TextButton({ store.deleteScene(s); del = false; onDismiss() }) { Text(tr("Delete"), color = Color(0xFFFF8A80)) } },
        dismissButton = { TextButton({ del = false }) { Text(tr("Cancel")) } })
}

@Composable
private fun SheetRow(icon: androidx.compose.ui.graphics.vector.ImageVector, text: String, tint: Color = Color.White, f: () -> Unit) =
    ListItem(headlineContent = { Text(text, color = tint) }, leadingContent = { Icon(icon, null, tint = tint) },
        colors = ListItemDefaults.colors(containerColor = Color.Transparent), modifier = Modifier.clickable(onClick = f))

/** Rediger en scene lampe for lampe: av/på, lysstyrke og farge – lagres på Bridgen. */
@Composable
fun SceneEditorDialog(store: HueStore, s: Scene, onDone: () -> Unit) {
    val st by store.state.collectAsState()
    var name by remember { mutableStateOf(s.name) }
    var lamps by remember { mutableStateOf<Map<String, SceneLamp>>(emptyMap()) }
    var live by remember { mutableStateOf(false) }
    var picking by remember { mutableStateOf<String?>(null) }
    val whites = listOf("FF9F46", "FFB46B", "FFD6A0", "FFF1E0", "F4F7FF", "D6E4FF")
    LaunchedEffect(s.id) {
        store.rawScene(s.id) { raw ->
            val m = mutableMapOf<String, SceneLamp>()
            if (raw != null) for ((lid, a) in SceneSync.actions(raw)) {
                val xy = a.optJSONObject("color")?.optJSONObject("xy")
                val mk = a.optJSONObject("color_temperature")?.optDouble("mirek")?.takeIf { !it.isNaN() }
                val hex = when { xy != null -> ColorMath.toHex(ColorMath.xy(xy.optDouble("x"), xy.optDouble("y"))); mk != null -> ColorMath.toHex(ColorMath.mirek(mk)); else -> "FFD6A0" }
                m[lid] = SceneLamp(hex, a.optJSONObject("dimming")?.optDouble("brightness", 70.0) ?: 70.0, a.optJSONObject("on")?.optBoolean("on", true) ?: true)
            } else st.rooms.firstOrNull { it.id == s.group }?.let { r ->       // demo
                st.lightsIn(r).forEachIndexed { i, l -> m[l.id] = SceneLamp(ColorMath.toHex(s.colors[i % s.colors.size]), l.brightness, true) }
            }
            lamps = m
        }
    }
    fun change(id: String, d: SceneLamp) { lamps = lamps + (id to d); if (live) store.previewLamp(id, d) }
    // én farge og lysstyrke på alle lampene med ett trykk – endre etterpå den ene som skal skille seg ut
    fun changeAll(f: (SceneLamp) -> SceneLamp) {
        lamps = lamps.mapValues { f(it.value) }
        if (live) lamps.forEach { (id, d) -> store.previewLamp(id, d) }
    }
    AlertDialog(onDismissRequest = onDone, title = { Text(tr("Edit scene")) },
        text = {
            Column(Modifier.heightIn(max = 520.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(name, { name = it.take(32) }, Modifier.fillMaxWidth(), label = { Text(tr("Name")) }, singleLine = true)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Show on the lights while I adjust"), Modifier.weight(1f), fontSize = 14.sp); Switch(live, { live = it })
                }
                lamps.values.firstOrNull()?.let { first ->
                    Column(Modifier.fillMaxWidth().glassCard(corner = 14.dp).padding(10.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(tr("Give all the same colour"), Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
                            Box(Modifier.size(28.dp).clip(CircleShape).background(ColorMath.hex(first.hex)).clickable { picking = if (picking == "*all") null else "*all" })
                        }
                        if (picking == "*all") Column(Modifier.fillMaxWidth().padding(vertical = 6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            ColorWheel(ColorMath.hex(first.hex), Modifier.size(200.dp)) { c -> changeAll { it.copy(hex = ColorMath.toHex(c), on = true) } }
                            Row(Modifier.padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                whites.forEach { h -> Box(Modifier.size(24.dp).clip(CircleShape).background(ColorMath.hex(h)).clickable { changeAll { it.copy(hex = h, on = true) } }) }
                            }
                        }
                        Text(tr("Brightness for all"), fontSize = 13.sp, color = Color.White.copy(alpha = 0.7f))
                        Slider(first.bri.toFloat(), { v -> changeAll { it.copy(bri = v.toDouble()) } }, valueRange = 1f..100f)
                        Text(tr("Then change the one light that should stand out."), fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f))
                    }
                }
                lamps.entries.sortedBy { st.lights[it.key]?.name ?: "" }.forEach { (id, d) ->
                    val l = st.lights[id] ?: return@forEach
                    Column(Modifier.fillMaxWidth().glassCard(corner = 14.dp).padding(10.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(l.name, Modifier.weight(1f), fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Box(Modifier.size(28.dp).clip(CircleShape).background(ColorMath.hex(d.hex)).clickable { picking = if (picking == id) null else id })
                            Spacer(Modifier.width(8.dp))
                            Switch(d.on, { change(id, d.copy(on = it)) })
                        }
                        if (picking == id) Column(Modifier.fillMaxWidth().padding(vertical = 6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            // samme fargehjul som i lampevinduet – pluss varme og kalde hvitfarger
                            ColorWheel(ColorMath.hex(d.hex), Modifier.size(200.dp)) { c -> change(id, d.copy(hex = ColorMath.toHex(c))) }
                            Row(Modifier.padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                whites.forEach { h -> Box(Modifier.size(24.dp).clip(CircleShape).background(ColorMath.hex(h)).clickable { change(id, d.copy(hex = h)) }) }
                            }
                            TextButton({ changeAll { it.copy(hex = d.hex, bri = d.bri, on = true) } }) { Text(tr("Use this colour and brightness on all lights")) }
                        }
                        Slider(d.bri.toFloat(), { change(id, d.copy(bri = it.toDouble())) }, valueRange = 1f..100f, enabled = d.on)
                    }
                }
            }
        },
        confirmButton = { TextButton({ store.saveSceneEdit(s, name, lamps) { }; onDone() }, enabled = lamps.isNotEmpty()) { Text(tr("Save")) } },
        dismissButton = { TextButton(onDone) { Text(tr("Cancel")) } })
}

/** Lim inn en scenekode som noen har delt (fra PC-en eller en telefon). */
@Composable
fun ImportSceneDialog(store: HueStore, onDone: (String?) -> Unit) {
    val ctx = LocalContext.current
    val st by store.state.collectAsState()
    var code by remember { mutableStateOf("") }
    var room by remember { mutableStateOf(st.rooms.firstOrNull()?.id) }
    var err by remember { mutableStateOf<String?>(null) }
    AlertDialog(onDismissRequest = { onDone(null) }, title = { Text(tr("Import scene")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(tr("Paste a scene code someone shared from Glow Studio (PC or phone)."), fontSize = 13.sp, color = Dim)
                OutlinedTextField(code, { code = it }, Modifier.fillMaxWidth(), placeholder = { Text("GLOW1:…") }, maxLines = 4)
                TextButton({ code = (ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).primaryClip?.getItemAt(0)?.text?.toString() ?: code }) { Text(tr("Paste")) }
                LazyColumn(Modifier.heightIn(max = 200.dp)) {
                    items(st.rooms) { r ->
                        Row(Modifier.fillMaxWidth().clickable { room = r.id }.padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                            RadioButton(room == r.id, { room = r.id }); Text(r.name)
                        }
                    }
                }
                err?.let { Text(it, color = Color(0xFFFF8A80), fontSize = 13.sp) }
            }
        },
        confirmButton = { TextButton({
            val r = st.rooms.firstOrNull { it.id == room } ?: return@TextButton
            if (SceneShare.decode(code) == null) { err = tr("That doesn't look like a Glow Studio scene code."); return@TextButton }
            store.importShared(code, r) { n -> if (n != null) onDone(n) else err = tr("Could not save") }
        }, enabled = code.isNotBlank() && room != null) { Text(tr("Add")) } },
        dismissButton = { TextButton({ onDone(null) }) { Text(tr("Cancel")) } })
}

// ------------------------------------------------------------ lamper og rom
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LightsAndRoomsScreen(store: HueStore, onBack: () -> Unit) {
    val st by store.state.collectAsState()
    var lamp by remember { mutableStateOf<String?>(null) }
    var group by remember { mutableStateOf<Room?>(null) }
    var newGroup by remember { mutableStateOf<Boolean?>(null) }
    val rooms = st.rooms.filter { !it.isZone }; val zones = st.rooms.filter { it.isZone }
    val inRoom = rooms.flatMap { it.lightIds }.toSet()
    val loose = st.lights.values.filter { it.id !in inRoom }.sortedBy { it.name }
    GlowBackground(emptyList()) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            TopAppBar(title = { Text(tr("Lights and rooms"), fontWeight = FontWeight.Bold) },
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, tr("Back")) } },
                actions = {
                    TextButton({ newGroup = false }) { Text("+ " + tr("New room")) }
                    TextButton({ newGroup = true }) { Text("+ " + tr("New zone")) }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent))
            LazyColumn(contentPadding = PaddingValues(16.dp, 4.dp, 16.dp, 100.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                fun section(title: String, icon: androidx.compose.ui.graphics.vector.ImageVector, g: Room?, ls: List<Light>) {
                    item(key = "h-" + (g?.id ?: "loose")) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(icon, null, tint = Dim); Spacer(Modifier.width(8.dp))
                            Text(title, Modifier.weight(1f), fontSize = 18.sp, fontWeight = FontWeight.Bold)
                            if (g != null) TextButton({ group = g }) { Text(tr("Edit")) }
                        }
                    }
                    item(key = "b-" + (g?.id ?: "loose")) {
                        Column(Modifier.fillMaxWidth().glassCard()) {
                            ls.sortedBy { it.name }.forEach { l ->
                                ListItem(headlineContent = { Text(l.name) },
                                    leadingContent = { Icon(Symbols.light(l.archetype), null, tint = if (l.on) l.color else Dim) },
                                    trailingContent = { Icon(Icons.Rounded.ChevronRight, null, tint = Dim) },
                                    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                                    modifier = Modifier.clickable { lamp = l.id })
                            }
                        }
                    }
                }
                rooms.forEach { section(it.name, Symbols.room(it.archetype), it, st.lightsIn(it)) }
                if (loose.isNotEmpty()) section(tr("Not in a room"), Icons.Rounded.Lightbulb, null, loose)
                zones.forEach { section(it.name, Symbols.room(it.archetype, true), it, st.lightsIn(it)) }
            }
        }
    }
    lamp?.let { LampEditDialog(store, it) { lamp = null } }
    group?.let { g -> GroupEditDialog(store, g, g.isZone) { group = null } }
    newGroup?.let { z -> GroupEditDialog(store, null, z) { newGroup = null } }
}

/** Én lampe: nytt navn, rom, soner og blink. */
@Composable
fun LampEditDialog(store: HueStore, id: String, onDone: () -> Unit) {
    val st by store.state.collectAsState()
    val l = st.lights[id] ?: return onDone()
    var name by remember { mutableStateOf(l.name) }
    var note by remember { mutableStateOf<String?>(null) }
    // valgene vises med en gang (før hoppet de tilbake til appen hadde hentet fra Bridgen på nytt)
    var current by remember { mutableStateOf(st.roomOf(id)?.id) }
    var inZones by remember { mutableStateOf(st.rooms.filter { it.isZone && id in it.lightIds }.map { it.id }.toSet()) }
    fun move(r: String?) { val old = current; current = r
        store.moveLight(id, r) { ok -> if (!ok) current = old; note = if (ok) tr("Saved.") else tr("Could not save") } }
    AlertDialog(onDismissRequest = onDone, title = { Text(l.name) },
        text = {
            Column(Modifier.heightIn(max = 520.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(name, { name = it.take(32) }, Modifier.fillMaxWidth(), label = { Text(tr("Name")) }, singleLine = true)
                OutlinedButton({ store.renameLight(id, name) { ok -> note = if (ok) tr("Saved.") else tr("Could not save") } }, enabled = name.isNotBlank() && name != l.name) {
                    Text(tr("Save the name"))
                }
                Text(tr("Room"), fontWeight = FontWeight.SemiBold)
                (listOf<Room?>(null) + st.rooms.filter { !it.isZone }).forEach { r ->
                    Row(Modifier.fillMaxWidth().clickable { move(r?.id) },
                        verticalAlignment = Alignment.CenterVertically) {
                        RadioButton(current == r?.id, { move(r?.id) })
                        Text(r?.name ?: tr("Not in a room"))
                    }
                }
                val zones = st.rooms.filter { it.isZone }
                if (zones.isNotEmpty()) {
                    Text(tr("Zones"), fontWeight = FontWeight.SemiBold)
                    zones.forEach { z ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Checkbox(z.id in inZones, { on ->
                                inZones = if (on) inZones + z.id else inZones - z.id
                                store.setInZone(id, z.id, on) { ok ->
                                    if (!ok) inZones = if (on) inZones - z.id else inZones + z.id
                                    note = if (ok) tr("Saved.") else tr("A zone needs at least one light. Delete the zone instead.") } })
                            Text(z.name)
                        }
                    }
                }
                Text(tr("Room and zones are saved as soon as you change them."), fontSize = 12.sp, color = Dim)
                // hva lampen gjør når strømmen kommer tilbake (f.eks. når du slår på veggbryteren) – som i Hue-appen
                if (l.powerup) {
                    var pu by remember { mutableStateOf(l.powerupPreset) }
                    Text(tr("When the power comes back"), fontWeight = FontWeight.SemiBold)
                    Extras.powerupPresets.forEach { (k, label) ->
                        Row(Modifier.fillMaxWidth().clickable {
                            val old = pu; pu = k
                            store.setPowerup(listOf(id), k) { ok -> if (!ok) pu = old; note = if (ok) tr("Saved.") else tr("Could not save") }
                        }, verticalAlignment = Alignment.CenterVertically) {
                            RadioButton(pu == k, null)
                            Text(tr(label))
                        }
                    }
                    TextButton({
                        store.setPowerup(st.lights.values.filter { it.powerup }.map { it.id }, "powerfail") { ok -> if (ok) pu = "powerfail"; note = if (ok) tr("Saved.") else tr("Could not save") }
                    }) { Text(tr("Use “As before the power cut” for all lights")) }
                }
                TextButton({ store.identify(id) }) { Text(tr("Blink to find")) }
                note?.let { Text((if (it == tr("Saved.")) "✓ " else "⚠ ") + it, fontSize = 13.sp,
                    color = if (it == tr("Saved.")) Color(0xFF4ADE80) else Color(0xFFFFA94D)) }
            }
        },
        confirmButton = { TextButton(onDone) { Text(tr("Done")) } })
}

private val TYPES = listOf("living_room" to "Living room", "kitchen" to "Kitchen", "dining" to "Dining room", "bedroom" to "Bedroom",
    "kids_bedroom" to "Kids' room", "bathroom" to "Bathroom", "office" to "Office", "hallway" to "Hallway", "garage" to "Garage",
    "terrace" to "Terrace", "garden" to "Garden", "other" to "Other")

/** Nytt eller eksisterende rom / sone: navn, type, lamper og slett. */
@Composable
fun GroupEditDialog(store: HueStore, g: Room?, zone: Boolean, onDone: () -> Unit) {
    val st by store.state.collectAsState()
    var name by remember { mutableStateOf(g?.name ?: "") }
    var type by remember { mutableStateOf(g?.archetype?.ifEmpty { "other" } ?: if (zone) "other" else "living_room") }
    var chosen by remember { mutableStateOf(setOf<String>()) }
    var confirmDel by remember { mutableStateOf(false) }
    var err by remember { mutableStateOf<String?>(null) }
    AlertDialog(onDismissRequest = onDone,
        title = { Text(g?.name ?: if (zone) tr("New zone") else tr("New room")) },
        text = {
            Column(Modifier.heightIn(max = 520.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(name, { name = it.take(32) }, Modifier.fillMaxWidth(), label = { Text(tr("Name")) }, singleLine = true)
                Text(tr("Type"), fontWeight = FontWeight.SemiBold)
                androidx.compose.foundation.lazy.LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(TYPES) { (k, en) -> FilterChip(type == k, { type = k }, label = { Text(tr(en)) }, leadingIcon = { Icon(Symbols.room(k), null, Modifier.size(16.dp)) }) }
                }
                if (g == null) {
                    Text(tr("Lights"), fontWeight = FontWeight.SemiBold)
                    st.lights.values.sortedBy { it.name }.forEach { l ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Checkbox(l.id in chosen, { chosen = if (it) chosen + l.id else chosen - l.id }); Text(l.name)
                        }
                    }
                } else TextButton({ confirmDel = true }) { Text(if (zone) tr("Delete zone") else tr("Delete room"), color = Color(0xFFFF8A80)) }
                err?.let { Text(it, color = Color(0xFFFF8A80), fontSize = 13.sp) }
            }
        },
        confirmButton = { TextButton({
            if (zone && g == null && chosen.isEmpty()) { err = tr("Choose at least one light for the zone."); return@TextButton }
            if (g != null) store.renameGroup(g, name, type) { }
            else store.createGroup(zone, name, type, chosen.toList()) { }
            onDone()
        }, enabled = name.isNotBlank()) { Text(tr("Save")) } },
        dismissButton = { TextButton(onDone) { Text(tr("Cancel")) } })
    if (confirmDel && g != null) AlertDialog(onDismissRequest = { confirmDel = false }, title = { Text(tr("Delete «%@»?", g.name)) },
        text = { Text(tr("The lights are kept. Scenes in it are deleted.")) },
        confirmButton = { TextButton({ store.deleteGroup(g) { }; confirmDel = false; onDone() }) { Text(tr("Delete"), color = Color(0xFFFF8A80)) } },
        dismissButton = { TextButton({ confirmDel = false }) { Text(tr("Cancel")) } })
}

// ------------------------------------------------------------ autogenerator for scener
@Composable
fun AutoScenesDialog(store: HueStore, r: Room, onDone: (String?) -> Unit) {
    val st by store.state.collectAsState()
    val items = remember(r.id) {
        AutoScenes.plan(r.archetype, java.util.Calendar.getInstance().get(java.util.Calendar.MONTH) + 1,
            st.scenes.filter { it.group == r.id }.map { it.name }) { tr(it) }
    }
    var chosen by remember { mutableStateOf(items.map { it.id }.toSet()) }
    var busy by remember { mutableStateOf(false) }
    AlertDialog(onDismissRequest = { onDone(null) }, title = { Text(tr("Create scenes automatically")) },
        text = {
            Column(Modifier.heightIn(max = 520.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(tr("Glow Studio creates scenes that suit %@: white light for the whole day and colour moods. They are saved on the Bridge, so they also appear in the Hue app and on the PC.", r.name),
                    fontSize = 13.sp, color = Dim)
                if (items.isEmpty()) Text(tr("The room already has all the suggestions."))
                items.forEach { item ->
                    Row(Modifier.fillMaxWidth().clickable { chosen = if (item.id in chosen) chosen - item.id else chosen + item.id }, verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(item.id in chosen, { on -> chosen = if (on) chosen + item.id else chosen - item.id })
                        val cols = AutoScenes.preview(item)
                        Box(Modifier.size(40.dp, 20.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(6.dp))
                            .background(androidx.compose.ui.graphics.Brush.horizontalGradient(if (cols.size > 1) cols else cols + cols)))
                        Spacer(Modifier.width(10.dp))
                        Text(item.name)
                    }
                }
            }
        },
        confirmButton = { TextButton({
            busy = true
            store.createAutoScenes(items.filter { it.id in chosen }, r) { n -> onDone(tr("%lld scenes created in %@.", n, r.name)) }
        }, enabled = !busy && chosen.isNotEmpty()) { Text(tr("Create the scenes")) } },
        dismissButton = { TextButton({ onDone(null) }) { Text(tr("Cancel")) } })
}


/** Fargene som ruller i en scene: hvilke farger, hvor fort, og om de skal starte av seg selv. */
@Composable
fun SceneDynamicDialog(store: HueStore, s: Scene, onDone: () -> Unit) {
    var d by remember { mutableStateOf<DynamicSettings?>(null) }
    var picking by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(s.id) { store.loadDynamic(s) { d = it } }
    val cur = d
    AlertDialog(onDismissRequest = onDone, title = { Text(s.name) },
        text = {
            if (cur == null) CircularProgressIndicator() else
            Column(Modifier.heightIn(max = 520.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(tr("Colours that roll"), fontWeight = FontWeight.SemiBold)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    cur.colors.forEachIndexed { i, h ->
                        Box(Modifier.size(34.dp).clip(CircleShape).background(ColorMath.hex(h))
                            .border(if (picking == i) 3.dp else 0.dp, Color.White, CircleShape).clickable { picking = if (picking == i) null else i })
                    }
                    if (cur.colors.size < 9) TextButton({ d = cur.copy(colors = cur.colors + cur.colors.last()) }) { Text("+") }
                }
                picking?.let { i ->
                    if (i < cur.colors.size) Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
                        ColorWheel(ColorMath.hex(cur.colors[i]), Modifier.size(200.dp)) { c -> d = cur.copy(colors = cur.colors.toMutableList().also { it[i] = ColorMath.toHex(c) }) }
                        if (cur.colors.size > 2) TextButton({ d = cur.copy(colors = cur.colors.filterIndexed { k, _ -> k != i }); picking = null }) { Text(tr("Remove"), color = Color(0xFFFF8A80)) }
                    }
                }
                Text(tr("Speed"), fontWeight = FontWeight.SemiBold)
                Slider(cur.speed.toFloat(), { d = cur.copy(speed = it.toDouble()) }, valueRange = 0f..1f)
                Text(tr("Brightness"), fontWeight = FontWeight.SemiBold)
                Slider(cur.brightness.toFloat(), { d = cur.copy(brightness = it.toDouble()) }, valueRange = 1f..100f)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Start rolling when the scene is chosen"), Modifier.weight(1f), fontSize = 14.sp)
                    Switch(cur.auto, { d = cur.copy(auto = it) })
                }
                Text(tr("The colours glide slowly between the lights, like dynamic scenes in the Hue app. Saved on the Bridge, so it works in every app."), fontSize = 12.sp, color = Dim)
            }
        },
        confirmButton = { TextButton({ cur?.let { store.saveDynamic(s, it) { } }; onDone() }, enabled = (cur?.colors?.size ?: 0) >= 2) { Text(tr("Save")) } },
        dismissButton = { TextButton(onDone) { Text(tr("Cancel")) } })
}

/** Liten play/pause-knapp på scener med flere farger. */
@Composable
fun SceneDynamicButton(store: HueStore, s: Scene, modifier: Modifier = Modifier) {
    if (s.colors.map { ColorMath.toHex(it) }.toSet().size < 2) return
    Box(modifier.size(30.dp).clip(CircleShape).background(Color(0x99000000))
        .border(1.dp, Color.White.copy(alpha = if (s.dynamic) 0.9f else 0.3f), CircleShape)
        .clickable { store.toggleDynamic(s) }, contentAlignment = Alignment.Center) {
        Icon(if (s.dynamic) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
            if (s.dynamic) tr("Stop the colours") else tr("Let the colours roll"), tint = Color.White, modifier = Modifier.size(18.dp))
    }
}
