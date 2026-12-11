package com.tchiroma.vpn

import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build
import android.os.Debug
import java.io.File

/**
 * Détection des environnements de triche / d'extraction de configuration.
 *
 * But : empêcher le vol des identifiants serveur (SSH, SNI, payload, JSON Xray)
 * par GameGuardian, Frida/Xposed, les lecteurs de paquets (packet capture),
 * les débogueurs et les applications clonées / rootées.
 *
 * ATTENTION : sur un téléphone rooté, aucune protection n'est absolue. Ce module
 * élève fortement la barrière et bloque l'immense majorité des outils grand public.
 *
 * Niveaux (réglés depuis le panel) :
 *   0 = off     : aucune vérification (dépannage).
 *   1 = normal  : bloque les OUTILS D'ATTAQUE ACTIFS (débogueur, Frida/Xposed,
 *                 GameGuardian, capture de paquets en cours). Par défaut.
 *   2 = strict  : en plus, bloque les téléphones ROOTÉS.
 */
object SecurityGuard {

    /** Résultat : raison (FR) si on doit refuser, null si tout va bien. */
    data class Verdict(val block: String?, val rooted: Boolean, val tag: String)

    fun inspect(ctx: Context, level: Int): Verdict {
        if (level <= 0) return Verdict(null, false, "off")

        // 1) Débogueur attaché (lecture mémoire en direct)
        if (isDebugged()) return Verdict("Débogueur détecté.", false, "debug")

        // 2) Application reconstruite / clonée (resignée, rendue débogable)
        debuggableBuild(ctx)?.let { return Verdict(it, false, "repack") }

        // 3) Frida / Xposed / outils d'injection en mémoire
        hookingTools()?.let { return Verdict(it, false, "hook") }

        // 4) Outils de triche mémoire (GameGuardian…) et capture de paquets
        attackApps(ctx)?.let { return Verdict(it, false, "tool") }

        // 5) Root : bloqué seulement en mode strict
        val rooted = isRooted()
        if (rooted && level >= 2) {
            return Verdict("Téléphone rooté : connexion refusée pour protéger les serveurs.", true, "root")
        }

        return Verdict(null, rooted, "ok")
    }

    /** Empreinte de signature de l'APK (SHA-256), pour que le panel repère les clones. */
    fun signature(ctx: Context): String {
        return try {
            val pm = ctx.packageManager
            val sigs = if (Build.VERSION.SDK_INT >= 28) {
                val info = pm.getPackageInfo(ctx.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                info.signingInfo?.apkContentsSigners
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(ctx.packageName, PackageManager.GET_SIGNATURES).signatures
            } ?: return ""
            val first = sigs.firstOrNull() ?: return ""
            val md = java.security.MessageDigest.getInstance("SHA-256")
            md.update(first.toByteArray())
            md.digest().joinToString("") { "%02x".format(it) }
        } catch (_: Throwable) {
            ""
        }
    }

    // ---------------------------------------------------------------------

    private fun isDebugged(): Boolean {
        if (Debug.isDebuggerConnected() || Debug.waitingForDebugger()) return true
        return try {
            File("/proc/self/status").readLines().any {
                it.startsWith("TracerPid:") && it.substringAfter(':').trim().toInt() > 0
            }
        } catch (_: Throwable) {
            false
        }
    }

    private fun debuggableBuild(ctx: Context): String? {
        return try {
            val dbg = (ctx.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
            if (dbg) "Application modifiée (mode débogage actif)." else null
        } catch (_: Throwable) {
            null
        }
    }

    private fun hookingTools(): String? {
        // Bibliothèques chargées dans le processus : Frida, Xposed, Substrate, Riru…
        val needles = listOf(
            "frida", "gum-js", "gadget", "xposed", "substrate", "riru",
            "zygisk", "lsposed", "edxposed", "magiskhide", "fridaserver"
        )
        try {
            File("/proc/self/maps").bufferedReader().useLines { lines ->
                for (l in lines) {
                    val low = l.lowercase()
                    if (needles.any { low.contains(it) }) return "Outil d'injection détecté."
                }
            }
        } catch (_: Throwable) {}
        // Ports par défaut de Frida
        for (p in intArrayOf(27042, 27047)) {
            try {
                java.net.Socket().use {
                    it.connect(java.net.InetSocketAddress("127.0.0.1", p), 120)
                    return "Frida détecté (port $p)."
                }
            } catch (_: Throwable) {}
        }
        return null
    }

    private fun attackApps(ctx: Context): String? {
        // Outils de triche mémoire et de capture de trafic (installés OU en cours).
        val cheats = setOf(
            "com.gameguardian", "catch_.me.if.you.can", "org.cheatengine.cegui",
            "com.cih.game_cih", "com.sbgamehacker", "cn.lm.sq", "com.gmd.speedtime",
            "com.cheat.engine", "com.gamehack", "com.shemagames.gameguardian"
        )
        val capture = setOf(
            "com.guoshi.httpcanary", "com.guoshi.httpcanary.premium",
            "com.minhui.networkcapture", "app.greyshirts.sslcapture",
            "com.emanuelef.remote_capture", "com.evbadroid.proxymon",
            "jp.co.taosoftware.android.packetcapturewithssl",
            "com.minhui.wifianalyzer", "com.packagesampler.proxy",
            "com.github.megatronking.netbare"
        )
        try {
            val pm = ctx.packageManager
            @Suppress("DEPRECATION", "QueryPermissionsNeeded")
            val installed = pm.getInstalledPackages(0).mapNotNull { it.packageName }
            for (p in installed) {
                if (cheats.contains(p)) return "Outil de triche détecté (GameGuardian)."
                if (capture.contains(p)) return "Outil de capture de trafic détecté."
            }
        } catch (_: Throwable) {}
        return null
    }

    private fun isRooted(): Boolean {
        // Build de test
        try {
            val tags = Build.TAGS
            if (tags != null && tags.contains("test-keys")) return true
        } catch (_: Throwable) {}
        // Binaires su / Magisk
        val paths = listOf(
            "/system/bin/su", "/system/xbin/su", "/sbin/su", "/su/bin/su",
            "/system/app/Superuser.apk", "/data/local/su", "/data/local/bin/su",
            "/data/local/xbin/su", "/system/sd/xbin/su", "/system/bin/failsafe/su",
            "/data/adb/magisk", "/sbin/magisk", "/data/adb/modules"
        )
        for (p in paths) {
            try { if (File(p).exists()) return true } catch (_: Throwable) {}
        }
        // « which su »
        try {
            val pr = Runtime.getRuntime().exec(arrayOf("which", "su"))
            val line = pr.inputStream.bufferedReader().readLine()
            pr.destroy()
            if (!line.isNullOrBlank()) return true
        } catch (_: Throwable) {}
        return false
    }
}
