package no.hildrehyn.glowstudio.hue

import androidx.compose.ui.graphics.Color
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import no.hildrehyn.glowstudio.tr
import no.hildrehyn.glowstudio.music.EntertainmentStream
import org.json.JSONObject
import kotlin.math.*

/**
 * Levende effekter i et rom – samme effekter som PC-appen (live_effects.py).
 * Hjemme brukes Hue sin strømmemodus (Entertainment) når det går: 50 pakker i sekundet, like fort som musikk-synk.
 * Ellers vanlige kommandoer (maks ti i sekundet – Bridgens grense). Lysene settes tilbake slik de var når effekten stoppes.
 */
data class LiveEffect(val id: String, val desc: String, val a: String, val b: String)

object LiveFx {
    val effects = listOf(
        LiveEffect("Wave", "Colour wave gliding through the lights in the room.", "27CFFF", "A900FF"),
        LiveEffect("Police", "Red and blue flashing lights alternating around the room.", "FF1744", "1456FF"),
        LiveEffect("Fire & Ice", "Warm colours on some lights, cool blue on the rest.", "FF6D10", "00CFFF"),
        LiveEffect("Disco", "Staggered rainbow colours. Not music-synced.", "FF2FB3", "13F0D2"),
        LiveEffect("Thunderstorm", "Dark blue mood with calm, cool light pulses.", "2038D2", "B3D9FF"),
        LiveEffect("Fireworks", "Colourful bursts that light up and fade around the room.", "FF2D55", "FFD60A"),
        LiveEffect("Candlelight", "Warm lights flickering gently like real candles.", "FF8A1F", "FFC46B"),
        LiveEffect("Christmas lights", "Red, green and gold twinkling slowly like Christmas lights.", "E01E37", "1FA54A"),
        LiveEffect("Snowfall", "White and icy blue glimmers falling through the room.", "DCEBFF", "7FB8FF"),
        LiveEffect("Strobe", "Powerful white flashes to the beat – party strobe. Fastest with streaming.", "FFFFFF", "9FB4FF"),
    )
    /** true mens effekten strømmes (Entertainment). */
    val streaming = MutableStateFlow(false)
    /** Hvor lenge en scene/av-knapp må vente etter at effekten ble avbrutt (strømmen må slippes av Bridge først). */
    @Volatile var interruptWaitMs = 600L
        private set
    val running = MutableStateFlow<Pair<String, String>?>(null)   // (rom, effekt)
    val mode = MutableStateFlow("stream")                           // "stream" eller "slow" for effekten som går
    private var job: Job? = null
    /** Farten kan endres mens effekten går (0–100). */
    val speed = MutableStateFlow(75.0)
    private var gen = 0
    private var noRestoreGen = -1
    /** Slik rommet var før effekten startet: scenen som var på (settes på igjen), ellers hver lampe. */
    private data class Before(val room: String, val scene: String?, val dynamic: Boolean, val lights: Map<String, Light>)
    private var before: Before? = null

    private fun mix(a: String, b: String, t0: Double): String {
        val t = t0.coerceIn(0.0, 1.0)
        return (0..2).joinToString("") { i ->
            val x = a.substring(i * 2, i * 2 + 2).toInt(16); val y = b.substring(i * 2, i * 2 + 2).toInt(16)
            "%02X".format((x * (1 - t) + y * t).roundToInt())
        }
    }
    private fun smooth(x: Double) = (1 + sin(2 * PI * x)) / 2
    private fun noise(step: Int, i: Int): Double { val v = sin(step * 12.9898 + i * 78.233) * 43758.5453; return v - floor(v) }
    private fun spectrum(h: Double): String {
        val c = android.graphics.Color.HSVToColor(floatArrayOf(((h % 1 + 1) % 1 * 360).toFloat(), .88f, 1f))
        return "%06X".format(c and 0xFFFFFF)
    }

