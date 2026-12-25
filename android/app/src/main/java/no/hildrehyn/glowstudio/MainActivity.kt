package no.hildrehyn.glowstudio

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.background
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import kotlinx.coroutines.launch
import no.hildrehyn.glowstudio.hue.HueStore
import no.hildrehyn.glowstudio.ui.*

class MainActivity : ComponentActivity() {
    private val store: HueStore by viewModels()

    /** Svar fra Philips-innloggingen (glowstudio://hue-auth?code=...). */
    private fun handleLink(i: Intent?) {
        val u = i?.data ?: return
        if (u.scheme == "glowstudio" && u.host == "hue-auth") { store.finishRemote(u); i.data = null }
        // QR-koden fra PC-en (Innstillinger → Koble til mobil) åpnes med kameraet og kobler til Glow Sync
        if (u.scheme == "glowstudio" && u.host == "pair") { no.hildrehyn.glowstudio.plan.GlowSync.pendingPair.value = u.toString(); i.data = null }
    }

    override fun onStop() {
        super.onStop()
        lifecycleScope.launch { no.hildrehyn.glowstudio.widget.GlowWidget.refreshAll(applicationContext) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleLink(intent)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        no.hildrehyn.glowstudio.ui.Appearance.load(this)
        I18n.load(this, intent.getStringExtra("lang"))   // «lang» brukes bare til butikkbilder i CI
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT))
        // Demo og skjermbilder i CI: adb shell am start ... --ez demo true --es tab scenes --es room r1 --es light l1 --es sub studio
        val demo = intent.getBooleanExtra("demo", false)
        if (demo) store.startDemo()
        no.hildrehyn.glowstudio.pro.ProStore.init(this, demo)
        handleLink(intent)
        lifecycleScope.launch { repeatOnLifecycle(Lifecycle.State.STARTED) { store.resume() } }

        setContent {
            GlowTheme {
                val connected by store.connected.collectAsState()
                val adding by store.adding.collectAsState()
                if (!connected || adding) ConnectScreen(store)
                else App(store, intent.getStringExtra("tab"), intent.getStringExtra("room"), intent.getStringExtra("light"), intent.getStringExtra("sub"), intent.getBooleanExtra("music", false),
                    intent.getBooleanExtra("plan3d", false), intent.getBooleanExtra("walk", false))
            }
        }
    }
}

@Composable
fun App(store: HueStore, startTab: String?, startRoom: String?, startLight: String?, startSub: String?, startMusic: Boolean = false,
        startPlan3D: Boolean = false, startWalk: Boolean = false) {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    val demo by store.demo.collectAsState()
    val home = remember(demo) { no.hildrehyn.glowstudio.plan.HomeStore(ctx).also { if (demo) it.loadDemo() } }
    val nav = rememberNavController()
    val entry by nav.currentBackStackEntryAsState()
    val route = entry?.destination?.route ?: "home"
    val tabs = listOf(Triple("home", Icons.Rounded.Home, "Home"), Triple("scenes", Icons.Rounded.AutoAwesome, "Scenes"), Triple("automation", Icons.Rounded.Bolt, "Automation tab"), Triple("plan", Icons.Rounded.ViewInAr, "My home"), Triple("settings", Icons.Rounded.Settings, "Settings"))
    LaunchedEffect(Unit) {
        when (startTab) { "scenes", "plan", "automation", "settings", "sync" -> nav.navigate(startTab) }
        startRoom?.let { nav.navigate("room/$it") }
        startSub?.let { nav.navigate(it) }
    }
    Scaffold(
        containerColor = Glow.bg,
        bottomBar = {
            if (route in tabs.map { it.first } + "sync") NavigationBar(containerColor = Color(0xF0101118)) {
                tabs.forEach { (r, icon, label) ->
                    NavigationBarItem(selected = route == r, icon = { Icon(icon, null) }, label = { Text(tr(label), maxLines = 1, softWrap = false, fontSize = 10.5.sp, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) },
                        onClick = { nav.navigate(r) { popUpTo("home") { saveState = true }; launchSingleTop = true; restoreState = true } })
                }
            }
        }
    ) { pad ->
        Box(Modifier.fillMaxSize()) {
        NavHost(nav, "home", Modifier.padding(bottom = pad.calculateBottomPadding())) {
            composable("home") { HomeScreen(store, { nav.navigate("scenes") }) { nav.navigate("room/${it.id}") } }
            composable("sync") { ProGate(Icons.Rounded.MusicNote, Color(0xFFFF6FB0), tr("Music sync"), tr("The lights follow the music in the room.")) { SyncScreen(store) } }
            composable("room/{id}") { e ->
                val id = e.arguments?.getString("id") ?: return@composable
                RoomScreen(store, id, if (id == startRoom) startLight else null, id == startRoom && startMusic) { nav.popBackStack() }
            }
            composable("scenes") { ScenesScreen(store, { nav.navigate("studio") }, { nav.navigate("templates") }) }
            composable("studio") { StudioScreen(store) { nav.popBackStack() } }
            composable("templates") { TemplatesScreen(store) { nav.popBackStack() } }
            composable("plan") { ProGate(Icons.Rounded.ViewInAr, Color(0xFF5CE1E6), tr("My home in 3D"), tr("Scan your rooms and see the light in 3D and AR.")) { no.hildrehyn.glowstudio.plan.PlanScreen(store, home, startPlan3D, startWalk) } }
            composable("automation") { ProGate(Icons.Rounded.Bolt, Color(0xFFFFA94D), tr("Automation"), tr("Wake-up, bedtime, timers and scenes at set times – runs on the Bridge.")) { AutomationScreen(store) } }
            composable("settings") { SettingsScreen(store, { nav.navigate("devices") }, { nav.navigate("areas") }, { nav.navigate("wizard") }, { nav.navigate("lights") }) }
            composable("lights") { LightsAndRoomsScreen(store) { nav.popBackStack() } }
            composable("wizard") { LampWizardScreen(store) { nav.popBackStack() } }
            composable("devices") { DevicesScreen(store) { nav.popBackStack() } }
            composable("areas") { EntertainmentScreen(store) { nav.popBackStack() } }
        }
        // Liten tekst nederst når appen kobler til Hue Bridge
        val link by store.link.collectAsState()
        val demo by store.demo.collectAsState()
        androidx.compose.animation.AnimatedVisibility(link != null && !demo,
            Modifier.align(Alignment.BottomCenter).padding(bottom = pad.calculateBottomPadding() + 10.dp),
            enter = androidx.compose.animation.fadeIn() + androidx.compose.animation.slideInVertically { it },
            exit = androidx.compose.animation.fadeOut() + androidx.compose.animation.slideOutVertically { it }) {
            val l = link
            Row(Modifier.clip(androidx.compose.foundation.shape.RoundedCornerShape(50)).background(Color(0xE61E2030))
                .padding(horizontal = 12.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                when {
                    l?.problem == true -> Icon(Icons.Rounded.Warning, null, tint = Color(0xFFFFB74D), modifier = Modifier.size(14.dp))
                    l?.busy == true -> CircularProgressIndicator(Modifier.size(12.dp), strokeWidth = 1.5.dp, color = Color.White)
                    else -> Icon(Icons.Rounded.CheckCircle, null, tint = Color(0xFF4ADE80), modifier = Modifier.size(14.dp))
                }
                Spacer(Modifier.width(8.dp))
                Text(l?.text ?: "", fontSize = 12.sp, color = Color.White, maxLines = 1)
            }
        }
        }
    }
}
