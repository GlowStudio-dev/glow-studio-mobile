package no.hildrehyn.glowstudio.hue

import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import kotlin.math.abs

/**
 * Hold scener med samme navn like – samme regler som PC-appen (scene_sync.py) og iPhone-appen.
 * Har du «Hvile» i både «1. etasje» og «Stue», lyser lampene de har felles likt. Endrer du den ene
 * (her, på PC-en eller i Hue-appen), følger de andre med. Den som er endret, kjennes igjen på et
 * fingeravtrykk vi husker fra forrige gang. Første gang brukes scenen med flest lamper.
 */
object SceneSync {
    data class Change(val id: String, val body: JSONObject)

    fun fold(s: String) = java.text.Normalizer.normalize(s.trim().lowercase(), java.text.Normalizer.Form.NFD).replace(Regex("\\p{Mn}+"), "")

    fun actions(s: JSONObject): Map<String, JSONObject> = (s.optJSONArray("actions") ?: JSONArray()).objs().mapNotNull { a ->
        val lid = a.optJSONObject("target")?.optString("rid") ?: return@mapNotNull null
        lid to (a.optJSONObject("action") ?: JSONObject())
    }.toMap()

    /** JSON med sorterte nøkler, så samme innhold gir samme fingeravtrykk. */
    private fun canon(v: Any?): String = when (v) {
        null, JSONObject.NULL -> "null"
        is JSONObject -> v.keys().asSequence().sorted().joinToString(",", "{", "}") { JSONObject.quote(it) + ":" + canon(v.opt(it)) }
        is JSONArray -> (0 until v.length()).joinToString(",", "[", "]") { canon(v.opt(it)) }
        is String -> JSONObject.quote(v)
        is Number -> if (v.toDouble() == Math.floor(v.toDouble()) && abs(v.toDouble()) < 1e15) v.toLong().toString() else v.toString()
        else -> v.toString()
    }

    fun fingerprint(s: JSONObject): String {
        val acts = actions(s).toSortedMap().entries.joinToString(",", "[", "]") { "[" + JSONObject.quote(it.key) + "," + canon(it.value) + "]" }
        val txt = "[" + acts + "," + canon(s.opt("palette")) + "," + canon(s.opt("speed")) + "]"
        return MessageDigest.getInstance("SHA-256").digest(txt.toByteArray()).take(8).joinToString("") { "%02x".format(it) }
    }

    fun same(a: JSONObject, b: JSONObject): Boolean {
        val onA = a.optJSONObject("on")?.optBoolean("on", true) ?: true
        val onB = b.optJSONObject("on")?.optBoolean("on", true) ?: true
        if (onA != onB) return false
        if (!onA) return true
        val ba = a.optJSONObject("dimming")?.optDouble("brightness"); val bb = b.optJSONObject("dimming")?.optDouble("brightness")
        if (ba != null && bb != null && !ba.isNaN() && !bb.isNaN() && abs(ba - bb) > 3) return false
        val xa = a.optJSONObject("color")?.optJSONObject("xy"); val xb = b.optJSONObject("color")?.optJSONObject("xy")
        if ((xa == null) != (xb == null)) return false
        if (xa != null && xb != null && (abs(xa.optDouble("x") - xb.optDouble("x")) > 0.012 || abs(xa.optDouble("y") - xb.optDouble("y")) > 0.012)) return false
        val ma = a.optJSONObject("color_temperature")?.optDouble("mirek"); val mb = b.optJSONObject("color_temperature")?.optDouble("mirek")
        if ((ma == null) != (mb == null)) return false
        if (ma != null && mb != null && abs(ma - mb) > 8) return false
        return true
    }

    /** Tilpasser en innstilling til lampa (har farge, har hvittone). Gradient og effekter tas bort. */
    fun fit(action: JSONObject, cap: Pair<Boolean, Boolean>?): JSONObject {
        val a = JSONObject()
        for (k in listOf("on", "dimming", "color", "color_temperature")) action.opt(k)?.let { a.put(k, it) }
        if (cap == null) return a
        if (a.has("color") && !cap.first) { a.remove("color"); if (cap.second) a.put("color_temperature", json("mirek" to 370)) }
        if (a.has("color_temperature") && !cap.second) a.remove("color_temperature")
        return a
    }

