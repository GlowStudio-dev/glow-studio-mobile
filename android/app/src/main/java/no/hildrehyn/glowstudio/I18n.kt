package no.hildrehyn.glowstudio

import android.content.Context
import org.json.JSONObject
import java.util.Locale

/** Oversettelser: samme tekster som iPhone-appen (engelsk nøkkel -> språk). %@ og %lld fylles inn i rekkefølge. */
object I18n {
    private var map: Map<String, String> = emptyMap()

    fun load(ctx: Context, force: String? = null) {
        val loc = Locale.getDefault()
        val lang = force ?: when {
            loc.language == "pt" && loc.country == "BR" -> "pt-BR"
            loc.language in listOf("nb", "no", "nn") -> "nb"
            else -> loc.language
        }
        map = try {
            val text = ctx.assets.open("i18n/$lang.json").bufferedReader().readText()
            val o = JSONObject(text)
            o.keys().asSequence().associateWith { o.getString(it) }
        } catch (_: Exception) { emptyMap() }
    }

    fun t(key: String, vararg args: Any): String {
        var s = map[key] ?: key
        for (a in args) {
            val i = listOf("%@", "%lld", "%d").map { s.indexOf(it) to it }.filter { it.first >= 0 }.minByOrNull { it.first } ?: break
            s = s.replaceRange(i.first, i.first + i.second.length, a.toString())
        }
        return s
    }
}

fun tr(key: String, vararg args: Any) = I18n.t(key, *args)