    /** (farge, lysstyrke 1–80) for hver lampe i rekkefølge. */
    fun frame(name: String, step: Int, intensity: Double, n: Int, sides: List<Int?>? = null): List<Pair<String, Int>> {
        val k = intensity.coerceIn(10.0, 100.0) / 100
        return (0 until n).map { i ->
            val side = sides?.getOrNull(i)
            val wave = smooth(step / 8.0 - i / maxOf(1, n).toDouble())
            val (color, level) = when (name) {
                "Wave" -> mix("14DFFF", "A000FF", wave) to 25 + 65 * wave
                "Police" -> if (side != null) (if (side == 0) "FF1744" else "1456FF") to (if ((step + side) % 2 == 0) 90.0 else 3.0)
                    else mix("FF1744", "1456FF", smooth(step / 4.0 + (i % 2) * .5)) to 55.0
                "Fire & Ice" -> if (side?.let { it == 0 } ?: (i < maxOf(1, n / 2))) mix("FF3A05", "FFB04A", wave) to 40 + 35 * wave else mix("1247FF", "00DAFF", wave) to 40 + 35 * wave
                "Disco" -> spectrum(step / 8.0 + i / maxOf(1, n).toDouble()) to 35 + 50 * wave
                "Thunderstorm" -> { val p = maxOf(0.0, 1 - abs(((step + i % 3) % 8) - 4) / 2.0); mix("14209E", "A1C6EF", p * .8) to 12 + 43 * p }
                "Fireworks" -> {
                    val fade = listOf(1.0, .75, .45, .2, .06)[(step + i * 3) % 5]
                    val col = listOf("FF2D55", "FFD60A", "2EC5FF", "B14DFF", "3DFF8F", "FF8A1F")[(step / 5 + i) % 6]
                    mix("0A0A2A", col, fade) to 8 + 72 * fade
                }
                "Candlelight" -> { val f = noise(step, i); mix("FF6A00", "FFC46B", f) to 28 + 30 * f }
                "Christmas lights" -> listOf("E01E37", "1FA54A", "FFC93C")[(i + step / 3) % 3] to 30 + 40 * noise(step, i)
                "Snowfall" -> { val f = smooth(step / 6.0 - i * .37); mix("7FB8FF", "F4F9FF", f) to 15 + 55 * f * f }
                "Strobe" -> "FFFFFF" to (if (step % 2 == 0) 100.0 else 1.0)
                else -> "FFFFFF" to 50.0
            }
            color to maxOf(1, (level * k).roundToInt())
        }
    }

    // ---- strømming: kontinuerlig «takt»-posisjon, samme formler som PC-appen

    /** Fart 0–100 -> takter i sekundet: 0,2 helt rolig … 6 (full fest). Lampene klarer ikke å vise mer enn ca. 6 skift
     *  i sekundet, så en raskere kurve føltes «like rask hele tiden» – nå er hele glideren til nytte (samme som PC). */
    fun beatsPerSecond(speed: Double) = 0.2 + 5.8 * (speed.coerceIn(0.0, 100.0) / 100).pow(1.3)

    private fun smoothNoise(pos: Double, i: Int): Double {
        val a = floor(pos); var f = pos - a; f = f * f * (3 - 2 * f)
        return noise(a.toInt(), i) * (1 - f) + noise(a.toInt() + 1, i) * f
    }
    private fun hue(h: Double): String {
        val c = android.graphics.Color.HSVToColor(floatArrayOf(((h % 1 + 1) % 1 * 360).toFloat(), 1f, 1f))
        return "%06X".format(c and 0xFFFFFF)
    }

    /** (farge, lysstyrke 0–100) for hver av n kanaler ved takt-posisjon pos. */
    fun streamFrame(name: String, pos: Double, intensity: Double, n: Int, sides: List<Int?>? = null): List<Pair<String, Double>> {
        val k = intensity.coerceIn(10.0, 100.0) / 100
        val beat = floor(pos).toInt(); val frac = pos - floor(pos)
        return (0 until n).map { i ->
            val side = sides?.getOrNull(i)
            val off = i / maxOf(1, n).toDouble()
            var c = "FFFFFF"; var b = 1.0
            when (name) {
                "Wave" -> { val w = smooth(pos / 4 - off); c = mix("14DFFF", "A000FF", w); b = .25 + .75 * w }
                "Police" -> if (side != null) { c = if (side == 0) "FF1030" else "1040FF"; b = if ((beat + side) % 2 == 0 && frac < .7) 1.0 else 0.0 }
                    else { c = if ((beat + i) % 2 == 0) "FF1030" else "1040FF"; b = if (frac < .55) 1.0 else 0.0 }
                "Fire & Ice" -> { val v = smoothNoise(pos, i)
                    c = if (side?.let { it == 0 } ?: (i < maxOf(1, n / 2))) mix("FF3A05", "FFB04A", v) else mix("1247FF", "00DAFF", v); b = .4 + .6 * v }
                "Disco" -> { c = hue(noise(beat, i)); b = maxOf(.15, 1 - frac * 1.4) }
                "Thunderstorm" -> {
                    c = "14209E"; b = .15 + .1 * smoothNoise(pos / 3, i)
                    if (noise(beat, i % 3 + 7) < .18) {
                        var f = exp(-frac * 6)
                        if (beat % 3 == 0 && frac > .3 && frac < .4) f = maxOf(f, .9)
                        c = mix("14209E", "F2F6FF", f); b = maxOf(b, f)
                    }
                }
                "Fireworks" -> {
                    val p = pos + i * 1.7
                    val age = p % 3.0; val cyc = floor(p / 3).toInt()
                    val col = listOf("FF2D55", "FFD60A", "2EC5FF", "B14DFF", "3DFF8F", "FF8A1F")[abs(cyc + i) % 6]
                    val f = exp(-age * 1.8); c = mix("0A0A2A", col, f); b = .05 + .95 * f
                }
                "Candlelight" -> { val v = smoothNoise(pos * 1.5, i); c = mix("FF6A00", "FFC46B", v); b = .35 + .4 * v }
                "Christmas lights" -> { c = listOf("E01E37", "1FA54A", "FFC93C")[(i + beat / 3) % 3]; b = .35 + .65 * smoothNoise(pos, i) }
                "Snowfall" -> { val f = smooth(pos / 3 - i * .37); c = mix("7FB8FF", "F4F9FF", f); b = .15 + .85 * f * f }
                "Strobe" -> { c = "FFFFFF"; b = if (frac < .3) 1.0 else 0.0 }
            }
            c to b * k * 100
        }
    }

