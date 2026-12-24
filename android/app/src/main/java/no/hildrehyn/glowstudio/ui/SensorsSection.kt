package no.hildrehyn.glowstudio.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.automirrored.rounded.DirectionsWalk
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import no.hildrehyn.glowstudio.hue.*
import no.hildrehyn.glowstudio.tr
import kotlin.math.roundToInt

/** Sensorer og brytere: temperatur, lysnivå, batteri, følsomhet og eget knappeoppsett (lagres på Bridge). */
@Composable
fun SensorsSection(store: HueStore) {
    val st by store.state.collectAsState()
    val demo by store.demo.collectAsState()
    val scope = rememberCoroutineScope()
    var snap by remember { mutableStateOf<SensorSnapshot?>(null) }
    var tick by remember { mutableIntStateOf(0) }
    var message by remember { mutableStateOf<String?>(null) }
    var setup by remember { mutableStateOf<HueSensor?>(null) }
    LaunchedEffect(demo, tick) { snap = runCatching { store.loadSensors() }.getOrNull() }
    // Oppdater rolig mens siden er åpen, så bevegelse og temperatur er ferske
    LaunchedEffect(demo) { while (true) { delay(15000); snap = runCatching { store.loadSensors() }.getOrNull() ?: snap } }

    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        SectionTitle(tr("Sensors and switches"))
        val list = snap?.sensors
        when {
            list == null -> Box(Modifier.fillMaxWidth().padding(12.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp) }
            list.isEmpty() -> Text(tr("No sensors or switches found on the Bridge. Add them in the Hue app and they will show up here."),
                fontSize = 13.sp, color = Color.White.copy(alpha = 0.6f), modifier = Modifier.padding(horizontal = 4.dp))
            else -> list.forEach { s ->
                SensorCard(s, snap!!, onEnable = { on ->
                    scope.launch { message = runCatching { store.setSensorEnabled(s, on); null }.getOrElse { it.message }; tick++ }
                }, onSensitivity = { n ->
                    scope.launch { message = runCatching { store.setSensitivity(s, n); tr("Sensitivity saved to the Bridge.") }.getOrElse { it.message }; tick++ }
                }, onSetup = { setup = s })
            }
        }
        message?.let { Text(it, color = Glow.warm, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 4.dp)) }
        Text(tr("See temperature, light level and battery, set how sensitive the motion sensor should be, and decide what each button on the switch does. Everything is stored on the Bridge."),
            fontSize = 12.sp, color = Color.White.copy(alpha = 0.5f), modifier = Modifier.padding(horizontal = 4.dp))
    }

    val sw = setup
    val sn = snap
    if (sw != null && sn != null) ButtonSetupDialog(store, st, sw, sn, onDismiss = { setup = null }) { choices, pause, restore ->
        scope.launch {
            message = runCatching {
                if (restore) { store.restoreSwitch(sw, sn); tr("The switch follows the Hue app again.") }
                else { store.saveButtons(sw, sn, choices, pause); tr("Button setup saved to the Bridge.") }
            }.getOrElse { it.message }
            setup = null; tick++
        }
    }
}

@Composable
private fun Chip(text: String, color: Color = Color.White) = Text(text, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = color,
    modifier = Modifier.clip(RoundedCornerShape(9.dp)).background(Color(0x14FFFFFF)).padding(horizontal = 9.dp, vertical = 3.dp))

