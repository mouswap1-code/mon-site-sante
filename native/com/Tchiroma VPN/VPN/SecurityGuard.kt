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

        // 4) Application lancée dans un espace virtuel / clone (Parallel Space,
        //    VirtualXposed…) : c'est ce qu'utilise GameGuardian SANS root.
        virtualSpace(ctx)?.let { return Verdict(it, false, "virtual") }

        // 5) Outils de triche mémoire (GameGuardian…) et capture de paquets
        attackApps(ctx)?.let { return Verdict(it, false, "tool") }

        // 6) GameGuardian installé sous un nom tiré au hasard
        hiddenCheatApps(ctx)?.let { return Verdict(it, false, "tool") }

        // 7) Root : bloqué seulement en mode strict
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
        // Noms exacts connus.
        val cheats = setOf(
            "com.gameguardian", "catch_.me.if.you.can", "org.cheatengine.cegui",
            "com.cih.game_cih", "com.sbgamehacker", "cn.lm.sq", "com.gmd.speedtime",
            "com.cheat.engine", "com.gamehack", "com.shemagames.gameguardian",
            // Lucky Patcher et dérivés (noms techniques qui ne disent pas leur nom)
            "com.forpda.lp", "com.chelpus.lackypatch", "com.dimonvideo.luckypatcher",
            "com.android.vending.billing.InAppBillingService.LUCK",
            "com.android.vending.billing.InAppBillingService.LACK",
            "com.android.vending.billing.InAppBillingService.COIN",
            "uret.jasi2169.patcher", "zone.jasi2169.uretpatcher"
        )
        val capture = setOf(
            "com.guoshi.httpcanary", "com.guoshi.httpcanary.premium",
            "com.minhui.networkcapture", "app.greyshirts.sslcapture",
            "com.emanuelef.remote_capture", "com.evbadroid.proxymon",
            "jp.co.taosoftware.android.packetcapturewithssl",
            "com.minhui.wifianalyzer", "com.packagesampler.proxy",
            "com.github.megatronking.netbare", "com.reqable.android"
        )
        // Mots-clés : attrape aussi les versions « pro », les clones et les
        // outils que je ne connais pas encore (la liste exacte est sans fin).
        val cheatWords = listOf(
            "gameguardian", "cheatengine", "cheat.engine", "game_cih", "gamehack",
            "sbgamehacker", "luckypatcher", "gamekiller", "xmodgames"
        )
        val captureWords = listOf(
            "httpcanary", "packetcapture", "packet_capture", "reqable", "charlesproxy",
            "fiddler", "sslcapture", "netcapture", "remote_capture", "proxyman",
            "netbare", "burpsuite", "mitmproxy", "packetsniffer", "tcpdump", "sniffer",
            "httptoolkit", "xk72", "wireshark", "httpdebug", "ssldecrypt", "interceptor"
        )
        try {
            val pm = ctx.packageManager
            @Suppress("DEPRECATION", "QueryPermissionsNeeded")
            val installed = pm.getInstalledPackages(0)
            for (info in installed) {
                val p = info.packageName ?: continue
                if (p == ctx.packageName) continue
                val low = p.lowercase()
                val isCheat = cheats.contains(p) || cheatWords.any { low.contains(it) }
                val isCapture = capture.contains(p) || captureWords.any { low.contains(it) }
                if (!isCheat && !isCapture) continue
                val name = try {
                    info.applicationInfo?.let { pm.getApplicationLabel(it).toString() } ?: p
                } catch (_: Throwable) { p }
                return if (isCheat)
                    "Outil de triche détecté : $name. Désinstallez-le pour vous connecter."
                else
                    "Outil de capture de trafic détecté : $name. Désinstallez-le pour vous connecter."
            }
        } catch (_: Throwable) {}
        return null
    }

    private const val VIRTUAL_MSG =
        "KAMER VPN est lancé dans une application de clonage (Parallel Space, Dual Space, VirtualXposed…). " +
        "Ouvrez KAMER VPN directement depuis l'écran d'accueil."

    /**
     * Dans un espace virtuel, notre code tourne sous l'identité (UID) de
     * l'application hôte, et notre dossier de données n'est pas le nôtre.
     * Les clones officiels du téléphone (Double Messenger Samsung, profil
     * professionnel, Dossier sécurisé) ne sont PAS bloqués : ils gardent
     * notre propre UID et un dossier /data/user/<n>/<notre paquet>.
     */
    private fun virtualSpace(ctx: Context): String? {
        val pkg = ctx.packageName
        try {
            val owners = ctx.packageManager.getPackagesForUid(android.os.Process.myUid())
            if (owners != null && owners.isNotEmpty() && !owners.contains(pkg)) return VIRTUAL_MSG
        } catch (_: Throwable) {}
        try {
            val dir = ctx.applicationInfo.dataDir
            if (!dir.isNullOrBlank()) {
                val ok = Regex(
                    "^(/data/data|/data/user/\\d+|/data/user_de/\\d+|/mnt/expand/[^/]+/user/\\d+)/" +
                        Regex.escape(pkg) + "/?$"
                )
                if (!ok.matches(dir)) return VIRTUAL_MSG
            }
        } catch (_: Throwable) {}
        return null
    }

    // Applications déjà examinées et propres (paquet + date de mise à jour),
    // pour ne pas tout réexaminer à chaque contrôle.
    private val cleanCache = java.util.concurrent.ConcurrentHashMap<String, Long>()

    /**
     * GameGuardian peut s'installer avec un nom d'application ET un nom
     * technique tirés au hasard. Mais son code interne garde ses noms
     * d'origine : on regarde donc l'intérieur de chaque application installée
     * par l'utilisateur (pas les applications du système).
     */
    private fun hiddenCheatApps(ctx: Context): String? {
        val pm = ctx.packageManager
        val compNeedles = listOf("android.ext.", "catch_.me", "gameguardian", "game.guardian")
        val labelNeedles = listOf("gameguardian", "game guardian")
        try {
            @Suppress("DEPRECATION", "QueryPermissionsNeeded")
            val apps = pm.getInstalledApplications(0)
            for (ai in apps) {
                val p = ai.packageName ?: continue
                if (p == ctx.packageName) continue
                if ((ai.flags and ApplicationInfo.FLAG_SYSTEM) != 0) continue
                val label = try { pm.getApplicationLabel(ai).toString() } catch (_: Throwable) { p }
                val lowLabel = label.lowercase().trim()
                if (labelNeedles.any { lowLabel.contains(it) } || lowLabel == "gg") {
                    return "Outil de triche détecté : $label. Désinstallez-le pour vous connecter."
                }
                val stamp = try {
                    @Suppress("DEPRECATION")
                    pm.getPackageInfo(p, 0).lastUpdateTime
                } catch (_: Throwable) { 0L }
                if (cleanCache[p] == stamp) continue
                var bad = false
                try {
                    @Suppress("DEPRECATION")
                    val info = pm.getPackageInfo(p, PackageManager.GET_ACTIVITIES or PackageManager.GET_SERVICES)
                    val names = ArrayList<String>()
                    info.activities?.forEach { names.add(it.name) }
                    info.services?.forEach { names.add(it.name) }
                    ai.className?.let { names.add(it) }
                    bad = names.any { n -> val l = n.lowercase(); compNeedles.any { l.contains(it) } }
                } catch (_: Throwable) {}
                if (bad) {
                    return "Outil de triche détecté : $label (GameGuardian déguisé). Désinstallez-le pour vous connecter."
                }
                cleanCache[p] = stamp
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
