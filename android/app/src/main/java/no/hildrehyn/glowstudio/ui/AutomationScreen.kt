package no.hildrehyn.glowstudio.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import no.hildrehyn.glowstudio.hue.*
import no.hildrehyn.glowstudio.tr
import java.text.DateFormatSymbols

private fun kindIcon(k: ScheduleKind): ImageVector = when (k) {
    ScheduleKind.SCENE -> Icons.Rounded.Image
    ScheduleKind.WAKE -> Icons.Rounded.WbTwilight
    ScheduleKind.SLEEP -> Icons.Rounded.Bedtime
    ScheduleKind.ON -> Icons.Rounded.Lightbulb
    ScheduleKind.OFF -> Icons.Rounded.PowerSettingsNew
}

/** Mandag først, korte navn på telefonens språk. */
private fun shortDays(): List<String> {
    val w = DateFormatSymbols.getInstance().shortWeekdays     // 1 = søndag
    return (0..6).map { w[(it + 1) % 7 + 1].trimEnd('.').replaceFirstChar { c -> c.uppercase() } }
}

private fun dayText(d: Set<Int>): String = when {
    d.size == 7 -> tr("Every day")
    d == (0..4).toSet() -> tr("Weekdays")
    d == setOf(5, 6) -> tr("Weekends")
    else -> d.sorted().joinToString(", ") { shortDays()[it] }
}

