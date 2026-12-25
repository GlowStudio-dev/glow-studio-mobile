package no.hildrehyn.glowstudio.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import no.hildrehyn.glowstudio.hue.*
import no.hildrehyn.glowstudio.tr
import org.json.JSONArray
import org.json.JSONObject

/** En enhet Bridge nettopp har funnet (lampe eller tilbehør). */
data class NewDevice(val id: String, val name: String, val product: String, val lightId: String?) { val isLight get() = lightId != null }

suspend fun HueStore.deviceIds(): Set<String> =
    if (demo.value) emptySet() else runCatching { client!!.get("device").map { it.optString("id") }.toSet() }.getOrDefault(emptySet())

suspend fun HueStore.newDevices(old: Set<String>): List<NewDevice> {
    val c = client ?: return emptyList()
    if (demo.value) return emptyList()
    return runCatching { c.get("device") }.getOrDefault(emptyList()).mapNotNull { d ->
        val id = d.optString("id")
        if (id in old) return@mapNotNull null
        val svc = d.optJSONArray("services") ?: JSONArray()
        var lid: String? = null; var bridge = false
        for (i in 0 until svc.length()) svc.optJSONObject(i)?.let {
            if (it.optString("rtype") == "light" && lid == null) lid = it.optString("rid")
            if (it.optString("rtype") == "bridge") bridge = true
        }
        if (bridge) return@mapNotNull null
        val name = d.optJSONObject("metadata")?.optString("name").orEmpty()
        NewDevice(id, name, d.optJSONObject("product_data")?.optString("product_name")?.ifEmpty { null } ?: name.ifEmpty { "Hue" }, lid)
    }
}

/** Gir den nye enheten navn, og flytter en lampe til rommet du valgte (en enhet kan bare være i ett rom). */
fun HueStore.setupNewDevice(d: NewDevice, name: String, roomId: String?, done: () -> Unit) {
    val c = client ?: return done()
    viewModelScope.launch {
        val clean = name.trim().take(32)
        if (clean.isNotEmpty()) {
            runCatching { c.put("device", d.id, JSONObject().put("metadata", JSONObject().put("name", clean))) }
            d.lightId?.let { lid -> runCatching { c.put("light", lid, JSONObject().put("metadata", JSONObject().put("name", clean))) } }
        }
        if (roomId != null) runCatching {
            val rooms = c.get("room")
            for (r in rooms) {                       // først ut av det gamle rommet …
                if (r.optString("id") == roomId) continue
                val ch = r.optJSONArray("children") ?: JSONArray()
                val keep = JSONArray(); var had = false
                for (i in 0 until ch.length()) ch.optJSONObject(i)?.let { if (it.optString("rid") == d.id) had = true else keep.put(it) }
                if (had) c.put("room", r.optString("id"), JSONObject().put("children", keep))
            }
            rooms.firstOrNull { it.optString("id") == roomId }?.let { r ->   // … så inn i det nye
                val ch = r.optJSONArray("children") ?: JSONArray()
                var has = false
                for (i in 0 until ch.length()) if (ch.optJSONObject(i)?.optString("rid") == d.id) has = true
                if (!has) c.put("room", roomId, JSONObject().put("children", ch.put(JSONObject().put("rid", d.id).put("rtype", "device"))))
            }
        }
        refresh(); done()
    }
}

