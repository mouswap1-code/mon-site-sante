package com.tchiroma.vpn

/** État partagé entre le service VPN et l'activité Flutter. */
object VpnState {
    @Volatile var phase: String = "idle" // idle | starting | running | error
    @Volatile var error: String? = null
    @Volatile var pingMs: Int = 0
    @Volatile var tx: Long = 0
    @Volatile var rx: Long = 0

    fun reset(p: String) {
        phase = p
        error = null
        pingMs = 0
        tx = 0
        rx = 0
    }

    fun snapshot(): Map<String, Any?> = mapOf(
        "phase" to phase,
        "error" to error,
        "pingMs" to pingMs,
        "tx" to tx,
        "rx" to rx,
    )
}