    /** Scener med samme navn holdes like: felles lamper får samme innstilling, farger deles aldri ut «etter tur» (se [changes]). */
    fun plan(scenes: List<JSONObject>, snapshot: Map<String, String>, lastUsed: Map<String, Long> = emptyMap(),
             caps: Map<String, Pair<Boolean, Boolean>> = emptyMap(), preferred: String? = null): List<Change> {
        val out = mutableListOf<Change>()
        val groups = scenes.groupBy { fold(it.optJSONObject("metadata")?.optString("name") ?: "") }.filterKeys { it.isNotEmpty() }
        for (group in groups.values) {
            if (group.size < 2) continue
            val acts = group.associate { it.optString("id") to actions(it) }
            // scenen du nettopp lagret er alltid fasit – ellers kunne en annen «endret» scene skrive over det du lagret
            val mine = group.firstOrNull { it.optString("id") == preferred }
            if (mine != null) { out += changes(mine, group, acts, caps); continue }
            val changed = group.filter { s -> snapshot[s.optString("id")]?.let { it != fingerprint(s) } ?: false }
            val pool = changed.ifEmpty { group }
            // flest lamper; ved likt antall avgjør scene-ID – likt i alle appene, så de aldri velger hver sin kilde
            val src = pool.maxWith(compareBy<JSONObject>({ acts[it.optString("id")]?.size ?: 0 }, { it.optString("id") }))
            // Kilden bestemmes likt i alle appene, og er gruppen alt lik kilden, blir det ingen endringer – så PC og
            // telefon retter ikke på hverandre i ring. Før holdt det at én hvilken som helst scene «stemte» (Stue mot
            // sonen), og da ble det ikke oppdaget at sonen hadde andre farger i gangen enn rommet Gang.
            out += changes(src, group, acts, caps)
        }
        return out
    }

    /** Romsligere enn [same]: varmhvitt 2058 K og 2203 K, eller 55 % og 60 %, regnes som samme «hovedfarge». */
    fun near(a: JSONObject, b: JSONObject): Boolean {
        val onA = a.optJSONObject("on")?.optBoolean("on", true) ?: true
        val onB = b.optJSONObject("on")?.optBoolean("on", true) ?: true
        if (onA != onB) return false
        if (!onA) return true
        val ba = a.optJSONObject("dimming")?.optDouble("brightness"); val bb = b.optJSONObject("dimming")?.optDouble("brightness")
        if (ba != null && bb != null && !ba.isNaN() && !bb.isNaN() && abs(ba - bb) > 10) return false
        val xa = a.optJSONObject("color")?.optJSONObject("xy"); val xb = b.optJSONObject("color")?.optJSONObject("xy")
        val ma = a.optJSONObject("color_temperature")?.optDouble("mirek"); val mb = b.optJSONObject("color_temperature")?.optDouble("mirek")
        if (xa != null && xb != null) return abs(xa.optDouble("x") - xb.optDouble("x")) <= 0.03 && abs(xa.optDouble("y") - xb.optDouble("y")) <= 0.03
        if (ma != null && mb != null && xa == null && xb == null) return abs(ma - mb) <= 40
        return (xa == null) == (xb == null) && (ma == null) == (mb == null)
    }

    /** Innstillingen minst 70 % av lampene har (omtrent) – ellers null (flerfarget scene, f.eks. Fest). */
    fun mainAction(vals: List<JSONObject>): JSONObject? {
        var best: JSONObject? = null; var nBest = 0
        for (v in vals) { val n = vals.count { near(v, it) }; if (n > nBest) { best = v; nBest = n } }
        return if (vals.isNotEmpty() && nBest >= 0.7 * vals.size) best else null
    }

    /** Innstillingen flest lamper har (ved likt antall: lampen med lavest ID). */
    fun commonAction(vals: List<JSONObject>): JSONObject? {
        var best: JSONObject? = null; var nBest = 0
        for (v in vals) { val n = vals.count { same(v, it) }; if (n > nBest) { best = v; nBest = n } }
        return best
    }

    /** Hva som må endres for at de andre scenene skal bli lik [src]. Paletten kopieres ikke (Bridge skriver den om). */
    fun changes(src: JSONObject, group: List<JSONObject>, acts: Map<String, Map<String, JSONObject>>,
                caps: Map<String, Pair<Boolean, Boolean>>): List<Change> {
        val sid = src.optString("id"); val sa = acts[sid] ?: return emptyList()
        val order = sa.keys.sorted().mapNotNull { sa[it] }
        val main = mainAction(order); val common = commonAction(order)
        val out = mutableListOf<Change>()
        for (t in group) {
            val tid = t.optString("id"); if (tid == sid) continue
            val ta = acts[tid]?.toMutableMap() ?: continue
            var diff = false
            // Deler scenene lamper (rom i en sone), røres de andre lampene ikke. Uten felles lamper: har kilden én
            // hovedfarge, får lampene den (målrommets eget unntak beholdes); er kilden flerfarget (Fest), beholder
            // lampene farger kilden har, ellers fargen flest har. Aldri «etter tur» – da kunne en lampe i gangen
            // få Ensis ups lilla. Samme regel som PC og iPhone.
            val shares = ta.keys.any { it in sa }
            val tmain = mainAction(ta.keys.sorted().mapNotNull { ta[it] })
            for ((lid, a) in ta.toMap()) {
                val want = sa[lid] ?: when {
                    shares || common == null -> continue
                    main != null -> { if (tmain != null && !near(a, tmain)) continue; fit(main, caps[lid]) }
                    order.any { near(a, it) } -> continue
                    else -> fit(common!!, caps[lid])
                }
                if (!same(a, want)) { ta[lid] = want; diff = true }
            }
            if (!diff) continue
            out += Change(tid, json("actions" to JSONArray(ta.map { (lid, a) -> json("target" to json("rid" to lid, "rtype" to "light"), "action" to a) })))
        }
        return out
    }
}
