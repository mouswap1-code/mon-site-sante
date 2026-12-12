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
    // Reconnexion au serveur en cours (coupure du réseau mobile) : le VPN n'est pas arrêté.
    @Volatile var reconnecting: Boolean = false
        set(v) { field = v; save() }
    // Signal de vie ancien (téléphone en veille, service endormi) : simple information,
    // l'appli NE coupe PAS le VPN pour ça.
    @Volatile var stale: Boolean = false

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
        reconnecting = false
        muted = false
        save()
    }

    @Volatile private var lastBody: String = ""
    @Volatile private var lastWrite: Long = 0

    /**
     * Écrit l'état (appelé par le service, à chaque changement et chaque seconde).
     *
     * Quand rien ne bouge (tunnel connecté mais inutilisé), on n'écrit plus que
     * toutes les 2 s : le fichier sert alors de simple signal de vie. Cela évite
     * une écriture disque inutile par seconde, donc moins de réveils du
     * téléphone et plus de ressources pour le trafic.
     */
    @Synchronized
    fun save() {
        if (muted) return
        val f = file ?: return
        val now = System.currentTimeMillis()
        try {
            val j = JSONObject()
                .put("phase", phase)
                .put("error", error ?: JSONObject.NULL)
                .put("pingMs", pingMs)
                .put("tx", tx)
                .put("rx", rx)
                .put("serverId", serverId ?: JSONObject.NULL)
                .put("startedAt", startedAt)
                .put("reconnecting", reconnecting)
            val body = j.toString()
            if (body == lastBody && now - lastWrite < 2000) return
            lastBody = body
            lastWrite = now
            heartbeat = now
            j.put("ts", heartbeat)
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
            reconnecting = j.optBoolean("reconnecting", false)
            // Signal de vie ancien : on le signale seulement (veille du téléphone).
            stale = phase == "running" && System.currentTimeMillis() - heartbeat > 20000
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
            "reconnecting" to reconnecting,
            "stale" to stale,
        )
    }
}