/** «Legg til lamper» / «Legg til tilbehør» – som pluss-knappen i Hue-appen. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AddDevicesSheet(store: HueStore, lights: Boolean, onClose: () -> Unit) {
    val scope = rememberCoroutineScope()
    val st by store.state.collectAsState()
    var serial by remember { mutableStateOf("") }
    var searching by remember { mutableStateOf(false) }
    var left by remember { mutableStateOf(0) }
    var found by remember { mutableStateOf(listOf<NewDevice>()) }
    var note by remember { mutableStateOf<String?>(null) }
    var baseline by remember { mutableStateOf<Set<String>?>(null) }
    var scanned by remember { mutableStateOf(listOf<HueQR>()) }
    val ctx = androidx.compose.ui.platform.LocalContext.current
    fun scanQr() {
        // Googles QR-leser: trenger ikke kameratillatelse, og viser sin egen søker
        val opts = com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions.Builder()
            .setBarcodeFormats(com.google.mlkit.vision.barcode.common.Barcode.FORMAT_QR_CODE).build()
        com.google.mlkit.vision.codescanner.GmsBarcodeScanning.getClient(ctx, opts).startScan()
            .addOnSuccessListener { b ->
                val q = parseHueQR(b.rawValue.orEmpty())
                if (q == null) note = tr("That isn’t a Hue QR code.")
                else if (scanned.none { it.key == q.key }) scanned = scanned + q
            }
            .addOnFailureListener { note = it.localizedMessage }
    }
    val steps = if (lights) listOf(
        tr("Screw in or plug in the light and switch the power on (wall switch on)."),
        tr("Keep it within a few metres of the Bridge or another Hue light."),
        tr("Tap Start search. The Bridge looks for about a minute."))
    else listOf(
        tr("Remove the battery tab, or put in batteries."),
        tr("Press and hold the setup button (on the back, or the On button on a dimmer switch) until the light blinks orange."),
        tr("Tap Start search and keep the accessory close to the Bridge."))

    ModalBottomSheet(onDismissRequest = onClose, containerColor = Color(0xFF15161C)) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp, 0.dp, 20.dp, 32.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(if (lights) tr("Add lights") else tr("Add accessories"), fontSize = 22.sp, fontWeight = FontWeight.Bold)
            steps.forEachIndexed { i, t ->
                Row(verticalAlignment = Alignment.Top) {
                    Box(Modifier.size(24.dp).background(Glow.accent.copy(alpha = .25f), CircleShape), contentAlignment = Alignment.Center) {
                        Text("${i + 1}", fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    }
                    Spacer(Modifier.width(12.dp)); Text(t, fontSize = 14.sp)
                }
            }
            OutlinedButton(::scanQr, Modifier.fillMaxWidth()) {
                Icon(Icons.Rounded.QrCodeScanner, null); Spacer(Modifier.width(8.dp)); Text(tr("Scan QR code"))
            }
            scanned.forEach { q ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.CheckCircle, null, tint = Color(0xFF3DDC97), modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(q.serial?.let { tr("Serial number") + " " + it } ?: tr("QR code read"), fontSize = 14.sp, modifier = Modifier.weight(1f))
                    IconButton({ scanned = scanned.filter { it.key != q.key } }) { Icon(Icons.Rounded.Close, null) }
                }
            }
            Text(tr("The QR code is on the product, on the box or inside the battery compartment. Scan all the products you want to add, then start the search."),
                fontSize = 12.sp, color = Color.White.copy(alpha = .6f))
            if (lights) OutlinedTextField(serial, { serial = it.uppercase().take(40) }, Modifier.fillMaxWidth(),
                label = { Text(tr("Serial number (optional), e.g. A1B2C3")) }, singleLine = true)
            Button({
                note = null; searching = true; left = 60
                scope.launch {
                    if (baseline == null) baseline = store.deviceIds()
                    val serials = if (lights) serial.split(Regex("[,\\s]+")).map { it.trim() }.filter { it.length == 6 } else emptyList()
                    var ok = false
                    store.searchLights(serials, scanned) { ok = it }
                    delay(800)
                    while (left > 0) {
                        delay(3000); left = maxOf(0, left - 3)
                        val now = store.newDevices(baseline ?: emptySet())
                        if (now.map { it.id } != found.map { it.id }) found = now
                    }
                    searching = false
                    if (found.isEmpty()) note = if (lights) tr("No new lights found. Check that the power is on, try the serial number, or Touchlink.")
                                                else tr("No new accessories found. Hold the setup button until it blinks orange, and search again.")
                    store.refresh()
                }
            }, Modifier.fillMaxWidth(), enabled = !searching) {
                if (searching) { CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = Color.White); Spacer(Modifier.width(10.dp)) }
                Text(if (searching) tr("Searching … {0} s").replace("{0}", "$left") else tr("Start search"))
            }
            Text(tr("Found"), fontWeight = FontWeight.SemiBold)
            if (found.isEmpty()) Text(if (searching) tr("Nothing found yet – keep the device close to the Bridge.") else tr("New devices show up here."),
                fontSize = 13.sp, color = Color.White.copy(alpha = .6f))
            found.forEach { d -> NewDeviceCard(store, st.rooms.filter { !it.isZone }, d) }
            if (lights) TextButton({ store.touchlink { ok -> note = if (ok) tr("Touchlink sent. When the light has blinked, search for new lights.") else tr("Could not save") } }) {
                Text("Touchlink")
            }
            note?.let { Text(it, fontSize = 13.sp) }
        }
    }
}

@Composable
private fun NewDeviceCard(store: HueStore, rooms: List<Room>, d: NewDevice) {
    var name by remember(d.id) { mutableStateOf(d.name) }
    var room by remember(d.id) { mutableStateOf<String?>(null) }
    var saved by remember(d.id) { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().glassCard().padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(if (d.isLight) Icons.Rounded.Lightbulb else Icons.Rounded.ToggleOn, null, tint = Glow.accent)
            Spacer(Modifier.width(8.dp)); Text(d.product, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            if (saved) Icon(Icons.Rounded.CheckCircle, null, tint = Color(0xFF3DDC97))
        }
        OutlinedTextField(name, { name = it.take(32) }, Modifier.fillMaxWidth(), label = { Text(tr("Name")) }, singleLine = true)
        if (d.isLight) LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(rooms) { r -> FilterChip(selected = room == r.id, onClick = { room = r.id }, label = { Text(r.name) }) }
        }
        Button({ store.setupNewDevice(d, name, room) { saved = true } }, enabled = name.isNotBlank()) { Text(tr("Save")) }
    }
}
