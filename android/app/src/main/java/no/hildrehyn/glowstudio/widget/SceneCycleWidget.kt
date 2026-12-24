package no.hildrehyn.glowstudio.widget

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.*
import androidx.glance.action.ActionParameters
import androidx.glance.action.clickable
import androidx.glance.appwidget.*
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.layout.*
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import no.hildrehyn.glowstudio.I18n
import no.hildrehyn.glowstudio.hue.HueClient
import no.hildrehyn.glowstudio.hue.HueDirect
import no.hildrehyn.glowstudio.hue.json
import no.hildrehyn.glowstudio.tr

/** Widget: trykk for å bla mellom opptil fire scener i et rom. Pilen bytter rom. */
class SceneCycleWidget : GlanceAppWidget() {
    override val sizeMode = SizeMode.Exact

    data class Info(val room: String, val scenes: List<Pair<String, String>>, val index: Int)

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        I18n.load(context)
        val info = runCatching { HueDirect.client(context)?.let { load(context, it) } }.getOrNull()
        provideContent { Content(info) }
    }

    @Composable
    private fun Content(info: Info?) {
        val accent = Color(0xFF7C6CFF)
        Column(GlanceModifier.fillMaxSize().background(ColorProvider(Color(0xFF111219))).cornerRadius(22.dp).padding(12.dp)) {
            if (info == null || info.scenes.isEmpty()) {
                Text(tr("Open Glow Studio to connect."), style = TextStyle(color = ColorProvider(Color(0xAAFFFFFF)), fontSize = 12.sp))
                return@Column
            }
            Row(GlanceModifier.fillMaxWidth().clickable(actionRunCallback<NextRoom>()), verticalAlignment = Alignment.CenterVertically) {
                Text("✦ " + info.room, GlanceModifier.defaultWeight(), maxLines = 1,
                    style = TextStyle(color = ColorProvider(Color.White), fontWeight = FontWeight.Bold, fontSize = 13.sp))
                Text("›", style = TextStyle(color = ColorProvider(Color(0xAAFFFFFF)), fontSize = 18.sp))
            }
            Column(GlanceModifier.fillMaxWidth().defaultWeight().clickable(actionRunCallback<NextScene>()), verticalAlignment = Alignment.Bottom) {
                Text(info.scenes[info.index].second, maxLines = 2,
                    style = TextStyle(color = ColorProvider(Color.White), fontWeight = FontWeight.Bold, fontSize = 18.sp))
                Spacer(GlanceModifier.height(6.dp))
                Row {
                    info.scenes.indices.forEach { i ->
                        Box(GlanceModifier.size(7.dp).cornerRadius(4.dp)
                            .background(ColorProvider(if (i == info.index) accent else Color(0x55FFFFFF)))) {}
                        Spacer(GlanceModifier.width(5.dp))
                    }
                }
                Text(tr("Tap for the next scene"), style = TextStyle(color = ColorProvider(Color(0x88FFFFFF)), fontSize = 11.sp))
            }
        }
    }

    companion object {
        fun prefs(ctx: Context) = ctx.getSharedPreferences("glow_scene_widget", Context.MODE_PRIVATE)

        suspend fun rooms(c: HueClient) = HueDirect.rooms(c)

        suspend fun load(ctx: Context, c: HueClient): Info? {
            val rooms = rooms(c)
            if (rooms.isEmpty()) return null
            val p = prefs(ctx)
            val room = rooms.firstOrNull { it.id == p.getString("room", null) } ?: rooms.first()
            val scenes = c.get("scene").filter { it.optJSONObject("group")?.optString("rid") == room.id }
                .map { it.optString("id") to (it.optJSONObject("metadata")?.optString("name") ?: "") }
                .sortedBy { it.second }.take(4)
            val idx = if (scenes.isEmpty()) 0 else p.getInt("idx_" + room.id, 0) % scenes.size
            return Info(room.name, scenes, idx)
        }
    }
}

class NextScene : ActionCallback {
    override suspend fun onAction(context: Context, glanceId: GlanceId, parameters: ActionParameters) {
        val c = HueDirect.client(context) ?: return
        val rooms = SceneCycleWidget.rooms(c)
        val p = SceneCycleWidget.prefs(context)
        val room = rooms.firstOrNull { it.id == p.getString("room", null) } ?: rooms.firstOrNull() ?: return
        val scenes = c.get("scene").filter { it.optJSONObject("group")?.optString("rid") == room.id }
            .sortedBy { it.optJSONObject("metadata")?.optString("name") ?: "" }.take(4)
        if (scenes.isEmpty()) return
        val next = (p.getInt("idx_" + room.id, 0) + 1) % scenes.size
        p.edit().putInt("idx_" + room.id, next).apply()
        runCatching { c.put("scene", scenes[next].optString("id"), json("recall" to json("action" to "active"))) }
        SceneCycleWidget().update(context, glanceId)
    }
}

class NextRoom : ActionCallback {
    override suspend fun onAction(context: Context, glanceId: GlanceId, parameters: ActionParameters) {
        val c = HueDirect.client(context) ?: return
        val rooms = SceneCycleWidget.rooms(c)
        if (rooms.isEmpty()) return
        val p = SceneCycleWidget.prefs(context)
        val i = rooms.indexOfFirst { it.id == p.getString("room", null) }
        p.edit().putString("room", rooms[(i + 1).mod(rooms.size)].id).apply()
        SceneCycleWidget().update(context, glanceId)
    }
}

class SceneCycleWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = SceneCycleWidget()
}
