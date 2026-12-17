package com.tchiroma.vpn

import android.content.Context
import android.net.LocalSocket
import android.net.LocalSocketAddress
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Base64
import libv2ray.Libv2ray
import libv2ray.V2RayPoint
import libv2ray.V2RayVPNServiceSupportsSet
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileDescriptor
import java.io.FileOutputStream
import java.net.InetSocketAddress
import java.net.Socket

/**
 * Moteur V2Ray / Xray repris du projet TCHIROMA (V2Core + V2Service) :
 *  - librairie libv2ray (V2RayPoint, Xray-core) avec la config JSON complète du serveur ;
 *  - tun2socks de TCHIROMA (libv2ray.so) qui fait passer le TUN vers le SOCKS local ;
 *  - interface VPN identique : MTU 1500, 26.26.26.1/30, DNS 1.1.1.1 et 8.8.4.4.
 */
class V2RayEngine(private val service: VpnService) {

    private val ctx: Context = service.applicationContext
    private var point: V2RayPoint? = null
    private var process: Process? = null
    @Volatile private var lastStatus = ""
    var socksPort = 10808
        private set

    // Compteur de données : statistiques d'Xray sur les sorties « proxy » (pas direct / block / dns)
    private val proxyTags = ArrayList<String>()
    @Volatile var upBytes = 0L
        private set
    @Volatile var downBytes = 0L
        private set

    /** Ajoute au compteur ce qu'Xray a transporté depuis le dernier appel (queryStats remet à zéro). */
    fun pollStats() {
        val p = point ?: return
        var u = 0L; var d = 0L
        for (tag in proxyTags) {
            try { u += maxOf(0L, p.queryStats(tag, "uplink")) } catch (_: Throwable) {}
            try { d += maxOf(0L, p.queryStats(tag, "downlink")) } catch (_: Throwable) {}
        }
        upBytes += u; downBytes += d
    }

    val isAlive: Boolean
        get() = try {
            point?.getIsRunning() == true && (process?.let { isRunning(it) } ?: true)
        } catch (_: Throwable) { false }

    private fun isRunning(p: Process): Boolean = try { p.exitValue(); false } catch (_: IllegalThreadStateException) { true }

    // ---------------------------------------------------------------- config

