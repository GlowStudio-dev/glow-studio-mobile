package no.hildrehyn.glowstudio.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import no.hildrehyn.glowstudio.hue.HueStore
import no.hildrehyn.glowstudio.hue.SunPlan
import no.hildrehyn.glowstudio.hue.SunPoint
import no.hildrehyn.glowstudio.hue.loadSunPlan
import no.hildrehyn.glowstudio.hue.saveSunPlan
import no.hildrehyn.glowstudio.tr

/** Sol opp og ned (som Utelys i Hue-appen) – lagres på Bridge. Likt iPhone- og Windows-appen. */
@Composable
fun SunAutomationDialog(store: HueStore, editId: String?, onDone: () -> Unit) {
    val st by store.state.collectAsState()
    val groups = st.rooms.filter { !it.isZone } + st.rooms.filter { it.isZone }
    var plan by remember { mutableStateOf(SunPlan(tr("Outdoor lights"), groups.firstOrNull()?.id ?: "")) }
    var hasEnd by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(editId != null) }
    var note by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(editId) {
        if (editId != null) store.loadSunPlan(editId) { p -> busy = false; if (p != null) { plan = p; hasEnd = p.end != null } else note = tr("Could not save") }
    }
    val scenes = st.scenes.filter { it.group == plan.groupId }.sortedBy { it.name }
    LaunchedEffect(plan.groupId, scenes.size) { if (scenes.none { it.id == plan.sceneId }) plan = plan.copy(sceneId = scenes.firstOrNull()?.id ?: "") }

    AlertDialog(onDismissRequest = onDone, title = { Text(if (editId == null) tr("Sunrise and sunset") else plan.name) },
        text = {
            Column(Modifier.heightIn(max = 520.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(plan.name, { plan = plan.copy(name = it) }, label = { Text(tr("Name")) }, singleLine = true, modifier = Modifier.fillMaxWidth())
                Choice(tr("Room or zone"), groups.map { it.id to it.name }, plan.groupId) { plan = plan.copy(groupId = it) }
                Choice(tr("Scene"), scenes.map { it.id to it.name }.ifEmpty { listOf("" to tr("No scenes")) }, plan.sceneId) { plan = plan.copy(sceneId = it) }
                Text(tr("Turn on"), fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
                PointEditor(plan.start) { plan = plan.copy(start = it) }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Turn off again"), Modifier.weight(1f), fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
                    Switch(hasEnd, { hasEnd = it })
                }
                if (hasEnd) PointEditor(plan.end ?: SunPoint("sunrise")) { plan = plan.copy(end = it) }
                Text(tr("Days"), fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    val names = java.text.DateFormatSymbols().shortWeekdays
                    (0..6).forEach { i ->
                        val on = i in plan.days
                        Box(Modifier.weight(1f).aspectRatio(1f).clip(CircleShape)
                            .background(if (on) MaterialTheme.colorScheme.primary.copy(alpha = 0.85f) else Color.White.copy(alpha = 0.08f))
                            .clickable { plan = plan.copy(days = if (on) (if (plan.days.size > 1) plan.days - i else plan.days) else plan.days + i) },
                            contentAlignment = Alignment.Center) { Text(names[(i + 1) % 7 + 1].take(2), fontSize = 12.sp) }
                    }
                }
                Text(tr("Saved on the Bridge and works even when your phone is off. It also shows up and can be edited in the Hue app."), fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f))
                note?.let { Text("⚠ $it", fontSize = 13.sp, color = Color(0xFFFFA94D)) }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy && plan.sceneId.isNotEmpty() && plan.groupId.isNotEmpty(), onClick = {
                busy = true
                val p = plan.copy(name = plan.name.trim().ifEmpty { tr("Outdoor lights") }, end = if (hasEnd) plan.end ?: SunPoint("sunrise") else null)
                store.saveSunPlan(p, editId) { err -> busy = false; if (err == null) onDone() else note = err }
            }) { Text(tr("Save")) }
        },
        dismissButton = { TextButton(onDone) { Text(tr("Cancel")) } })
}

@Composable
private fun Choice(label: String, items: List<Pair<String, String>>, selected: String, onPick: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Row(Modifier.fillMaxWidth().clickable { open = true }.padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(label, Modifier.weight(1f), color = Color.White.copy(alpha = 0.7f))
            Text((items.firstOrNull { it.first == selected }?.second ?: "–") + "  ▾", color = MaterialTheme.colorScheme.primary)
        }
        DropdownMenu(open, { open = false }) {
            items.forEach { (id, name) -> DropdownMenuItem({ Text(name) }, { onPick(id); open = false }) }
        }
    }
}

/** Solnedgang / soloppgang / klokkeslett – ingen minutter før/etter (som i de andre appene). */
@Composable
private fun PointEditor(p: SunPoint, onChange: (SunPoint) -> Unit) {
    Choice(tr("When"), listOf("sunset" to tr("Sunset"), "sunrise" to tr("Sunrise"), "time" to tr("Time")), p.kind) {
        onChange(p.copy(kind = it, offset = if (it == p.kind) p.offset else 0))
    }
    if (p.kind == "time") {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Choice(tr("Hour"), (0..23).map { "$it" to "%02d".format(it) }, "${p.hour}") { onChange(p.copy(hour = it.toInt())) }
        }
        Choice(tr("Minute"), (0..55 step 5).map { "$it" to "%02d".format(it) }, "${p.minute}") { onChange(p.copy(minute = it.toInt())) }
    }
}