@Composable
private fun SensorCard(s: HueSensor, snap: SensorSnapshot, onEnable: (Boolean) -> Unit, onSensitivity: (Int) -> Unit, onSetup: () -> Unit) {
    val (icon, tint) = when (s.kind) {
        SensorKind.MOTION -> Icons.AutoMirrored.Rounded.DirectionsWalk to Color(0xFF5EC8FF)
        SensorKind.CONTACT -> Icons.Rounded.DoorFront to Color(0xFFFFC15E)
        SensorKind.SWITCH -> Icons.Rounded.SettingsRemote to Color(0xFFB28CFF)
    }
    Column(Modifier.fillMaxWidth().glassCard().then(if (s.kind == SensorKind.SWITCH) Modifier.clickable { onSetup() } else Modifier).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            LightGlyph(icon, s.kind == SensorKind.SWITCH || s.enabled, tint, size = 40.dp)
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(s.name, fontWeight = FontWeight.SemiBold)
                Text(s.product, fontSize = 12.sp, color = Color.White.copy(alpha = 0.55f))
            }
            if (s.kind != SensorKind.SWITCH) Switch(s.enabled, onEnable)
            else Icon(Icons.Rounded.ChevronRight, null, tint = Color.White.copy(alpha = 0.5f))
        }
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            when (s.kind) {
                SensorKind.MOTION -> {
                    if (s.motion) Chip(tr("Motion now"), Color(0xFF4ADE80))
                    else Sensors.ago(s.changed)?.let { Chip(tr("Motion %@", it)) }
                    s.temp?.let { Chip("%.1f °C".format(it)) }
                    s.lux?.let { Chip("${Sensors.lightWord(it)} · ${it.roundToInt()} lux") }
                }
                SensorKind.CONTACT -> Chip((if (s.open) tr("Opened") else tr("Closed")) + (Sensors.ago(s.changed)?.let { " · $it" } ?: ""),
                    if (s.open) Color(0xFFFFC15E) else Color.White)
                SensorKind.SWITCH -> s.buttons.filter { it.updated != null }.maxByOrNull { it.updated!! }?.let { b ->
                    Chip(tr("Last pressed: %@ %@", Sensors.buttonLabel(s.model, b.control), Sensors.ago(b.updated) ?: ""))
                }
            }
            s.battery?.let { Chip(tr("Battery %lld %", it) + if (s.batteryLow) tr(" – replace soon") else "", if (s.batteryLow) Color(0xFFFF8A80) else Color.White) }
        }
        if (s.kind == SensorKind.MOTION && s.sensMax != null && s.sensMax > 0) {
            var v by remember(s.sensitivity) { mutableFloatStateOf((s.sensitivity ?: 0).toFloat()) }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(tr("Sensitivity"), fontSize = 13.sp, color = Color.White.copy(alpha = 0.7f))
                Spacer(Modifier.width(10.dp))
                Slider(v, { v = it.roundToInt().toFloat() }, Modifier.weight(1f), valueRange = 0f..s.sensMax.toFloat(), steps = maxOf(0, s.sensMax - 1),
                    onValueChangeFinished = { if (v.toInt() != s.sensitivity) onSensitivity(v.toInt()) })
                Spacer(Modifier.width(10.dp))
                Text(Sensors.sensitivityWord(v.toInt(), s.sensMax), fontSize = 13.sp, modifier = Modifier.widthIn(min = 64.dp))
            }
            Text(tr("Low sensitivity suits a hallway with pets, high suits rooms where you sit still."), fontSize = 11.sp, color = Color.White.copy(alpha = 0.5f))
        }
        if (s.kind == SensorKind.SWITCH) {
            val num = s.v1Num
            val custom = s.buttons.count { num != null && snap.rules.containsKey(num to it.control) }
            Text(if (custom > 0) tr("%lld buttons set up in Glow Studio · tap to change", custom) else tr("Tap to choose what each button does"),
                fontSize = 12.sp, color = Glow.accent)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ButtonSetupDialog(store: HueStore, st: HueState, s: HueSensor, snap: SensorSnapshot, onDismiss: () -> Unit,
                              onSave: (Map<Int, Triple<String, String?, String?>>, Boolean, Boolean) -> Unit) {
    val num = s.v1Num
    val rooms = st.rooms.filter { it.idV1 != null }
    val choices = remember { mutableStateMapOf<Int, Triple<String, String?, String?>>().apply {
        s.buttons.forEach { b -> val cur = num?.let { snap.rules[it to b.control] }
            put(b.control, Triple(cur?.action ?: "hue", cur?.group ?: rooms.firstOrNull()?.idV1?.substringAfterLast('/'), cur?.scene)) }
    } }
    val hue = Sensors.hueBehaviors(snap.behaviors, s.device)
    val hueOn = hue.any { it.second }
    var pause by remember { mutableStateOf(true) }
    AlertDialog(onDismissRequest = onDismiss, title = { Text(s.name) },
        text = {
            Column(Modifier.verticalScrollSafe(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                s.buttons.forEach { b ->
                    val ch = choices[b.control] ?: Triple("hue", null, null)
                    Text(Sensors.buttonLabel(s.model, b.control), fontWeight = FontWeight.SemiBold)
                    Picker(tr(Sensors.actionText[ch.first] ?: ch.first), Sensors.actionText.map { it.key to tr(it.value) }) {
                        choices[b.control] = ch.copy(first = it, third = if (it == "scene") ch.third else null) }
                    if (ch.first !in listOf("hue", "alloff")) {
                        val room = rooms.firstOrNull { it.idV1?.substringAfterLast('/') == ch.second }
                        Picker(room?.name ?: tr("Pick a room"), rooms.map { it.idV1!!.substringAfterLast('/') to it.name }) {
                            choices[b.control] = ch.copy(second = it, third = null) }
                        if (ch.first == "scene") {
                            val scenes = st.scenes.filter { it.group == room?.id && it.idV1 != null }
                            Picker(scenes.firstOrNull { it.idV1!!.substringAfterLast('/') == ch.third }?.name ?: tr("Pick a scene"),
                                scenes.map { it.idV1!!.substringAfterLast('/') to it.name }) { choices[b.control] = ch.copy(third = it) }
                        }
                    }
                }
                if (hueOn) Row(verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(pause, { pause = it })
                    Text(tr("Pause the Hue app setup for this switch, so the buttons don't do two things at once."), fontSize = 12.sp)
                } else if (hue.isNotEmpty()) Text(tr("The Hue app setup for this switch is paused."), fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f))
                else Text(tr("Buttons you don't change keep doing what they do today."), fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f))
                if (num == null) Text(tr("The Bridge doesn't support button setup for this switch."), fontSize = 12.sp, color = Color(0xFFFF8A80))
            }
        },
        confirmButton = {
            val ok = num != null && choices.values.all { (a, g, sc) -> a == "hue" || a == "alloff" || (g != null && (a != "scene" || sc != null)) }
            TextButton({ onSave(choices.toMap(), hueOn && pause, false) }, enabled = ok) { Text(tr("Save")) }
        },
        dismissButton = {
            Row {
                if (hue.isNotEmpty() && !hueOn) TextButton({ onSave(emptyMap(), false, true) }) { Text(tr("Give back to the Hue app")) }
                TextButton(onDismiss) { Text(tr("Cancel")) }
            }
        })
}

@Composable
private fun Modifier.verticalScrollSafe() = this.then(Modifier.heightIn(max = 520.dp).verticalScroll(rememberScrollState()))

@Composable
private fun Picker(label: String, options: List<Pair<String, String>>, onPick: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        OutlinedButton({ open = true }, Modifier.fillMaxWidth()) {
            Text(label, Modifier.weight(1f), maxLines = 1)
            Icon(Icons.Rounded.ExpandMore, null)
        }
        DropdownMenu(open, { open = false }) {
            options.forEach { (k, v) -> DropdownMenuItem({ Text(v) }, { open = false; onPick(k) }) }
        }
    }
}
