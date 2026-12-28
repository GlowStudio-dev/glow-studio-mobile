package no.hildrehyn.glowstudio.ui

import android.Manifest
import android.graphics.BitmapFactory
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.PauseCircle
import androidx.compose.material.icons.rounded.WbTwilight
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import no.hildrehyn.glowstudio.hue.*
import no.hildrehyn.glowstudio.tr

private val Muted = Color.White.copy(alpha = 0.55f)

@Composable
private fun Hint(text: String) = Text(text, fontSize = 12.sp, color = Muted, modifier = Modifier.padding(horizontal = 4.dp))

@Composable
private fun PillButton(text: String, modifier: Modifier = Modifier, accent: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) {
    Box(modifier.glassCard(tint = if (accent) Glow.accent.copy(alpha = 0.32f) else null, corner = 16.dp)
        .clickable(enabled = enabled) { onClick() }.padding(vertical = 11.dp, horizontal = 12.dp), contentAlignment = Alignment.Center) {
        Text(text, fontWeight = FontWeight.SemiBold, color = if (enabled) Color.White else Muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

// ------------------------------------------------------------ Hue-appens automasjoner
/** Automasjoner laget i Hue-appen (f.eks. utelys fra solnedgang til soloppgang) – ser ut som tidsplanene og står i samme liste. */
@Composable
fun HueAutomationRows(store: HueStore, dayText: (Set<Int>) -> String) {
    val st by store.state.collectAsState()
    val demo by store.demo.collectAsState()
    var items by remember { mutableStateOf<List<Extras.HueAutomation>>(emptyList()) }
    var open by remember { mutableStateOf<Extras.HueAutomation?>(null) }
    val tick by no.hildrehyn.glowstudio.hue.HueAutoTick.tick.collectAsState()
    LaunchedEffect(demo, tick) { store.loadHueAutomations { items = it } }
    open?.let { a -> HueAutomationDialog(store, a, dayText) { open = null } }
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        items.forEach { a ->
            Row(Modifier.fillMaxWidth().glassCard().clickable { open = a }.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                val room = (st.rooms.firstOrNull { it.id == a.group }?.name ?: "–") + if (a.groups > 1) " +${a.groups - 1}" else ""
                LightGlyph(if (a.sun) Icons.Rounded.WbTwilight else Icons.Rounded.AutoAwesome,
                    a.enabled, Glow.accent, size = 40.dp)
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Row(verticalAlignment = Alignment.Bottom) {
                        if (a.time.isNotEmpty()) { Text(a.time, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1); Spacer(Modifier.width(8.dp)) }
                        Text(a.name, color = Color.White.copy(alpha = 0.65f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    Text(listOfNotNull(dayText(a.days), room, a.kind, tr("in the Hue app")).joinToString(" · "), fontSize = 12.sp, color = Color.White.copy(alpha = 0.55f))
                }
                IconButton({
                    items = items.map { if (it.id == a.id) it.copy(enabled = !a.enabled) else it }
                    store.setHueAutomation(a.id, !a.enabled)
                }) {
                    androidx.compose.material3.Icon(if (a.enabled) Icons.Rounded.CheckCircle else Icons.Rounded.PauseCircle,
                        if (a.enabled) tr("Pause") else tr("Turn on"), tint = if (a.enabled) Glow.accent else Color.White.copy(alpha = 0.4f))
                }
            }
        }
    }
}

/** Hva en Hue-automasjon gjør: når, hvor og hvilke lys og scener. */
@Composable
fun HueAutomationDialog(store: HueStore, a: Extras.HueAutomation, dayText: (Set<Int>) -> String, onDone: () -> Unit) {
    val st by store.state.collectAsState()
    val gids = a.refs["room"].orEmpty() + a.refs["zone"].orEmpty()
    val groups = st.rooms.filter { it.id in gids }
    val lights = (a.refs["light"].orEmpty() + groups.flatMap { it.lightIds }).mapNotNull { st.lights[it] }.sortedBy { it.name }
    val scenes = st.scenes.filter { it.id in a.refs["scene"].orEmpty() }
    var editSun by remember { mutableStateOf(false) }
    if (editSun) { SunAutomationDialog(store, a.id) { editSun = false; onDone() }; return }
    AlertDialog(onDismissRequest = onDone, title = { Text(a.name) },
        text = {
            Column(Modifier.heightIn(max = 480.dp).verticalScroll(androidx.compose.foundation.rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                if (a.time.isNotEmpty()) Text(a.time, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                Text(listOfNotNull(dayText(a.days), a.kind).joinToString(" · "), color = Muted)
                if (groups.isNotEmpty()) { Text(tr("Rooms and zones"), fontWeight = FontWeight.SemiBold); groups.forEach { Text("• " + it.name) } }
                if (scenes.isNotEmpty()) {
                    // trykk på scenen for å bytte den – lagres i automasjonen på Bridge (vises også i Hue-appen)
                    Text(tr("Scenes"), fontWeight = FontWeight.SemiBold)
                    scenes.forEach { sc ->
                        var cur by remember(sc.id) { mutableStateOf(sc.id) }
                        var open by remember(sc.id) { mutableStateOf(false) }
                        Box {
                            Row(Modifier.fillMaxWidth().clickable { open = true }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                                Text(st.scenes.firstOrNull { it.id == cur }?.name ?: sc.name, Modifier.weight(1f))
                                Text(tr("Change"), color = Glow.accent)
                            }
                            DropdownMenu(open, { open = false }) {
                                st.scenes.filter { it.group == sc.group }.forEach { ch ->
                                    DropdownMenuItem({ Text((if (ch.id == cur) "✓ " else "") + ch.name) }, {
                                        open = false
                                        val from = cur
                                        store.setHueAutomationScene(a.id, from, ch.id) { ok -> if (ok) cur = ch.id }
                                    })
                                }
                            }
                        }
                    }
                }
                Text(tr("Lights"), fontWeight = FontWeight.SemiBold)
                if (lights.isEmpty()) Text(tr("No lights found."), color = Muted)
                lights.forEach { l ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(12.dp).clip(CircleShape).background(if (l.on) l.color else Color.Gray))
                        Spacer(Modifier.width(8.dp)); Text(l.name, Modifier.weight(1f))
                        TextButton({ store.identify(l.id) }) { Text(tr("Blink")) }
                    }
                }
                if (a.sunEditable) TextButton({ editSun = true }) { Text(tr("Edit times, room and scene …")) }
                else Hint(tr("Made in the Hue app. You can change the scene and turn it on and off here – the rest is edited in the Hue app."))
            }
        },
        confirmButton = { TextButton(onDone) { Text(tr("Done")) } })
}

// ------------------------------------------------------------ ferie-modus
@Composable
fun VacationSection(store: HueStore) {
    val st by store.state.collectAsState()
    val ctx = LocalContext.current
    val prefs = remember { ctx.getSharedPreferences("glow_vacation", android.content.Context.MODE_PRIVATE) }
    val rooms = st.rooms.filter { !it.isZone && it.lightIds.isNotEmpty() }
    var chosen by remember { mutableStateOf(prefs.getStringSet("rooms", null)?.toSet() ?: rooms.take(3).map { it.id }.toSet()) }
    var active by remember { mutableStateOf<List<String>>(emptyList()) }
    var onTime by remember { mutableStateOf(prefs.getString("on", "19:00")!!) }
    var offTime by remember { mutableStateOf(prefs.getString("off", "23:30")!!) }
    var spread by remember { mutableIntStateOf(30) }
    var note by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { store.vacationStatus { active = it } }
    fun parse(t: String): Pair<Int, Int>? = Regex("(\\d{1,2})[:.](\\d{2})").matchEntire(t.trim())?.let {
        val h = it.groupValues[1].toInt(); val m = it.groupValues[2].toInt(); if (h in 0..23 && m in 0..59) h to m else null
    }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SectionTitle(tr("Vacation mode"))
        Column(Modifier.fillMaxWidth().glassCard().padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (active.isNotEmpty()) Text("✈ " + tr("Vacation mode is on"), color = Color(0xFF4ADE80), fontWeight = FontWeight.Bold)
            rooms.forEach { r ->
                Row(Modifier.fillMaxWidth().clickable { chosen = if (r.id in chosen) chosen - r.id else chosen + r.id }, verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(r.id in chosen, { chosen = if (it) chosen + r.id else chosen - r.id })
                    Text(r.name)
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(onTime, { onTime = it.take(5) }, Modifier.weight(1f), label = { Text(tr("Turn on around")) }, singleLine = true)
                OutlinedTextField(offTime, { offTime = it.take(5) }, Modifier.weight(1f), label = { Text(tr("Turn off around")) }, singleLine = true)
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(tr("Random spread"), fontSize = 13.sp, color = Muted)
                listOf(15, 30, 60, 90).forEach { m ->
                    FilterChip(spread == m, { spread = m }, label = { Text("±$m") })
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                PillButton(tr("Turn on vacation mode"), Modifier.weight(1f), accent = true, enabled = chosen.isNotEmpty()) {
                    val a = parse(onTime); val b = parse(offTime)
                    if (a == null || b == null) { note = tr("Write the times as hh:mm, e.g. 19:00."); return@PillButton }
                    prefs.edit().putStringSet("rooms", chosen).putString("on", onTime).putString("off", offTime).apply()
                    store.startVacation(rooms.filter { it.id in chosen }, a, b, spread) { ok ->
                        note = if (ok) tr("Vacation mode is on for %lld rooms. Have a good trip!", chosen.size) else tr("Could not save")
                        store.vacationStatus { active = it }
                    }
                }
                if (active.isNotEmpty()) PillButton(tr("Turn off"), Modifier.weight(0.6f)) {
                    store.stopVacation { note = tr("Vacation mode is off. Welcome home!"); store.vacationStatus { active = it } }
                }
            }
            note?.let { Text(it, fontSize = 12.sp, color = Glow.warm) }
        }
        Hint(tr("Makes it look like someone is home: the rooms you choose turn on and off every evening at slightly different times. Everything is stored on the Bridge, so it works even when the phone is off."))
    }
}

// ------------------------------------------------------------ hjemme/borte
@Composable
fun HomeAwaySection(store: HueStore) {
    val st by store.state.collectAsState()
    val ctx = LocalContext.current
    val p = remember { HomeAway.prefs(ctx) }
    var enabled by remember { mutableStateOf(HomeAway.enabled(ctx)) }
    var hasHome by remember { mutableStateOf(HomeAway.hasHome(ctx)) }
    var leaveOff by remember { mutableStateOf(p.getBoolean("off", true)) }
    var dark by remember { mutableStateOf(p.getBoolean("dark", true)) }
    var scene by remember { mutableStateOf(p.getString("scene", "") ?: "") }
    var note by remember { mutableStateOf<String?>(null) }
    var pick by remember { mutableStateOf(false) }
    var background by remember { mutableStateOf(HomeAway.hasBackground(ctx)) }
    val perm = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { res ->
        if (res.values.any { it }) HomeAway.setHomeHere(ctx) { ok -> hasHome = HomeAway.hasHome(ctx); note = if (ok) tr("Home is set to where you are now.") else tr("Could not save") }
    }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SectionTitle(tr("Home & away"))
        Column(Modifier.fillMaxWidth().glassCard().padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(tr("Home & away"), Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
                GlowSwitch(enabled) { on -> if (hasHome) { enabled = on; HomeAway.setEnabled(ctx, on); background = HomeAway.hasBackground(ctx) } }
            }
            PillButton(if (hasHome) tr("Move home to where I am now") else tr("Set home to where I am now"), Modifier.fillMaxWidth()) {
                if (HomeAway.hasLocation(ctx)) HomeAway.setHomeHere(ctx) { ok -> hasHome = HomeAway.hasHome(ctx); note = if (ok) tr("Home is set to where you are now.") else tr("Could not save") }
                else perm.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
            }
            if (enabled) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Turn everything off when the last person leaves"), Modifier.weight(1f), fontSize = 14.sp)
                    GlowSwitch(leaveOff) { leaveOff = it; p.edit().putBoolean("off", it).apply() }
                }
                val sc = st.scenes.firstOrNull { it.id == scene }
                Row(Modifier.fillMaxWidth().clickable { pick = true }, verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("When the first person comes home"), Modifier.weight(1f), fontSize = 14.sp)
                    Text(sc?.let { s -> (st.rooms.firstOrNull { it.id == s.group }?.name?.let { "$it · " } ?: "") + s.name } ?: tr("Do nothing"),
                        color = Glow.accent, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Only when it's dark"), Modifier.weight(1f), fontSize = 14.sp)
                    GlowSwitch(dark) { dark = it; p.edit().putBoolean("dark", it).apply() }
                }
                if (!background) PillButton("⚠ " + tr("Allow location “Always” so it works when the app is closed"), Modifier.fillMaxWidth()) {
                    HomeAway.openSettings(ctx)
                }
            }
            note?.let { Text(it, fontSize = 12.sp, color = Glow.warm) }
        }
        Hint(tr("Uses your phone’s location around your home. Works for the whole family when everyone has Glow Studio: the lights go off when the last one leaves. Away from home it uses “Control from away”. Your location never leaves the phone."))
    }
    if (pick) AlertDialog(onDismissRequest = { pick = false }, title = { Text(tr("When the first person comes home")) },
        text = {
            LazyColumn(Modifier.heightIn(max = 420.dp)) {
                item { Text(tr("Do nothing"), Modifier.fillMaxWidth().clickable { scene = ""; p.edit().putString("scene", "").apply(); pick = false }.padding(12.dp)) }
                st.rooms.forEach { r ->
                    st.scenes.filter { it.group == r.id }.forEach { s ->
                        item { Text("${r.name} · ${s.name}", Modifier.fillMaxWidth().clickable { scene = s.id; p.edit().putString("scene", s.id).apply(); pick = false }.padding(12.dp)) }
                    }
                }
            }
        }, confirmButton = { TextButton({ pick = false }) { Text(tr("Cancel")) } })
}

// ------------------------------------------------------------ i et rom: scene fra et annet rom / fra bilde
@Composable
fun RoomSceneExtras(store: HueStore, r: Room) {
    val st by store.state.collectAsState()
    val ctx = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    var note by remember { mutableStateOf<String?>(null) }
    val prefs = remember { ctx.getSharedPreferences("glow_studio", android.content.Context.MODE_PRIVATE) }
    var spatial by remember { mutableStateOf(prefs.getBoolean("spatial", false)) }
    val photo = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        val bmp = runCatching { ctx.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it) } }.getOrNull()
        if (bmp == null) { note = tr("Could not read the picture."); return@rememberLauncherForActivityResult }
        var drafts = Extras.paletteDrafts(st.lightsIn(r), Extras.imagePalette(bmp))
        if (spatial) drafts = Extras.spatial(drafts, Extras.lampPositions(ctx))
        val name = tr("Photo") + " " + java.text.SimpleDateFormat("d.M HH:mm", java.util.Locale.getDefault()).format(java.util.Date())
        store.saveDrafts(r, name, drafts) { ok -> note = if (ok) tr("Saved «%@».", name) else tr("Could not save") }
    }
    var auto by remember { mutableStateOf(false) }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        PillButton("✨ " + tr("Create scenes automatically"), Modifier.fillMaxWidth(), accent = true) { auto = true }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.weight(1f)) {
                PillButton(tr("From another room"), Modifier.fillMaxWidth()) { menu = true }
                DropdownMenu(menu, { menu = false }) {
                    val here = st.scenes.filter { it.group == r.id }.map { it.name.lowercase() }.toSet()
                    var any = false
                    st.rooms.filter { it.id != r.id }.forEach { other ->
                        val list = st.scenes.filter { it.group == other.id && it.name.lowercase() !in here }
                        if (list.isNotEmpty()) {
                            any = true
                            Text(other.name.uppercase(), fontSize = 11.sp, color = Muted, modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp))
                            list.forEach { s ->
                                DropdownMenuItem(text = { Text(s.name) }, onClick = {
                                    menu = false
                                    store.copyScene(s, r) { ok -> note = if (ok) tr("«%@» was added to %@.", s.name, r.name) else tr("Could not save") }
                                })
                            }
                        }
                    }
                    if (!any) DropdownMenuItem(text = { Text(tr("No other scenes to add")) }, onClick = { menu = false }, enabled = false)
                }
            }
            PillButton(tr("From a photo"), Modifier.weight(1f)) {
                photo.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(tr("Spread colours by position (My home)"), Modifier.weight(1f), fontSize = 12.sp, color = Muted)
            Switch(spatial, { spatial = it; prefs.edit().putBoolean("spatial", it).apply() })
        }
        note?.let { Text(it, fontSize = 12.sp, color = Muted) }
    }
    if (auto) AutoScenesDialog(store, r) { msg -> auto = false; if (msg != null) note = msg }
}