    fun interval(speed: Double) = 5 - 4.4 * speed.coerceIn(0.0, 100.0) / 100   // 5 s … 0,6 s (vanlig modus)

    /** mode: "stream" = strømmemodus (raskt) · "slow" = rolige overganger. cfg: lampe-ID -> "A" | "B" | "off". */
    fun start(store: HueStore, scope: CoroutineScope, r: Room, effect: String, speed: Double = 75.0, intensity: Double = 65.0, minutes: Int = 30,
              mode: String = "stream", cfg: Map<String, String> = emptyMap()) {
        val prev = job
        // bytter du modus i samme rom: ikke sett lysene tilbake imellom, og husk hvordan rommet var før første start
        val switching = running.value?.first == r.id && prev?.isActive == true
        if (switching) noRestoreGen = gen
        stop()
        fun pick() = store.state.value.lightsIn(r).filter { cfg[it.id] != "off" }.sortedBy { it.name.lowercase() }
        if (pick().isEmpty()) return
        if (!(switching && before?.room == r.id)) {
            val st = store.state.value
            val sc = st.scenes.filter { it.group == r.id && it.active }.maxByOrNull { it.lastUsed }
            before = Before(r.id, sc?.id, sc?.dynamic ?: false, st.lightsIn(r).associateBy { it.id })
        }
        running.value = r.id to effect
        this.mode.value = mode
        this.speed.value = speed
        val myGen = ++gen
        job = scope.launch {
            // Bytter du fra strømmemodus til slow (eller omvendt): vent til den forrige har sluppet lampene og satt dem
            // tilbake – ellers ignorerer Bridgen de nye kommandoene, og slow så ut til å ikke virke.
            if (prev != null) { prev.join(); delay(300) }
            if (gen != myGen) return@launch
            val lights = pick()
            val sides: List<Int?>? = if (cfg.isEmpty()) null else lights.mapIndexed { i, l ->
                when (cfg[l.id]) { "A" -> 0; "B" -> 1; else -> i % 2 }
            }
            val prior = lights.associate { it.id to it }
            val until = System.currentTimeMillis() + minutes * 60_000L
            var step = 0
            // Hjemme: prøv strømmemodus først (samme som musikk-synk) – mye raskere
            val c = store.client
            val stream = if (mode != "slow" && c != null && !store.demo.value && !c.isRemote)
                runCatching { EntertainmentStream.open(c, r.name, lights.map { it.id }.toSet()) }.getOrNull() else null
            if (stream != null) {
                streaming.value = true
                interruptWaitMs = 1500
                try {
                    withContext(Dispatchers.IO) {
                        var pos = 0.0; var last = System.nanoTime(); var frameNo = 0
                        while (isActive && System.currentTimeMillis() < until) {
                            val now = System.nanoTime()
                            pos += (now - last) / 1e9 * beatsPerSecond(this@LiveFx.speed.value)
                            last = now
                            val cols = streamFrame(effect, pos, intensity, lights.size, sides)
                            stream.send(cols)
                            if (++frameNo % 12 == 0) {          // vis fargene i appen ca. 4 ganger i sekundet
                                val st = store.state.value
                                store.state.value = st.copy(lights = st.lights + lights.mapIndexedNotNull { i, l ->
                                    st.lights[l.id]?.let { l.id to it.copy(on = true, brightness = maxOf(1.0, cols[i].second), color = ColorMath.hex(cols[i].first)) }
                                })
                            }
                            delay(20)                         // 50 pakker i sekundet (som PC og Hue sin anbefaling)
                        }
                    }
                } finally {
                    withContext(NonCancellable) {
                        stream.close()
                        streaming.value = false
                        delay(800)                             // la Bridge slippe lampene
                        restore(store, myGen, prior)
                        if (gen == myGen) { running.value = null; interruptWaitMs = 600 }
                    }
                }
                return@launch
            }
            try {
                while (isActive && System.currentTimeMillis() < until) {
                    val t0 = System.currentTimeMillis()
                    val period = interval(this@LiveFx.speed.value)
                    frame(effect, step, intensity, lights.size, sides).forEachIndexed { i, (hex, bri) ->
                        val l = lights[i]
                        val body = JSONObject().put("on", JSONObject().put("on", true))
                            .put("dimming", JSONObject().put("brightness", bri))
                            .put("dynamics", JSONObject().put("duration", if (effect == "Strobe" || effect == "Police") 0 else (period * 1000).roundToInt()))
                        if (l.hasColor) { val (x, y) = ColorMath.hexToXy(hex); body.put("color", JSONObject().put("xy", JSONObject().put("x", x).put("y", y))) }
                        store.writeLight(l.id, body, ColorMath.hex(hex), bri.toDouble())
                        // Hjemme: ca. 10 kommandoer i sekundet (det Bridge tåler). Borte via Philips' sky: forsiktigere.
                        delay(if (store.away.value) 400 else 100)
                    }
                    step++
                    delay(maxOf(0L, (period * 1000).toLong() - (System.currentTimeMillis() - t0)))
                }
            } finally {
                withContext(NonCancellable) {
                    // Ikke sett tilbake når du selv har valgt en scene eller slått av imens
                    restore(store, myGen, prior)
                    if (gen == myGen) running.value = null
                }
            }
        }
    }

