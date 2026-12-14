package com.tchiroma.vpn

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.InetSocketAddress
import java.net.Socket

/**
 * Moteur sing-box : VLESS, VMess, Trojan, Shadowsocks, Hysteria 1/2, TUIC, AnyTLS...
 *
 * Le binaire sing-box est livré dans l'APK sous le nom « libsingbox.so »
 * (dossier jniLibs) : Android l'installe dans nativeLibraryDir, le seul
 * endroit d'où une appli a le droit de lancer un exécutable.
 *
 * Comme pour Xray, sing-box ouvre un proxy local (127.0.0.1:SOCKS_PORT) et
 * hev-socks5-tunnel y envoie tout le trafic du téléphone. Le processus
 * appartient à l'appli, qui est exclue du VPN : ses connexions vers le
 * serveur ne bouclent pas dans le tunnel.
 */
class SingBoxRunner(private val ctx: Context) {
    private var proc: Process? = null
    private val logLines = ArrayDeque<String>()

    companion object {
        private const val BIN = "libsingbox.so"

        fun binary(ctx: Context) = File(ctx.applicationInfo.nativeLibraryDir, BIN)

        fun available(ctx: Context): Boolean = try { binary(ctx).isFile } catch (_: Throwable) { false }

        private fun isIp(h: String) = h.contains(':') || Regex("^\\d{1,3}(\\.\\d{1,3}){3}$").matches(h)

        /**
         * Config complète : NOTRE entrée locale + le serveur envoyé par l'appli.
         * Le nom du serveur est résolu ici (HostResolver : DNS du téléphone, puis
         * DNS sécurisé, puis dernière adresse connue) ; le SNI et l'en-tête Host
         * gardent le nom d'origine.
         */
        fun prepare(outboundJson: String, socksPort: Int): String {
            val ob = try { JSONObject(outboundJson) } catch (_: Throwable) {
                throw IllegalStateException("Configuration sing-box illisible (JSON invalide).")
            }
            if (ob.optString("type").isEmpty() || ob.optString("server").isEmpty())
                throw IllegalStateException("Configuration sing-box sans serveur.")
            ob.put("tag", "proxy")
            ob.remove("detour")
            // Chaînage (ancien « dialerProxy » de Xray) : le serveur est joint À TRAVERS
            // un proxy intermédiaire (ex. proxy HTTP de l'opérateur). C'est ce proxy
            // qui résout le nom du serveur ; on ne résout ici que le sien.
            val chain = ob.optJSONObject("_chain")
            ob.remove("_chain")
            if (chain != null) {
                if (chain.optString("type").isEmpty() || chain.optString("server").isEmpty())
                    throw IllegalStateException("Proxy intermédiaire sans adresse.")
                chain.put("tag", "chain")
                chain.remove("detour")
                chain.remove("_chain")
                val ch = chain.optString("server").trim()
                if (!isIp(ch)) {
                    CrashReporter.step("résolution DNS du proxy intermédiaire")
                    HostResolver.resolve(ch).hostAddress?.let { if (it.isNotEmpty()) chain.put("server", it) }
                }
                ob.put("detour", "chain")
            }

            val host = ob.optString("server").trim()
            if (chain == null && !isIp(host)) {
                CrashReporter.step("résolution DNS du serveur")
                val ip = HostResolver.resolve(host).hostAddress
                if (!ip.isNullOrEmpty()) {
                    ob.put("server", ip)
                    ob.optJSONObject("tls")?.let { tls ->
                        if (tls.optBoolean("enabled") && tls.optString("server_name").isEmpty())
                            tls.put("server_name", host)
                    }
                    ob.optJSONObject("transport")?.let { tr ->
                        when (tr.optString("type")) {
                            "ws" -> {
                                val h = tr.optJSONObject("headers") ?: JSONObject().also { tr.put("headers", it) }
                                if (!h.has("Host") && !h.has("host")) h.put("Host", host)
                            }
                            "httpupgrade" -> if (tr.optString("host").isEmpty()) tr.put("host", host)
                            "http" -> if (!tr.has("host")) tr.put("host", JSONArray().put(host))
                        }
                    }
                }
            }

            val inbound = JSONObject()
                .put("type", "mixed")
                .put("tag", "kamer-in")
                .put("listen", "127.0.0.1")
                .put("listen_port", socksPort)
            val rules = JSONArray()
                .put(JSONObject().put("action", "sniff"))
                .put(JSONObject().put("ip_is_private", true).put("outbound", "direct"))
            return JSONObject()
                .put("log", JSONObject().put("level", "warn").put("timestamp", false))
                .put("inbounds", JSONArray().put(inbound))
                .put("outbounds", JSONArray().put(ob).also { if (chain != null) it.put(chain) }
                    .put(JSONObject().put("type", "direct").put("tag", "direct")))
                .put("route", JSONObject().put("rules", rules).put("final", "proxy"))
                .toString()
        }
    }

