package no.hildrehyn.glowstudio.ui

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import no.hildrehyn.glowstudio.BuildConfig
import no.hildrehyn.glowstudio.hue.HueStore
import no.hildrehyn.glowstudio.tr

@Composable
fun SettingsScreen(store: HueStore) {
    val ctx = LocalContext.current
    val demo by store.demo.collectAsState()
    val st by store.state.collectAsState()
    var forget by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    GlowBackground(emptyList()) {
        Column(Modifier.fillMaxSize().statusBarsPadding().verticalScroll(rememberScrollState()).padding(16.dp).padding(bottom = 90.dp)) {
            Text(tr("Settings"), fontSize = 34.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 8.dp, bottom = 16.dp))
            Group(tr("Hue Bridge")) {
                SRow(Icons.Rounded.Router, if (demo) tr("Demo mode") else (store.client?.info?.ip ?: "–"),
                    tr("%lld lights", st.lights.size))
                SRow(Icons.Rounded.Refresh, tr("Refresh")) { scope.launch { store.refresh() } }
                SRow(Icons.Rounded.LinkOff, if (demo) tr("Leave demo mode") else tr("Forget this Bridge"), tint = Color(0xFFFF8A80)) {
                    if (demo) store.forget() else forget = true
                }
            }
            Group(tr("Away from home")) {
                SRow(Icons.Rounded.Public, tr("Control from anywhere"), tr("Coming to Android soon. Works on the home network now."))
            }
            Group(tr("Safety")) {
                SRow(Icons.Rounded.Warning, tr("Flashing light warning"),
                    tr("Effects and music sync can flash. Do not use if you or others are sensitive to flashing light (photosensitive epilepsy)."))
            }
            Group(tr("About")) {
                SRow(Icons.Rounded.Info, "Glow Studio ${BuildConfig.VERSION_NAME}", "Made by Hildrehyn")
                SRow(Icons.Rounded.Policy, tr("Privacy"), tr("Glow Studio talks only to your Hue Bridge on your own network. No data is collected."))
                SRow(Icons.Rounded.Copyright, tr("Philips Hue is a trademark of Signify. Glow Studio is not made by or affiliated with Signify."))
            }
        }
    }
    if (forget) AlertDialog(onDismissRequest = { forget = false }, title = { Text(tr("Forget this Bridge?")) },
        text = { Text(tr("You will need to press the button on the Bridge again to connect.")) },
        confirmButton = { TextButton({ forget = false; store.forget() }) { Text(tr("Forget")) } },
        dismissButton = { TextButton({ forget = false }) { Text(tr("Cancel")) } })
}


@Composable
private fun Group(title: String, content: @Composable ColumnScope.() -> Unit) {
    Text(title.uppercase(), fontSize = 12.sp, color = Color.White.copy(alpha = 0.5f), modifier = Modifier.padding(start = 6.dp, bottom = 6.dp))
    Column(Modifier.fillMaxWidth().glassCard(), content = content)
    Spacer(Modifier.height(20.dp))
}

@Composable
private fun SRow(icon: ImageVector, title: String, sub: String? = null, tint: Color = Color.White, onClick: (() -> Unit)? = null) {
    ListItem(
        headlineContent = { Text(title, color = tint) },
        supportingContent = sub?.let { { Text(it, color = Color.White.copy(alpha = 0.6f)) } },
        leadingContent = { Icon(icon, null, tint = tint) },
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        modifier = if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier
    )
}
