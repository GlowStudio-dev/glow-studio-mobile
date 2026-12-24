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
import no.hildrehyn.glowstudio.hue.HueRemote
import no.hildrehyn.glowstudio.hue.HueStore
import no.hildrehyn.glowstudio.tr

@Composable
fun SettingsScreen(store: HueStore, onDevices: () -> Unit = {}, onAreas: () -> Unit = {}) {
    val ctx = LocalContext.current
    val demo by store.demo.collectAsState()
    val st by store.state.collectAsState()
    val away by store.away.collectAsState()
    val remoteLinked by store.remoteLinked.collectAsState()
    val remoteError by store.remoteError.collectAsState()
    var forget by remember { mutableStateOf(false) }
    var showPro by remember { mutableStateOf(false) }
    val isPro by no.hildrehyn.glowstudio.pro.ProStore.isPro.collectAsState()
    val scope = rememberCoroutineScope()
    if (showPro) ProDialog { showPro = false }
    GlowBackground(emptyList()) {
        Column(Modifier.fillMaxSize().statusBarsPadding().verticalScroll(rememberScrollState()).padding(16.dp).padding(bottom = 90.dp)) {
            Text(tr("Settings"), fontSize = 34.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 8.dp, bottom = 16.dp))
            Group("Glow Studio Pro") {
                SRow(Icons.Rounded.AutoAwesome, "Glow Studio Pro", if (isPro) tr("Active") else tr("Unlock everything"),
                    tint = Color(0xFFFFC773)) { showPro = true }
            }
            Group(tr("Hue Bridge")) {
                SRow(Icons.Rounded.Router, if (demo) tr("Demo mode") else (store.client?.info?.ip ?: "–"),
                    tr("%lld lights", st.lights.size))
                SRow(Icons.Rounded.Lightbulb, tr("Devices"), tr("%lld lights", st.lights.size), onClick = onDevices)
                SRow(Icons.Rounded.Tv, tr("Entertainment areas"), onClick = onAreas)
                SRow(Icons.Rounded.Refresh, tr("Refresh")) { scope.launch { store.refresh() } }
                SRow(Icons.Rounded.LinkOff, if (demo) tr("Leave demo mode") else tr("Forget this Bridge"), tint = Color(0xFFFF8A80)) {
                    if (demo) store.forget() else forget = true
                }
            }
            if (!demo) Group(tr("Away from home")) {
                if (remoteLinked) {
                    SRow(if (away) Icons.Rounded.Public else Icons.Rounded.Home, tr("Control from away"),
                        if (away) tr("Via your Hue account") else tr("At home now"), tint = if (away) Color(0xFF7FB2FF) else Color(0xFF7CF5A8))
                    SRow(Icons.Rounded.LinkOff, tr("Turn off control from away"), tint = Color(0xFFFF8A80)) { store.unlinkRemote() }
                } else {
                    SRow(Icons.Rounded.Public, tr("Control from away"),
                        tr("Off by default. When you turn it on, you sign in with your own Hue account on Philips’ page, and Glow Studio can control your lights when you’re not home. At home, Glow Studio still talks directly to the Bridge. Music and screen sync only work at home."),
                        onClick = if (HueRemote.isConfigured) ({ if (isPro) store.signInRemote(ctx) else showPro = true }) else null)
                }
                remoteError?.let { e ->
                    Text(remoteErrorText(e), color = Color(0xFFFFB74D), fontSize = 13.sp, modifier = Modifier.padding(16.dp, 0.dp, 16.dp, 12.dp))
                }
            }
            Group(tr("Safety")) {
                SRow(Icons.Rounded.Warning, tr("Flashing light warning"),
                    tr("Effects and music sync can flash. Do not use if you or others are sensitive to flashing light (photosensitive epilepsy)."))
            }
            Group(tr("About")) {
                SRow(Icons.Rounded.Info, "Glow Studio™ ${BuildConfig.VERSION_NAME}", "© 2026 Hildrehyn · " + tr("All rights reserved"))
                SRow(Icons.Rounded.Policy, tr("Privacy"), tr("Glow Studio talks only to your Hue Bridge on your own network. No data is collected."))
                SRow(Icons.Rounded.Copyright, tr("Philips Hue is a trademark of Signify. Glow Studio is not made by or affiliated with Signify.") + " " + tr("Hildrehyn alone is responsible for Glow Studio."))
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

private fun remoteErrorText(e: String) = when {
    e == "denied" -> tr("Access was not granted in the Hue account.")
    e == "not_configured" -> tr("Control from away isn’t available in this version.")
    else -> tr("Couldn’t connect via the Hue account (%@).", e)
}