    /**
     * Prépare la config comme TCHIROMA (V2Utilities.parseV2rayJsonFile) :
     * JSON complet gardé tel quel, port SOCKS lu dans les inbounds ; « stats » / « policy » activés pour le compteur.
     * Un lien vless:// vmess:// trojan:// ss:// est converti par Xray lui-même.
     */
    private fun prepare(raw: String): Pair<String, String> {
        val txt = raw.trim()
        if (txt.isEmpty()) throw IllegalStateException("Ce serveur n'a pas de configuration V2Ray.")
        val cfg: JSONObject = if (!txt.startsWith("{")) {
            if (!Libv2ray.isXrayURI(txt)) throw IllegalStateException("Lien V2Ray non reconnu (vless://, vmess://, trojan://, ss://).")
            val conv = Libv2ray.getXrayOutboundFromURI(txt).trim()
            val parsed: Any = if (conv.startsWith("[")) JSONArray(conv) else JSONObject(conv)
            val ob: JSONObject = when {
                parsed is JSONArray -> parsed.getJSONObject(0)
                (parsed as JSONObject).has("outbounds") -> parsed.getJSONArray("outbounds").getJSONObject(0)
                parsed.has("outbound") -> parsed.getJSONObject("outbound")
                else -> parsed
            }
            ob.put("tag", ob.optString("tag").ifEmpty { "proxy" })
            JSONObject()
                .put("log", JSONObject().put("loglevel", "warning"))
                .put("inbounds", JSONArray())
                .put("outbounds", JSONArray().put(ob).put(JSONObject().put("protocol", "freedom").put("tag", "direct")))
        } else {
            try { JSONObject(txt) } catch (e: Throwable) { throw IllegalStateException("JSON V2Ray invalide : ${e.message}") }
        }

        // Port SOCKS des inbounds (comme TCHIROMA) ; s'il n'y en a pas, on en ajoute un.
        var inbounds = cfg.optJSONArray("inbounds")
        if (inbounds == null) { inbounds = JSONArray(); cfg.put("inbounds", inbounds) }
        var found = false
        for (i in 0 until inbounds.length()) {
            val ib = inbounds.optJSONObject(i) ?: continue
            if (ib.optString("protocol") == "socks") {
                socksPort = ib.optInt("port", 10808)
                found = true
                break
            }
        }
        if (!found) {
            socksPort = 10808
            inbounds.put(JSONObject()
                .put("tag", "socks")
                .put("port", socksPort)
                .put("listen", "127.0.0.1")
                .put("protocol", "socks")
                .put("settings", JSONObject().put("auth", "noauth").put("udp", true).put("userLevel", 8))
                .put("sniffing", JSONObject().put("enabled", true)
                    .put("destOverride", JSONArray().put("http").put("tls"))))
        }

        // Adresse du serveur (setDomainName de TCHIROMA)
        var domain = ""
        try {
            val st = cfg.getJSONArray("outbounds").getJSONObject(0).getJSONObject("settings")
            val s = st.optJSONArray("vnext")?.optJSONObject(0) ?: st.optJSONArray("servers")?.optJSONObject(0)
            if (s != null) domain = s.optString("address") + ":" + s.optString("port")
        } catch (_: Throwable) {}

        // Statistiques activées pour le compteur (la config d'origine est remplacée sur ce point)
        proxyTags.clear()
        val obs = cfg.optJSONArray("outbounds") ?: JSONArray()
        for (i in 0 until obs.length()) {
            val ob = obs.optJSONObject(i) ?: continue
            val proto = ob.optString("protocol")
            if (proto == "freedom" || proto == "blackhole" || proto == "dns" || proto == "loopback") continue
            var tag = ob.optString("tag")
            if (tag.isEmpty()) { tag = if (i == 0) "proxy" else "proxy$i"; ob.put("tag", tag) }
            if (!proxyTags.contains(tag)) proxyTags.add(tag)
        }
        cfg.put("stats", JSONObject())
        cfg.put("policy", JSONObject()
            .put("system", JSONObject()
                .put("statsOutboundUplink", true).put("statsOutboundDownlink", true)))
        return cfg.toString() to domain
    }

    // ---------------------------------------------------------------- démarrage

    fun start(rawConfig: String) {
        val (config, domain) = prepare(rawConfig)

        // geoip.dat / geosite.dat (fournis par la librairie) copiés comme dans TCHIROMA
        val assetsPath = userAssetsPath()
        try {
            val list = ctx.assets.list("") ?: emptyArray()
            for (name in list) {
                if (name == "geoip.dat" || name == "geosite.dat") {
                    val dst = File(assetsPath, name)
                    if (!dst.exists() || dst.length() == 0L) {
                        ctx.assets.open(name).use { i -> FileOutputStream(dst).use { o -> i.copyTo(o) } }
                    }
                }
            }
        } catch (_: Throwable) {}

        CrashReporter.step("démarrage du moteur V2Ray (TCHIROMA)")
        Libv2ray.initV2Env(assetsPath, xudpKey())
        try {
            Libv2ray.testConfig(config)
        } catch (e: Throwable) {
            throw IllegalStateException("Config V2Ray refusée : ${e.message ?: e.javaClass.simpleName}")
        }
        val p = Libv2ray.newV2RayPoint(object : V2RayVPNServiceSupportsSet {
            override fun shutdown(): Long = 0
            override fun prepare(): Long = 0
            override fun protect(l: Long): Boolean = service.protect(l.toInt())
            override fun onEmitStatus(l: Long, s: String?): Long { lastStatus = s ?: ""; return 0 }
            override fun setup(s: String?): Long = 0
        }, Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1)
        point = p
        p.setConfigureFileContent(config)
        p.setDomainName(domain)
        try {
            p.runLoop(false)
        } catch (e: Throwable) {
            stop()
            throw IllegalStateException("Le moteur V2Ray n'a pas démarré : ${e.message ?: lastStatus}")
        }

        // Attendre que le SOCKS local écoute (5 s max)
        val end = System.currentTimeMillis() + 5000
        while (System.currentTimeMillis() < end) {
            try { Socket().use { it.connect(InetSocketAddress("127.0.0.1", socksPort), 300) }; return } catch (_: Throwable) {}
            Thread.sleep(150)
        }
        stop()
        throw IllegalStateException("Le moteur V2Ray ne répond pas (${lastStatus.ifEmpty { "port $socksPort fermé" }}).")
    }

