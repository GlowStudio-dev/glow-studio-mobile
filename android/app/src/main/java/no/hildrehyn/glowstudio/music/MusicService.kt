package no.hildrehyn.glowstudio.music

import android.app.*
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.*
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.IBinder
import android.os.SystemClock
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import no.hildrehyn.glowstudio.I18n
import no.hildrehyn.glowstudio.MainActivity
import no.hildrehyn.glowstudio.R
import no.hildrehyn.glowstudio.hue.*
import no.hildrehyn.glowstudio.tr
import org.json.JSONObject

enum class MusicSource { PHONE, MIC }

/** Det appen viser om musikk-synken. Selve arbeidet gjøres i MusicService (fortsetter med skjermen av). */
object MusicEngine {
    data class Palette(val id: String, val en: String, val colors: List<String>)
    val palettes = listOf(
        Palette("party", "Party", listOf("FF2FB3", "7A00FF", "00E5FF", "FFB300", "FF3D3D", "39FF14")),
        Palette("neon", "Neon", listOf("FF00C8", "00F0FF", "7A00FF", "2D5BFF")),
        Palette("sunset", "Sunset", listOf("FF5E3A", "FF3D7F", "B53DFF", "FFB347")),
        Palette("ocean", "Ocean", listOf("00B4D8", "0077B6", "48CAE4", "00F5D4")),
        Palette("warm", "Warm", listOf("FF8C1A", "FFB347", "FF6A00", "FFD166")))

    val running = MutableStateFlow(false)
    val roomId = MutableStateFlow<String?>(null)
    val level = MutableStateFlow(0f)
    val beats = MutableStateFlow(0)
    val fast = MutableStateFlow(false)
    val error = MutableStateFlow<String?>(null)
    val paletteId = MutableStateFlow("party")
    val intensity = MutableStateFlow(0.8f)
    val style = MutableStateFlow("pulse")
    val maxBrightness = MutableStateFlow(1f)
    val source = MutableStateFlow(MusicSource.PHONE)
    /** lampe-ID → (farge, lysstyrke) akkurat nå, så skjermen kan vise det samme som lampene. */
    val colors = MutableStateFlow<Map<String, Pair<String, Double>>>(emptyMap())

    val palette get() = palettes.firstOrNull { it.id == paletteId.value }?.colors ?: palettes[0].colors

    fun start(ctx: Context, roomId: String, roomName: String, lights: List<String>, demo: Boolean, projection: Intent?, code: Int) {
        error.value = null
        val i = Intent(ctx, MusicService::class.java).setAction(MusicService.START)
            .putExtra("room", roomId).putExtra("roomName", roomName).putExtra("lights", lights.toTypedArray())
            .putExtra("demo", demo).putExtra("code", code)
        if (projection != null) i.putExtra("projection", projection)
        if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
    }

    fun stop(ctx: Context) { ctx.startService(Intent(ctx, MusicService::class.java).setAction(MusicService.STOP)) }
}

class MusicService : Service() {
    companion object { const val START = "start"; const val STOP = "stop"; private const val CH = "music" }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var job: Job? = null
    private var record: AudioRecord? = null
    private var projection: MediaProjection? = null
    private var stream: EntertainmentStream? = null
    private var client: HueClient? = null
    private var restore: List<Pair<String, JSONObject>> = emptyList()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        I18n.load(this)
        if (intent?.action == STOP) { scope.launch { shutdown() }; return START_NOT_STICKY }
        val lights = intent?.getStringArrayExtra("lights")?.toList() ?: return START_NOT_STICKY
        val room = intent.getStringExtra("room") ?: return START_NOT_STICKY
        val roomName = intent.getStringExtra("roomName") ?: ""
        val demo = intent.getBooleanExtra("demo", false)
        @Suppress("DEPRECATION") val data: Intent? = intent.getParcelableExtra("projection")
        val code = intent.getIntExtra("code", 0)
        val usePhone = data != null

        // Må bli forgrunnstjeneste før lyden kan fanges.
        val type = if (Build.VERSION.SDK_INT >= 29) {
            if (usePhone) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION else ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        } else 0
        try {
            if (Build.VERSION.SDK_INT >= 29) startForeground(1, notification(roomName), type) else startForeground(1, notification(roomName))
        } catch (e: Exception) { MusicEngine.error.value = e.message; stopSelf(); return START_NOT_STICKY }

