package no.hildrehyn.glowstudio.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.WbTwilight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import no.hildrehyn.glowstudio.hue.*
import no.hildrehyn.glowstudio.tr

/** «Automatiseringer» inne i et rom, som i Hue-appen: tidsplaner og Hue-automasjoner som gjelder rommet. */
@Composable
fun RoomAutomations(store: HueStore, r: Room) {
    val scope = rememberCoroutineScope()
    val demo by store.demo.collectAsState()
    var schedules by remember { mutableStateOf(listOf<GlowSchedule>()) }
    var autos by remember { mutableStateOf(listOf<Extras.HueAutomation>()) }
    var open by remember { mutableStateOf<Extras.HueAutomation?>(null) }
    LaunchedEffect(r.id, demo) {
        schedules = runCatching { store.loadSchedules() }.getOrDefault(emptyList())
        store.loadHueAutomations { autos = it }
    }
    fun applies(a: Extras.HueAutomation): Boolean {
        val g = a.refs["room"].orEmpty() + a.refs["zone"].orEmpty()
        return r.id in g || a.group == r.id || a.refs["light"].orEmpty().any { it in r.lightIds }
    }
    val mine = schedules.filter { it.group == r.id }
    val theirs = autos.filter(::applies)
    if (mine.isEmpty() && theirs.isEmpty()) return
    Column(Modifier.fillMaxWidth().padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(tr("Automations"), fontSize = 22.sp, fontWeight = FontWeight.Bold)
        mine.forEach { s ->
            AutoRow(s.kind.let { kindIcon(it) }, if (s.kind == ScheduleKind.TIMER) "${s.minutes} min" else s.timeText, s.name, dayText(s.days), s.enabled, null) { v ->
                schedules = schedules.map { if (it.id == s.id) it.copy(enabled = v) else it }
                scope.launch { runCatching { store.saveSchedule(s.copy(enabled = v)) } }
            }
        }
        theirs.forEach { a ->
            AutoRow(if (a.sun) Icons.Rounded.WbTwilight else Icons.Rounded.AutoAwesome, a.time, a.name,
                listOfNotNull(dayText(a.days), a.kind).joinToString(" · "), a.enabled, { open = a }) { v ->
                autos = autos.map { if (it.id == a.id) it.copy(enabled = v) else it }
                store.setHueAutomation(a.id, v)
            }
        }
    }
    open?.let { a -> HueAutomationDialog(store, a, ::dayText) { open = null } }
}

@Composable
private fun AutoRow(icon: ImageVector, time: String, name: String, sub: String, on: Boolean, onClick: (() -> Unit)?, onToggle: (Boolean) -> Unit) {
    androidx.compose.foundation.layout.Row(Modifier.fillMaxWidth().glassCard(corner = 18.dp)
        .then(if (onClick != null) Modifier.clickable { onClick() } else Modifier).padding(14.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = if (on) Color.White else Color.White.copy(alpha = 0.45f), modifier = Modifier.size(28.dp))
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Text((if (time.isNotEmpty()) "$time • " else "") + name, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(sub, fontSize = 13.sp, color = Color.White.copy(alpha = 0.6f), maxLines = 1)
        }
        Switch(on, onToggle)
    }
}