    /** Lance tun2socks de TCHIROMA sur l'interface VPN (V2Service.runTun2socks + sendFd). */
    fun startTun2socks(tun: ParcelFileDescriptor) {
        val bin = File(ctx.applicationInfo.nativeLibraryDir, "libv2ray.so")
        if (!bin.exists()) throw IllegalStateException("Module tun2socks V2Ray absent de l'APK (libv2ray.so).")
        val sock = File(ctx.filesDir, "sock_path")
        try { sock.delete() } catch (_: Throwable) {}
        val cmd = listOf(
            bin.absolutePath,
            "--netif-ipaddr", "26.26.26.2",
            "--netif-netmask", "255.255.255.252",
            "--socks-server-addr", "127.0.0.1:$socksPort",
            "--tunmtu", "1500",
            "--sock-path", "sock_path",
            "--enable-udprelay",
            "--loglevel", "error"
        )
        CrashReporter.step("démarrage tun2socks (TCHIROMA)")
        process = ProcessBuilder(cmd).redirectErrorStream(true).directory(ctx.filesDir).start()
        // Vide la sortie du programme pour qu'il ne se bloque jamais
        Thread {
            try { process?.inputStream?.use { s -> val b = ByteArray(4096); while (s.read(b) >= 0) {} } } catch (_: Throwable) {}
        }.also { it.isDaemon = true }.start()
        sendFd(tun.fileDescriptor, sock.absolutePath)
    }

    private fun sendFd(fd: FileDescriptor, path: String) {
        var tries = 0
        while (true) {
            Thread.sleep(50L shl tries)
            try {
                LocalSocket().use { ls ->
                    ls.connect(LocalSocketAddress(path, LocalSocketAddress.Namespace.FILESYSTEM))
                    ls.setFileDescriptorsForSend(arrayOf(fd))
                    ls.outputStream.write(42)
                    ls.setFileDescriptorsForSend(null)
                    ls.shutdownOutput()
                }
                return
            } catch (e: Throwable) {
                if (++tries > 5) throw IllegalStateException("tun2socks n'a pas reçu l'interface VPN (${e.message}).")
            }
        }
    }

    fun stop() {
        try { process?.destroy() } catch (_: Throwable) {}
        process = null
        try { point?.stopLoop() } catch (_: Throwable) {}
        point = null
    }

    private fun userAssetsPath(): String {
        val ext = ctx.getExternalFilesDir("assets")
        val dir = if (ext != null && (ext.exists() || ext.mkdirs())) ext else ctx.getDir("assets", 0)
        return dir.absolutePath
    }

    /** Même clé XUDP que TCHIROMA (V2Utilities.getDeviceIdForXUDPBaseKey). */
    private fun xudpKey(): String {
        val b = "android_id".toByteArray(Charsets.UTF_8).copyOf(32)
        return Base64.encodeToString(b, Base64.NO_PADDING or Base64.URL_SAFE or Base64.NO_WRAP)
    }
}
