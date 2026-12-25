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
    private var v2: V2RayEngine? = null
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
                "v2ray" -> {
                    // Moteur V2Ray de TCHIROMA (libv2ray), relié au TUN par hev
                    val v = V2RayEngine(this)
                    v2 = v
                    v.start(j.opt("v2ray")?.toString() ?: "")
                }
                else -> throw IllegalStateException("Protocole non pris en charge.")
            }
            if (!alive(my)) return
            val eng = v2
            if (eng != null) establishV2Tun(eng) else establishTun()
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

    /**
     * Interface VPN du mode V2Ray.
     * hev-socks5-tunnel (MTU 8500) relie le TUN au SOCKS local d'Xray : plus rapide et moins gourmand
     * que badvpn. S'il ne démarre pas, on repasse à badvpn (MTU 1500), comme avant.
     */
    private fun establishV2Tun(eng: V2RayEngine) {
        try {
            val pfd = buildV2Tun(8500)
            startHev(pfd, "26.26.26.1", eng.socksPort)
            // hev lit sa config dans son propre fil : on vérifie qu'il tourne toujours.
            Thread.sleep(200)
            if (!TProxyService.TProxyIsRunning()) throw IllegalStateException("hev s'est arrêté au démarrage")
            return
        } catch (e: Throwable) {
            // Android a refusé le VPN : badvpn n'y changerait rien.
            if (tun == null) throw e
            CrashReporter.step("hev indisponible (${e.message ?: e.javaClass.simpleName}), retour à badvpn")
            stopHev()
            try { tun?.close() } catch (_: Throwable) {}
            tun = null
        }
        eng.startTun2socks(buildV2Tun(1500))
    }

    private fun buildV2Tun(mtu: Int): ParcelFileDescriptor {
        CrashReporter.step("création de l'interface VPN (V2Ray)")
        val b = Builder()
            .setSession("KAMER VPN")
            .setMtu(mtu)
            .addAddress("26.26.26.1", 30)
            .addRoute("0.0.0.0", 0)
            .addDnsServer("1.1.1.1")
            .addDnsServer("8.8.4.4")
        // Le moteur lui-même ne passe pas dans le tunnel
        b.addDisallowedApplication(packageName)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) b.setMetered(false)
        val pfd = b.establish() ?: throw IllegalStateException("Android a refusé le VPN : un autre VPN est actif (NPV, etc.). Déconnectez-le, désactivez son « VPN permanent », puis réessayez.")
        tun = pfd
        return pfd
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
        // Les connexions de l'appli elle-même (SSH) ne passent pas dans le tunnel.
        b.addDisallowedApplication(packageName)
        val pfd = b.establish() ?: throw IllegalStateException("Android a refusé le VPN : un autre VPN est actif (NPV, etc.). Déconnectez-le, désactivez son « VPN permanent », puis réessayez.")
        tun = pfd

        startHev(pfd, "198.18.0.1", SOCKS_PORT)
    }

    /** Lance hev-socks5-tunnel (TUN -> SOCKS local), pour les modes SSH et V2Ray. */
    private fun startHev(pfd: ParcelFileDescriptor, ipv4: String, socksPort: Int) {
        val log = CrashReporter.hevLog() ?: File(filesDir, "hev.log")
        try { log.delete() } catch (_: Throwable) {}
        val conf = File(filesDir, "hev.yml")
        conf.writeText(
            "tunnel:\n" +
            "  mtu: 8500\n" +
            "  ipv4: $ipv4\n" +
            "socks5:\n" +
            "  port: $socksPort\n" +
            "  address: 127.0.0.1\n" +
            "  udp: 'udp'\n" +
            "misc:\n" +
            "  task-stack-size: 81920\n" +
            "  log-file: ${log.absolutePath}\n" +
            "  log-level: warn\n"
        )
        CrashReporter.step("démarrage tun2socks (hev)")
        if (!TProxyService.TProxyStartService(conf.absolutePath, pfd.fd))
            throw IllegalStateException("Le module tun2socks n'a pas pu démarrer.")
        hevStarted = true
    }

    private fun stopHev() {
        if (!hevStarted) return
        try { TProxyService.TProxyStopService() } catch (_: Throwable) {}
        hevStarted = false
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
            if (tick % 10 == 1) startPing(my) // vrai ping toutes les 10 s
            tick++
            val st = try { TProxyService.TProxyGetStats() } catch (_: Throwable) { null }
            val sk = socks
            val ve = v2
            if (ve != null) {
                // Mode V2Ray : données réellement transportées par Xray
                ve.pollStats()
                VpnState.tx = ve.upBytes
                VpnState.rx = ve.downBytes
            } else if (sk != null) {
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
            val v = v2
            if (v != null && !v.isAlive) {
                fail("Le moteur V2Ray s'est arrêté. Vérifiez la configuration du serveur.", my)
                return
            }
            if (v != null && hevStarted && !TProxyService.TProxyIsRunning()) {
                fail("Le module tun2socks s'est arrêté. Reconnectez-vous.", my)
                return
            }
            val t = ssh
            if (t != null && !t.isAlive) {
                // Reconnexion automatique sans couper le VPN.
                if (!reconnectSsh(t, my)) { fail("Connexion SSH perdue (reconnexion impossible).", my); return }
            }
        }
    }

    @Volatile private var pinging = false
    private val tunnelPing = TunnelPing()

    /** Ping à travers le tunnel, sur une connexion gardée ouverte (voir TunnelPing). */
    private fun startPing(my: Int) {
        if (pinging) return
        pinging = true
        Thread {
            try {
                val ms = tunnelPing.measure(v2?.socksPort ?: SOCKS_PORT)
                if (alive(my)) VpnState.pingMs = ms
            } catch (_: Throwable) {
                // Pas de réponse : l'écran affiche « — » au lieu d'une ancienne valeur.
                if (alive(my)) VpnState.pingMs = 0
            } finally {
                pinging = false
                if (!alive(my)) tunnelPing.close()
            }
        }.also { it.isDaemon = true; it.start() }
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
        tunnelPing.close()
        stopHev()
        try { tun?.close() } catch (_: Throwable) {}
        tun = null
        try { socks?.stop() } catch (_: Throwable) {}
        socks = null
        try { ssh?.close() } catch (_: Throwable) {}
        ssh = null
        try { v2?.stop() } catch (_: Throwable) {}
        v2 = null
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

/**
 * Aller-retour à travers le tunnel : téléphone -> serveur -> gstatic -> retour.
 * La connexion est ouverte une fois puis réutilisée : le temps d'ouverture (TCP, TLS, WebSocket...)
 * n'est donc pas compté, sinon le ping affiché serait plusieurs fois trop grand.
 */
internal class TunnelPing(private val host: String = "www.gstatic.com") {
    @Volatile private var sock: java.net.Socket? = null
    private var sockPort = 0

    fun measure(port: Int): Int {
        if (sock != null && port == sockPort) {
            try { return roundTrip() } catch (_: Throwable) {} // connexion fermée : on en rouvre une
        }
        close()
        try {
            open(port)
            roundTrip() // la première réponse paie l'ouverture du tunnel : on ne la compte pas
            return roundTrip()
        } catch (e: Throwable) {
            close()
            throw e
        }
    }

    fun close() {
        val s = sock
        sock = null
        try { s?.close() } catch (_: Throwable) {}
    }

    private fun open(port: Int) {
        val s = java.net.Socket()
        sock = s
        sockPort = port
        s.soTimeout = 8000
        s.tcpNoDelay = true
        s.connect(java.net.InetSocketAddress("127.0.0.1", port), 2000)
        val i = java.io.DataInputStream(s.getInputStream())
        val o = s.getOutputStream()
        o.write(byteArrayOf(5, 1, 0)); o.flush()
        i.readFully(ByteArray(2))
        val h = host.toByteArray()
        o.write(byteArrayOf(5, 1, 0, 3, h.size.toByte()) + h + byteArrayOf(0, 80)); o.flush()
        val r = ByteArray(4); i.readFully(r)
        if (r[1].toInt() != 0) throw java.io.IOException("SOCKS ${r[1]}")
        when (r[3].toInt()) {
            1 -> i.readFully(ByteArray(6))
            4 -> i.readFully(ByteArray(18))
            3 -> i.readFully(ByteArray(i.readUnsignedByte() + 2))
        }
    }

    /** Une requête (réponse 204 vide) sur la connexion ouverte ; renvoie le temps en ms. */
    private fun roundTrip(): Int {
        val s = sock ?: throw java.io.IOException("fermé")
        val i = s.getInputStream()
        val t0 = System.nanoTime()
        s.getOutputStream().run {
            write("GET /generate_204 HTTP/1.1\r\nHost: $host\r\nConnection: keep-alive\r\n\r\n".toByteArray())
            flush()
        }
        var ms = -1
        var end = 0 // position dans la fin d'en-têtes \r\n\r\n
        var n = 0
        while (end < 4) {
            val b = i.read()
            if (b < 0 || ++n > 8192) throw java.io.IOException("réponse incomplète")
            if (ms < 0) ms = ((System.nanoTime() - t0) / 1_000_000).toInt()
            end = if (b == (if (end % 2 == 0) 13 else 10)) end + 1 else if (b == 13) 1 else 0
        }
        return ms.coerceIn(1, 9999)
    }
}
