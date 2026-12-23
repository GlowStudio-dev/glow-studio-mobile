package no.hildrehyn.glowstudio.widget

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.*
import androidx.glance.action.ActionParameters
import androidx.glance.action.actionParametersOf
import androidx.glance.action.clickable
import androidx.glance.appwidget.*
import androidx.glance.appwidget.lazy.LazyColumn
import androidx.glance.appwidget.lazy.items
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.layout.*
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import no.hildrehyn.glowstudio.I18n
import no.hildrehyn.glowstudio.MainActivity
import no.hildrehyn.glowstudio.R
import no.hildrehyn.glowstudio.hue.HueDirect
import no.hildrehyn.glowstudio.tr

/** Widget på hjemskjermen: rommene med av/på, som på iPhone. */
class GlowWidget : GlanceAppWidget() {
    override val sizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        I18n.load(context)
        val rooms = runCatching { HueDirect.client(context)?.let { HueDirect.rooms(it) } }.getOrNull()
        provideContent { Content(rooms) }
    }

    @Composable
    private fun Content(rooms: List<HueDirect.RoomState>?) {
        val bg = ColorProvider(Color(0xFF111219))
        Column(GlanceModifier.fillMaxSize().background(bg).cornerRadius(22.dp).padding(12.dp)) {
            Row(GlanceModifier.fillMaxWidth().clickable(actionStartActivity(MainActivity::class.java)), verticalAlignment = Alignment.CenterVertically) {
                Image(ImageProvider(R.drawable.ic_bulb), null, GlanceModifier.size(16.dp))
                Spacer(GlanceModifier.width(6.dp))
                Text("Glow Studio", style = TextStyle(color = ColorProvider(Color.White), fontWeight = FontWeight.Bold, fontSize = 14.sp))
            }
            Spacer(GlanceModifier.height(8.dp))
            when {
                rooms == null -> Text(tr("Could not reach the Bridge."), style = TextStyle(color = ColorProvider(Color(0xAAFFFFFF)), fontSize = 12.sp))
                rooms.isEmpty() -> Text(tr("Open Glow Studio to connect."), style = TextStyle(color = ColorProvider(Color(0xAAFFFFFF)), fontSize = 12.sp))
                else -> LazyColumn {
                    items(rooms.size) { i ->
                        val r = rooms[i]
                        Row(GlanceModifier.fillMaxWidth().padding(vertical = 3.dp)
                            .background(ColorProvider(if (r.on) Color(0x33FFC773) else Color(0x14FFFFFF))).cornerRadius(14.dp)
                            .padding(horizontal = 12.dp, vertical = 9.dp)
                            .clickable(actionRunCallback<ToggleRoom>(actionParametersOf(GroupKey to r.grouped, OnKey to !r.on))),
                            verticalAlignment = Alignment.CenterVertically) {
                            Text(r.name, GlanceModifier.defaultWeight(),
                                style = TextStyle(color = ColorProvider(Color.White), fontWeight = FontWeight.Medium, fontSize = 13.sp), maxLines = 1)
                            Text(if (r.on) "${r.bri.toInt()} %" else tr("Off"),
                                style = TextStyle(color = ColorProvider(if (r.on) Color(0xFFFFC773) else Color(0x99FFFFFF)), fontSize = 12.sp))
                        }
                    }
                }
            }
        }
    }

    companion object {
        val GroupKey = ActionParameters.Key<String>("gl")
        val OnKey = ActionParameters.Key<Boolean>("on")
        suspend fun refreshAll(ctx: Context) = runCatching { GlowWidget().updateAll(ctx) }
    }
}

class ToggleRoom : ActionCallback {
    override suspend fun onAction(context: Context, glanceId: GlanceId, parameters: ActionParameters) {
        val gl = parameters[GlowWidget.GroupKey] ?: return
        val on = parameters[GlowWidget.OnKey] ?: return
        runCatching { HueDirect.client(context)?.let { HueDirect.setGroup(it, gl, on) } }
        GlowWidget().update(context, glanceId)
    }
}

class GlowWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = GlowWidget()
}
