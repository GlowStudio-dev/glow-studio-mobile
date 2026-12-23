package no.hildrehyn.glowstudio.music

import kotlin.math.*

/** Lydbiter → nivå (0–1) og «slag». Samme regler som PC- og iPhone-appen. */
class BeatAnalyzer(var rate: Float = 44100f) {
    private var peak = 1e-4f
    private var bassPeak = 1e-4f
    private var bassAvg = 0f
    private var lastBeat = -10.0
    private var lp = 0f
    companion object { const val BEAT_GAP = 0.36 }

    fun feed(x: FloatArray, n: Int, now: Double): Pair<Float, Boolean> {
        if (n < 64) return 0f to false
        var sum = 0f; var bassSum = 0f
        val a = 1 - exp(-2 * PI.toFloat() * 150 / rate)        // lavpass ca. 150 Hz = bass
        for (i in 0 until n) {
            val v = x[i]
            sum += v * v
            lp += a * (v - lp)
            bassSum += lp * lp
        }
        val rms = sqrt(sum / n); val bass = sqrt(bassSum / n)
        peak = maxOf(rms, peak * 0.995f, 1e-4f)
        bassPeak = maxOf(bass, bassPeak * 0.995f, 1e-4f)
        val level = min(1f, rms / peak); val b = min(1f, bass / bassPeak)
        bassAvg = bassAvg * 0.9f + b * 0.1f
        val silent = rms < 0.003f
        val beat = !silent && b > 0.55f && b > bassAvg * 1.35f && now - lastBeat >= BEAT_GAP
        if (beat) lastBeat = now
        return (if (silent) 0f else level) to beat
    }
}

/**
 * Farge og lysstyrke per lampe ut fra musikken, uten brå hopp.
 * Trygt (krav fra Signify): ingen strobe, fargeskift maks ca. tre ganger i sekundet, lysstyrken i små steg.
 */
class LightMapper {
    private val maxStep = 22.0
    private var offset = 0
    private val bri = mutableMapOf<String, Double>()
    private val sent = mutableMapOf<String, Pair<String, Double>>()
    var current: List<Pair<String, Double>> = emptyList(); private set

    private var beats = 0

    /** style: «pulse» følger slagene, «wave» lar fargene vandre mellom lampene, «calm» er rolig. */
    fun update(lights: List<String>, palette: List<String>, level: Double, beat: Boolean, intensity: Double,
               style: String = "pulse", maxBrightness: Double = 1.0): Map<String, Pair<String, Double>> {
        if (beat) { beats++; if (style != "calm" || beats % 2 == 0) offset++ }
        val swing = if (style == "calm") 0.35 else 0.75
        val out = mutableMapOf<String, Pair<String, Double>>()
        val cur = mutableListOf<Pair<String, Double>>()
        lights.forEachIndexed { i, id ->
            val col = palette[((if (style == "wave") i * 2 else i) + offset) % palette.size]
            val target = ((10 + 90 * ((1 - swing) + swing * level)) * max(0.3, intensity) * max(0.1, maxBrightness)).coerceIn(1.0, 100.0)
            val prev = bri[id]
            val b = prev?.let { max(it - maxStep, min(it + maxStep, target)) } ?: target
            bri[id] = b
            cur += col to b
            val last = sent[id]
            if (last != null && last.first == col && abs(last.second - b) < 4) return@forEachIndexed
            sent[id] = col to b
            out[id] = col to b
        }
        current = cur
        return out
    }
}
