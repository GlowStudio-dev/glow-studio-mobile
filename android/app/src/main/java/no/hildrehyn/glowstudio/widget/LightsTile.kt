package no.hildrehyn.glowstudio.widget

import android.graphics.drawable.Icon
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import kotlinx.coroutines.*
import no.hildrehyn.glowstudio.R
import no.hildrehyn.glowstudio.hue.HueDirect
import no.hildrehyn.glowstudio.I18n
import no.hildrehyn.glowstudio.tr

/** Knapp i Hurtiginnstillinger: viser om noen lys er på, og slår alle av eller på. */
class LightsTile : TileService() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    override fun onStartListening() {
        super.onStartListening()
        I18n.load(this)
        scope.launch { update() }
    }

    override fun onClick() {
        super.onClick()
        val t = qsTile ?: return
        val turnOn = t.state != Tile.STATE_ACTIVE
        t.state = if (turnOn) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE; t.updateTile()
        scope.launch {
            runCatching {
                val c = HueDirect.client(this@LightsTile) ?: return@runCatching
                val (gl, _) = HueDirect.homeGroup(c) ?: return@runCatching
                HueDirect.setGroup(c, gl, turnOn)
            }
            delay(800); update()
            GlowWidget.refreshAll(this@LightsTile)
        }
    }

    private suspend fun update() {
        val t = qsTile ?: return
        val on = runCatching { HueDirect.client(this)?.let { HueDirect.homeGroup(it)?.second } }.getOrNull()
        t.label = tr("Lights")
        t.icon = Icon.createWithResource(this, R.drawable.ic_bulb)
        t.state = when (on) { true -> Tile.STATE_ACTIVE; false -> Tile.STATE_INACTIVE; null -> Tile.STATE_UNAVAILABLE }
        if (android.os.Build.VERSION.SDK_INT >= 29) t.subtitle = when (on) { true -> tr("On"); false -> tr("Off"); null -> tr("No Bridge") }
        t.updateTile()
    }

    override fun onDestroy() { scope.cancel(); super.onDestroy() }
}
