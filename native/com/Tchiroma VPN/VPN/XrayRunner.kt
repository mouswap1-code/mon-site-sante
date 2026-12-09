package com.tchiroma.vpn

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.lang.reflect.Proxy
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket

/**
 * Lance Xray-core (libv2ray.aar) en SOCKS5 local sur 127.0.0.1:10808.
 * Utilise la réflexion pour ne pas casser la compilation si l'API de l'AAR change.
 */
class XrayRunner(private val ctx: Context) {
    private var controller: Any? = null

    val isRunning: Boolean
        get() {
            val c = controller ?: return false
            return try {
                val m = c.javaClass.methods.firstOrNull { it.name == "getIsRunning" || it.name == "isRunning" }
                (m?.invoke(c) as? Boolean) ?: true
            } catch (_: Throwable) { true }
        }

    fun start(configJson: String) {
        val cfg = normalize(configJson)
        val lib = try {
            Class.forName("libv2ray.Libv2ray")
        } catch (_: ClassNotFoundException) {
            throw IllegalStateException("Moteur Xray absent de cette version de l'application.")
        }
        // 2e argument = clé XUDP : exactement 32 octets, encodés en base64 (URL, sans "=").
        val androidId = try {
            android.provider.Settings.Secure.getString(ctx.contentResolver, android.provider.Settings.Secure.ANDROID_ID)
        } catch (_: Throwable) { null } ?: "tchiroma"
        val key32 = java.security.MessageDigest.getInstance("SHA-256").digest(("tchiroma:" + androidId).toByteArray())
        val baseKey = android.util.Base64.encodeToString(
            key32, android.util.Base64.NO_PADDING or android.util.Base64.URL_SAFE or android.util.Base64.NO_WRAP
        )
        lib.methods.firstOrNull { it.name == "initCoreEnv" }
            ?.invoke(null, ctx.filesDir.absolutePath, baseKey)

        val hc = Class.forName("libv2ray.CoreCallbackHandler")
        val handler = Proxy.newProxyInstance(hc.classLoader, arrayOf(hc)) { _, m, _ ->
            when (m.returnType) {
                java.lang.Long.TYPE -> 0L
                java.lang.Integer.TYPE -> 0
                java.lang.Boolean.TYPE -> false
                else -> null
            }
        }
        val ctrl = lib.methods.first { it.name == "newCoreController" && it.parameterTypes.size == 1 }
            .invoke(null, handler) ?: throw IllegalStateException("Xray : contrôleur indisponible.")
        controller = ctrl

        val start = ctrl.javaClass.methods.first { it.name == "startLoop" }
        try {
            if (start.parameterTypes.size == 2) {
                val second: Any = if (start.parameterTypes[1] == java.lang.Long.TYPE) 0L else 0
                start.invoke(ctrl, cfg, second)
            } else start.invoke(ctrl, cfg)
        } catch (e: java.lang.reflect.InvocationTargetException) {
            throw IllegalStateException("Xray : " + (e.targetException?.message ?: "démarrage impossible"))
        }

        // Attend que le SOCKS local soit prêt.
        val end = System.currentTimeMillis() + 10000
        while (System.currentTimeMillis() < end) {
            try {
                Socket().use { it.connect(InetSocketAddress("127.0.0.1", TchiromaVpnService.SOCKS_PORT), 300) }
                return
            } catch (_: Throwable) { Thread.sleep(200) }
        }
        throw IllegalStateException("Xray n'a pas démarré (configuration JSON invalide ?).")
    }

    fun stop() {
        val c = controller ?: return
        try { c.javaClass.methods.firstOrNull { it.name == "stopLoop" }?.invoke(c) } catch (_: Throwable) {}
        controller = null
    }