// ------------------------------------------------------------ lampeveiviser
@Composable
fun LampWizardScreen(store: HueStore, onClose: () -> Unit) {
    val st by store.state.collectAsState()
    val lights = st.lights.values.sortedBy { it.name.lowercase() }
    var selected by remember { mutableStateOf(setOf<String>()) }
    var preset by remember { mutableStateOf("safety") }
    var oldId by remember { mutableStateOf<String?>(null) }
    var newId by remember { mutableStateOf<String?>(null) }
    var serial by remember { mutableStateOf("") }
    var note by remember { mutableStateOf<String?>(null) }
    var confirmTouch by remember { mutableStateOf(false) }
    var pickOld by remember { mutableStateOf(false) }
    var pickNew by remember { mutableStateOf(false) }

    androidx.activity.compose.BackHandler { onClose() }
    LazyColumn(Modifier.fillMaxSize().background(Glow.bg).statusBarsPadding(), contentPadding = PaddingValues(16.dp, 12.dp, 16.dp, 100.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClose) { Text("‹ " + tr("Back")) }
            }
            Text(tr("Light settings"), fontSize = 30.sp, fontWeight = FontWeight.Bold)
        }
        item { SectionTitle(tr("Choose lights")) }
        item {
            Column(Modifier.fillMaxWidth().glassCard().padding(8.dp)) {
                lights.forEach { l ->
                    Row(Modifier.fillMaxWidth().clickable { selected = if (l.id in selected) selected - l.id else selected + l.id }, verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(l.id in selected, { selected = if (it) selected + l.id else selected - l.id })
                        Text(l.name)
                    }
                }
                TextButton({ selected = if (selected.size == lights.size) emptySet() else lights.map { it.id }.toSet() }) {
                    Text(if (selected.size == lights.size) tr("Select none") else tr("Select all"))
                }
            }
        }
        item { SectionTitle(tr("After a power cut")) }
        item {
            Column(Modifier.fillMaxWidth().glassCard().padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Hint(tr("What should the lights do when the power comes back (or you flip the wall switch)?"))
                Extras.powerupPresets.forEach { (k, label) ->
                    Row(Modifier.fillMaxWidth().clickable { preset = k }, verticalAlignment = Alignment.CenterVertically) {
                        RadioButton(preset == k, { preset = k }); Text(tr(label))
                    }
                }
                PillButton(tr("Apply"), Modifier.fillMaxWidth(), accent = true, enabled = selected.isNotEmpty()) {
                    store.setPowerup(selected.toList(), preset) { ok -> note = if (ok) tr("Done.") else tr("Could not save") }
                }
            }
        }
        item { SectionTitle(tr("White light")) }
        item {
            Column(Modifier.fillMaxWidth().glassCard().padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Hint(tr("Crisp white daylight for working, or warm and dimmed like an old incandescent bulb."))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    PillButton(tr("Daylight"), Modifier.weight(1f), accent = true, enabled = selected.isNotEmpty()) { store.setWhite(selected.toList(), true); note = tr("Done.") }
                    PillButton(tr("Incandescent"), Modifier.weight(1f), enabled = selected.isNotEmpty()) { store.setWhite(selected.toList(), false); note = tr("Done.") }
                }
            }
        }
        item { SectionTitle(tr("Replace a light")) }
        item {
            Column(Modifier.fillMaxWidth().glassCard().padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Hint(tr("Replaced a light? Choose the old and the new one, and the new one gets the same name, room and setting in every scene. Add the new light in the Hue app first."))
                PillButton(tr("Old light") + ": " + (st.lights[oldId]?.name ?: "–"), Modifier.fillMaxWidth()) { pickOld = true }
                PillButton(tr("New light") + ": " + (st.lights[newId]?.name ?: "–"), Modifier.fillMaxWidth()) { pickNew = true }
                PillButton(tr("Move the settings to the new light"), Modifier.fillMaxWidth(), accent = true,
                    enabled = oldId != null && newId != null && oldId != newId) {
                    store.replaceLight(oldId!!, newId!!) { ok ->
                        note = if (ok) tr("Done! The new light has taken over. You can delete the old one in the Hue app.") else tr("Could not save")
                    }
                }
            }
        }
        item { SectionTitle(tr("Find lights")) }
        item {
            Column(Modifier.fillMaxWidth().glassCard().padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Hint(tr("Bridge can’t find a light? Search for new lights – you can type the serial number (6 characters on the light or box). Touchlink resets a light standing right next to the Bridge, e.g. a used light or one that belonged to another system."))
                OutlinedTextField(serial, { serial = it.take(60) }, Modifier.fillMaxWidth(), label = { Text(tr("Serial number (optional), e.g. A1B2C3")) }, singleLine = true)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    PillButton(tr("Search for new lights"), Modifier.weight(1f), accent = true) {
                        store.searchLights(Extras.serials(serial)) { ok ->
                            note = if (ok) tr("Searching for about 1 minute … Turn the light off and on. New lights appear under “Lights and rooms”.") else tr("The Bridge does not support light search.")
                        }
                    }
                    PillButton("Touchlink", Modifier.weight(0.6f)) { confirmTouch = true }
                }
            }
        }
        note?.let { n -> item { Text(n, color = Glow.warm, fontSize = 13.sp) } }
    }
    if (confirmTouch) AlertDialog(onDismissRequest = { confirmTouch = false }, title = { Text("Touchlink") },
        text = { Text(tr("Hold the light right next to the Bridge (under 30 cm) and switch it on. The light blinks and is reset. Continue?")) },
        confirmButton = { TextButton({ confirmTouch = false; store.touchlink { ok -> note = if (ok) tr("Touchlink sent. When the light has blinked, search for new lights.") else tr("Could not save") } }) { Text(tr("Start Touchlink")) } },
        dismissButton = { TextButton({ confirmTouch = false }) { Text(tr("Cancel")) } })
    if (pickOld || pickNew) AlertDialog(onDismissRequest = { pickOld = false; pickNew = false },
        title = { Text(if (pickOld) tr("Old light") else tr("New light")) },
        text = {
            LazyColumn(Modifier.heightIn(max = 420.dp)) {
                lights.forEach { l -> item { Text(l.name, Modifier.fillMaxWidth().clickable { if (pickOld) oldId = l.id else newId = l.id; pickOld = false; pickNew = false }.padding(12.dp)) } }
            }
        }, confirmButton = { TextButton({ pickOld = false; pickNew = false }) { Text(tr("Cancel")) } })
}