@Composable
fun AutomationScreen(store: HueStore) {
    val st by store.state.collectAsState()
    val demo by store.demo.collectAsState()
    val scope = rememberCoroutineScope()
    var schedules by remember { mutableStateOf<List<GlowSchedule>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var editing by remember { mutableStateOf<GlowSchedule?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var busyRoom by remember { mutableStateOf<String?>(null) }
    var daylightTick by remember { mutableIntStateOf(0) }
    suspend fun reload() { loading = true; schedules = store.loadSchedules(); loading = false }
    LaunchedEffect(st.rooms.size, demo) { reload() }

    GlowBackground(st.lights.values.filter { it.on }.map { it.color }) {
        LazyColumn(Modifier.fillMaxSize().statusBarsPadding(), contentPadding = PaddingValues(16.dp, 12.dp, 16.dp, 100.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            item { Text(tr("Automation"), fontSize = 34.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 8.dp)) }
            item { SectionTitle(tr("Schedules")) }
            if (schedules.isEmpty() && !loading) item {
                Column(Modifier.fillMaxWidth().glassCard().padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(Icons.Rounded.Alarm, null, tint = Glow.accent, modifier = Modifier.size(36.dp))
                    Text(tr("No schedules yet."), fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 6.dp))
                    Text(tr("Wake up to light, or let the lights go off by themselves at night."), fontSize = 13.sp,
                        color = Color.White.copy(alpha = 0.6f), textAlign = TextAlign.Center)
                }
            }
            items(schedules, key = { it.id }) { s ->
                Row(Modifier.fillMaxWidth().glassCard().clickable { editing = s }.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    LightGlyph(kindIcon(s.kind), s.enabled, Glow.accent, size = 40.dp)
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Row(verticalAlignment = Alignment.Bottom) {
                            Text(s.timeText, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                            Spacer(Modifier.width(8.dp))
                            Text(s.name, color = Color.White.copy(alpha = 0.65f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        Text(dayText(s.days) + " · " + (st.rooms.firstOrNull { it.id == s.group }?.name ?: "–"), fontSize = 12.sp,
                            color = Color.White.copy(alpha = 0.55f))
                    }
                    Icon(if (s.enabled) Icons.Rounded.CheckCircle else Icons.Rounded.PauseCircle, null,
                        tint = if (s.enabled) Glow.accent else Color.White.copy(alpha = 0.4f))
                }
            }
            item {
                Row(Modifier.fillMaxWidth().glassCard().clickable { editing = GlowSchedule(group = st.rooms.firstOrNull()?.id) }.padding(14.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    LightGlyph(Icons.Rounded.Add, true, Glow.accent, size = 40.dp)
                    Spacer(Modifier.width(12.dp)); Text(tr("New schedule"), fontWeight = FontWeight.SemiBold)
                }
            }
            item { Text(tr("Stored on the Hue Bridge and works even with the PC off. They also show in the Hue app."), fontSize = 12.sp,
                color = Color.White.copy(alpha = 0.5f), modifier = Modifier.padding(horizontal = 4.dp)) }

            item { SectionTitle(tr("Daylight rhythm")) }
            items(st.rooms.filter { !it.isZone }, key = { "d" + it.id }) { r ->
                val has = remember(daylightTick, r.id) { store.hasDaylight(r) }
                Row(Modifier.fillMaxWidth().glassCard().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    LightGlyph(Symbols.room(r.archetype), has, Color(0xFFFFA040), size = 36.dp)
                    Spacer(Modifier.width(12.dp)); Text(r.name, Modifier.weight(1f))
                    if (busyRoom == r.id) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
                    else if (has) OutlinedButton({
                        scope.launch { busyRoom = r.id; store.removeDaylight(r); message = null; busyRoom = null; daylightTick++ }
                    }) { Text(tr("Remove from Bridge"), fontSize = 12.sp) }
                    else Button({
                        scope.launch {
                            busyRoom = r.id
                            message = try { store.saveDaylight(r); tr("The rhythm is saved to the Bridge. You’ll find it in the Hue app.") } catch (e: Exception) { e.message }
                            busyRoom = null; daylightTick++
                        }
                    }) { Text(tr("Save to Bridge"), fontSize = 12.sp) }
                }
            }
            item { Text(tr("Warm in the evening, crisp by day. The Bridge runs the rhythm itself and it shows up as a smart scene in the Hue app."),
                fontSize = 12.sp, color = Color.White.copy(alpha = 0.5f), modifier = Modifier.padding(horizontal = 4.dp)) }
            message?.let { m -> item { Text(m, color = Glow.warm, fontSize = 13.sp) } }
        }
    }

    editing?.let { s ->
        ScheduleEditor(store, s, onDismiss = { editing = null }, onDelete = if (s.id.isEmpty()) null else ({
            scope.launch { store.deleteSchedule(s); editing = null; reload() }
        })) { saved ->
            scope.launch {
                message = try { store.saveSchedule(saved); null } catch (e: Exception) { e.message }
                editing = null; reload()
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ScheduleEditor(store: HueStore, initial: GlowSchedule, onDismiss: () -> Unit, onDelete: (() -> Unit)?, onSave: (GlowSchedule) -> Unit) {
    val st by store.state.collectAsState()
    var s by remember { mutableStateOf(initial) }
    var pickTime by remember { mutableStateOf(false) }
    val days = shortDays()
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = Color(0xFF14151C)) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(if (s.id.isEmpty()) tr("New schedule") else s.name.ifEmpty { tr("Schedule") }, fontSize = 22.sp, fontWeight = FontWeight.Bold)
            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(ScheduleKind.values().toList()) { k ->
                    FilterChip(selected = s.kind == k, onClick = { s = s.copy(kind = k) }, label = { Text(tr(k.en)) },
                        leadingIcon = { Icon(kindIcon(k), null, Modifier.size(18.dp)) })
                }
            }
            OutlinedTextField(s.name, { s = s.copy(name = it.take(32)) }, Modifier.fillMaxWidth(), label = { Text(tr("Name")) }, singleLine = true)
            Row(Modifier.fillMaxWidth().glassCard().clickable { pickTime = true }.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(tr("Time"), Modifier.weight(1f)); Text(s.timeText, fontSize = 26.sp, fontWeight = FontWeight.Bold)
            }
            Text(tr("Days"), fontWeight = FontWeight.Medium)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                (0..6).forEach { d ->
                    val on = d in s.days
                    Box(Modifier.size(40.dp).clip(CircleShape).background(if (on) Glow.accent else Color(0x1FFFFFFF))
                        .clickable { s = s.copy(days = if (on) s.days - d else s.days + d) }, contentAlignment = Alignment.Center) {
                        Text(days[d].take(2), fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
            Text(tr("Room"), fontWeight = FontWeight.Medium)
            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(st.rooms) { r -> FilterChip(selected = s.group == r.id, onClick = { s = s.copy(group = r.id, scene = null) }, label = { Text(r.name) }) }
            }
            if (s.kind == ScheduleKind.SCENE) {
                Text(tr("Scene"), fontWeight = FontWeight.Medium)
                val sc = st.scenes.filter { it.group == s.group }
                if (sc.isEmpty()) Text("–", color = Color.White.copy(alpha = 0.5f))
                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(sc) { x -> FilterChip(selected = s.scene == x.id, onClick = { s = s.copy(scene = x.id) }, label = { Text(x.name) }) }
                }
            }
            if (s.kind != ScheduleKind.ON && s.kind != ScheduleKind.OFF) {
                Text(tr("Transition: %lld min", s.minutes), fontWeight = FontWeight.Medium)
                Slider(s.minutes.toFloat(), { s = s.copy(minutes = (it / 5).toInt() * 5) }, valueRange = 0f..60f, steps = 11)
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(tr("On"), Modifier.weight(1f)); Switch(s.enabled, { s = s.copy(enabled = it) })
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (onDelete != null) OutlinedButton(onDelete, Modifier.weight(1f)) { Text(tr("Delete"), color = Color(0xFFFF8A80)) }
                Button({ onSave(s) }, Modifier.weight(1f), enabled = s.days.isNotEmpty() && s.group != null &&
                        (s.kind != ScheduleKind.SCENE || s.scene != null)) { Text(tr("Save")) }
            }
        }
    }
    if (pickTime) {
        val tp = rememberTimePickerState(s.hour, s.minute, is24Hour = true)
        AlertDialog(onDismissRequest = { pickTime = false },
            confirmButton = { TextButton({ s = s.copy(hour = tp.hour, minute = tp.minute); pickTime = false }) { Text("OK") } },
            dismissButton = { TextButton({ pickTime = false }) { Text(tr("Cancel")) } },
            text = { TimePicker(tp) })
    }
}
