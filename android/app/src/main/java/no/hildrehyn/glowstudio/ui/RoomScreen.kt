package no.hildrehyn.glowstudio.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Speed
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
    var showPro by remember { mutableStateOf(false) }
    val proOk by no.hildrehyn.glowstudio.pro.ProStore.isPro.collectAsState()
    val musicRoom by no.hildrehyn.glowstudio.music.MusicEngine.roomId.collectAsState()
    val musicHere = musicRoom == roomId
    val scenes = st.scenes.filter { it.group == r.id }

    GlowBackground(lights.filter { it.on }.map { it.color }) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            TopAppBar(
                title = { Text(r.name, fontWeight = FontWeight.Bold) },
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, tr("Back")) } },
                actions = {
                    IconButton({ if (proOk) music = true else showPro = true }) { Icon(androidx.compose.material.icons.Icons.Rounded.MusicNote, tr("Music sync"),
                        tint = if (musicHere) Color(0xFFFF2FB3) else Color.White) }
                    Box(Modifier.padding(end = 12.dp)) { GlowSwitch(on, col) { store.setRoom(r, it) } } },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent)
            )
            LazyVerticalGrid(
                columns = GridCells.Adaptive(96.dp),
                contentPadding = PaddingValues(16.dp, 4.dp, 16.dp, 100.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                // Toppkort som i Hue: stor prosent, hvor mange som er på og bred glider
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Column(Modifier.fillMaxWidth().glassCard(tint = if (on) col.copy(alpha = 0.22f) else null, corner = 24.dp).padding(18.dp)) {
                        Text(if (on) "${st.roomBri(r).toInt()} %" else tr("Off"), fontSize = 40.sp, fontWeight = FontWeight.Bold)
                        Text(if (on) tr("%lld of %lld on", lights.count { it.on }, lights.size) else tr("%lld lights", lights.size),
                            fontSize = 14.sp, color = Color.White.copy(alpha = 0.6f))
                        Spacer(Modifier.height(10.dp))
                        CardSlider(st.roomBri(r), on, colors = lights.filter { it.on }.map { it.color }) { store.setRoom(r, it) }
                    }
                }
                if (scenes.isNotEmpty()) {
                    val last = st.activeSceneId(r)
                    item(span = { GridItemSpan(maxLineSpan) }) { SectionTitle(tr("My scenes")) }
                    items(scenes, key = { it.id }) { s -> SceneBubble(s, on && s.id == last, { Haptics.success(view); store.recall(s) }) }
                }
                // Levende effekter (som på PC): fyrverkeri, stearinlys, julelys, snøfall …
                item(span = { GridItemSpan(maxLineSpan) }) { SectionTitle(tr("Live effects")) }
                item(span = { GridItemSpan(maxLineSpan) }) {
                    val fxRunning by LiveFx.running.collectAsState()
                    androidx.compose.foundation.lazy.LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        items(LiveFx.effects.size) { i ->
                            val fx = LiveFx.effects[i]
                            val active = fxRunning == (r.id to fx.id)
                            Column(Modifier.width(150.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(18.dp))
                                .background(Brush.linearGradient(listOf(ColorMath.hex(fx.a).copy(alpha = if (active) .75f else .4f), ColorMath.hex(fx.b).copy(alpha = if (active) .75f else .4f))))
                                .clickable {
                                    Haptics.tap(view)
                                    when { !proOk -> showPro = true; active -> LiveFx.stop(); else -> LiveFx.start(store, store.viewModelScopeForFx(), r, fx.id, LiveFx.speed.value) }
                                }.padding(12.dp)) {
                                Text(tr(fx.id), fontWeight = FontWeight.Bold)
                                Text(if (active) tr("Running – tap to stop") else tr(fx.desc), fontSize = 11.sp, color = Color.White.copy(alpha = .8f), maxLines = 3, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                }
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    val fxSpeed by LiveFx.speed.collectAsState()
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.Speed, tr("Speed"), tint = Color.White.copy(alpha = 0.6f))
                        Slider(fxSpeed.toFloat(), { LiveFx.speed.value = it.toDouble() }, Modifier.weight(1f).padding(horizontal = 8.dp), valueRange = 0f..100f)
                    }
                    Text(tr("Calm, flowing effects run from the phone while the app is open and stop by themselves after 30 minutes. The lights go back to how they were."),
                        fontSize = 12.sp, color = Color.White.copy(alpha = 0.55f), modifier = Modifier.padding(horizontal = 4.dp))
                    Text("⚠ " + tr("Effects and music sync can flash. Do not use if you or others are sensitive to flashing light (photosensitive epilepsy)."),
                        fontSize = 11.sp, color = Color(0xFFFFB74D), modifier = Modifier.padding(horizontal = 4.dp))
                    }
                }
                item(span = { GridItemSpan(maxLineSpan) }) { SectionTitle(tr("Lights")) }
                // Lampefliser som i Hue: ikon og navn øverst, bryter nederst – trykk på flisen for farge og lysstyrke
                items(lights, key = { it.id }, span = { GridItemSpan(if (maxLineSpan >= 4) 1 else maxOf(1, maxLineSpan / 2)) }) { l ->
                    Column(Modifier.fillMaxWidth().glassCard(tint = if (l.on) l.color.copy(alpha = 0.18f) else null, corner = 20.dp)
                        .clickable { sheet = l.id }, horizontalAlignment = Alignment.CenterHorizontally) {
                        Column(Modifier.padding(top = 16.dp, start = 10.dp, end = 10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            Icon(Symbols.light(l.archetype), null, tint = if (l.on) l.color else Color.White, modifier = Modifier.size(30.dp))
                            Spacer(Modifier.height(8.dp))
                            Text(l.name, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(if (l.on) "${l.brightness.toInt()} %" else tr("Off"), fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f))
                        }
                        Box(Modifier.fillMaxWidth().padding(top = 10.dp).background(Color(0x0FFFFFFF)).padding(vertical = 10.dp), contentAlignment = Alignment.Center) {
                            GlowSwitch(l.on, l.color) { store.toggleLight(l.id) }
                        }
                    }
                }
            }
        }
    }
    sheet?.let { id -> LightSheet(store, id) { sheet = null } }
    if (music) MusicSheet(store, r) { music = false }
    if (showPro) ProDialog { showPro = false }
}

@Composable
fun SceneCard(s: Scene, onClick: () -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    Column(Modifier.fillMaxWidth().glassCard().clickable { onClick() }) {
        Box(Modifier.fillMaxWidth().height(64.dp).background(Brush.linearGradient(if (s.colors.size > 1) s.colors else s.colors + s.colors)))
        Text(s.name, Modifier.padding(12.dp), fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
