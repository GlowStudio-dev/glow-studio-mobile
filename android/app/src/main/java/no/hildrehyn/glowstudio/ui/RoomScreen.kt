package no.hildrehyn.glowstudio.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import no.hildrehyn.glowstudio.hue.*
import no.hildrehyn.glowstudio.tr

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RoomScreen(store: HueStore, roomId: String, openLight: String? = null, openMusic: Boolean = false, onBack: () -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    val st by store.state.collectAsState()
    val r = st.rooms.firstOrNull { it.id == roomId } ?: return
    val lights = st.lightsIn(r)
    val on = st.roomOn(r)
    val col = ColorMath.blend(lights.filter { it.on }.map { it.color })
    var sheet by remember { mutableStateOf(openLight) }
    var music by remember { mutableStateOf(openMusic) }
    val musicRoom by no.hildrehyn.glowstudio.music.MusicEngine.roomId.collectAsState()
    val musicHere = musicRoom == roomId
    val scenes = st.scenes.filter { it.group == r.id }

    GlowBackground(lights.filter { it.on }.map { it.color }) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            TopAppBar(
                title = { Text(r.name, fontWeight = FontWeight.Bold) },
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, tr("Back")) } },
                actions = {
                    IconButton({ music = true }) { Icon(androidx.compose.material.icons.Icons.Rounded.MusicNote, tr("Music sync"),
                        tint = if (musicHere) Color(0xFFFF2FB3) else Color.White) }
                    Switch(checked = on, onCheckedChange = { Haptics.toggle(view, it); store.setRoom(r, it) }, modifier = Modifier.padding(end = 12.dp)) },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent)
            )
            LazyVerticalGrid(
                columns = GridCells.Adaptive(160.dp),
                contentPadding = PaddingValues(16.dp, 4.dp, 16.dp, 100.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), horizontalArrangement = Arrangement.Center) {
                        BrightnessPill(st.roomBri(r), on, col, Modifier.width(110.dp).height(260.dp)) { store.setRoom(r, it) }
                    }
                }
                if (scenes.isNotEmpty()) {
                    item(span = { GridItemSpan(maxLineSpan) }) { SectionTitle(tr("Scenes")) }
                    items(scenes, key = { it.id }) { s -> SceneCard(s) { Haptics.success(view); store.recall(s) } }
                }
                item(span = { GridItemSpan(maxLineSpan) }) { SectionTitle(tr("Lights")) }
                items(lights, key = { it.id }) { l ->
                    Column(Modifier.fillMaxWidth().glassCard(tint = if (l.on) l.color.copy(alpha = 0.16f) else null)
                        .clickable { sheet = l.id }.padding(14.dp)) {
                        LightGlyph(Symbols.light(l.archetype), l.on, l.color) { store.toggleLight(l.id) }
                        Spacer(Modifier.height(10.dp))
                        Text(l.name, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(if (l.on) "${l.brightness.toInt()} %" else tr("Off"), fontSize = 13.sp, color = Color.White.copy(alpha = 0.6f))
                    }
                }
            }
        }
    }
    sheet?.let { id -> LightSheet(store, id) { sheet = null } }
    if (music) MusicSheet(store, r) { music = false }
}

@Composable
fun SceneCard(s: Scene, onClick: () -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    Column(Modifier.fillMaxWidth().glassCard().clickable { onClick() }) {
        Box(Modifier.fillMaxWidth().height(64.dp).background(Brush.linearGradient(if (s.colors.size > 1) s.colors else s.colors + s.colors)))
        Text(s.name, Modifier.padding(12.dp), fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
