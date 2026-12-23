package no.hildrehyn.glowstudio.ui

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import no.hildrehyn.glowstudio.hue.ColorMath
import no.hildrehyn.glowstudio.hue.HueStore
import no.hildrehyn.glowstudio.music.MusicEngine
import no.hildrehyn.glowstudio.music.MusicSource
import no.hildrehyn.glowstudio.tr

/** Egen Synk-fane som i Hue – kilde, stil, styrke, farge, lysstyrke og «hvor», med stor startknapp. */
@Composable
fun SyncScreen(store: HueStore) {
    val ctx = LocalContext.current
    val view = LocalView.current
    val st by store.state.collectAsState()
    val demo by store.demo.collectAsState()
    val away by store.away.collectAsState()
    val running by MusicEngine.running.collectAsState()
    val runningRoom by MusicEngine.roomId.collectAsState()
    val level by MusicEngine.level.collectAsState()
    val beats by MusicEngine.beats.collectAsState()
    val fast by MusicEngine.fast.collectAsState()
    val error by MusicEngine.error.collectAsState()
    val paletteId by MusicEngine.paletteId.collectAsState()
    val intensity by MusicEngine.intensity.collectAsState()
    val style by MusicEngine.style.collectAsState()
    val maxBri by MusicEngine.maxBrightness.collectAsState()
    val source by MusicEngine.source.collectAsState()
    var roomId by remember { mutableStateOf<String?>(null) }
    var panel by remember { mutableStateOf<String?>(null) }
    var pickRoom by remember { mutableStateOf(false) }
    val room = st.rooms.firstOrNull { it.id == (runningRoom ?: roomId) } ?: st.rooms.firstOrNull()
    val palette = MusicEngine.palettes.firstOrNull { it.id == paletteId }?.colors ?: MusicEngine.palettes[0].colors
    val pal = palette.map { ColorMath.hex(it) }

    val projection = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { r ->
        val rm = room ?: return@rememberLauncherForActivityResult
        if (r.resultCode == Activity.RESULT_OK && r.data != null)
            MusicEngine.start(ctx, rm.id, rm.name, st.lightsIn(rm).filter { it.hasColor }.map { it.id }, demo, r.data, r.resultCode)
        else MusicEngine.error.value = tr("Glow Studio needs permission to hear the phone’s sound.")
    }
    fun go() {
        val rm = room ?: return
        if (MusicEngine.source.value == MusicSource.PHONE && Build.VERSION.SDK_INT >= 29)
            projection.launch(ctx.getSystemService(MediaProjectionManager::class.java).createScreenCaptureIntent())
        else MusicEngine.start(ctx, rm.id, rm.name, st.lightsIn(rm).filter { it.hasColor }.map { it.id }, demo, null, 0)
    }
    val perms = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { res ->
        if (res[Manifest.permission.RECORD_AUDIO] == true) go()
        else MusicEngine.error.value = tr("Glow Studio needs the microphone for music sync. Turn it on in Settings → Glow Studio.")
    }
    fun start() {
        val need = mutableListOf(Manifest.permission.RECORD_AUDIO)
        if (Build.VERSION.SDK_INT >= 33) need += Manifest.permission.POST_NOTIFICATIONS
        if (ContextCompat.checkSelfPermission(ctx, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) go() else perms.launch(need.toTypedArray())
    }

    GlowBackground(pal) {
        Column(Modifier.fillMaxSize().statusBarsPadding().verticalScroll(rememberScrollState()).padding(16.dp).padding(bottom = 90.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp)) {
            Text(tr("Music"), fontSize = 34.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 8.dp))
            // Stort bilde som pulserer med musikken
            val lv by animateFloatAsState(if (running) level else 0f, label = "lv")
            Box(Modifier.fillMaxWidth().height(240.dp).scale(if (running) 0.97f + 0.05f * lv else 1f).clip(RoundedCornerShape(30.dp))
                .background(Brush.linearGradient(pal.map { it.copy(alpha = if (running) 0.55f + 0.45f * lv else 0.4f) })), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(if (running) Icons.Rounded.GraphicEq else Icons.Rounded.MusicNote, null, Modifier.size(64.dp), tint = Color.White)
                    Text(if (running) tr("Listening") else if (source == MusicSource.PHONE) tr("Play music on the phone") else tr("Play music near the phone"),
                        fontWeight = FontWeight.SemiBold, color = Color.White)
                    if (running) Text((if (fast) tr("Hue Entertainment – fastest") else tr("Normal mode")) + " · " + tr("%lld beats", beats),
                        fontSize = 12.sp, color = Color.White.copy(alpha = 0.8f))
                }
            }
            // Fire valg som i Hue
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                SyncControl(tr("Style"), when (style) { "wave" -> Icons.Rounded.Waves; "calm" -> Icons.Rounded.Spa; else -> Icons.Rounded.GraphicEq }, null, panel == "style", Modifier.weight(1f)) { panel = if (panel == "style") null else "style" }
                SyncControl(tr("Intensity"), Icons.Rounded.Speed, null, panel == "intensity", Modifier.weight(1f)) { panel = if (panel == "intensity") null else "intensity" }
                SyncControl(tr("Colour"), Icons.Rounded.Palette, Brush.horizontalGradient(pal), panel == "colour", Modifier.weight(1f)) { panel = if (panel == "colour") null else "colour" }
                SyncControl(tr("Brightness"), Icons.Rounded.WbSunny, null, panel == "brightness", Modifier.weight(1f)) { panel = if (panel == "brightness") null else "brightness" }
            }
            AnimatedVisibility(panel != null) {
                Column(Modifier.fillMaxWidth().glassCard().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    when (panel) {
                        "style" -> Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            listOf("pulse" to tr("Pulse"), "wave" to tr("Wave"), "calm" to tr("Calm")).forEach { (id, n) ->
                                FilterChip(style == id, { Haptics.tap(view); MusicEngine.style.value = id }, { Text(n) })
                            }
                        }
                        "intensity" -> { Text(tr("How strongly the lights follow the music"), fontSize = 13.sp, color = Color.White.copy(alpha = 0.6f))
                            Slider(intensity, { MusicEngine.intensity.value = it }, valueRange = 0.3f..1f) }
                        "colour" -> LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            items(MusicEngine.palettes) { p ->
                                Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.clickable { Haptics.tap(view); MusicEngine.paletteId.value = p.id }) {
                                    Box(Modifier.size(52.dp).clip(CircleShape).background(Brush.sweepGradient(p.colors.map { ColorMath.hex(it) } + ColorMath.hex(p.colors[0])))
                                        .then(if (p.id == paletteId) Modifier.border(3.dp, Color.White, CircleShape) else Modifier))
                                    Text(tr(p.en), fontSize = 11.sp, modifier = Modifier.padding(top = 4.dp))
                                }
                            }
                        }
                        else -> { Text(tr("Highest brightness"), fontSize = 13.sp, color = Color.White.copy(alpha = 0.6f))
                            Slider(maxBri, { MusicEngine.maxBrightness.value = it }, valueRange = 0.1f..1f) }
                    }
                }
            }
            // Nederst som i Hue: kilde – stor startknapp – hvor
            Row(Modifier.fillMaxWidth().glassCard(corner = 30.dp).padding(vertical = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f).clickable(enabled = !running && Build.VERSION.SDK_INT >= 29) {
                    MusicEngine.source.value = if (source == MusicSource.PHONE) MusicSource.MIC else MusicSource.PHONE
                }, horizontalAlignment = Alignment.CenterHorizontally) {
                    Box(Modifier.size(56.dp).glassCard(corner = 28.dp), contentAlignment = Alignment.Center) {
                        Icon(if (source == MusicSource.PHONE) Icons.Rounded.PhoneAndroid else Icons.Rounded.Mic, null)
                    }
                    Text(tr("SOURCE"), fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = Color.White.copy(alpha = 0.55f), modifier = Modifier.padding(top = 6.dp))
                    Text(if (source == MusicSource.PHONE) tr("The phone") else tr("Microphone"), fontSize = 12.sp)
                }
                Box(Modifier.size(96.dp).clip(CircleShape).background(if (running) Color(0xFFE53935) else Glow.accent)
                    .border(4.dp, Color.White.copy(alpha = 0.8f), CircleShape)
                    .clickable(enabled = room != null && !away) { Haptics.toggle(view, !running); if (running) MusicEngine.stop(ctx) else start() },
                    contentAlignment = Alignment.Center) {
                    Icon(if (running) Icons.Rounded.Stop else Icons.Rounded.PlayArrow, if (running) tr("Stop") else tr("Start"), Modifier.size(44.dp), tint = Color.White)
                }
                Column(Modifier.weight(1f).clickable(enabled = !running) { pickRoom = true }, horizontalAlignment = Alignment.CenterHorizontally) {
                    Box(Modifier.size(56.dp).glassCard(corner = 28.dp), contentAlignment = Alignment.Center) {
                        Icon(room?.let { Symbols.room(it.archetype, it.isZone) } ?: Icons.Rounded.Home, null)
                    }
                    Text(tr("WHERE"), fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = Color.White.copy(alpha = 0.55f), modifier = Modifier.padding(top = 6.dp))
                    Text(room?.name ?: "–", fontSize = 12.sp, maxLines = 1)
                    DropdownMenu(pickRoom, { pickRoom = false }) {
                        st.rooms.forEach { r -> DropdownMenuItem({ Text(r.name) }, { roomId = r.id; pickRoom = false }) }
                    }
                }
            }
            error?.let { Text(it, color = Color(0xFFFFB74D), fontSize = 13.sp) }
            if (away) Text(tr("Music sync only works at home, on the same network as the Bridge."), color = Color(0xFFFFB74D), fontSize = 13.sp)
            Text(tr("The sound is analysed in memory a few milliseconds at a time – nothing is recorded, stored or sent. No strobe: colours change at most about three times a second."),
                fontSize = 11.sp, color = Color.White.copy(alpha = 0.45f), textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
        }
    }
}

@Composable
private fun SyncControl(title: String, icon: ImageVector, fill: Brush?, selected: Boolean, modifier: Modifier, onClick: () -> Unit) {
    Column(modifier.clickable { onClick() }, horizontalAlignment = Alignment.CenterHorizontally) {
        Text(title.uppercase(), fontSize = 10.sp, fontWeight = FontWeight.SemiBold, color = Color.White.copy(alpha = 0.6f), maxLines = 1)
        Spacer(Modifier.height(6.dp))
        Box(Modifier.fillMaxWidth().height(52.dp).clip(CircleShape)
            .background(fill ?: Brush.linearGradient(listOf(Color.White.copy(alpha = if (selected) 0.3f else 0.14f), Color.White.copy(alpha = if (selected) 0.3f else 0.14f))))
            .then(if (selected) Modifier.border(2.dp, Color.White, CircleShape) else Modifier), contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = Color.White)
        }
    }
}
