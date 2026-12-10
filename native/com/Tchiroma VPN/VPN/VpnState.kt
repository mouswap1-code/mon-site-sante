package com.tchiroma.vpn

import android.content.Context
import org.json.JSONObject
import java.io.File

/**
 * État du tunnel, partagé entre le service VPN (processus « :vpn ») et l'écran
 * de l'appli (processus principal) au moyen d'un petit fichier.
 * Le service écrit, l'écran relit.
 */
object VpnState {
    private var file: File? = null
    @Volatile private var muted = false

    @Volatile var phase: String = "idle" // idle | starting | running | error
        set(v) { field = v; save() }
    @Volatile var error: String? = null
        set(v) { field = v; save() }
    @Volatile var pingMs: Int = 0
        set(v) { field = v; save() }
    @Volatile var tx: Long = 0
    @Volatile var rx: Long = 0
    @Volatile var serverId: String? = null
        set(v) { field = v; save() }
    @Volatile var startedAt: Long = 0
        set(v) { field = v; save() }
    @Volatile private var heartbeat: Long = 0

    fun init(ctx: Context) {
        if (file == null) file = File(ctx.filesDir, "vpn_state.json")
    }

    fun reset(p: String) {
        muted = true
        phase = p
        error = null
        pingMs = 0
        tx = 0
        rx = 0
        startedAt = 0
        muted = false
        save()
    }

    /** Écrit l'état (appelé par le service, à chaque changement et chaque seconde). */
    @Synchronized
    fun save() {
        if (muted) return
        val f = file ?: return
        heartbeat = System.currentTimeMillis()
        try {
            val j = JSONObject()
                .put("phase", phase)
                .put("error", error ?: JSONObject.NULL)
                .put("pingMs", pingMs)
                .put("tx", tx)
                .put("rx", rx)
                .put("serverId", serverId ?: JSONObject.NULL)
                .put("startedAt", startedAt)
                .put("ts", heartbeat)
            val tmp = File(f.path + ".tmp")
            tmp.writeText(j.toString())
            if (!tmp.renameTo(f)) f.writeText(j.toString())
        } catch (_: Throwable) {}
    }

    /** Relit l'état écrit par le service (appelé par l'écran). */
    @Synchronized
    fun load() {
        val f = file ?: return
        if (!f.exists()) return
        try {
            val j = JSONObject(f.readText())
            muted = true
            phase = j.optString("phase", "idle")
            error = if (j.isNull("error")) null else j.optString("error")
            pingMs = j.optInt("pingMs")
            tx = j.optLong("tx")
            rx = j.optLong("rx")
            serverId = if (j.isNull("serverId")) null else j.optString("serverId")
            startedAt = j.optLong("startedAt")
            heartbeat = j.optLong("ts")
            // Service tué sans avoir pu l'écrire : l'état « running » n'est plus vrai.
            if (phase == "running" && System.currentTimeMillis() - heartbeat > 8000) phase = "idle"
        } catch (_: Throwable) {
        } finally {
            muted = false
        }
    }

    fun snapshot(): Map<String, Any?> {
        load()
        return mapOf(
            "phase" to phase,
            "error" to error,
            "pingMs" to pingMs,
            "tx" to tx,
            "rx" to rx,
            "serverId" to serverId,
            "startedAt" to startedAt,
        )
    }
}
