package no.hildrehyn.glowstudio.ui

import android.app.Activity
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import no.hildrehyn.glowstudio.pro.ProStore
import no.hildrehyn.glowstudio.tr

private data class ProFeature(val icon: ImageVector, val color: Color, val title: String, val text: String)

/** Kjøpsside for Glow Studio Pro i fullskjerm. */
@Composable
fun ProDialog(onClose: () -> Unit) {
    Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false)) { ProPage(onClose) }
}

@Composable
fun ProPage(onClose: () -> Unit) {
    val ctx = LocalContext.current
    val isPro by ProStore.isPro.collectAsState()
    val active by ProStore.active.collectAsState()
    val plans by ProStore.plans.collectAsState()
    val msg by ProStore.message.collectAsState()
    var selected by remember { mutableStateOf(ProStore.YEARLY) }
    val features = listOf(
        ProFeature(Icons.Rounded.MusicNote, Color(0xFFFF6FB0), tr("Music sync"), tr("The lights follow the music in the room.")),
        ProFeature(Icons.Rounded.Bolt, Color(0xFFFFA94D), tr("Automation"), tr("Wake-up, bedtime, timers and scenes at set times – runs on the Bridge.")),
        ProFeature(Icons.Rounded.ViewInAr, Color(0xFF5CE1E6), tr("My home in 3D"), tr("Scan your rooms and see the light in 3D and AR.")),
        ProFeature(Icons.Rounded.Public, Color(0xFF7FB2FF), tr("Control from away"), tr("Control your lights when you are not home.")),
    )
    GlowBackground(listOf(Glow.accent, Color(0xFFFF6FB0))) {
        Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().verticalScroll(rememberScrollState()).padding(20.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                IconButton(onClose) { Icon(Icons.Rounded.Close, tr("Close")) }
            }
            Icon(Icons.Rounded.AutoAwesome, null, tint = Color(0xFFFFC773), modifier = Modifier.size(52.dp))
            Spacer(Modifier.height(8.dp))
            Text("Glow Studio Pro", fontSize = 32.sp, fontWeight = FontWeight.Bold)
            Text(tr("One purchase unlocks every Pro feature in Glow Studio."), color = Color.White.copy(alpha = 0.7f),
                textAlign = TextAlign.Center, modifier = Modifier.padding(top = 6.dp, bottom = 18.dp))
            if (isPro && active != null) {
                Row(Modifier.fillMaxWidth().glassCard(corner = 18.dp).padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Verified, null, tint = Color(0xFF7CF5A8))
                    Spacer(Modifier.width(10.dp))
                    Text(tr("You have Glow Studio Pro") + " · " + (if (active == ProStore.LIFETIME) tr("Forever") else tr("Subscription")),
                        color = Color(0xFF7CF5A8), fontWeight = FontWeight.SemiBold)
                }
                Spacer(Modifier.height(14.dp))
            }
            Column(Modifier.fillMaxWidth().glassCard(corner = 20.dp).padding(horizontal = 16.dp, vertical = 6.dp)) {
                features.forEach { f ->
                    Row(Modifier.padding(vertical = 10.dp), verticalAlignment = Alignment.Top) {
                        Box(Modifier.size(34.dp).clip(RoundedCornerShape(9.dp)).background(f.color), contentAlignment = Alignment.Center) {
                            Icon(f.icon, null, tint = Color.White, modifier = Modifier.size(20.dp))
                        }
                        Spacer(Modifier.width(14.dp))
                        Column {
                            Text(f.title, fontWeight = FontWeight.SemiBold)
                            Text(f.text, color = Color.White.copy(alpha = 0.65f), fontSize = 14.sp)
                        }
                    }
                }
            }
            if (!(isPro && active != null)) {
                Spacer(Modifier.height(18.dp))
                if (plans.isEmpty()) Text(tr("Google Play is not available right now. Try again later."), color = Color.White.copy(alpha = 0.6f), fontSize = 14.sp)
                plans.forEach { p ->
                    val on = selected == p.id
                    Row(Modifier.fillMaxWidth().padding(vertical = 5.dp)
                        .glassCard(tint = if (on) Glow.accent.copy(alpha = 0.18f) else null, corner = 18.dp)
                        .border(2.dp, if (on) Glow.accent else Color.Transparent, RoundedCornerShape(18.dp))
                        .clickable { selected = p.id }.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(if (on) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked, null,
                            tint = if (on) Glow.accent else Color.White.copy(alpha = 0.5f))
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(planTitle(p.id), fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
                                if (p.id == ProStore.YEARLY) Text(tr("Best value"), fontSize = 11.sp, fontWeight = FontWeight.Bold, color = Color(0xFF7CF5A8),
                                    modifier = Modifier.padding(start = 8.dp).clip(CircleShape).background(Color(0x337CF5A8)).padding(horizontal = 8.dp, vertical = 2.dp))
                            }
                            p.freeTrial?.let { Text(tr("Free trial") + " · " + isoPeriod(it), color = Color(0xFF7CF5A8), fontSize = 13.sp) }
                        }
                        Text(planPrice(p.id, p.price), fontWeight = FontWeight.SemiBold, textAlign = TextAlign.End)
                    }
                }
                Spacer(Modifier.height(12.dp))
                Button({ plans.firstOrNull { it.id == selected }?.let { (ctx as? Activity)?.let { a -> ProStore.buy(a, it) } } },
                    enabled = plans.any { it.id == selected }, modifier = Modifier.fillMaxWidth().height(54.dp), shape = CircleShape) {
                    Text(tr("Continue"), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            if (msg == "pending") Text(tr("The purchase is waiting for approval."), color = Color(0xFFFFB74D), modifier = Modifier.padding(top = 10.dp))
            TextButton({ ProStore.restore() }, Modifier.padding(top = 8.dp)) { Text(tr("Restore purchases")) }
            Text(tr("Monthly and yearly renew automatically until you cancel. You can cancel at any time in Google Play → Payments & subscriptions. Forever is a one-time purchase. Rooms, lights, scenes and the widget are always free."),
                color = Color.White.copy(alpha = 0.55f), fontSize = 12.sp, textAlign = TextAlign.Center)
            TextButton({ ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/account/subscriptions"))) }) {
                Text(tr("Manage subscriptions"), fontSize = 13.sp)
            }
        }
    }
}

private fun planTitle(id: String) = when (id) {
    ProStore.MONTHLY -> tr("Monthly")
    ProStore.YEARLY -> tr("Yearly")
    else -> tr("Forever")
}

private fun planPrice(id: String, price: String) = when (id) {
    ProStore.MONTHLY -> tr("%@ per month", price)
    ProStore.YEARLY -> tr("%@ per year", price)
    else -> tr("%@ once", price)
}

/** P7D → «7 dager», P1W → «1 uke», P1M → «1 måned». */
private fun isoPeriod(p: String): String {
    val m = Regex("P(\\d+)([DWMY])").find(p) ?: return p
    val n = m.groupValues[1].toInt()
    val unit = when (m.groupValues[2]) {
        "D" -> if (n == 1) tr("day") else tr("days")
        "W" -> if (n == 1) tr("week") else tr("weeks")
        "M" -> if (n == 1) tr("month") else tr("months")
        else -> if (n == 1) tr("year") else tr("years")
    }
    return "$n $unit"
}

/** Viser innholdet med Pro – ellers en «lås opp»-side for funksjonen. */
@Composable
fun ProGate(icon: ImageVector, color: Color, title: String, text: String, content: @Composable () -> Unit) {
    val isPro by ProStore.isPro.collectAsState()
    var show by remember { mutableStateOf(false) }
    if (isPro) { content(); return }
    GlowBackground(listOf(color, Glow.accent)) {
        Column(Modifier.fillMaxSize().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Box(Modifier.size(76.dp).clip(RoundedCornerShape(20.dp)).background(Brush.linearGradient(listOf(color, color.copy(alpha = 0.6f)))),
                contentAlignment = Alignment.Center) { Icon(icon, null, tint = Color.White, modifier = Modifier.size(40.dp)) }
            Spacer(Modifier.height(18.dp))
            Text(title, fontSize = 28.sp, fontWeight = FontWeight.Bold)
            Text(text, color = Color.White.copy(alpha = 0.7f), textAlign = TextAlign.Center, modifier = Modifier.padding(top = 8.dp, bottom = 20.dp))
            Button({ show = true }, shape = CircleShape, contentPadding = PaddingValues(horizontal = 24.dp, vertical = 14.dp)) {
                Icon(Icons.Rounded.AutoAwesome, null); Spacer(Modifier.width(8.dp)); Text(tr("Unlock with Glow Studio Pro"), fontWeight = FontWeight.SemiBold)
            }
        }
    }
    if (show) ProDialog { show = false }
}
