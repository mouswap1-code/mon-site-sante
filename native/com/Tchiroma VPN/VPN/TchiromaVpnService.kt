package com.tchiroma.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import org.json.JSONObject
import java.io.File

class TchiromaVpnService : VpnService() {
    companion object {
        @Volatile var instance: TchiromaVpnService? = null
        const val SOCKS_PORT = 10808
        const val ACTION_STOP = "com.tchiroma.vpn.STOP"
        const val ACTION_LIMIT = "com.tchiroma.vpn.LIMIT"
        private const val CFG_FILE = "vpn_cfg.json"
        private const val STOP_FILE = "vpn_stop"

        /** Demande d'arrêt depuis l'écran (l'écran et le VPN sont dans 2 processus). */
        fun requestStop(ctx: android.content.Context) {
            try { File(ctx.filesDir, STOP_FILE).writeText("1") } catch (_: Throwable) {}
            try { File(ctx.filesDir, CFG_FILE).delete() } catch (_: Throwable) {}
            try {
                ctx.startService(Intent(ctx, TchiromaVpnService::class.java).setAction(ACTION_STOP))
            } catch (_: Throwable) {
                // appli en arrière-plan : le service lira le fichier d'arrêt dans la seconde
            }
        }
    }

    // Garde-fous appliqués même quand l'appli est fermée
    @Volatile private var bytesLimit = 0L     // 0 = illimité
    @Volatile private var expiresAtMs = 0L    // 0 = pas de date

    private var tun: ParcelFileDescriptor? = null
    private var ssh: SshTunnel? = null
    private var socks: Socks5Server? = null
    private var xray: XrayRunner? = null
    private var hevStarted = false

    // Numéro de la tentative en cours : une ancienne tentative s'arrête d'elle-même.
    @Volatile private var gen = 0

