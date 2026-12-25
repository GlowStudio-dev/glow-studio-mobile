package no.hildrehyn.glowstudio.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import kotlinx.coroutines.launch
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

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun ScenesScreen(store: HueStore, onStudio: () -> Unit, onTemplates: () -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    val st by store.state.collectAsState()
    var confirm by remember { mutableStateOf<Scene?>(null) }
    val conflicts by store.sceneConflicts.collectAsState()
    var fixing by remember { mutableStateOf(false) }
    var msg by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val keepAlike by store.keepAlike.collectAsState()
    var query by remember { mutableStateOf("") }
    var importing by remember { mutableStateOf(false) }
    fun roomName(s: Scene) = st.rooms.firstOrNull { it.id == s.group }?.name ?: ""
    GlowBackground(st.lights.values.filter { it.on }.map { it.color }) {
        LazyVerticalGrid(
            columns = GridCells.Adaptive(160.dp), contentPadding = PaddingValues(16.dp, 12.dp, 16.dp, 100.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.fillMaxSize().statusBarsPadding()
        ) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Scenes"), fontSize = 34.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                    IconButton({ importing = true }) { Icon(Icons.Rounded.Download, tr("Import scene")) }
                }
            }
            item(span = { GridItemSpan(maxLineSpan) }) {
                OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), placeholder = { Text(tr("Search scenes …")) },
                    leadingIcon = { Icon(Icons.Rounded.Search, null) }, singleLine = true, shape = androidx.compose.foundation.shape.RoundedCornerShape(16.dp))
            }
            if (!keepAlike && conflicts.isNotEmpty()) item(span = { GridItemSpan(maxLineSpan) }) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(tr("Scenes with the same name are different"), color = Color(0xFFFFB74D), fontWeight = FontWeight.SemiBold)
                    conflicts.forEach { c ->
                        Column(Modifier.fillMaxWidth().glassCard().padding(14.dp)) {
                            Text("«${c.name}»", fontWeight = FontWeight.SemiBold)
                            Text(tr("Different in: %@", c.scenes.joinToString(", ") { roomName(it) }), fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f))
                            Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Button({ scope.launch { fixing = true; val n = store.makeScenesLike(c.suggested); fixing = false; Haptics.success(view)
                                    msg = tr("%lld scenes updated on the Bridge – they are now the same in every app.", n) } }, enabled = !fixing) {
                                    Text(tr("Use the one in %@", roomName(c.suggested)))
                                }
                            }
                        }
                    }
                    Text(tr("The lamps that the scenes share get the same colour and brightness. It is saved on the Hue Bridge, so the Hue app, the PC and the phone show the same."),
                        fontSize = 12.sp, color = Color.White.copy(alpha = 0.5f))
                }
            }
            msg?.let { m -> item(span = { GridItemSpan(maxLineSpan) }) { Text(m, color = Color(0xFF7CF5A8), fontSize = 13.sp) } }
            item { CreateCard(Icons.Rounded.AutoAwesome, tr("Scene studio"), tr("Describe a mood"), Glow.accent, onStudio) }
            item { CreateCard(Icons.Rounded.Palette, tr("Templates"), tr("Ready-made moods"), Glow.warm, onTemplates) }
            for (r in st.rooms) {
                val q = query.trim()
                val sc = st.scenes.filter { it.group == r.id && (q.isEmpty() || it.name.contains(q, true) || r.name.contains(q, true)) }
                if (sc.isEmpty()) continue
                item(span = { GridItemSpan(maxLineSpan) }) { SectionTitle(r.name) }
                items(sc, key = { it.id }) { s ->
                    Box {
                        Column(Modifier.fillMaxWidth().glassCard().combinedClickable(onClick = { Haptics.success(view); store.recall(s) }, onLongClick = { confirm = s })) {
                            Box(Modifier.fillMaxWidth().height(64.dp).background(Brush.linearGradient(if (s.colors.size > 1) s.colors else s.colors + s.colors)))
                            Text(s.name, Modifier.padding(12.dp), fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        SceneDynamicButton(store, s, Modifier.align(Alignment.TopEnd).padding(8.dp))      // fargene ruller
                    }
                }
            }
        }
    }
    confirm?.let { s -> SceneActionsSheet(store, s, { confirm = null }) { msg = it } }
    if (importing) ImportSceneDialog(store) { n -> importing = false; if (n != null) msg = tr("Saved «%@».", n) }
}

