package no.hildrehyn.glowstudio.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Layers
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

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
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
    // Lampestabler og «velg flere»
    val ctx = androidx.compose.ui.platform.LocalContext.current
    remember { LampStacks.init(ctx); 0 }
    val stackData by LampStacks.data.collectAsState()
    val groups = remember(stackData, lights) { LampStacks.stacks(r.id, lights.map { it.id }.toSet()) }
    val inStack = groups.flatten().toSet()
    var selecting by remember { mutableStateOf(false) }
    var selected by remember { mutableStateOf(setOf<String>()) }
    var multiSheet by remember { mutableStateOf<List<String>?>(null) }
    var stackMenu by remember { mutableStateOf<List<String>?>(null) }
    var dimmerSheet by remember { mutableStateOf(false) }
    val foldPrefs = remember { ctx.getSharedPreferences("room_fold", android.content.Context.MODE_PRIVATE) }
    var createOpen by remember { mutableStateOf(foldPrefs.getBoolean("create", false)) }
    var fxOpen by remember { mutableStateOf(foldPrefs.getBoolean("fx", false)) }
    if (dimmerSheet) MainDimmerDialog(store, r, lights) { dimmerSheet = false }
    var askNewScene by remember { mutableStateOf(false) }
    var newSceneName by remember { mutableStateOf("") }
    var sceneNote by remember { mutableStateOf<String?>(null) }
    var sceneMenu by remember { mutableStateOf<Scene?>(null) }
    var lampMenu by remember { mutableStateOf<String?>(null) }
    var lampEdit by remember { mutableStateOf<String?>(null) }
    androidx.activity.compose.BackHandler(enabled = selecting) { selecting = false; selected = emptySet() }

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
                        val dimData by LampStacks.dimmer.collectAsState()
                        val dimN = remember(dimData, r) { LampStacks.dimmerIds(r)?.size }
                        androidx.compose.material3.TextButton(onClick = { dimmerSheet = true }) {
                            Text(if (dimN != null) tr("Main slider: %lld lights", dimN) else tr("Main slider: all lights"),
                                fontSize = 13.sp, color = Color.White.copy(alpha = 0.6f))
                        }
                    }
                }
                if (scenes.isNotEmpty()) {
                    val last = st.activeSceneId(r)
                    item(span = { GridItemSpan(maxLineSpan) }) { SectionTitle(tr("My scenes")) }
                    items(scenes, key = { it.id }) { s ->
                        Box {
                            SceneBubble(s, on && s.id == last, { Haptics.success(view); store.recall(s) }) { Haptics.tap(view); sceneMenu = s }
                            SceneDynamicButton(store, s, Modifier.align(Alignment.TopEnd).padding(6.dp))     // fargene ruller
                        }
                    }
                    // Endret noen lamper etter at du valgte scenen? Lagre det inn i scenen, eller som en ny.
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                val cur = scenes.firstOrNull { it.id == last }
                                if (on && cur != null) {
                                    Box(Modifier.weight(1f).glassCard(tint = Glow.accent.copy(alpha = 0.3f), corner = 16.dp).clickable {
                                        store.updateScene(cur, r) { ok -> sceneNote = if (ok) tr("Saved «%@».", cur.name) else tr("Could not save"); if (ok) Haptics.success(view) }
                                    }.padding(vertical = 11.dp), contentAlignment = Alignment.Center) {
                                        Text(tr("Save to «%@»", cur.name), fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                }
                                Box(Modifier.weight(1f).glassCard(corner = 16.dp).clickable { newSceneName = ""; askNewScene = true }
                                    .padding(vertical = 11.dp), contentAlignment = Alignment.Center) {
                                    Text("+ " + tr("New scene"), fontWeight = FontWeight.SemiBold)
                                }
                            }
                            sceneNote?.let { Text(it, fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f)) }
                        }
                    }
                }
                // Ryddig som i Hue-appen: scener, så lampene – verktøyene ligger samlet og kan foldes ut
                item(span = { GridItemSpan(maxLineSpan) }) { FoldHeader(tr("Create scenes"), "✨", createOpen) { createOpen = it; foldPrefs.edit().putBoolean("create", it).apply() } }
                if (createOpen) {
                // Legg til en scene fra et annet rom, eller lag en fra et bilde
                item(span = { GridItemSpan(maxLineSpan) }) { RoomSceneExtras(store, r) }
                }
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.weight(1f)) { SectionTitle(tr("Lights")) }
                        if (lights.size > 1) TextButton({ selecting = !selecting; selected = emptySet() }) { Text(if (selecting) tr("Cancel") else tr("Select")) }
                    }
                }
                if (selecting) item(span = { GridItemSpan(maxLineSpan) }) {
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Button({ multiSheet = lights.map { it.id }.filter { it in selected } }, Modifier.weight(1f), enabled = selected.isNotEmpty()) {
                            Text(tr("Set %lld at once", selected.size), maxLines = 1) }
                        OutlinedButton({ Haptics.tap(view); LampStacks.merge(lights.map { it.id }.filter { it in selected }, r.id); selecting = false; selected = emptySet() },
                            Modifier.weight(1f), enabled = selected.size >= 2) { Text(tr("Stack together"), maxLines = 1) }
                    }
                }
                if (!selecting && groups.isEmpty() && lights.size > 1) item(span = { GridItemSpan(maxLineSpan) }) {
                    Text(tr("Tip: long-press a lamp to rename it, move it or select several – then set them all at once or stack them together."),
                        fontSize = 11.sp, color = Color.White.copy(alpha = 0.5f), modifier = Modifier.padding(horizontal = 4.dp))
                }
                // Stabler: flere lamper som styres som én
                if (!selecting) items(groups, key = { "stack-" + it.joinToString() }, span = { GridItemSpan(if (maxLineSpan >= 4) 2 else maxLineSpan) }) { g ->
                    val ls = g.mapNotNull { st.lights[it] }
                    val lit = ls.filter { it.on }
                    val c = ColorMath.blend(lit.map { it.color })
                    Box(Modifier.fillMaxWidth()) {
                        Box(Modifier.matchParentSize().padding(start = 6.dp, top = 6.dp).offset(4.dp, 4.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(20.dp)).background(Color(0x12FFFFFF)))
                        Row(Modifier.fillMaxWidth().glassCard(tint = if (lit.isNotEmpty()) c.copy(alpha = 0.2f) else null, corner = 20.dp)
                            .combinedClickable(onClick = { multiSheet = g }, onLongClick = { Haptics.tap(view); stackMenu = g }).padding(14.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            Icon(androidx.compose.material.icons.Icons.Rounded.Layers, null, tint = if (lit.isNotEmpty()) c else Color.White, modifier = Modifier.size(30.dp))
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text(tr("%lld lights together", ls.size), fontWeight = FontWeight.SemiBold, maxLines = 1)
                                Text(ls.joinToString { it.name }, fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                            GlowSwitch(lit.isNotEmpty(), c) { on -> ls.filter { it.on != on }.forEach { store.toggleLight(it.id) } }
                        }
                    }
                }
                // Lampefliser som i Hue: ikon og navn øverst, bryter nederst – trykk på flisen for farge og lysstyrke
                items(lights.filter { selecting || it.id !in inStack }, key = { it.id }, span = { GridItemSpan(if (maxLineSpan >= 4) 1 else maxOf(1, maxLineSpan / 2)) }) { l ->
                    val chosen = l.id in selected
                    Column(Modifier.fillMaxWidth().glassCard(tint = if (selecting && chosen) Glow.accent.copy(alpha = 0.3f) else if (l.on) l.color.copy(alpha = 0.18f) else null, corner = 20.dp)
                        .combinedClickable(onClick = {
                            if (selecting) { Haptics.tap(view); selected = if (chosen) selected - l.id else selected + l.id } else sheet = l.id
                        }, onLongClick = {
                            // langt trykk: meny som på iPhone – velg flere, nytt navn/rom/soner, blink
                            Haptics.tap(view); if (selecting) selected = selected + l.id else lampMenu = l.id
                        }), horizontalAlignment = Alignment.CenterHorizontally) {
                        Column(Modifier.padding(top = 16.dp, start = 10.dp, end = 10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            Icon(Symbols.light(l.archetype), null, tint = if (l.on) l.color else Color.White, modifier = Modifier.size(30.dp))
                            Spacer(Modifier.height(8.dp))
                            Text(l.name, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(if (!l.reachable) tr("Unreachable") else if (l.on) "${l.brightness.toInt()} %" else tr("Off"), fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f))
                        }
                        Box(Modifier.fillMaxWidth().padding(top = 10.dp).background(Color(0x0FFFFFFF)).padding(vertical = 10.dp), contentAlignment = Alignment.Center) {
                            GlowSwitch(l.on, l.color) { store.toggleLight(l.id) }
                        }
                    }
                }
                item(span = { GridItemSpan(maxLineSpan) }) { FoldHeader(tr("Effects"), "🎆", fxOpen) { fxOpen = it; foldPrefs.edit().putBoolean("fx", it).apply() } }
                if (fxOpen) {
                // Levende effekter (som på PC): fyrverkeri, stearinlys, julelys, snøfall …
                item(span = { GridItemSpan(maxLineSpan) }) { SectionTitle(tr("Live effects")) }
                item(span = { GridItemSpan(maxLineSpan) }) {
                    val fxRunning by LiveFx.running.collectAsState()
                    val fxCtx = androidx.compose.ui.platform.LocalContext.current
                    fun runFx(id: String, mode: String, active: Boolean) {
                        Haptics.tap(view)
                        // samme effekt og samme modus = stopp; en annen modus (f.eks. strømmemodus -> slow) = bytt
                        when { !proOk -> showPro = true; active && LiveFx.mode.value == mode -> LiveFx.stop()
                            else -> LiveFx.start(store, store.viewModelScopeForFx(), r, id, LiveFx.speed.value, mode = mode, cfg = LiveSides.get(fxCtx, r.id)) }
                    }
                    androidx.compose.foundation.lazy.LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        items(LiveFx.effects.size) { i ->
                            val fx = LiveFx.effects[i]
                            val active = fxRunning == (r.id to fx.id)
                            val fxMode by LiveFx.mode.collectAsState()
                            val onStream = active && fxMode == "stream"; val onSlow = active && fxMode == "slow"
                            Column(Modifier.width(150.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                val cardShape = androidx.compose.foundation.shape.RoundedCornerShape(18.dp)
                                Column(Modifier.fillMaxWidth().height(96.dp).clip(cardShape)
                                    .background(Brush.linearGradient(listOf(ColorMath.hex(fx.a).copy(alpha = if (active) .85f else .4f), ColorMath.hex(fx.b).copy(alpha = if (active) .85f else .4f))))
                                    .then(if (active) Modifier.border(2.dp, Color.White.copy(alpha = .9f), cardShape) else Modifier)
                                    .clickable { runFx(fx.id, if (active) fxMode else "stream", active) }.padding(12.dp)) {
                                    Text((if (onSlow) "🌙 " else if (onStream) "⚡ " else "") + tr(fx.id), fontWeight = FontWeight.Bold)
                                    Text(if (onSlow) tr("Slow – tap to stop") else if (onStream) tr("Streaming – tap to stop") else tr(fx.desc),
                                        fontSize = 11.sp, color = Color.White.copy(alpha = .9f), fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                                        maxLines = 3, overflow = TextOverflow.Ellipsis)
                                }
                                // bare modusen som er på er fylt – den andre er nøytral, så du ser med en gang hva som går
                                @Composable fun ModeBtn(icon: String, title: String, on: Boolean, mode: String, mod: Modifier) {
                                    val pill = androidx.compose.foundation.shape.RoundedCornerShape(50)
                                    Box(mod.clip(pill).background(if (on) Glow.accent else Color.White.copy(alpha = .10f))
                                        .border(if (on) 2.dp else 1.dp, Color.White.copy(alpha = if (on) .9f else .12f), pill)
                                        .clickable { runFx(fx.id, mode, active) }.padding(vertical = 7.dp), contentAlignment = Alignment.Center) {
                                        Text("$icon ${title}" + if (on) "  ■" else "", fontSize = 11.sp,
                                            fontWeight = if (on) FontWeight.Bold else FontWeight.SemiBold, maxLines = 1,
                                            color = if (on) Color.White else Color.White.copy(alpha = .8f))
                                    }
                                }
                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    ModeBtn("⚡", tr("Streaming"), onStream, "stream", Modifier.weight(1f))
                                    ModeBtn("🌙", "Slow", onSlow, "slow", Modifier.weight(1f))
                                }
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
                    var pickLamps by remember { mutableStateOf(false) }
                    Text("💡 " + tr("Choose lights and sides …"), fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.clip(androidx.compose.foundation.shape.RoundedCornerShape(12.dp)).clickable { pickLamps = true }.padding(horizontal = 4.dp, vertical = 6.dp))
                    if (pickLamps) LiveLampsDialog(store, r) { pickLamps = false }
                    val fxStreaming by LiveFx.streaming.collectAsState()
                    val fxRun by LiveFx.running.collectAsState()
                    if (fxStreaming && fxRun?.first == r.id)
                        Text("⚡ " + tr("Streaming mode – as fast as music sync"), fontSize = 12.sp, color = Color.White.copy(alpha = 0.7f),
                            modifier = Modifier.padding(horizontal = 4.dp))
                    Text(tr("Effects run from the phone while the app is open and stop by themselves after 30 minutes. The lights go back to how they were.") + " " + tr("When you stop, the lights go back to the scene you had before."),
                        fontSize = 12.sp, color = Color.White.copy(alpha = 0.55f), modifier = Modifier.padding(horizontal = 4.dp))
                    Text("⚠ " + tr("Effects and music sync can flash. Do not use if you or others are sensitive to flashing light (photosensitive epilepsy)."),
                        fontSize = 11.sp, color = Color(0xFFFFB74D), modifier = Modifier.padding(horizontal = 4.dp))
                    }
                }
                }
                // som i Hue-appen: automatiseringene som gjelder rommet, med av/på rett på raden
                if (!selecting) item(span = { GridItemSpan(maxLineSpan) }) { RoomAutomations(store, r) }
            }
        }
    }
    sheet?.let { id -> LightSheet(store, id, r.id) { sheet = null } }
    multiSheet?.let { ids -> LightSheet(store, ids, r.id) { multiSheet = null; selecting = false; selected = emptySet() } }
    stackMenu?.let { g -> AlertDialog(onDismissRequest = { stackMenu = null }, title = { Text(tr("%lld lights together", g.size)) },
        text = { Text(g.mapNotNull { st.lights[it]?.name }.joinToString()) },
        confirmButton = { TextButton({ stackMenu = null; multiSheet = g }) { Text(tr("Set all at once")) } },
        dismissButton = { TextButton({ LampStacks.split(g, r.id); stackMenu = null }) { Text(tr("Split the stack"), color = Color(0xFFFF8A80)) } }) }
    if (askNewScene) AlertDialog(onDismissRequest = { askNewScene = false }, title = { Text(tr("New scene")) },
        text = { Column {
            Text(tr("The lights are saved as they are now."), fontSize = 13.sp)
            OutlinedTextField(newSceneName, { newSceneName = it.take(32) }, Modifier.fillMaxWidth(), label = { Text(tr("Name")) }, singleLine = true)
        } },
        confirmButton = { TextButton({
            val name = newSceneName.trim(); askNewScene = false
            if (name.isNotEmpty()) store.saveCurrentAsScene(r, name) { ok -> sceneNote = if (ok) tr("Saved «%@».", name) else tr("Could not save") }
        }, enabled = newSceneName.isNotBlank()) { Text(tr("Save")) } },
        dismissButton = { TextButton({ askNewScene = false }) { Text(tr("Cancel")) } })
    sceneMenu?.let { s -> SceneActionsSheet(store, s, { sceneMenu = null }) { sceneNote = it } }
    lampMenu?.let { id -> AlertDialog(onDismissRequest = { lampMenu = null }, title = { Text(st.lights[id]?.name ?: "") },
        text = { Column {
            TextButton({ lampMenu = null; lampEdit = id }) { Text(tr("Rename, room and zones")) }
            TextButton({ lampMenu = null; selecting = true; selected = setOf(id) }) { Text(tr("Select")) }
            TextButton({ store.identify(id); lampMenu = null }) { Text(tr("Blink")) }
        } },
        confirmButton = { TextButton({ lampMenu = null }) { Text(tr("Cancel")) } }) }
    lampEdit?.let { id -> LampEditDialog(store, id) { lampEdit = null } }
    if (music) MusicSheet(store, r) { music = false }
    if (showPro) ProDialog { showPro = false }
}

