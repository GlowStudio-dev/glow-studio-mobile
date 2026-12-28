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

internal fun kindIcon(k: ScheduleKind): ImageVector = when (k) {
    ScheduleKind.SCENE -> Icons.Rounded.Image
    ScheduleKind.WAKE -> Icons.Rounded.WbTwilight
    ScheduleKind.SLEEP -> Icons.Rounded.Bedtime
    ScheduleKind.ON -> Icons.Rounded.Lightbulb
    ScheduleKind.OFF -> Icons.Rounded.PowerSettingsNew
    ScheduleKind.TIMER -> Icons.Rounded.Timer
}

/** Mandag først, korte navn på telefonens språk. */
private fun shortDays(): List<String> {
    val w = DateFormatSymbols.getInstance().shortWeekdays     // 1 = søndag
    return (0..6).map { w[(it + 1) % 7 + 1].trimEnd('.').replaceFirstChar { c -> c.uppercase() } }
}

internal fun dayText(d: Set<Int>): String = when {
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
    var showTimer by remember { mutableStateOf(false) }
    var sunNew by remember { mutableStateOf(false) }
    if (sunNew) SunAutomationDialog(store, null) { sunNew = false }
    var timerRoom by remember { mutableStateOf<String?>(null) }
    var timerMinutes by remember { mutableIntStateOf(30) }
    suspend fun reload() { loading = true; schedules = store.loadSchedules(); loading = false }
    LaunchedEffect(st.rooms.size, demo) { reload() }

    GlowBackground(st.lights.values.filter { it.on }.map { it.color }) {
        LazyColumn(Modifier.fillMaxSize().statusBarsPadding(), contentPadding = PaddingValues(16.dp, 12.dp, 16.dp, 100.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            item { Text(tr("Automation"), fontSize = 34.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 8.dp)) }
            // Ferdige oppsett som i Hue
            item { SectionTitle(tr("Add")) }
            item {
                val first = st.rooms.firstOrNull()?.id
                LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    item { Template(tr("Wake up"), tr("Slowly brighter in the morning"), Icons.Rounded.WbTwilight, Color(0xFFFFA040)) {
                        editing = GlowSchedule(name = tr("Wake-up"), kind = ScheduleKind.WAKE, hour = 7, minute = 0, days = (0..4).toSet(), minutes = 20, group = first) } }
                    item { Template(tr("Go to sleep"), tr("Dims down and turns off"), Icons.Rounded.Bedtime, Color(0xFF6C63FF)) {
                        editing = GlowSchedule(name = tr("Go to sleep"), kind = ScheduleKind.SLEEP, hour = 23, minute = 0, minutes = 20, group = first) } }
                    item { Template(tr("Sunrise and sunset"), tr("Like outdoor lights"), Icons.Rounded.WbTwilight, Color(0xFFFF8A3D)) { sunNew = true } }
                    item { Template(tr("Timer"), tr("Off in a while"), Icons.Rounded.Timer, Color(0xFFFF4FA3)) { timerRoom = first; showTimer = true } }
                    item { Template(tr("Scene at a time"), tr("For example cosy in the evening"), Icons.Rounded.AutoAwesome, Glow.accent) {
                        editing = GlowSchedule(name = tr("Evening glow"), kind = ScheduleKind.SCENE, hour = 19, minute = 0, minutes = 10, group = first) } }
                    item { Template(tr("Lights on"), tr("At a fixed time"), Icons.Rounded.Lightbulb, Color(0xFFFFD54F)) {
                        editing = GlowSchedule(name = tr("Lights on"), kind = ScheduleKind.ON, hour = 16, minute = 0, minutes = 0, group = first) } }
                    item { Template(tr("Lights off"), tr("At a fixed time"), Icons.Rounded.PowerSettingsNew, Color(0xFF9E9E9E)) {
                        editing = GlowSchedule(name = tr("Lights off"), kind = ScheduleKind.OFF, hour = 1, minute = 0, minutes = 0, group = first) } }
                }
            }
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
                    val room = (st.rooms.firstOrNull { it.id == s.group }?.name ?: "–") + if (s.groups > 1) " +${s.groups - 1}" else ""
                    val details = listOfNotNull(if (s.kind == ScheduleKind.TIMER) tr("Timer") else if (s.once) tr("Once") else dayText(s.days),
                        room, if (s.api == "v2") tr("in the Hue app") else null).joinToString(" · ")
                    LightGlyph(kindIcon(s.kind), s.enabled, Glow.accent, size = 40.dp)
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Row(verticalAlignment = Alignment.Bottom) {
                            Text(if (s.kind == ScheduleKind.TIMER) tr("%lld min", s.minutes) else s.timeText, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                            Spacer(Modifier.width(8.dp))
                            Text(s.name, color = Color.White.copy(alpha = 0.65f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        Text(details, fontSize = 12.sp, color = Color.White.copy(alpha = 0.55f))
                        if (s.lastError.isNotEmpty()) Text(tr("Bridge says: %@", s.lastError), fontSize = 11.sp, color = Color(0xFFFF8A80))
                    }
                    Icon(if (s.enabled) Icons.Rounded.CheckCircle else Icons.Rounded.PauseCircle, null,
                        tint = if (s.enabled) Glow.accent else Color.White.copy(alpha = 0.4f))
                }
            }
            item { HueAutomationRows(store) { dayText(it) } }       // automasjoner laget i Hue-appen (f.eks. utelys), i samme liste
            item {
                Row(Modifier.fillMaxWidth().glassCard().clickable { editing = GlowSchedule(group = st.rooms.firstOrNull()?.id) }.padding(14.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    LightGlyph(Icons.Rounded.Add, true, Glow.accent, size = 40.dp)
                    Spacer(Modifier.width(12.dp)); Text(tr("New schedule"), fontWeight = FontWeight.SemiBold)
                }
            }
            item { Text(tr("Wake-ups, bedtimes and timers are regular Hue automations, so they also show in the Hue app – and the ones you made there show here. Scenes and lights on/off at a fixed time are stored on the Bridge and show only in Glow Studio."), fontSize = 12.sp,
                color = Color.White.copy(alpha = 0.5f), modifier = Modifier.padding(horizontal = 4.dp)) }

            item { SensorsSection(store) }
            item { HomeAwaySection(store) }
            item { VacationSection(store) }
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

    if (showTimer) AlertDialog(onDismissRequest = { showTimer = false }, title = { Text(tr("Timer")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(st.rooms) { r -> FilterChip(timerRoom == r.id, { timerRoom = r.id }, { Text(r.name) }) }
                }
                Text(tr("%lld min", timerMinutes), fontSize = 28.sp, fontWeight = FontWeight.Bold)
                Slider(timerMinutes.toFloat(), { timerMinutes = ((it / 5).toInt() * 5).coerceAtLeast(5) }, valueRange = 5f..240f)
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) { listOf(15, 30, 60, 90).forEach { m -> AssistChip({ timerMinutes = m }, { Text("$m") }) } }
                Text(tr("The timer runs on the Hue Bridge, so it works even if the phone is off."), fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f))
            }
        },
        confirmButton = { TextButton({
            val r = st.rooms.firstOrNull { it.id == timerRoom }
            if (r != null) scope.launch {
                message = try { store.startTimer(r, timerMinutes); tr("%@ turns off in %lld min.", r.name, timerMinutes) } catch (e: Exception) { e.message }
                reload()
            }
            showTimer = false
        }) { Text(tr("Start timer")) } },
        dismissButton = { TextButton({ showTimer = false }) { Text(tr("Cancel")) } })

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
    if (initial.kind == ScheduleKind.TIMER) {
        // Tidtakere fra Hue-appen eller Glow Studio: kan bare slettes her.
        ModalBottomSheet(onDismissRequest = onDismiss, containerColor = Color(0xFF14151C)) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(initial.name.ifEmpty { tr("Timer") }, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                Text(tr("%lld min", initial.minutes), color = Color.White.copy(alpha = 0.6f))
                if (onDelete != null) OutlinedButton(onDelete, Modifier.fillMaxWidth()) { Text(tr("Delete"), color = Color(0xFFFF8A80)) }
            }
        }
        return
    }
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = Color(0xFF14151C)) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(if (s.id.isEmpty()) tr("New schedule") else s.name.ifEmpty { tr("Schedule") }, fontSize = 22.sp, fontWeight = FontWeight.Bold)
            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(ScheduleKind.editable) { k ->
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
                // rommets egne scener, og scener fra soner rommet er med i
                val room = st.rooms.firstOrNull { it.id == s.group }
                val mine = room?.lightIds?.toSet() ?: emptySet()
                val parents = st.rooms.filter { it.id != s.group && mine.isNotEmpty() && it.lightIds.toSet().containsAll(mine) }.map { it.id }.toSet()
                val sc = st.scenes.filter { it.group == s.group } + st.scenes.filter { it.group in parents }
                LaunchedEffect(s.group, s.kind) { if (s.scene == null || sc.none { it.id == s.scene }) sc.firstOrNull()?.let { s = s.copy(scene = it.id) } }
                if (sc.isEmpty()) Text(tr("This room has no scenes yet. Make one under Scenes first."), color = Color.White.copy(alpha = 0.6f), fontSize = 13.sp)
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

@Composable
private fun Template(title: String, sub: String, icon: ImageVector, color: Color, onClick: () -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    Column(Modifier.width(150.dp).glassCard(tint = color.copy(alpha = 0.14f), corner = 20.dp).clickable { Haptics.tap(view); onClick() }.padding(14.dp)) {
        LightGlyph(icon, true, color, size = 40.dp)
        Spacer(Modifier.height(10.dp))
        Text(title, fontWeight = FontWeight.SemiBold, maxLines = 1)
        Text(sub, fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f), maxLines = 2, modifier = Modifier.height(34.dp))
    }
}