// ------------------------------------------------------------ gradient (i lampevinduet)
@Composable
fun GradientEditor(store: HueStore, l: Light) {
    var cols by remember(l.id) { mutableStateOf(l.gradient.ifEmpty { listOf(l.color, Color(0xFF8B5CF6)) }) }
    var editing by remember { mutableStateOf<Int?>(null) }
    val palette = listOf("FF3B30", "FF9500", "FFCC00", "34C759", "00C7BE", "32ADE6", "007AFF", "5856D6", "AF52DE", "FF2D55", "FFB46B", "FFFFFF")
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SectionTitle(tr("Gradient"))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            cols.forEachIndexed { i, c ->
                Box(Modifier.size(38.dp).clip(CircleShape).background(c).clickable { editing = i })
            }
            if (cols.size < l.gradientPoints) TextButton({ cols = cols + cols.last() }) { Text("+") }
        }
        editing?.let { idx ->
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                palette.forEach { h ->
                    Box(Modifier.size(24.dp).clip(CircleShape).background(ColorMath.hex(h)).clickable {
                        cols = cols.toMutableList().also { it[idx] = ColorMath.hex(h) }; editing = null
                    })
                }
            }
        }
        PillButton(tr("Apply the colours"), Modifier.fillMaxWidth(), accent = true) { store.setGradient(l.id, cols) }
        Hint(tr("Give the gradient light several colours at once – they blend into each other."))
    }
}

