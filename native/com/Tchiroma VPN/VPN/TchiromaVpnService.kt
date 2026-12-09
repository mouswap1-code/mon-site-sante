package com.tchiroma.vpn

import android.content.Intent
import android.net.VpnService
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
                    VpnState.pingMs = t.connectMs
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
            .setSession("Tchiroma VPN")
            .setMtu(1500)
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
            "  mtu: 1500\n" +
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
        while (alive(my)) {
            try { Thread.sleep(1000) } catch (_: InterruptedException) { return }
            if (!alive(my)) return
            val st = try { TProxyService.TProxyGetStats() } catch (_: Throwable) { null }
            if (st != null && st.size >= 4) {
                VpnState.tx = st[1]
                VpnState.rx = st[3]
            }
            if (ssh != null && ssh?.isAlive == false) { fail("Connexion SSH perdue.", my); return }
            if (xray != null && xray?.isRunning == false) { fail("Le moteur Xray s'est arrêté.", my); return }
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