    val isAlive: Boolean
        get() {
            val p = proc ?: return false
            return try { p.exitValue(); false } catch (_: IllegalThreadStateException) { true }
        }

    /** Dernières lignes du journal de sing-box (pour expliquer une erreur). */
    fun lastLog(): String = synchronized(logLines) { logLines.joinToString("\n") }

    private fun lastError(): String {
        val lines = synchronized(logLines) { logLines.toList() }
        val l = lines.lastOrNull { it.contains("FATAL") || it.contains("ERROR") } ?: lines.lastOrNull() ?: ""
        // « FATAL[0000] start service: ... » -> garder le message
        return l.substringAfter("] ", l).take(300)
    }

    fun start(outboundJson: String, socksPort: Int) {
        if (!available(ctx))
            throw IllegalStateException("Le moteur sing-box n'est pas inclus dans cet APK (libsingbox.so absente).")
        val config = prepare(outboundJson, socksPort)

        val dir = File(ctx.filesDir, "singbox").apply { mkdirs() }
        val cfgFile = File(dir, "config.json")
        cfgFile.writeText(config)

        CrashReporter.step("démarrage du moteur sing-box")
        val p = ProcessBuilder(binary(ctx).absolutePath, "run", "-c", cfgFile.absolutePath, "-D", dir.absolutePath, "--disable-color")
            .directory(dir)
            .redirectErrorStream(true)
            .also { it.environment()["HOME"] = dir.absolutePath }
            .start()
        proc = p

        // Journal lu en continu (sinon le tampon se remplit et sing-box se bloque)
        Thread {
            try {
                p.inputStream.bufferedReader().forEachLine { line ->
                    synchronized(logLines) {
                        logLines.addLast(line)
                        while (logLines.size > 40) logLines.removeFirst()
                    }
                }
            } catch (_: Throwable) {}
        }.apply { isDaemon = true; name = "kamer-singbox-log" }.start()

        try {
            // Attendre que le proxy local écoute vraiment (5 s max)
            val deadline = System.currentTimeMillis() + 5000
            while (System.currentTimeMillis() < deadline) {
                if (!isAlive) {
                    Thread.sleep(150) // laisser arriver la dernière ligne du journal
                    throw IllegalStateException("sing-box a refusé la configuration : ${lastError().ifEmpty { "erreur inconnue" }}")
                }
                try {
                    Socket().use { it.connect(InetSocketAddress("127.0.0.1", socksPort), 300) }
                    return
                } catch (_: Throwable) {
                    Thread.sleep(150)
                }
            }
            throw IllegalStateException("Le moteur sing-box n'a pas démarré" +
                lastError().let { if (it.isNotEmpty()) " ($it)." else "." })
        } catch (e: Throwable) {
            stop()
            throw e
        } finally {
            // La config (identifiants du serveur) ne reste pas sur le téléphone.
            try { cfgFile.delete() } catch (_: Throwable) {}
        }
    }

    fun stop() {
        val p = proc
        proc = null
        if (p != null) {
            try { p.destroy() } catch (_: Throwable) {}
            try {
                // Laisser 1 s pour s'arrêter proprement, puis forcer
                val end = System.currentTimeMillis() + 1000
                while (System.currentTimeMillis() < end) {
                    try { p.exitValue(); return } catch (_: IllegalThreadStateException) { Thread.sleep(50) }
                }
                if (android.os.Build.VERSION.SDK_INT >= 26) p.destroyForcibly()
            } catch (_: Throwable) {}
        }
    }
}
