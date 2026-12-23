package no.hildrehyn.glowstudio.ui

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import no.hildrehyn.glowstudio.hue.ColorMath
import no.hildrehyn.glowstudio.hue.HueStore
import no.hildrehyn.glowstudio.hue.Room
import no.hildrehyn.glowstudio.music.MusicEngine
import no.hildrehyn.glowstudio.music.MusicSource
import no.hildrehyn.glowstudio.tr

/** Musikk-synk for ett rom: lyd fra telefonen (Spotify, YouTube …) eller mikrofonen. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MusicSheet(store: HueStore, room: Room, onDismiss: () -> Unit) {
    val ctx = LocalContext.current
    val running by MusicEngine.running.collectAsState()
    val runningRoom by MusicEngine.roomId.collectAsState()
    val level by MusicEngine.level.collectAsState()
    val beats by MusicEngine.beats.collectAsState()
    val fast by MusicEngine.fast.collectAsState()
    val error by MusicEngine.error.collectAsState()
    val paletteId by MusicEngine.paletteId.collectAsState()
    val intensity by MusicEngine.intensity.collectAsState()
    val source by MusicEngine.source.collectAsState()
    val demo by store.demo.collectAsState()
    val away by store.away.collectAsState()
    val st by store.state.collectAsState()
    val lights = st.lightsIn(room).filter { it.hasColor }.map { it.id }
    val here = running && runningRoom == room.id

    val projection = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { r ->
        if (r.resultCode == Activity.RESULT_OK && r.data != null) MusicEngine.start(ctx, room.id, room.name, lights, demo, r.data, r.resultCode)
        else MusicEngine.error.value = tr("Glow Studio needs permission to hear the phone’s sound.")
    }
    fun go() {
        if (MusicEngine.source.value == MusicSource.PHONE && Build.VERSION.SDK_INT >= 29) {
            projection.launch(ctx.getSystemService(MediaProjectionManager::class.java).createScreenCaptureIntent())
        } else MusicEngine.start(ctx, room.id, room.name, lights, demo, null, 0)
    }
    val perms = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { res ->
        if (res[Manifest.permission.RECORD_AUDIO] == true) go()
        else MusicEngine.error.value = tr("Glow Studio needs the microphone for music sync. Turn it on in Settings → Glow Studio.")
    }
    fun start() {
        val need = mutableListOf(Manifest.permission.RECORD_AUDIO)
        if (Build.VERSION.SDK_INT >= 33) need += Manifest.permission.POST_NOTIFICATIONS
        if (ContextCompat.checkSelfPermission(ctx, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) go()
        else perms.launch(need.toTypedArray())
    }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = Color(0xFF14151C)) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                LightGlyph(Icons.Rounded.MusicNote, here, Color(0xFFFF2FB3), size = 44.dp)
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(tr("Music sync"), fontSize = 22.sp, fontWeight = FontWeight.Bold)
                    Text(room.name, color = Color.White.copy(alpha = 0.6f))
                }
            }
            // Nivåmåler
            val lv by animateFloatAsState(if (here) level else 0f, label = "lv")
            Box(Modifier.fillMaxWidth().height(10.dp).clip(RoundedCornerShape(5.dp)).background(Color(0x22FFFFFF))) {
                Box(Modifier.fillMaxHeight().fillMaxWidth(lv).background(Brush.horizontalGradient(MusicEngine.palette.map { ColorMath.hex(it) })))
            }
            if (here) Text((if (fast) tr("Hue Entertainment – fastest") else tr("Normal mode")) + " · " + tr("%lld beats", beats),
                fontSize = 12.sp, color = Color.White.copy(alpha = 0.6f))

            Text(tr("Sound from"), fontWeight = FontWeight.Medium)
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                SegmentedButton(source == MusicSource.PHONE, { MusicEngine.source.value = MusicSource.PHONE }, SegmentedButtonDefaults.itemShape(0, 2), colors = glowSeg(),
                    enabled = !here && Build.VERSION.SDK_INT >= 29, icon = {}) { Text(tr("The phone")) }
                SegmentedButton(source == MusicSource.MIC, { MusicEngine.source.value = MusicSource.MIC }, SegmentedButtonDefaults.itemShape(1, 2), colors = glowSeg(),
                    enabled = !here, icon = {}) { Text(tr("Microphone")) }
            }
            Text(if (source == MusicSource.PHONE) tr("Follows Spotify, YouTube and other apps directly – also with headphones. Some apps block this; then use the microphone.")
                 else tr("Listens to the music in the room through the microphone."), fontSize = 12.sp, color = Color.White.copy(alpha = 0.55f))

            Text(tr("Colours"), fontWeight = FontWeight.Medium)
            LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                items(MusicEngine.palettes) { p ->
                    Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.clickable { MusicEngine.paletteId.value = p.id }) {
                        Box(Modifier.size(48.dp).clip(CircleShape).background(Brush.sweepGradient(p.colors.map { ColorMath.hex(it) } + ColorMath.hex(p.colors[0])))
                            .then(if (p.id == paletteId) Modifier.border(3.dp, Color.White, CircleShape) else Modifier))
                        Text(tr(p.en), fontSize = 11.sp, modifier = Modifier.padding(top = 4.dp))
                    }
                }
            }
            Text(tr("Intensity"), fontWeight = FontWeight.Medium)
            Slider(intensity, { MusicEngine.intensity.value = it }, valueRange = 0.3f..1f)

            error?.let { Text(it, color = Color(0xFFFFB74D), fontSize = 13.sp) }
            if (away) Text(tr("Music sync only works at home, on the same network as the Bridge."), color = Color(0xFFFFB74D), fontSize = 13.sp)

            if (here) Button({ MusicEngine.stop(ctx) }, Modifier.fillMaxWidth().height(52.dp),
                colors = ButtonDefaults.buttonColors(containerColor = Color(0xFFFF5252))) { Icon(Icons.Rounded.Stop, null); Spacer(Modifier.width(8.dp)); Text(tr("Stop")) }
            else Button({ start() }, Modifier.fillMaxWidth().height(52.dp), enabled = !away && lights.isNotEmpty()) {
                Icon(Icons.Rounded.PlayArrow, null); Spacer(Modifier.width(8.dp)); Text(tr("Start"))
            }
            Text(tr("The sound is analysed in memory a few milliseconds at a time – nothing is recorded, stored or sent. No strobe: colours change at most about three times a second."),
                fontSize = 11.sp, color = Color.White.copy(alpha = 0.45f))
        }
    }
}