    // ---- Normalisation de la config du panel ----
    private fun normalize(raw: String): String {
        val j = try { JSONObject(raw) } catch (_: Throwable) {
            throw IllegalStateException("Config V2Ray/Xray illisible : le champ doit contenir du JSON (pas un lien vless:// ou vmess://).")
        }
        j.put("log", JSONObject().put("loglevel", "warning"))
        val inb = JSONObject()
            .put("tag", "socks-in")
            .put("listen", "127.0.0.1")
            .put("port", TchiromaVpnService.SOCKS_PORT)
            .put("protocol", "socks")
            .put("settings", JSONObject().put("auth", "noauth").put("udp", true).put("ip", "127.0.0.1"))
            .put("sniffing", JSONObject().put("enabled", true).put("destOverride", JSONArray().put("http").put("tls")))
        j.remove("inbound")
        j.put("inbounds", JSONArray().put(inb))

        val outs = j.optJSONArray("outbounds")
        if (outs != null) for (k in 0 until outs.length()) outs.optJSONObject(k)?.let {
            migrateOutbound(it)
            migrateTls(it)
            resolveOutbound(it)
        }
        stripKey(j, "allowInsecure")

        val routing = j.optJSONObject("routing")
        if (routing != null) {
            val s = routing.toString()
            if (s.contains("geoip") || s.contains("geosite")) j.remove("routing")
        }
        if (!j.has("dns")) j.put("dns", JSONObject().put("servers", JSONArray().put("8.8.8.8").put("1.1.1.1")))
        return j.toString()
    }

    /** Anciennes configs (v2rayNG...) : "proxySettings" remplacé par "streamSettings.sockopt.dialerProxy". */
    private fun migrateOutbound(ob: JSONObject) {
        if (!ob.has("proxySettings")) return
        val tag = ob.optJSONObject("proxySettings")?.optString("tag").orEmpty()
        ob.remove("proxySettings")
        if (tag.isEmpty()) return
        val ss = ob.optJSONObject("streamSettings") ?: JSONObject().also { ob.put("streamSettings", it) }
        val so = ss.optJSONObject("sockopt") ?: JSONObject().also { ss.put("sockopt", it) }
        if (so.optString("dialerProxy").isEmpty()) so.put("dialerProxy", tag)
    }

    /**
     * "allowInsecure" a été supprimé de Xray. Pour garder le même comportement
     * (accepter le certificat du serveur), on lit son certificat et on l'épingle
     * avec "pinnedPeerCertSha256".
     */
    private fun migrateTls(ob: JSONObject) {
        val stream = ob.optJSONObject("streamSettings") ?: return
        val tls = stream.optJSONObject("tlsSettings") ?: return
        if (!tls.has("allowInsecure")) return
        val insecure = tls.optBoolean("allowInsecure")
        tls.remove("allowInsecure")
        if (!insecure || tls.optString("pinnedPeerCertSha256").isNotEmpty()) return
        val (host, port) = firstNode(ob) ?: return
        val sni = tls.optString("serverName").ifEmpty { host }
        val hash = fetchCertSha256(host, port, sni)
        if (hash != null) tls.put("pinnedPeerCertSha256", hash)
        else if (!isIp(host) && sni != host && tls.optString("verifyPeerCertByName").isEmpty())
            tls.put("verifyPeerCertByName", host)
    }

    private fun firstNode(ob: JSONObject): Pair<String, Int>? {
        val st = ob.optJSONObject("settings") ?: return null
        val n = st.optJSONArray("vnext")?.optJSONObject(0)
            ?: st.optJSONArray("servers")?.optJSONObject(0)
            ?: (if (st.has("address")) st else null)
            ?: return null
        val h = n.optString("address")
        if (h.isEmpty()) return null
        return Pair(h, n.optInt("port", 443))
    }

