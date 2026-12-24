package no.hildrehyn.glowstudio.hue

import androidx.compose.ui.graphics.Color
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import no.hildrehyn.glowstudio.tr
import org.json.JSONObject
import kotlin.math.*

/**
 * Levende effekter i et rom – samme effekter og sikkerhetsgrenser som PC-appen (live_effects.py):
 * myke overganger (0,6–5 s etter fart), maks 80 % lysstyrke, ingen strobe, maks ti kommandoer i sekundet hjemme (Bridgens grense).
 * Lysene settes tilbake slik de var når effekten stoppes.
 */
data class LiveEffect(val id: String, val desc: String, val a: String, val b: String)

object LiveFx {
    val effects = listOf(
        LiveEffect("Wave", "Colour wave gliding through the lights in the room.", "27CFFF", "A900FF"),
        LiveEffect("Police", "Soft fade between red and blue. No strobe.", "FF1744", "1456FF"),
        LiveEffect("Fire & Ice", "Warm colours on some lights, cool blue on the rest.", "FF6D10", "00CFFF"),
        LiveEffect("Disco", "Staggered rainbow colours. Not music-synced.", "FF2FB3", "13F0D2"),
        LiveEffect("Thunderstorm", "Dark blue mood with calm, cool light pulses.", "2038D2", "B3D9FF"),
        LiveEffect("Fireworks", "Colourful “bursts” that light up and fade around the room. No strobe.", "FF2D55", "FFD60A"),
        LiveEffect("Candlelight", "Warm lights flickering gently like real candles.", "FF8A1F", "FFC46B"),
        LiveEffect("Christmas lights", "Red, green and gold twinkling slowly like Christmas lights.", "E01E37", "1FA54A"),
        LiveEffect("Snowfall", "White and icy blue glimmers falling through the room.", "DCEBFF", "7FB8FF"),
    )
    val running = MutableStateFlow<Pair<String, String>?>(null)   // (rom, effekt)
    private var job: Job? = null
    /** Farten kan endres mens effekten går (0–100). */
    val speed = MutableStateFlow(75.0)
    private var gen = 0
    private var noRestoreGen = -1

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
    fun frame(name: String, step: Int, intensity: Double, n: Int): List<Pair<String, Int>> {
        val k = intensity.coerceIn(10.0, 80.0) / 100
        return (0 until n).map { i ->
            val wave = smooth(step / 8.0 - i / maxOf(1, n).toDouble())
            val (color, level) = when (name) {
                "Wave" -> mix("14DFFF", "A000FF", wave) to 25 + 65 * wave
                "Police" -> mix("FF1744", "1456FF", smooth(step / 4.0 + (i % 2) * .5)) to 55.0
                "Fire & Ice" -> if (i < maxOf(1, n / 2)) mix("FF3A05", "FFB04A", wave) to 40 + 35 * wave else mix("1247FF", "00DAFF", wave) to 40 + 35 * wave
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
                else -> "FFFFFF" to 50.0
            }
            color to maxOf(1, (level * k).roundToInt())
        }
    }

    fun interval(speed: Double) = 5 - 4.4 * speed.coerceIn(0.0, 100.0) / 100   // 5 s … 0,6 s, alltid myke overganger

    fun start(store: HueStore, scope: CoroutineScope, r: Room, effect: String, speed: Double = 75.0, intensity: Double = 65.0, minutes: Int = 30) {
        stop()
        val lights = store.state.value.lightsIn(r).sortedBy { it.name.lowercase() }
        if (lights.isEmpty()) return
        running.value = r.id to effect
        val prior = lights.associate { it.id to it }
        this.speed.value = speed
        val myGen = ++gen
        job = scope.launch {
            val until = System.currentTimeMillis() + minutes * 60_000L
            var step = 0
            try {
                while (isActive && System.currentTimeMillis() < until) {
                    val t0 = System.currentTimeMillis()
                    val period = interval(this@LiveFx.speed.value)
                    frame(effect, step, intensity, lights.size).forEachIndexed { i, (hex, bri) ->
                        val l = lights[i]
                        val body = JSONObject().put("on", JSONObject().put("on", true))
                            .put("dimming", JSONObject().put("brightness", bri))
                            .put("dynamics", JSONObject().put("duration", (period * 1000).roundToInt()))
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
                    if (noRestoreGen != myGen) for (l in prior.values) {
                        val body = JSONObject().put("on", JSONObject().put("on", l.on))
                        if (l.on) body.put("dimming", JSONObject().put("brightness", maxOf(1.0, l.brightness)))
                        if (l.hasColor) { val (x, y) = ColorMath.hexToXy(ColorMath.toHex(l.color)); body.put("color", JSONObject().put("xy", JSONObject().put("x", x).put("y", y))) }
                        runCatching { store.writeLight(l.id, body, l.color, l.brightness, l.on) }
                        delay(200)
                    }
                    if (gen == myGen) running.value = null
                }
            }
        }
    }

    fun stop() { job?.cancel(); job = null }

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

