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
    }

    private var tun: ParcelFileDescriptor? = null
    private var ssh: SshTunnel? = null
    private var socks: Socks5Server? = null
    private var xray: XrayRunner? = null
    private var hevStarted = false

    // Numéro de la tentative en cours : une ancienne tentative s'arrête d'elle-même.
    @Volatile private var gen = 0

    override fun onCreate() {
        super.onCreate()
        CrashReporter.install(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val cfg = intent?.getStringExtra("cfg")
        if (cfg == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        instance = this
        goForeground("Connexion en cours…")
        val my = ++gen
        VpnState.reset("starting")
        Thread {
            cleanup() // jamais sur le thread principal (accès réseau)
            run(cfg, my)
        }.also { it.isDaemon = true; it.start() }
        return START_NOT_STICKY
    }

    private fun alive(my: Int) = gen == my

    private fun run(cfg: String, my: Int) {
        try {
            val j = JSONObject(cfg)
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
            m = "Nom de domaine introuvable (vérifiez l'adresse du serveur)."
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
        conf.writeText(
            "tunnel:\n" +
            "  mtu: 8500\n" +
            "  ipv4: 198.18.0.1\n" +
            "socks5:\n" +
            "  port: $SOCKS_PORT\n" +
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

    private fun monitor(my: Int) {
        var tick = 0
        while (alive(my)) {
            try { Thread.sleep(1000) } catch (_: InterruptedException) { return }
            if (!alive(my)) return
            if (tick % 10 == 1) startPing(my) // vrai ping toutes les 10 s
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
            val t = ssh
            if (t != null && !t.isAlive) {
                // Reconnexion automatique sans couper le VPN.
                if (!reconnectSsh(t, my)) { fail("Connexion SSH perdue (reconnexion impossible).", my); return }
            }
            if (xray != null && xray?.isRunning == false) { fail("Le moteur Xray s'est arrêté.", my); return }
        }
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
        goForeground("Reconnexion…")
        for (i in 1..4) {
            if (!alive(my)) return false
            try {
                t.close()
                t.connect()
                goForeground("Connecté")
                return true
            } catch (_: Throwable) {
                try { Thread.sleep(1500L * i) } catch (_: InterruptedException) { return false }
            }
        }
        return false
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
                startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED)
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
        stopTunnel()
        super.onRevoke()
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }
}