@Composable
fun CreateCard(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, sub: String, tint: Color, onClick: () -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    Column(Modifier.fillMaxWidth().glassCard(tint = tint.copy(alpha = 0.14f)).clickable { onClick() }.padding(14.dp)) {
        LightGlyph(icon, true, tint)
        Spacer(Modifier.height(10.dp))
        Text(title, fontWeight = FontWeight.SemiBold)
        Text(sub, fontSize = 13.sp, color = Color.White.copy(alpha = 0.6f), maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Felles for scenestudio og maler: velg rom, se forhåndsvisning, bruk og lagre. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MoodPage(store: HueStore, title: String, onBack: () -> Unit, top: @Composable ColumnScope.(select: (Mood?) -> Unit) -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    val st by store.state.collectAsState()
    var mood by remember { mutableStateOf<Mood?>(null) }
    var roomId by remember { mutableStateOf(st.rooms.firstOrNull()?.id) }
    var saved by remember { mutableStateOf<String?>(null) }
    var harmony by remember { mutableStateOf(Harmony.STYLE) }
    var seed by remember { mutableLongStateOf(System.nanoTime()) }
    val room = st.rooms.firstOrNull { it.id == roomId }
    // fargeharmoni som på PC-en: stilens egne farger, eller analoge, komplementære, triade, monokrom, overrask meg
    fun tryIt(r: Room, m: Mood): Map<String, Pair<String, Double>>? {
        if (harmony == Harmony.STYLE) { store.applyMood(r, m); return null }
        val d = Harmony.drafts(st.lightsIn(r), harmony, m, seed)
        d.forEach { (id, v) -> store.setLightHex(id, v.first); store.setLight(id, v.second) }
        return d
    }
    GlowBackground(mood?.colors?.map { ColorMath.hex(it) } ?: emptyList()) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            TopAppBar(title = { Text(title, fontWeight = FontWeight.Bold) },
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, tr("Back")) } },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent))
            Column(Modifier.padding(horizontal = 16.dp).weight(1f)) {
                top { mood = it }
                mood?.let { m ->
                    Spacer(Modifier.height(12.dp))
                    Column(Modifier.fillMaxWidth().glassCard()) {
                        Box(Modifier.fillMaxWidth().height(110.dp).background(Brush.linearGradient(m.colors.map { ColorMath.hex(it) })))
                        Column(Modifier.padding(14.dp)) {
                            Text(tr(m.en), fontSize = 20.sp, fontWeight = FontWeight.Bold)
                            Text(tr(m.enDesc), color = Color.White.copy(alpha = 0.65f))
                        }
                    }
                    Spacer(Modifier.height(12.dp))
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(st.rooms) { r -> FilterChip(selected = r.id == roomId, onClick = { roomId = r.id }, label = { Text(r.name) }) }
                    }
                    Spacer(Modifier.height(8.dp))
                    Text(tr("Colour harmony"), fontSize = 13.sp, color = Color.White.copy(alpha = 0.6f))
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(Harmony.values().toList()) { h -> FilterChip(selected = h == harmony, onClick = { harmony = h; seed = System.nanoTime(); room?.let { tryIt(it, m) } }, label = { Text(tr(h.en)) }) }
                    }
                    Spacer(Modifier.height(12.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Button(onClick = { room?.let { tryIt(it, m) } }, enabled = room != null, modifier = Modifier.weight(1f)) { Text(tr("Try it")) }
                        OutlinedButton(onClick = {
                            room?.let { r ->
                                val d = tryIt(r, m)
                                val done = { ok: Boolean -> saved = if (ok) tr("Saved as a scene") else tr("Could not save") }
                                if (d == null) store.saveScene(r, tr(m.en), done) else store.saveDrafts(r, tr(m.en), d, done)
                            }
                        }, enabled = room != null, modifier = Modifier.weight(1f)) { Text(tr("Save as scene")) }
                    }
                    saved?.let { Text(it, Modifier.padding(top = 8.dp), color = Glow.warm) }
                }
            }
        }
    }
}

@Composable
fun StudioScreen(store: HueStore, onBack: () -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    var text by remember { mutableStateOf("") }
    var none by remember { mutableStateOf(false) }
    MoodPage(store, tr("Scene studio"), onBack) { select ->
        OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(), placeholder = { Text(tr("E.g. calm evening with a movie")) },
            singleLine = true, trailingIcon = {
                IconButton({ val m = matchMood(text); none = m == null; select(m ?: MOODS.random()) }) { Icon(Icons.Rounded.AutoAwesome, tr("Create")) }
            })
        if (none) Text(tr("No exact match – here is a suggestion."), fontSize = 13.sp, color = Color.White.copy(alpha = 0.6f), modifier = Modifier.padding(top = 6.dp))
        Spacer(Modifier.height(8.dp))
        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(listOf("Calm evening", "Party", "Focus", "Northern lights", "Fireside")) { s ->
                AssistChip(onClick = { text = tr(s); select(MOODS.first { it.en == s }) }, label = { Text(tr(s)) })
            }
        }
    }
}

@Composable
fun TemplatesScreen(store: HueStore, onBack: () -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    MoodPage(store, tr("Templates"), onBack) { select ->
        LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            items(MOODS) { m ->
                Column(Modifier.width(120.dp).glassCard().clickable { select(m) }) {
                    Box(Modifier.fillMaxWidth().height(60.dp).background(Brush.linearGradient(m.colors.map { ColorMath.hex(it) })))
                    Text(tr(m.en), Modifier.padding(10.dp), fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}
