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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import no.hildrehyn.glowstudio.hue.LampStacks
import no.hildrehyn.glowstudio.hue.Room
import no.hildrehyn.glowstudio.tr

/** Velg hvilke lamper hovedbryteren i rommet skal endre lysstyrken på (likt iPhone-appen). */
@Composable
fun MainDimmerDialog(store: no.hildrehyn.glowstudio.hue.HueStore, r: Room, lights: List<no.hildrehyn.glowstudio.hue.Light>, onClose: () -> Unit) {
    var chosen by remember { mutableStateOf((LampStacks.dimmerIds(r) ?: r.lightIds).toSet()) }
    val all = chosen.size == r.lightIds.size
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(tr("Main slider")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                Row(Modifier.fillMaxWidth().clickable { chosen = r.lightIds.toSet() }.padding(vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("All lights"), Modifier.weight(1f))
                    if (all) Text("✓", color = MaterialTheme.colorScheme.primary, fontSize = 18.sp)
                }
                lights.forEach { l ->
                    Row(Modifier.fillMaxWidth().clickable {
                        chosen = if (l.id in chosen) { if (chosen.size > 1) chosen - l.id else chosen } else chosen + l.id
                    }.padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(18.dp).background(if (l.on) l.color else Color.Gray.copy(alpha = 0.4f), CircleShape))
                        Spacer(Modifier.width(12.dp))
                        Text(l.name, Modifier.weight(1f))
                        if (l.id in chosen) Text("✓", color = MaterialTheme.colorScheme.primary, fontSize = 18.sp)
                    }
                }
                Spacer(Modifier.height(8.dp))
                Text(tr("Choose which lights change brightness when you drag the room slider. On and off still applies to the whole room."),
                    fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f))
            }
        },
        confirmButton = {
            TextButton(onClick = {
                val ids = if (all) emptyList() else chosen.toList()
                LampStacks.setDimmer(ids, r.id)
                store.saveDimmer(ids, r)          // samme valg på alle enheter
                onClose()
            }) { Text(tr("Done")) }
        }
    )
}
