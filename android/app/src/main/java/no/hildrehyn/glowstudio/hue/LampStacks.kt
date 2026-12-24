package no.hildrehyn.glowstudio.hue

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import org.json.JSONArray
import org.json.JSONObject

/**
 * Lamper lagt «oppå hverandre»: en stabel styres som én lampe (av/på, lysstyrke, farge).
 * Lagres på denne enheten, per rom – samme oppførsel som i iPhone-appen.
 */
object LampStacks {
    val data = MutableStateFlow<Map<String, List<List<String>>>>(emptyMap())
    private var prefs: android.content.SharedPreferences? = null

    fun init(ctx: Context) {
        if (prefs != null) return
        prefs = ctx.getSharedPreferences("lamp_stacks", Context.MODE_PRIVATE)
        val o = runCatching { JSONObject(prefs!!.getString("stacks", "{}")!!) }.getOrDefault(JSONObject())
        data.value = o.keys().asSequence().associateWith { k ->
            val a = o.optJSONArray(k) ?: JSONArray()
            (0 until a.length()).mapNotNull { i -> a.optJSONArray(i)?.let { g -> (0 until g.length()).map { g.optString(it) } } }
        }
    }

    private fun save() {
        val o = JSONObject()
        data.value.forEach { (k, v) -> o.put(k, JSONArray(v.map { JSONArray(it) })) }
        prefs?.edit()?.putString("stacks", o.toString())?.apply()
    }

    fun stacks(room: String, existing: Set<String>) =
        data.value[room].orEmpty().map { g -> g.filter { it in existing } }.filter { it.size >= 2 }

    fun merge(ids: List<String>, room: String) {
        val list = data.value[room].orEmpty().toMutableList()
        val group = mutableListOf<String>()
        for (id in ids) {
            if (id in group) continue
            val i = list.indexOfFirst { id in it }
            if (i >= 0) { list[i].forEach { if (it !in group) group += it }; list.removeAt(i) } else group += id
        }
        if (group.size < 2) return
        list += group.toList()
        data.value = data.value + (room to list)
        save()
    }

    fun split(ids: List<String>, room: String) {
        data.value = data.value + (room to data.value[room].orEmpty().filter { it.toSet() != ids.toSet() })
        save()
    }

    fun remove(id: String, room: String) {
        data.value = data.value + (room to data.value[room].orEmpty().map { g -> g.filter { it != id } }.filter { it.size >= 2 })
        save()
    }
}
