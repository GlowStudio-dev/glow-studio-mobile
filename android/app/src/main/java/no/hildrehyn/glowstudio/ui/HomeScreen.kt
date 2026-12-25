package no.hildrehyn.glowstudio.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import no.hildrehyn.glowstudio.hue.*
import no.hildrehyn.glowstudio.tr

@Composable
fun HomeScreen(store: HueStore, onScenes: () -> Unit = {}, onRoom: (Room) -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    val st by store.state.collectAsState()
    val favIds = Favorites.ids(androidx.compose.ui.platform.LocalContext.current)
    val demo by store.demo.collectAsState()
    val away by store.away.collectAsState()
    val onLights = st.lights.values.filter { it.on }
    var addMenu by remember { mutableStateOf(false) }
    var adding by remember { mutableStateOf<Boolean?>(null) }     // true = lamper, false = tilbehør
    adding?.let { AddDevicesSheet(store, it) { adding = null } }
    GlowBackground(onLights.map { it.color }) {
        HomeBackgroundImage()
        LazyVerticalGrid(
            columns = GridCells.Adaptive(330.dp),
            contentPadding = PaddingValues(16.dp, 12.dp, 16.dp, 100.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.fillMaxSize().statusBarsPadding()
        ) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Home"), fontSize = 34.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                    Box {   // som pluss-knappen i Hue-appen
                        androidx.compose.material3.IconButton({ addMenu = true }) { Icon(Icons.Rounded.Add, tr("Add")) }
                        DropdownMenu(addMenu, { addMenu = false }) {
                            DropdownMenuItem({ Text(tr("Add lights")) }, { addMenu = false; adding = true }, leadingIcon = { Icon(Icons.Rounded.Lightbulb, null) })
                            DropdownMenuItem({ Text(tr("Add accessories")) }, { addMenu = false; adding = false }, leadingIcon = { Icon(Icons.Rounded.ToggleOn, null) })
                        }
                    }
                    androidx.compose.material3.IconButton(onScenes) { Icon(Icons.Rounded.AutoAwesome, tr("Scenes")) }
                    androidx.compose.material3.IconButton({
                        val any = onLights.isNotEmpty()
                        Haptics.toggle(view, !any)
                        st.rooms.filter { !it.isZone }.forEach { store.setRoom(it, !any) }
                    }) { Icon(Icons.Rounded.PowerSettingsNew, if (onLights.isNotEmpty()) tr("Turn off") else tr("Turn on")) }
                }
            }
            item(span = { GridItemSpan(maxLineSpan) }) {
                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    item { GlowChip(Icons.Rounded.Lightbulb, tr("%lld lights on", onLights.size), Glow.warm) }
                    if (onLights.isNotEmpty()) item { GlowChip(Icons.Rounded.PowerSettingsNew, tr("All off"), Color.White) { Haptics.toggle(view, false); store.allOff() } }
                    if (away) item { GlowChip(Icons.Rounded.Public, tr("Away") + " · " + tr("Via Hue account"), Color(0xFF7FB2FF)) }
                    if (demo) item { GlowChip(Icons.Rounded.AutoAwesome, tr("Demo"), Glow.accent) }
                }
            }
            // favorittene dine først (stjerne i scenemenyen), så de du har brukt sist
            val favs = favIds
            val recent = st.scenes.byLastUsed()                   // sist brukte – bare her på Hjem
            val roomScenes = (recent.filter { it.id in favs } + recent.filter { it.id !in favs }).take(8)
            if (roomScenes.isNotEmpty()) {
                item(span = { GridItemSpan(maxLineSpan) }) { SectionTitle(tr("Scenes")) }
                item(span = { GridItemSpan(maxLineSpan) }) {
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(roomScenes) { s -> ScenePill(s) { Haptics.success(view); store.recall(s) } }
                    }
                }
            }
            val rooms = st.rooms.filter { !it.isZone }
            val zones = st.rooms.filter { it.isZone }
            if (rooms.isNotEmpty()) item(span = { GridItemSpan(maxLineSpan) }) { SectionTitle(tr("Rooms")) }
            items(rooms, key = { it.id }) { r -> RoomCard(store, st, r) { onRoom(r) } }
            if (zones.isNotEmpty()) item(span = { GridItemSpan(maxLineSpan) }) { SectionTitle(tr("Zones")) }
            items(zones, key = { it.id }) { r -> RoomCard(store, st, r) { onRoom(r) } }
            if (st.rooms.isEmpty() && st.error != null) item(span = { GridItemSpan(maxLineSpan) }) {
                Text(tr("Could not reach the Bridge."), color = Color.White.copy(alpha = 0.7f))
            }
        }
    }
}

@Composable
fun GlowChip(icon: androidx.compose.ui.graphics.vector.ImageVector, text: String, tint: Color, onClick: (() -> Unit)? = null) {
    val view = androidx.compose.ui.platform.LocalView.current
    Row(Modifier.clip(CircleShape).glassCard(corner = 50.dp).then(if (onClick != null) Modifier.clickable { onClick() } else Modifier)
        .padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(16.dp)); Spacer(Modifier.width(6.dp))
        Text(text, fontSize = 13.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
fun ScenePill(s: Scene, onClick: () -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    Row(Modifier.glassCard(corner = 50.dp).clickable { onClick() }.padding(start = 6.dp, end = 14.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(28.dp).clip(CircleShape).background(androidx.compose.ui.graphics.Brush.sweepGradient(s.colors + s.colors.first())))
        Spacer(Modifier.width(8.dp)); Text(s.name, fontSize = 14.sp, maxLines = 1)
    }
}


@Composable
fun RoomTile(store: HueStore, st: HueState, r: Room, onClick: () -> Unit) {
    val view = androidx.compose.ui.platform.LocalView.current
    val lights = st.lightsIn(r)
    val on = st.roomOn(r)
    val col = ColorMath.blend(lights.filter { it.on }.map { it.color })
    val count = lights.count { it.on }
    Column(Modifier.fillMaxWidth().glassCard(tint = if (on) col.copy(alpha = 0.16f) else null).clickable { onClick() }.padding(14.dp)) {
        Row(verticalAlignment = Alignment.Top) {
            LightGlyph(Symbols.room(r.archetype, r.isZone), on, col) { store.setRoom(r, !on) }
            Spacer(Modifier.weight(1f))
        }
        Spacer(Modifier.height(12.dp))
        Text(r.name, fontWeight = FontWeight.SemiBold, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(if (on) tr("%lld on", count) else tr("Off"), fontSize = 13.sp, color = Color.White.copy(alpha = 0.6f))
        Spacer(Modifier.height(10.dp))
        MiniBrightness(st.roomBri(r), on, col) { store.setRoom(r, it) }
    }
}