        job?.cancel()
        job = scope.launch { run(room, roomName, lights, demo, data, code, usePhone) }
        return START_NOT_STICKY
    }

    private fun notification(room: String): Notification {
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) nm.createNotificationChannel(NotificationChannel(CH, tr("Music sync"), NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val stop = PendingIntent.getService(this, 1, Intent(this, MusicService::class.java).setAction(STOP), PendingIntent.FLAG_IMMUTABLE)
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CH) else @Suppress("DEPRECATION") Notification.Builder(this)
        return b.setSmallIcon(R.drawable.ic_bulb).setContentTitle(tr("Music sync")).setContentText(room)
            .setContentIntent(open).setOngoing(true)
            .addAction(Notification.Action.Builder(null, tr("Stop"), stop).build()).build()
    }

    private suspend fun run(room: String, roomName: String, lights: List<String>, demo: Boolean, data: Intent?, code: Int, usePhone: Boolean) {
        MusicEngine.roomId.value = room
        if (!demo) {
            val c = HueDirect.client(this)
            if (c == null) { fail(tr("Could not reach the Bridge.")); return }
            if (c.isRemote) { fail(tr("Music sync only works at home, on the same network as the Bridge.")); return }
            client = c
            // husk hvordan lampene var, så vi kan sette dem tilbake
            restore = runCatching { c.get("light") }.getOrDefault(emptyList()).filter { it.optString("id") in lights }.map { l ->
                val b = JSONObject().put("on", JSONObject().put("on", l.optJSONObject("on")?.optBoolean("on") == true))
                l.optJSONObject("dimming")?.let { b.put("dimming", JSONObject().put("brightness", it.optDouble("brightness"))) }
                val ct = l.optJSONObject("color_temperature")
                if (ct != null && ct.optBoolean("mirek_valid")) b.put("color_temperature", JSONObject().put("mirek", ct.optInt("mirek")))
                else l.optJSONObject("color")?.optJSONObject("xy")?.let { b.put("color", JSONObject().put("xy", it)) }
                l.optString("id") to b
            }
            stream = runCatching { EntertainmentStream.open(c, roomName, lights.toSet()) }.getOrNull()
        }
        MusicEngine.fast.value = stream != null

        val rate = 44100
        val rec = try {
            val fmt = AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_FLOAT).setSampleRate(rate)
                .setChannelMask(AudioFormat.CHANNEL_IN_MONO).build()
            val min = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_FLOAT).coerceAtLeast(8192)
            if (usePhone && Build.VERSION.SDK_INT >= 29 && data != null) {
                val mpm = getSystemService(MediaProjectionManager::class.java)
                val p = mpm.getMediaProjection(code, data) ?: throw IllegalStateException("projection")
                projection = p
                if (Build.VERSION.SDK_INT >= 34) p.registerCallback(object : MediaProjection.Callback() {
                    override fun onStop() { scope.launch { shutdown() } }
                }, null)
                val cfg = AudioPlaybackCaptureConfiguration.Builder(p)
                    .addMatchingUsage(AudioAttributes.USAGE_MEDIA).addMatchingUsage(AudioAttributes.USAGE_GAME)
                    .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN).build()
                @Suppress("MissingPermission")
                AudioRecord.Builder().setAudioFormat(fmt).setBufferSizeInBytes(min).setAudioPlaybackCaptureConfig(cfg).build()
            } else {
                @Suppress("MissingPermission")
                AudioRecord.Builder().setAudioSource(MediaRecorder.AudioSource.MIC).setAudioFormat(fmt).setBufferSizeInBytes(min).build()
            }
        } catch (e: Exception) { fail(tr("Couldn’t start the microphone.")); return }
        record = rec
        rec.startRecording()
        MusicEngine.running.value = true

        val analyzer = BeatAnalyzer(rate.toFloat())
        val mapper = LightMapper()
        val pend = Pending()
        val reader = scope.launch(Dispatchers.IO) {
            val buf = FloatArray(1024)
            while (isActive) {
                val n = rec.read(buf, 0, buf.size, AudioRecord.READ_BLOCKING)
                if (n <= 0) { delay(10); continue }
                val (l, b) = analyzer.feed(buf, n, SystemClock.elapsedRealtime() / 1000.0)
                pend.level = l; if (b) pend.beat = true
            }
        }
        var rr = 0
        val tick = if (stream != null) 40L else 125L      // ca. 25 oppdateringer i sekundet med strømming, ellers 8
        try {
            while (currentCoroutineContext().isActive) {
                val beat = pend.beat; pend.beat = false
                MusicEngine.level.value = pend.level
                if (beat) MusicEngine.beats.value++
                val out = mapper.update(lights, MusicEngine.palette, pend.level.toDouble(), beat, MusicEngine.intensity.value.toDouble(),
                    MusicEngine.style.value, MusicEngine.maxBrightness.value.toDouble())
                MusicEngine.colors.value = lights.zip(mapper.current).toMap()
                val s = stream; val c = client
                if (s != null) s.send(mapper.current)
                else if (c != null && out.isNotEmpty()) {
                    // vanlig modus: én lampe per kommando, rundt omkring, maks ca. 8 i sekundet
                    val ids = out.keys.sorted(); val id = ids[rr++ % ids.size]
                    val (hex, bri) = out.getValue(id)
                    val (x, y) = ColorMath.hexToXy(hex)
                    scope.launch(Dispatchers.IO) {
                        runCatching { c.put("light", id, json("on" to json("on" to true), "dimming" to json("brightness" to maxOf(1.0, bri)),
                            "color" to json("xy" to json("x" to x, "y" to y)), "dynamics" to json("duration" to 100))) }
                    }
                }
                delay(tick)
            }
        } finally { reader.cancel() }
    }

    private class Pending { @Volatile var level = 0f; @Volatile var beat = false }

    private fun fail(msg: String) { MusicEngine.error.value = msg; scope.launch { shutdown() } }

    private suspend fun shutdown() {
        job?.cancelAndJoin()
        runCatching { record?.stop() }; runCatching { record?.release() }; record = null
        runCatching { projection?.stop() }; projection = null
        stream?.close(); stream = null
        client?.let { c -> for ((id, b) in restore) runCatching { c.put("light", id, b) } }
        restore = emptyList(); client = null
        MusicEngine.running.value = false; MusicEngine.level.value = 0f; MusicEngine.roomId.value = null
        MusicEngine.colors.value = emptyMap()
        withContext(Dispatchers.Main) {
            if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE) else @Suppress("DEPRECATION") stopForeground(true)
            stopSelf()
        }
    }

    override fun onDestroy() { scope.cancel(); super.onDestroy() }
}
