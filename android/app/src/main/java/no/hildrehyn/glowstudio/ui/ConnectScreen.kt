package no.hildrehyn.glowstudio.ui

import android.os.Build
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import no.hildrehyn.glowstudio.hue.*
import no.hildrehyn.glowstudio.tr

/** Første gang: finn Bridgen, trykk på knappen, ferdig. */
@Composable
fun ConnectScreen(store: HueStore) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var found by remember { mutableStateOf<List<FoundBridge>>(emptyList()) }
    var scanning by remember { mutableStateOf(true) }
    var pairing by remember { mutableStateOf<String?>(null) }
    var manual by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    val saved by store.savedBridges.collectAsState()
    val adding by store.adding.collectAsState()
    androidx.activity.compose.BackHandler(enabled = adding) { store.cancelAdding() }

    suspend fun scan() { scanning = true; found = Discovery(ctx).scan(); scanning = false }
    LaunchedEffect(Unit) { scan() }

    // Prøver å koble til hvert 2. sekund i 30 s mens brukeren går bort og trykker på knappen.
    LaunchedEffect(pairing) {
        val ip = pairing ?: return@LaunchedEffect
        error = null
        repeat(15) {
            if (!isActive) return@LaunchedEffect
            try {
                val info = HueClient.pair(ip, Build.MODEL ?: "android")
                store.connect(info); pairing = null; return@LaunchedEffect
            } catch (e: HueException) {
                if (e.message != "button") { error = e.message; pairing = null; return@LaunchedEffect }
            } catch (e: Exception) { error = tr("Could not reach the Bridge."); pairing = null; return@LaunchedEffect }
            delay(2000)
        }
        error = tr("Timed out. Press the button and try again."); pairing = null
    }

    GlowBackground(listOf(Glow.accent, Color(0xFF3366E6))) {
        Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().verticalScroll(rememberScrollState()).padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Spacer(Modifier.height(40.dp))
            LightGlyph(Icons.Rounded.Lightbulb, true, Glow.warm, size = 84.dp)
            Spacer(Modifier.height(20.dp))
            Text("Glow Studio", fontSize = 34.sp, fontWeight = FontWeight.Bold)
            Text(tr("Connect to your Hue Bridge"), color = Color.White.copy(alpha = 0.7f), textAlign = TextAlign.Center)
            Spacer(Modifier.height(28.dp))
            // Lagrede Bridger: trykk for å bruke en du har koblet til før (opptil fem)
            if (saved.isNotEmpty()) {
                Column(Modifier.fillMaxWidth().widthIn(max = 520.dp).glassCard().padding(16.dp)) {
                    Text(tr("Your Bridges (%lld of %lld)", saved.size, MAX_BRIDGES), fontWeight = FontWeight.SemiBold)
                    saved.forEach { b ->
                        ListItem(headlineContent = { Text(b.title) }, supportingContent = { Text(b.ip) },
                            leadingContent = { Icon(Icons.Rounded.Router, null, tint = Glow.accent) },
                            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                            modifier = Modifier.clickable { store.switchTo(b) })
                    }
                    if (adding) TextButton({ store.cancelAdding() }) { Text(tr("Cancel")) }
                }
                Spacer(Modifier.height(16.dp))
                if (saved.size >= MAX_BRIDGES) Text(tr("You already have %lld Bridges. Forget one in Settings before you add a new one.", MAX_BRIDGES),
                    color = Color(0xFFFFB74D), fontSize = 13.sp, textAlign = TextAlign.Center, modifier = Modifier.padding(bottom = 12.dp))
            }
            Column(Modifier.fillMaxWidth().widthIn(max = 520.dp).glassCard().padding(16.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Bridges on your network"), fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                    if (scanning) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                    else IconButton({ scope.launch { scan() } }) { Icon(Icons.Rounded.Refresh, tr("Search again")) }
                }
                if (!scanning && found.isEmpty()) Text(tr("No Bridge found. Make sure the phone is on the same Wi-Fi."), color = Color.White.copy(alpha = 0.6f), fontSize = 14.sp)
                found.forEach { b ->
                    ListItem(headlineContent = { Text(b.name) }, supportingContent = { Text(b.ip) },
                        leadingContent = { Icon(Icons.Rounded.Router, null) },
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                        modifier = Modifier.clickable { pairing = b.ip })
                }
                HorizontalDivider(Modifier.padding(vertical = 8.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(manual, { manual = it.trim() }, Modifier.weight(1f), singleLine = true, label = { Text(tr("IP address")) })
                    Spacer(Modifier.width(8.dp))
                    Button({ if (manual.isNotEmpty()) pairing = manual }) { Text(tr("Connect")) }
                }
            }
            error?.let { Text(it, color = Color(0xFFFF8A80), modifier = Modifier.padding(top = 12.dp)) }
            Spacer(Modifier.height(18.dp))
            TextButton({ store.startDemo() }) { Text(tr("Try demo mode")) }
            Spacer(Modifier.height(24.dp))
            Text(tr("Effects and music sync can flash. Do not use if you or others are sensitive to flashing light (photosensitive epilepsy)."),
                fontSize = 12.sp, color = Color(0xFFFFB74D), textAlign = TextAlign.Center, modifier = Modifier.padding(bottom = 8.dp))
            Text(tr("Glow Studio is not made by or affiliated with Signify / Philips Hue.") + " " + tr("Hildrehyn alone is responsible for Glow Studio."), fontSize = 12.sp,
                color = Color.White.copy(alpha = 0.45f), textAlign = TextAlign.Center)
        }
    }

    pairing?.let {
        AlertDialog(onDismissRequest = { pairing = null },
            icon = { Icon(Icons.Rounded.TouchApp, null) },
            title = { Text(tr("Press the button on the Bridge")) },
            text = { Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text(tr("Press the round link button on top of the Hue Bridge. Glow Studio connects automatically."))
                Spacer(Modifier.height(16.dp)); LinearProgressIndicator(Modifier.fillMaxWidth())
            } },
            confirmButton = {}, dismissButton = { TextButton({ pairing = null }) { Text(tr("Cancel")) } })
    }
}