// ------------------------------------------------------------ lagre / nytt navn (i lampevinduet)
@Composable
fun LightSheetSave(store: HueStore, ids: List<String>, roomId: String? = null) {
    val st by store.state.collectAsState()
    val first = ids.firstOrNull() ?: return
    // lagre i rommet/sonen du står i – ikke i rommet til den første lampen i stabelen
    val r = roomId?.let { id -> st.rooms.firstOrNull { it.id == id } } ?: st.roomOf(first) ?: return
    var ask by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf("") }
    var note by remember { mutableStateOf<String?>(null) }
    val cur = st.activeSceneId(r)?.let { id -> st.scenes.firstOrNull { it.id == id } }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            if (cur != null) PillButton(tr("Save to «%@»", cur.name), Modifier.weight(1f), accent = true) {
                store.updateScene(cur, r) { ok -> note = if (ok) tr("Saved «%@».", cur.name) else tr("Could not save") }
            }
            PillButton("+ " + tr("New scene"), Modifier.weight(1f)) { name = ""; ask = true }
        }
        Text(note ?: tr("The lights are saved as they are now."), fontSize = 12.sp, color = Muted)
    }
    if (ask) AlertDialog(onDismissRequest = { ask = false }, title = { Text(tr("New scene")) },
        text = { OutlinedTextField(name, { name = it.take(32) }, Modifier.fillMaxWidth(), label = { Text(tr("Name")) }, singleLine = true) },
        confirmButton = { TextButton({
            val n = name.trim(); ask = false
            if (n.isNotEmpty()) store.saveCurrentAsScene(r, n) { ok -> note = if (ok) tr("Saved «%@».", n) else tr("Could not save") }
        }, enabled = name.isNotBlank()) { Text(tr("Save")) } },
        dismissButton = { TextButton({ ask = false }) { Text(tr("Cancel")) } })
}

@Composable
fun RenameLightDialog(store: HueStore, id: String, onDone: () -> Unit) {
    val st by store.state.collectAsState()
    var name by remember { mutableStateOf(st.lights[id]?.name ?: "") }
    AlertDialog(onDismissRequest = onDone, title = { Text(tr("Rename")) },
        text = { OutlinedTextField(name, { name = it.take(32) }, Modifier.fillMaxWidth(), label = { Text(tr("Name")) }, singleLine = true) },
        confirmButton = { TextButton({ store.renameLight(id, name) { }; onDone() }, enabled = name.isNotBlank()) { Text(tr("Save")) } },
        dismissButton = { TextButton(onDone) { Text(tr("Cancel")) } })
}
