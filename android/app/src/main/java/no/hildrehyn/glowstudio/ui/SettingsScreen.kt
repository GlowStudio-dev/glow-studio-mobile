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
import no.hildrehyn.glowstudio.hue.MAX_BRIDGES
import no.hildrehyn.glowstudio.tr

@Composable
fun SettingsScreen(store: HueStore, onDevices: () -> Unit = {}, onAreas: () -> Unit = {}, onWizard: () -> Unit = {}, onLights: () -> Unit = {}) {
    val ctx = LocalContext.current
    val demo by store.demo.collectAsState()
    val st by store.state.collectAsState()
    val away by store.away.collectAsState()
    val remoteLinked by store.remoteLinked.collectAsState()
    val remoteError by store.remoteError.collectAsState()
    var forget by remember { mutableStateOf(false) }
    var forgetOther by remember { mutableStateOf<HueStore.SavedBridge?>(null) }
    val saved by store.savedBridges.collectAsState()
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
            Group(tr("Appearance")) { AppearanceCard(store) }
            Group(tr("Hue Bridge")) {
                val cur = saved.firstOrNull { it.ip == store.client?.info?.ip }
                SRow(Icons.Rounded.Router, if (demo) tr("Demo mode") else (cur?.title ?: store.client?.info?.ip ?: "–"),
                    (if (!demo) (store.client?.info?.ip ?: "") + " · " else "") + tr("%lld lights", st.lights.size))
                SRow(Icons.Rounded.Lightbulb, tr("Devices"), tr("%lld lights", st.lights.size), onClick = onDevices)
                SRow(Icons.Rounded.Tv, tr("Entertainment areas"), onClick = onAreas)
                SRow(Icons.Rounded.GridView, tr("Lights and rooms"), tr("Rename, room and zones"), onClick = onLights)
                SRow(Icons.Rounded.AutoFixHigh, tr("Light settings"), onClick = onWizard)
                SRow(Icons.Rounded.Refresh, tr("Refresh")) { scope.launch { store.refresh() } }
                SRow(Icons.Rounded.LinkOff, if (demo) tr("Leave demo mode") else tr("Forget this Bridge"), tint = Color(0xFFFF8A80)) {
                    if (demo) store.forget() else forget = true
                }
            }
            if (!demo) Group(tr("Your Bridges (%lld of %lld)", saved.size, MAX_BRIDGES)) {
                saved.filter { it.ip != store.client?.info?.ip }.forEach { b ->
                    ListItem(headlineContent = { Text(b.title) }, supportingContent = { Text(b.ip) },
                        leadingContent = { Icon(Icons.Rounded.SwapHoriz, null) },
                        trailingContent = { Row {
                            TextButton({ store.switchTo(b) }) { Text(tr("Switch to")) }
                            IconButton({ forgetOther = b }) { Icon(Icons.Rounded.Close, tr("Forget"), tint = Color(0xFFFF8A80)) }
                        } },
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent))
                }
                if (saved.size < MAX_BRIDGES) SRow(Icons.Rounded.Add, tr("Add another Bridge"),
                    tr("For example at the cabin. The Bridge you use now is remembered, and you can switch with one tap.")) { store.addBridge() }
                else SRow(Icons.Rounded.Info, tr("You already have %lld Bridges. Forget one in Settings before you add a new one.", MAX_BRIDGES))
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
            Group(tr("Feedback")) {
                SRow(Icons.Rounded.Lightbulb, tr("Suggest a feature"), tint = Color(0xFF7FD8FF)) { sendFeedback(ctx, false, isPro, demo) }
                SRow(Icons.Rounded.BugReport, tr("Report a bug"), tr("Opens an email to the developer with the app version and phone filled in. Nothing is sent until you press Send.")) {
                    sendFeedback(ctx, true, isPro, demo)
                }
            }
            Group(tr("About")) {
                SRow(Icons.Rounded.Info, "Glow Studio™ ${BuildConfig.VERSION_NAME}", "© 2026 Hildrehyn · " + tr("All rights reserved"))
                SRow(Icons.Rounded.Policy, tr("Privacy"), tr("Glow Studio talks only to your Hue Bridge on your own network. No data is collected."))
                SRow(Icons.Rounded.Copyright, tr("Philips Hue is a trademark of Signify. Glow Studio is not made by or affiliated with Signify.") + " " + tr("Hildrehyn alone is responsible for Glow Studio."))
            }
        }
    }
    forgetOther?.let { b -> AlertDialog(onDismissRequest = { forgetOther = null }, title = { Text(tr("Forget “%@”?", b.title)) },
        text = { Text(tr("You will need to press the button on the Bridge again to connect.")) },
        confirmButton = { TextButton({ forgetOther = null; store.forgetSaved(b) }) { Text(tr("Forget")) } },
        dismissButton = { TextButton({ forgetOther = null }) { Text(tr("Cancel")) } }) }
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


const val FEEDBACK_EMAIL = "hildrehyn@gmail.com"

/** Ferdig utfylt e-post til utvikleren – ingenting sendes før brukeren selv trykker Send. */
fun sendFeedback(ctx: android.content.Context, bug: Boolean, pro: Boolean, demo: Boolean) {
    val subject = (if (bug) tr("Bug in Glow Studio") else tr("Idea for Glow Studio")) + " ${BuildConfig.VERSION_NAME} (Android)"
    val intro = if (bug) tr("What happened, and what did you expect? Steps to reproduce help a lot.") else tr("What would you like to see in Glow Studio?")
    val plan = (if (pro) "Pro" else tr("Free")) + if (demo) " (demo)" else ""
    val body = intro + "\n\n\n\n---\n" + listOf(
        "Glow Studio ${BuildConfig.VERSION_NAME} · $plan",
        "Android ${android.os.Build.VERSION.RELEASE} (API ${android.os.Build.VERSION.SDK_INT}) · ${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL}",
        tr("Language") + ": " + java.util.Locale.getDefault().toLanguageTag()).joinToString("\n")
    val uri = android.net.Uri.parse("mailto:$FEEDBACK_EMAIL?subject=" + android.net.Uri.encode(subject) + "&body=" + android.net.Uri.encode(body))
    val i = android.content.Intent(android.content.Intent.ACTION_SENDTO, uri)
        .putExtra(android.content.Intent.EXTRA_EMAIL, arrayOf(FEEDBACK_EMAIL))
        .putExtra(android.content.Intent.EXTRA_SUBJECT, subject)
        .putExtra(android.content.Intent.EXTRA_TEXT, body)
    try { ctx.startActivity(i) } catch (_: android.content.ActivityNotFoundException) {
        val cm = ctx.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
        cm.setPrimaryClip(android.content.ClipData.newPlainText("e-mail", FEEDBACK_EMAIL))
        android.widget.Toast.makeText(ctx, tr("No mail app found. The address %@ is copied – paste it into your email.", FEEDBACK_EMAIL), android.widget.Toast.LENGTH_LONG).show()
    }
}