    override fun onCreate() {
        HostResolver.init(this)
        super.onCreate()
        CrashReporter.install(this)
        VpnState.init(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        VpnState.init(this)
        if (intent?.action == ACTION_LIMIT) {
            // Nouvelle limite envoyée par l'appli (forfait gratuit vérifié par le panel)
            if (tun == null) { stopSelf(); return START_NOT_STICKY } // pas de tunnel : rien à faire
            val rem = intent.getLongExtra("remaining", -1L)
            bytesLimit = if (rem < 0) 0L else VpnState.tx + VpnState.rx + maxOf(rem, 1L)
            try {
                val f = File(filesDir, CFG_FILE)
                if (f.exists()) {
                    val j = org.json.JSONObject(f.readText())
                    j.put("bytesLimit", if (rem < 0) 0L else maxOf(rem, 1L))
                    f.writeText(j.toString())
                }
            } catch (_: Throwable) {}
            return START_STICKY
        }
        if (intent?.action == ACTION_STOP) {
            try { File(filesDir, CFG_FILE).delete() } catch (_: Throwable) {}
            try { File(filesDir, STOP_FILE).delete() } catch (_: Throwable) {}
            stopTunnel()
            return START_NOT_STICKY
        }
        var cfg = intent?.getStringExtra("cfg")
        if (cfg != null) {
            // Démarrage demandé par l'utilisateur : on garde la config pour un redémarrage auto.
            try { File(filesDir, CFG_FILE).writeText(cfg) } catch (_: Throwable) {}
            try { File(filesDir, STOP_FILE).delete() } catch (_: Throwable) {}
        } else {
            // Relance par Android (service tué) ou « VPN permanent » : dernière config.
            cfg = try { File(filesDir, CFG_FILE).takeIf { it.exists() }?.readText() } catch (_: Throwable) { null }
        }
        if (cfg == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        instance = this
        goForeground("Connexion en cours…")
        val my = ++gen
        VpnState.reset("starting")
        val conf = cfg
        Thread {
            cleanup() // jamais sur le thread principal (accès réseau)
            run(conf, my)
        }.also { it.isDaemon = true; it.start() }
        return START_STICKY
    }

    private fun alive(my: Int) = gen == my

    private fun run(cfg: String, my: Int) {
        try {
            val j = JSONObject(cfg)
            VpnState.serverId = j.optString("serverId").ifEmpty { null }
            bytesLimit = j.optLong("bytesLimit", 0L)
            expiresAtMs = j.optLong("expiresAtMs", 0L)
            if (expiresAtMs > 0 && System.currentTimeMillis() >= expiresAtMs) {
                throw IllegalStateException("L'accès à ce serveur a expiré.")
            }
            when (j.optString("engine")) {
                "ssh" -> {
                    CrashReporter.step("connexion au serveur SSH")
                    val t = SshTunnel(j.getJSONObject("ssh"))
                    ssh = t
                    t.connect()
                    if (!alive(my)) return
                    CrashReporter.step("démarrage du proxy SOCKS local")
                    val s = Socks5Server(t, SOCKS_PORT)
                    socks = s
                    s.start()
                }
                "xray" -> {
                    CrashReporter.step("démarrage du moteur Xray")
                    val x = XrayRunner(this)
                    xray = x
                    x.start(j.getString("xray"))
                }
                else -> throw IllegalStateException("Protocole non pris en charge.")
            }
            if (!alive(my)) return
            establishTun()
            if (!alive(my)) return
            VpnState.startedAt = System.currentTimeMillis()
            VpnState.phase = "running"
            goForeground("Connecté")
            CrashReporter.step("tunnel actif (trafic en cours)")
            monitor(my)
        } catch (e: Throwable) {
            if (alive(my)) fail(describe(e), my)
        }
    }

    private fun describe(e: Throwable): String {
        var m = e.message ?: e.javaClass.simpleName
        if (m.contains("Auth fail", true) || m.contains("auth cancel", true))
            m = "Identifiants SSH refusés (utilisateur / mot de passe)."
        else if (m.contains("timeout", true) || m.contains("timed out", true))
            m = "Délai dépassé : le serveur ne répond pas ($m)."
        else if (m.contains("Connection reset", true) || m.contains("Broken pipe", true))
            m = "Connexion coupée par le réseau ou le serveur. Réessayez (vérifiez le payload / l'hôte)."
        else if (m.contains("Connection refused", true))
            m = "Connexion refusée par le serveur."
        else if (m.contains("Unable to resolve", true) || m.contains("UnknownHost", true))
            m = "Serveur introuvable : le réseau ne répond pas. Vérifiez que les données mobiles sont activées sur la bonne SIM, puis réessayez."
        else if (e is UnsatisfiedLinkError)
            m = "Module tun2socks absent ou invalide dans l'APK ($m)."
        return m
    }

    private fun establishTun() {
        CrashReporter.step("création de l'interface VPN")
        val b = Builder()
            .setSession("KAMER VPN")
            .setMtu(8500)
            .addAddress("198.18.0.1", 32)
            .addRoute("0.0.0.0", 0)
            .addDnsServer("8.8.8.8")
            .addDnsServer("1.1.1.1")
        // Les connexions de l'appli elle-même (SSH / Xray) ne passent pas dans le tunnel.
        b.addDisallowedApplication(packageName)
        val pfd = b.establish() ?: throw IllegalStateException("Android a refusé le VPN : un autre VPN est actif (NPV, etc.). Déconnectez-le, désactivez son « VPN permanent », puis réessayez.")
        tun = pfd

        val log = CrashReporter.hevLog() ?: File(filesDir, "hev.log")
        try { log.delete() } catch (_: Throwable) {}
        val conf = File(filesDir, "hev.yml")
        CrashReporter.step("démarrage tun2socks (hev)")
        // Réglages de débit d'abord ; si cette version de tun2socks ne les
        // reconnaît pas, on repart sur la configuration minimale.
        if (!startTun2Socks(conf, log, pfd, true) && !startTun2Socks(conf, log, pfd, false))
            throw IllegalStateException("Le module tun2socks n'a pas pu démarrer.")
        hevStarted = true
    }

    private fun startTun2Socks(conf: File, log: File, pfd: ParcelFileDescriptor, tuned: Boolean): Boolean = try {
        conf.writeText(hevConfig(log, tuned))
        TProxyService.TProxyStartService(conf.absolutePath, pfd.fd)
    } catch (_: Throwable) { false }

    /**
     * Configuration de tun2socks.
     *
     * Réglages de débit (tuned) :
     *   connect-timeout      : 10 s — le temps qu'une poignée de main complète
     *                          (passerelle + TLS + WebSocket) aboutisse en 3G.
     *   read-write-timeout   : 5 min au lieu de 1 min — les connexions au repos
     *                          (messageries, lecture vidéo en pause) ne sont
     *                          plus coupées puis rouvertes.
     *   limit-nofile         : 65535 — beaucoup d'onglets / d'applis en même temps.
     *   tcp-buffer-size      : 128 Ko au lieu de 64 Ko — moins d'allers-retours
     *                          sur les gros téléchargements.
     *   udp-recv-buffer-size : 512 Ko — appels et jeux plus fluides.
     */
    private fun hevConfig(log: File, tuned: Boolean): String {
        val base =
            "tunnel:\n" +
            "  mtu: 8500\n" +
            "  ipv4: 198.18.0.1\n" +
            "socks5:\n" +
            "  port: $SOCKS_PORT\n" +
            "  address: 127.0.0.1\n" +
            "  udp: 'udp'\n" +
            "misc:\n" +
            "  task-stack-size: 81920\n"
        val speed = if (!tuned) "" else
            "  connect-timeout: 10000\n" +
            "  read-write-timeout: 300000\n" +
            "  limit-nofile: 65535\n" +
            "  tcp-buffer-size: 131072\n" +
            "  udp-recv-buffer-size: 524288\n"
        return base + speed +
            "  log-file: ${log.absolutePath}\n" +
            "  log-level: warn\n"
    }

    private fun monitor(my: Int) {
        // Battement de cœur indépendant : l'appli sait que le VPN tourne, même
        // pendant une reconnexion qui bloque la boucle plusieurs secondes.
        Thread {
            while (alive(my)) {
                VpnState.save()
                try { Thread.sleep(2000) } catch (_: InterruptedException) { break }
            }
        }.apply { isDaemon = true; name = "kamer-heartbeat" }.start()
        var tick = 0
        while (alive(my)) {
            try { Thread.sleep(1000) } catch (_: InterruptedException) { return }
            if (!alive(my)) return
            // Le ping traverse le tunnel : toutes les 30 s suffit. Plus souvent,
            // il consomme du quota et occupe la liaison pour rien.
            if (tick % 30 == 1) startPing(my)
            tick++
            val st = try { TProxyService.TProxyGetStats() } catch (_: Throwable) { null }
            val sk = socks
            if (sk != null) {
                // Mode SSH : seulement les données réellement transportées
                // (les paquets UDP que SSH ne peut pas porter ne sont pas comptés).
                VpnState.tx = sk.upBytes.get()
                VpnState.rx = sk.downBytes.get()
            } else if (st != null && st.size >= 4) {
                VpnState.tx = st[1]
                VpnState.rx = st[3]
            }
            VpnState.save() // + battement de cœur pour l'écran

            // Arrêt demandé par l'écran
            val stopFile = File(filesDir, STOP_FILE)
            if (stopFile.exists()) {
                stopFile.delete()
                stopTunnel()
                return
            }
            // Garde-fous (l'appli peut être fermée) : quota du serveur et date d'expiration
            if (bytesLimit > 0 && VpnState.tx + VpnState.rx >= bytesLimit) {
                try { File(filesDir, CFG_FILE).delete() } catch (_: Throwable) {}
                fail("Quota épuisé pour ce serveur. Tunnel fermé.", my)
                return
            }
            if (expiresAtMs > 0 && System.currentTimeMillis() >= expiresAtMs) {
                try { File(filesDir, CFG_FILE).delete() } catch (_: Throwable) {}
                fail("L'accès à ce serveur a expiré. Tunnel fermé.", my)
                return
            }
            // Tunnel monté mais rien ne revient : inutile d'afficher « Protégé »
            // pendant que le client ne peut rien faire. On coupe et on explique.
            // Seuil prudent : au moins 50 Ko envoyés, plus d'une minute, 0 octet reçu.
            if (VpnState.rx == 0L && VpnState.tx >= 50_000L && tick > 60) {
                try { File(filesDir, CFG_FILE).delete() } catch (_: Throwable) {}
                fail("Le tunnel est monté mais ne reçoit aucune donnée.\n" + engineLog(), my)
                return
            }
            val t = ssh
            if (t != null && !t.isAlive) {
                // Reconnexion automatique sans couper le VPN.
                if (!reconnectSsh(t, my)) { fail("Connexion SSH perdue (reconnexion impossible).", my); return }
            }
            if (xray != null && xray?.isRunning == false) { fail("Le moteur Xray s'est arrêté.", my); return }
        }
    }

    /** Derniers messages des deux moteurs, pour un diagnostic lisible à l'écran. */
    private fun engineLog(): String {
        val sb = StringBuilder()
        try {
            val x = File(filesDir, XrayRunner.LOG_FILE)
            if (x.exists() && x.length() > 0)
                sb.append("\n--- Xray ---\n").append(x.readText().trim().takeLast(700))
        } catch (_: Throwable) {}
        try {
            val r = File(filesDir, XrayRunner.RELAY_LOG)
            if (r.exists() && r.length() > 0)
                sb.append("\n--- Passerelle ---\n").append(r.readText().trim().takeLast(500))
        } catch (_: Throwable) {}
        try {
            val h = File(filesDir, "hev.log")
            if (h.exists() && h.length() > 0)
                sb.append("\n--- tun2socks ---\n").append(h.readText().trim().takeLast(400))
        } catch (_: Throwable) {}
        if (sb.isEmpty())
            sb.append("Aucun message d'erreur des moteurs : la passerelle ou le serveur ne répond pas.")
        return sb.toString()
    }

    @Volatile private var pinging = false

    /**
     * Vrai ping : une petite requête HTTP (réponse 204 vide) envoyée À TRAVERS le tunnel,
     * comme le « délai réel » de v2rayNG. Mesure le temps aller-retour complet.
     */
    private fun startPing(my: Int) {
        if (pinging) return
        pinging = true
        Thread {
            try {
                val ms = measurePing()
                if (alive(my) && ms > 0) VpnState.pingMs = ms
            } catch (_: Throwable) {
            } finally {
                pinging = false
            }
        }.also { it.isDaemon = true; it.start() }
    }

    private fun measurePing(): Int {
        val host = "www.gstatic.com"
        java.net.Socket().use { s ->
            s.soTimeout = 8000
            s.tcpNoDelay = true
            s.connect(java.net.InetSocketAddress("127.0.0.1", SOCKS_PORT), 2000)
            val i = java.io.DataInputStream(s.getInputStream())
            val o = s.getOutputStream()
            val t0 = System.nanoTime()
            o.write(byteArrayOf(5, 1, 0)); o.flush()
            i.readFully(ByteArray(2))
            val h = host.toByteArray()
            o.write(byteArrayOf(5, 1, 0, 3, h.size.toByte()) + h + byteArrayOf(0, 80))
            o.flush()
            val r = ByteArray(4); i.readFully(r)
            if (r[1].toInt() != 0) return -1
            when (r[3].toInt()) {
                1 -> i.readFully(ByteArray(6))
                4 -> i.readFully(ByteArray(18))
                3 -> i.readFully(ByteArray(i.readUnsignedByte() + 2))
            }
            o.write("GET /generate_204 HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n".toByteArray())
            o.flush()
            if (i.read() < 0) return -1 // premier octet de la réponse
            return ((System.nanoTime() - t0) / 1_000_000).toInt().coerceIn(1, 9999)
        }
    }

    private fun reconnectSsh(t: SshTunnel, my: Int): Boolean {
        // Coupure du réseau mobile (changement d'antenne, signal faible...) :
        // on réessaie pendant environ 2 minutes sans couper le VPN.
        goForeground("Reconnexion…")
        VpnState.reconnecting = true
        try {
            for (i in 1..12) {
                if (!alive(my)) return false
                try {
                    t.close()
                    t.connect()
                    goForeground("Connecté")
                    return true
                } catch (_: Throwable) {
                    val wait = minOf(1500L * i, 8000L)
                    try { Thread.sleep(wait) } catch (_: InterruptedException) { return false }
                }
            }
            return false
        } finally {
            VpnState.reconnecting = false
        }
    }

    /** Service au premier plan : Android ne coupe plus le VPN quand on change d'appli. */
    private fun goForeground(text: String) {
        try {
            val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            val chId = "tchiroma_vpn"
            if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(chId) == null) {
                nm.createNotificationChannel(
                    NotificationChannel(chId, "KAMER VPN", NotificationManager.IMPORTANCE_LOW)
                )
            }
            val open = packageManager.getLaunchIntentForPackage(packageName)
            val pi = if (open != null) PendingIntent.getActivity(
                this, 0, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            ) else null
            val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, chId)
                    else @Suppress("DEPRECATION") Notification.Builder(this)
            b.setContentTitle("KAMER VPN")
                .setContentText(text)
                .setSmallIcon(applicationInfo.icon)
                .setOngoing(true)
            if (pi != null) b.setContentIntent(pi)
            val n = b.build()
            if (Build.VERSION.SDK_INT >= 34) {
                try {
                    startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED)
                } catch (_: Throwable) {
                    // Type refusé sur ce téléphone : on essaie le type « usage spécial ».
                    startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
                }
            } else {
                startForeground(1, n)
            }
        } catch (_: Throwable) {
            // Si Android refuse le premier plan, le VPN fonctionne quand même.
        }
    }

    private fun fail(msg: String, my: Int) {
        if (!alive(my)) return
        gen++
        // Pas de relance automatique après un échec (évite une boucle).
        try { File(filesDir, CFG_FILE).delete() } catch (_: Throwable) {}
        VpnState.error = msg
        VpnState.phase = "error"
        cleanup()
        CrashReporter.clearStep()
        stopSelf()
    }

    /** Arrêt demandé par l'utilisateur (peut être appelé depuis le thread principal). */
    fun stopTunnel() {
        gen++
        VpnState.phase = "idle"
        Thread {
            cleanup()
            CrashReporter.clearStep()
            stopSelf()
        }.start()
    }

    @Synchronized
    private fun cleanup() {
        if (hevStarted) {
            try { TProxyService.TProxyStopService() } catch (_: Throwable) {}
            hevStarted = false
        }
        try { tun?.close() } catch (_: Throwable) {}
        tun = null
        try { socks?.stop() } catch (_: Throwable) {}
        socks = null
        try { ssh?.close() } catch (_: Throwable) {}
        ssh = null
        try { xray?.stop() } catch (_: Throwable) {}
        xray = null
    }

    override fun onRevoke() {
        // Un autre VPN a pris la place, ou l'utilisateur a coupé depuis Android.
        try { File(filesDir, CFG_FILE).delete() } catch (_: Throwable) {}
        stopTunnel()
        super.onRevoke()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Appli fermée depuis les applis récentes : le VPN continue (rien à faire).
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }
}