    /** Empreinte SHA-256 (hex) du certificat présenté par le serveur. */
    private fun fetchCertSha256(host: String, port: Int, sni: String): String? = try {
        val tm = arrayOf<javax.net.ssl.TrustManager>(object : javax.net.ssl.X509TrustManager {
            override fun checkClientTrusted(c: Array<java.security.cert.X509Certificate>?, a: String?) {}
            override fun checkServerTrusted(c: Array<java.security.cert.X509Certificate>?, a: String?) {}
            override fun getAcceptedIssuers(): Array<java.security.cert.X509Certificate> = arrayOf()
        })
        val ctx = javax.net.ssl.SSLContext.getInstance("TLS")
        ctx.init(null, tm, java.security.SecureRandom())
        val raw = Socket()
        raw.connect(InetSocketAddress(host, port), 8000)
        raw.soTimeout = 8000
        val ssl = ctx.socketFactory.createSocket(raw, sni, port, true) as javax.net.ssl.SSLSocket
        if (!isIp(sni)) {
            val p = ssl.sslParameters
            p.serverNames = listOf(javax.net.ssl.SNIHostName(sni))
            ssl.sslParameters = p
        }
        ssl.startHandshake()
        val cert = ssl.session.peerCertificates[0].encoded
        try { ssl.close() } catch (_: Throwable) {}
        java.security.MessageDigest.getInstance("SHA-256").digest(cert)
            .joinToString("") { "%02x".format(it.toInt() and 0xff) }
    } catch (_: Throwable) { null }

    private fun stripKey(o: Any?, key: String) {
        when (o) {
            is JSONObject -> {
                o.remove(key)
                val names = o.keys().asSequence().toList()
                for (k in names) stripKey(o.opt(k), key)
            }
            is JSONArray -> for (i in 0 until o.length()) stripKey(o.opt(i), key)
        }
    }

    private fun isIp(h: String) = h.contains(':') || Regex("^\\d{1,3}(\\.\\d{1,3}){3}$").matches(h)

    private fun resolve(h: String): String? = try {
        InetAddress.getAllByName(h).firstOrNull { it is Inet4Address }?.hostAddress
    } catch (_: Throwable) { null }

    private fun resolveOutbound(ob: JSONObject) {
        val settings = ob.optJSONObject("settings") ?: return
        val stream = ob.optJSONObject("streamSettings")
        val nodes = ArrayList<JSONObject>()
        settings.optJSONArray("vnext")?.let { for (i in 0 until it.length()) it.optJSONObject(i)?.let(nodes::add) }
        settings.optJSONArray("servers")?.let { for (i in 0 until it.length()) it.optJSONObject(i)?.let(nodes::add) }
        if (settings.has("address")) nodes.add(settings)
        for (n in nodes) {
            val host = n.optString("address")
            if (host.isEmpty() || isIp(host)) continue
            val ip = resolve(host) ?: continue
            n.put("address", ip)
            if (stream != null) keepName(stream, host)
        }
    }

    private fun keepName(stream: JSONObject, name: String) {
        val sec = stream.optString("security")
        if (sec == "tls") {
            val t = stream.optJSONObject("tlsSettings") ?: JSONObject().also { stream.put("tlsSettings", it) }
            if (t.optString("serverName").isEmpty()) t.put("serverName", name)
        } else if (sec == "reality") {
            val t = stream.optJSONObject("realitySettings")
            if (t != null && t.optString("serverName").isEmpty()) t.put("serverName", name)
        }
        when (stream.optString("network")) {
            "ws" -> {
                val w = stream.optJSONObject("wsSettings") ?: JSONObject().also { stream.put("wsSettings", it) }
                val h = w.optJSONObject("headers") ?: JSONObject().also { w.put("headers", it) }
                if (h.optString("Host").isEmpty() && w.optString("host").isEmpty()) h.put("Host", name)
            }
            "httpupgrade" -> stream.optJSONObject("httpupgradeSettings")?.let { if (it.optString("host").isEmpty()) it.put("host", name) }
            "xhttp", "splithttp" -> (stream.optJSONObject("xhttpSettings") ?: stream.optJSONObject("splithttpSettings"))
                ?.let { if (it.optString("host").isEmpty()) it.put("host", name) }
        }
    }
}