    fun stop() { job?.cancel(); running.value = null }

    /** Tilbake til scenen som var på før effekten (også dynamisk), ellers hver lampe slik den var. */
    private suspend fun restore(store: HueStore, myGen: Int, prior: Map<String, Light>) {
        if (noRestoreGen == myGen) return
        val b = before
        if (gen == myGen) before = null
        val c = store.client
        if (b?.scene != null && c != null && !store.demo.value) {
            val ok = runCatching { c.put("scene", b.scene, JSONObject().put("recall", JSONObject().put("action", if (b.dynamic) "dynamic_palette" else "active"))) }.isSuccess
            if (ok) { delay(400); runCatching { store.refresh() }; return }
        }
        for (l in (b?.lights?.values ?: prior.values)) {
            val body = JSONObject().put("on", JSONObject().put("on", l.on))
            if (l.on) body.put("dimming", JSONObject().put("brightness", maxOf(1.0, l.brightness)))
            if (l.hasColor) { val (x, y) = ColorMath.hexToXy(ColorMath.toHex(l.color)); body.put("color", JSONObject().put("xy", JSONObject().put("x", x).put("y", y))) }
            runCatching { store.writeLight(l.id, body, l.color, l.brightness, l.on) }
            delay(150)
        }
    }

    /** Du valgte en scene eller slo av lyset mens effekten gikk: stopp uten å sette lysene tilbake. True hvis en gikk. */
    fun interrupt(): Boolean {
        if (running.value == null || job == null) return false
        noRestoreGen = gen
        stop(); running.value = null
        return true
    }
}

/** Effektene skal fortsette selv om du går ut av rommet, så de kjører i appens scope. */
fun HueStore.viewModelScopeForFx(): CoroutineScope = viewModelScope

/** Skriver én lampe direkte (brukes av levende effekter) og viser endringen i appen med en gang. */
suspend fun HueStore.writeLight(id: String, body: JSONObject, color: Color, bri: Double, on: Boolean = true) {
    val st = state.value
    st.lights[id]?.let { l -> state.value = st.copy(lights = st.lights + (id to l.copy(on = on, brightness = bri, color = color))) }
    if (demo.value) return
    client?.put("light", id, body)
}


/** Hvilke lamper som er med i effektene og hvilken side de er på – lagres per rom (samme som PC og iPhone). */
object LiveSides {
    private fun p(ctx: android.content.Context) = ctx.getSharedPreferences("glow_live_lamps", android.content.Context.MODE_PRIVATE)
    fun get(ctx: android.content.Context, room: String): Map<String, String> {
        val o = runCatching { JSONObject(p(ctx).getString(room, "{}")!!) }.getOrNull() ?: return emptyMap()
        return o.keys().asSequence().associateWith { o.getString(it) }
    }
    fun set(ctx: android.content.Context, room: String, v: Map<String, String>) {
        val o = JSONObject(); v.forEach { (k, x) -> o.put(k, x) }
        p(ctx).edit().putString(room, o.toString()).apply()
    }
}
