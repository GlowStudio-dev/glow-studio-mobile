package no.hildrehyn.glowstudio.hue

import android.Manifest
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.core.content.ContextCompat
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofencingEvent
import com.google.android.gms.location.GeofencingRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * Hjemme/borte – samme som iPhone-appen: når den siste i huset drar, slås alt lys av; når den første kommer hjem,
 * slås en valgt scene på. Hvem som er hjemme lagres på Bridgen (én tilstedeværelses-sensor per telefon).
 * Borte fra hjemmenettet går kommandoene via «Styr hjemmefra».
 */
object HomeAway {
    private const val FENCE = "glow-home"
    private const val MODEL = "GlowPresence"
    fun prefs(ctx: Context) = ctx.getSharedPreferences("glow_homeaway", Context.MODE_PRIVATE)

    fun hasHome(ctx: Context) = prefs(ctx).contains("lat")
    fun enabled(ctx: Context) = prefs(ctx).getBoolean("on", false)

    fun hasLocation(ctx: Context) = ContextCompat.checkSelfPermission(ctx, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
    fun hasBackground(ctx: Context) = Build.VERSION.SDK_INT < 29 ||
        ContextCompat.checkSelfPermission(ctx, Manifest.permission.ACCESS_BACKGROUND_LOCATION) == PackageManager.PERMISSION_GRANTED

    /** Åpner appens innstillinger, så du kan velge posisjon «Tillat alltid». */
    fun openSettings(ctx: Context) {
        ctx.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:" + ctx.packageName))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    @SuppressLint("MissingPermission")
    fun setHomeHere(ctx: Context, done: (Boolean) -> Unit) {
        if (!hasLocation(ctx)) return done(false)
        LocationServices.getFusedLocationProviderClient(ctx).getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, null)
            .addOnSuccessListener { loc ->
                if (loc == null) { done(false); return@addOnSuccessListener }
                prefs(ctx).edit().putFloat("lat", loc.latitude.toFloat()).putFloat("lon", loc.longitude.toFloat()).apply()
                if (enabled(ctx)) start(ctx)
                done(true)
            }
            .addOnFailureListener { done(false) }
    }

    fun setEnabled(ctx: Context, on: Boolean) {
        prefs(ctx).edit().putBoolean("on", on).apply()
        if (on) start(ctx) else stop(ctx)
    }

    private fun pending(ctx: Context): PendingIntent = PendingIntent.getBroadcast(ctx, 7, Intent(ctx, GeofenceReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE)

    @SuppressLint("MissingPermission")
    fun start(ctx: Context) {
        val p = prefs(ctx)
        if (!p.contains("lat") || !hasLocation(ctx)) return
        val fence = Geofence.Builder().setRequestId(FENCE)
            .setCircularRegion(p.getFloat("lat", 0f).toDouble(), p.getFloat("lon", 0f).toDouble(), 150f)
            .setExpirationDuration(Geofence.NEVER_EXPIRE)
            .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_ENTER or Geofence.GEOFENCE_TRANSITION_EXIT).build()
        val req = GeofencingRequest.Builder().setInitialTrigger(0).addGeofence(fence).build()
        runCatching { LocationServices.getGeofencingClient(ctx).addGeofences(req, pending(ctx)) }
    }

    fun stop(ctx: Context) { runCatching { LocationServices.getGeofencingClient(ctx).removeGeofences(pending(ctx)) } }

    private fun tag(ctx: Context): String {
        val p = prefs(ctx)
        return p.getString("tag", null) ?: java.util.UUID.randomUUID().toString().replace("-", "").take(12).also { p.edit().putString("tag", it).apply() }
    }

    private suspend fun presenceId(ctx: Context, c: HueClient): String? {
        val p = prefs(ctx)
        val all = runCatching { c.v1("GET", "/sensors") as JSONObject }.getOrNull() ?: return null
        p.getString("sensor", null)?.let { id -> if (all.optJSONObject(id)?.optString("modelid") == MODEL) return id }
        for (k in all.keys()) {
            val s = all.optJSONObject(k) ?: continue
            if (s.optString("modelid") == MODEL && s.optString("uniqueid") == tag(ctx)) { p.edit().putString("sensor", k).apply(); return k }
        }
        val name = ("Glow " + Build.MODEL).take(32)
        val res = runCatching { c.v1("POST", "/sensors", json("name" to name, "type" to "CLIPPresence", "modelid" to MODEL,
            "manufacturername" to "Hildrehyn", "swversion" to "1", "uniqueid" to tag(ctx))) as org.json.JSONArray }.getOrNull() ?: return null
        val id = res.optJSONObject(0)?.optJSONObject("success")?.optString("id") ?: return null
        p.edit().putString("sensor", id).apply()
        return id
    }

    private suspend fun othersHome(ctx: Context, c: HueClient): Boolean {
        val mine = prefs(ctx).getString("sensor", null)
        val all = runCatching { c.v1("GET", "/sensors") as JSONObject }.getOrNull() ?: return false
        return all.keys().asSequence().any { k ->
            val s = all.optJSONObject(k)
            k != mine && s?.optString("modelid") == MODEL && s.optJSONObject("state")?.optBoolean("presence") == true
        }
    }

    suspend fun left(ctx: Context) {
        if (!enabled(ctx)) return
        val c = HueDirect.client(ctx) ?: return
        presenceId(ctx, c)?.let { runCatching { c.v1("PUT", "/sensors/$it/state", json("presence" to false)) } }
        if (!prefs(ctx).getBoolean("off", true) || othersHome(ctx, c)) return
        runCatching {
            c.get("grouped_light").firstOrNull { it.optJSONObject("owner")?.optString("rtype") == "bridge_home" }
                ?.let { c.put("grouped_light", it.optString("id"), json("on" to json("on" to false))) }
        }
    }

    suspend fun arrived(ctx: Context) {
        if (!enabled(ctx)) return
        val c = HueDirect.client(ctx) ?: return
        val someone = othersHome(ctx, c)
        presenceId(ctx, c)?.let { runCatching { c.v1("PUT", "/sensors/$it/state", json("presence" to true)) } }
        val scene = prefs(ctx).getString("scene", null)
        if (someone || scene.isNullOrEmpty()) return
        if (prefs(ctx).getBoolean("dark", true) && !isDark(ctx)) return
        runCatching { c.put("scene", scene, json("recall" to json("action" to "active"))) }
    }

    /** Er det mørkt ute nå (etter solnedgang / før soloppgang) der du bor? */
    fun isDark(ctx: Context, now: java.util.Calendar = java.util.Calendar.getInstance(java.util.TimeZone.getTimeZone("UTC"))): Boolean {
        val p = prefs(ctx)
        if (!p.contains("lat")) { val h = java.util.Calendar.getInstance().get(java.util.Calendar.HOUR_OF_DAY); return h < 7 || h >= 17 }
        val lat = p.getFloat("lat", 0f).toDouble(); val lon = p.getFloat("lon", 0f).toDouble()
        val day = now.get(java.util.Calendar.DAY_OF_YEAR).toDouble()
        val decl = 23.44 * Math.sin(Math.toRadians(360.0 / 365.0 * (day - 81)))
        val cosH = (Math.sin(Math.toRadians(-0.833)) - Math.sin(Math.toRadians(lat)) * Math.sin(Math.toRadians(decl))) /
            (Math.cos(Math.toRadians(lat)) * Math.cos(Math.toRadians(decl)))
        if (cosH >= 1) return true
        if (cosH <= -1) return false
        val half = Math.toDegrees(Math.acos(cosH)) / 15
        val utc = now.get(java.util.Calendar.HOUR_OF_DAY) + now.get(java.util.Calendar.MINUTE) / 60.0
        val noon = 12 - lon / 15
        return utc < noon - half || utc > noon + half
    }
}

/** Får beskjed fra Android når du går inn i eller ut av området rundt hjemmet. */
class GeofenceReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        val ev = GeofencingEvent.fromIntent(intent) ?: return
        if (ev.hasError()) return
        val pending = goAsync()
        CoroutineScope(Dispatchers.IO).launch {
            try {
                when (ev.geofenceTransition) {
                    Geofence.GEOFENCE_TRANSITION_EXIT -> HomeAway.left(ctx.applicationContext)
                    Geofence.GEOFENCE_TRANSITION_ENTER -> HomeAway.arrived(ctx.applicationContext)
                }
            } finally { pending.finish() }
        }
    }
}

/** Geofence må registreres på nytt etter omstart av telefonen. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED && HomeAway.enabled(ctx)) HomeAway.start(ctx)
    }
}
