package com.tchiroma.vpn

import android.content.Context
import android.util.Log
import java.io.File

/**
 * Garde une trace du dernier plantage (exception Java) et de la dernière étape
 * du tunnel, pour l'afficher au prochain démarrage de l'application.
 */
object CrashReporter {
    @Volatile private var dir: File? = null

    fun install(ctx: Context) {
        dir = ctx.filesDir
        val prev = Thread.getDefaultUncaughtExceptionHandler()
        if (prev is Handler) return
        Thread.setDefaultUncaughtExceptionHandler(Handler(prev))
    }

    private class Handler(val prev: Thread.UncaughtExceptionHandler?) : Thread.UncaughtExceptionHandler {
        override fun uncaughtException(t: Thread, e: Throwable) {
            try {
                File(dir, "last_crash.txt").writeText(
                    "Plantage Java (thread ${t.name})\n" + Log.getStackTraceString(e).take(2500)
                )
            } catch (_: Throwable) {}
            prev?.uncaughtException(t, e)
        }
    }

    fun step(s: String) {
        try { File(dir ?: return, "vpn_step.txt").writeText(s) } catch (_: Throwable) {}
    }

    fun clearStep() {
        try { File(dir ?: return, "vpn_step.txt").delete() } catch (_: Throwable) {}
    }

    fun hevLog(): File? = dir?.let { File(it, "hev.log") }

    /** Journal du moteur Xray (diagnostic des configs V2Ray). */
    fun xrayLog(): File? = dir?.let { File(it, XrayRunner.LOG_FILE) }

    /** Retourne (une seule fois) le rapport du dernier arrêt anormal, ou null. */
    fun takeReport(): String? {
        val d = dir ?: return null
        val crash = File(d, "last_crash.txt")
        val st = File(d, "vpn_step.txt")
        var r: String? = null
        try {
            if (crash.exists()) r = crash.readText()
            else if (st.exists()) {
                val step = st.readText()
                // Arrêt pendant que le tunnel tournait normalement (mise à jour de l'appli,
                // appli fermée depuis les tâches récentes, téléphone redémarré...) :
                // ce n'est pas un plantage, on ne l'affiche pas.
                if (!step.startsWith("tunnel actif")) {
                    r = "L'application s'est fermée pendant l'étape : " + step
                }
            }
            if (r != null) {
                val log = File(d, "hev.log")
                if (log.exists() && log.length() > 0) r += "\n--- tun2socks ---\n" + log.readText().takeLast(1200)
                val xl = File(d, XrayRunner.LOG_FILE)
                if (xl.exists() && xl.length() > 0) r += "\n--- Xray ---\n" + xl.readText().takeLast(1200)
            }
        } catch (_: Throwable) {}
        try { crash.delete(); st.delete() } catch (_: Throwable) {}
        return r
    }
}