@Composable
fun SceneCard(s: Scene, onClick: () -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    Column(Modifier.fillMaxWidth().glassCard().clickable { onClick() }) {
        Box(Modifier.fillMaxWidth().height(64.dp).background(Brush.linearGradient((if (s.colors.size > 1) s.colors else s.colors + s.colors).map { it.copy(alpha = 0.7f) })))
        Text(s.name, Modifier.padding(12.dp), fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Velg hvilke lamper som er med i effektene og hvilken side de er på (Politi: A rødt, B blått). */
@Composable
fun LiveLampsDialog(store: HueStore, r: Room, onDone: () -> Unit) {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    val lights = remember { store.state.value.lightsIn(r).sortedBy { it.name.lowercase() } }
    val sides = remember {
        val cur = LiveSides.get(ctx, r.id)
        mutableStateMapOf<String, String>().apply { lights.forEachIndexed { i, l -> put(l.id, cur[l.id] ?: if (i % 2 == 0) "A" else "B") } }
    }
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onDone,
        title = { Text(tr("Lights and sides")) },
        text = {
            Column(Modifier.verticalScroll(androidx.compose.foundation.rememberScrollState()).heightIn(max = 420.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(tr("Choose which lights take part in the effect and which side they are on. Police: side A flashes red and side B blue. Fire & ice: side A warm, side B cold."),
                    fontSize = 12.sp, color = Color.White.copy(alpha = .7f))
                lights.forEach { l ->
                    Text(l.name, fontWeight = FontWeight.SemiBold)
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        listOf("A" to tr("Side A"), "B" to tr("Side B"), "off" to tr("Not included")).forEach { (v, t) ->
                            androidx.compose.material3.FilterChip(selected = sides[l.id] == v, onClick = { sides[l.id] = v }, label = { Text(t, fontSize = 12.sp) })
                        }
                    }
                }
                androidx.compose.material3.TextButton({ lights.forEachIndexed { i, l -> sides[l.id] = if (i % 2 == 0) "A" else "B" } }) {
                    Text(tr("All in, alternating sides"))
                }
            }
        },
        confirmButton = { androidx.compose.material3.TextButton({ LiveSides.set(ctx, r.id, sides.toMap()); onDone() }) { Text(tr("Save")) } },
        dismissButton = { androidx.compose.material3.TextButton(onDone) { Text(tr("Cancel")) } },
    )
}


/** Overskrift som folder en seksjon inn/ut – holder rom-siden ren, men alt er fortsatt der. */
@Composable
fun FoldHeader(title: String, icon: String, open: Boolean, onChange: (Boolean) -> Unit) {
    val shape = androidx.compose.foundation.shape.RoundedCornerShape(16.dp)
    Row(Modifier.fillMaxWidth().clip(shape).background(Color.White.copy(alpha = 0.07f))
        .border(1.dp, Color.White.copy(alpha = 0.10f), shape).clickable { onChange(!open) }
        .padding(horizontal = 14.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(icon, fontSize = 16.sp)
        Spacer(Modifier.width(10.dp))
        Text(title, fontWeight = FontWeight.SemiBold, fontSize = 16.sp, modifier = Modifier.weight(1f))
        Text(if (open) "▾" else "▸", fontSize = 18.sp, color = Color.White.copy(alpha = 0.6f))
    }
}
