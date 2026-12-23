package no.hildrehyn.glowstudio.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import no.hildrehyn.glowstudio.hue.HueStore
import no.hildrehyn.glowstudio.hue.objs
import no.hildrehyn.glowstudio.tr

/** Alle lamper rom for rom, med blink og av/på – som Enheter i Hue-appen. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DevicesScreen(store: HueStore, onBack: () -> Unit) {
    val st by store.state.collectAsState()
    val view = LocalView.current
    GlowBackground(emptyList()) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            TopAppBar(title = { Text(tr("Devices"), fontWeight = FontWeight.Bold) },
                navigationIcon = { IconButton(onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, tr("Back")) } },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent))
            LazyColumn(contentPadding = PaddingValues(16.dp, 0.dp, 16.dp, 100.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                st.rooms.filter { !it.isZone }.forEach { r ->
                    item { Text(r.name.uppercase(), fontSize = 12.sp, color = Color.White.copy(alpha = 0.5f), modifier = Modifier.padding(top = 12.dp, start = 4.dp)) }
                    items(st.lightsIn(r), key = { r.id + it.id }) { l ->
                        Row(Modifier.fillMaxWidth().glassCard(corner = 18.dp).padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            LightGlyph(Symbols.light(l.archetype), l.on, l.color, size = 36.dp)
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text(l.name, fontWeight = FontWeight.Medium)
                                Text(if (l.on) "${l.brightness.toInt()} %" else tr("Off"), fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f))
                            }
                            IconButton({ Haptics.tap(view); store.identify(l.id) }) { Icon(Icons.Rounded.WifiTethering, tr("Blink to find")) }
                            GlowSwitch(l.on, l.color) { store.toggleLight(l.id) }
                        }
                    }
                }
            }
        }
    }
}

/** Underholdningsområdene på Bridgen (brukes av musikksynk, Hue Sync og spill). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EntertainmentScreen(store: HueStore, onBack: () -> Unit) {
    val demo by store.demo.collectAsState()
    val st by store.state.collectAsState()
    val scope = rememberCoroutineScope()
    var areas by remember { mutableStateOf<List<Triple<String, String, Int>>?>(null) }
    suspend fun load() {
        areas = if (demo) listOf(Triple("e1", "Glow · " + (st.rooms.firstOrNull()?.name ?: ""), 4))
        else runCatching { store.client?.get("entertainment_configuration") ?: emptyList() }.getOrDefault(emptyList()).map { o ->
            Triple(o.optString("id"), o.optJSONObject("metadata")?.optString("name") ?: "?",
                (o.optJSONArray("light_services")?.length() ?: o.optJSONArray("channels")?.length() ?: 0))
        }
    }
    LaunchedEffect(demo) { load() }
    GlowBackground(emptyList()) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            TopAppBar(title = { Text(tr("Entertainment areas"), fontWeight = FontWeight.Bold) },
                navigationIcon = { IconButton(onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, tr("Back")) } },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent))
            LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val a = areas
                if (a == null) item { CircularProgressIndicator() }
                else if (a.isEmpty()) item {
                    Text(tr("No entertainment areas yet. Glow Studio makes one by itself the first time you start music sync in a room."), color = Color.White.copy(alpha = 0.6f))
                }
                else items(a, key = { it.first }) { (id, name, n) ->
                    Row(Modifier.fillMaxWidth().glassCard(corner = 18.dp).padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.Tv, null, tint = Color(0xFFB388FF))
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(name, fontWeight = FontWeight.Medium)
                            Text(tr("%lld lights", n), fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f))
                        }
                        if (name.startsWith("Glow") && !demo) IconButton({ scope.launch { runCatching { store.client?.delete("entertainment_configuration", id) }; load() } }) {
                            Icon(Icons.Rounded.Delete, tr("Delete"))
                        }
                    }
                }
            }
        }
    }
}
