package no.hildrehyn.glowstudio.hue

import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import org.json.JSONArray
import org.json.JSONObject

/** For widget og Hurtiginnstillinger: snakker med Bridgen uten at appen er åpen. */
object HueDirect {
    fun prefs(ctx: Context): SharedPreferences {
        val key = MasterKey.Builder(ctx).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build()
        return EncryptedSharedPreferences.create(ctx, "bridge", key,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV, EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM)
    }

    /** Lokal Bridge hvis den svarer, ellers via Hue-kontoen (hvis styring hjemmefra er slått på). */
    suspend fun client(ctx: Context): HueClient? {
        val p = prefs(ctx)
        val ip = p.getString("ip", null) ?: return null
        val key = p.getString("key", null) ?: return null
        val c = HueClient(BridgeInfo(ip, key, p.getString("client", null), p.getString("pin", null)))
        if (c.reachableLocally()) return c
        val access = p.getString("r_access", null) ?: return c
        var a = RemoteAuth(access, p.getString("r_refresh", "")!!, p.getLong("r_expires", 0), p.getString("r_appkey", null))
        if (a.appKey == null) return c
        a = runCatching { HueRemote.fresh(a) }.getOrNull() ?: return c
        p.edit().putString("r_access", a.access).putString("r_refresh", a.refresh).putLong("r_expires", a.expires).apply()
        c.remote = a
        return c
    }

    data class RoomState(val id: String, val name: String, val grouped: String, val on: Boolean, val bri: Double, val archetype: String)

    suspend fun rooms(c: HueClient): List<RoomState> {
        val groups = c.get("grouped_light").associateBy { it.optString("id") }
        return c.get("room").mapNotNull { r ->
            val gl = (r.optJSONArray("services") ?: JSONArray()).objs().firstOrNull { it.optString("rtype") == "grouped_light" }?.optString("rid") ?: return@mapNotNull null
            val g = groups[gl] ?: JSONObject()
            val meta = r.optJSONObject("metadata") ?: JSONObject()
            RoomState(r.optString("id"), meta.optString("name"), gl, g.optJSONObject("on")?.optBoolean("on") == true,
                g.optJSONObject("dimming")?.optDouble("brightness") ?: 0.0, meta.optString("archetype"))
        }.sortedBy { it.name }
    }

    /** Gruppen «alle lys» (bridge_home). */
    suspend fun homeGroup(c: HueClient): Pair<String, Boolean>? {
        val home = c.get("bridge_home").firstOrNull() ?: return null
        val gl = (home.optJSONArray("services") ?: JSONArray()).objs().firstOrNull { it.optString("rtype") == "grouped_light" }?.optString("rid") ?: return null
        val on = c.get("grouped_light").firstOrNull { it.optString("id") == gl }?.optJSONObject("on")?.optBoolean("on") == true
        return gl to on
    }

    suspend fun setGroup(c: HueClient, gl: String, on: Boolean) = c.put("grouped_light", gl, json("on" to json("on" to on)))
}
