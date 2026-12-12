package com.tchiroma.vpn

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.lang.reflect.Proxy
import java.net.InetSocketAddress
import java.net.Socket

/**
 * Lance Xray-core (libv2ray.aar) en SOCKS5 local sur 127.0.0.1:10808.
 * Utilise la réflexion pour ne pas casser la compilation si l'API de l'AAR change.
 *
 * RÈGLE : la configuration du panel est transmise au moteur telle quelle, sauf
 * pour ce que ce moteur n'accepte plus. On ne change que :
 *   - l'entrée SOCKS locale (tun2socks doit la trouver) ;
 *   - "proxySettings", supprimé des versions récentes de Xray, converti en
 *     "streamSettings.sockopt.dialerProxy" (même comportement) ;
 *   - les règles de routage qui auraient besoin de geoip.dat / geosite.dat,
 *     absents de l'APK — les autres règles sont conservées.
 *
 * Ce qu'il ne faut SURTOUT PAS toucher :
 *   - l'adresse d'une sortie relayée : c'est le relais qui résout le nom, et la
 *     passerelle filtre justement sur ce nom d'hôte. La remplacer par une IP =
 *     le tunnel se monte mais plus aucune donnée ne passe.
 *   - "allowInsecure" : conservé. Si le moteur le refuse, on réessaie sans.
 */
class XrayRunner(private val ctx: Context) {
    private var controller: Any? = null

    private val relays = ArrayList<PayloadRelay>()

    companion object {
        const val LOG_FILE = "xray.log"
        const val RELAY_LOG = "relay.log"
    }

    val isRunning: Boolean
        get() {
            val c = controller ?: return false
            return try {
                val m = c.javaClass.methods.firstOrNull { it.name == "getIsRunning" || it.name == "isRunning" }
                (m?.invoke(c) as? Boolean) ?: true
            } catch (_: Throwable) { true }
        }

    fun start(configJson: String) {
        initEnv()
        try {
            launch(normalize(configJson, false))
        } catch (e: IllegalStateException) {
            // Certaines versions de Xray refusent "allowInsecure" : on réessaie
            // sans, le certificat du serveur sera vérifié normalement.
            if (!(e.message ?: "").contains("allowInsecure", true)) throw e
            stop()
            launch(normalize(configJson, true))
        }
    }

    fun stop() {
        stopRelays()
        val c = controller ?: return
        try { c.javaClass.methods.firstOrNull { it.name == "stopLoop" }?.invoke(c) } catch (_: Throwable) {}
        controller = null
    }

    private fun stopRelays() {
        for (r in relays) try { r.stop() } catch (_: Throwable) {}
        relays.clear()
    }

    // ---- Démarrage du moteur ----

    private fun initEnv() {
        val lib = libClass()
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
    }

    private fun libClass(): Class<*> = try {
        Class.forName("libv2ray.Libv2ray")
    } catch (_: ClassNotFoundException) {
        throw IllegalStateException("Moteur Xray absent de cette version de l'application.")
    }

    private fun launch(cfg: String) {
        val lib = libClass()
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
            throw IllegalStateException("Xray : " + (e.targetException?.message ?: "démarrage impossible") + lastLog())
        }

        // Attend que le SOCKS local soit prêt.
        val end = System.currentTimeMillis() + 10000
        while (System.currentTimeMillis() < end) {
            try {
                Socket().use { it.connect(InetSocketAddress("127.0.0.1", TchiromaVpnService.SOCKS_PORT), 300) }
                return
            } catch (_: Throwable) { Thread.sleep(200) }
        }
        throw IllegalStateException("Xray n'a pas démarré (configuration JSON invalide ?)." + lastLog())
    }

    /** Dernières lignes du journal Xray, pour afficher une erreur utile. */
    private fun lastLog(): String = try {
        val f = File(ctx.filesDir, LOG_FILE)
        if (f.exists() && f.length() > 0) "\n" + f.readText().trim().takeLast(400) else ""
    } catch (_: Throwable) { "" }

    // ---- Préparation de la config du panel ----

    private fun normalize(raw: String, dropInsecure: Boolean): String {
        val j = try { JSONObject(raw) } catch (_: Throwable) {
            throw IllegalStateException("Config V2Ray/Xray illisible : le champ doit contenir du JSON (pas un lien vless:// ou vmess://).")
        }

        // Journal d'erreurs du moteur : sert au diagnostic quand rien ne passe.
        val log = File(ctx.filesDir, LOG_FILE)
        try { log.delete() } catch (_: Throwable) {}
        j.put("log", JSONObject().put("loglevel", "warning").put("error", log.absolutePath))

        // Entrée SOCKS locale : c'est là que tun2socks (hev) envoie tout le trafic.
        // On impose l'adresse et le port, mais on garde le réglage "sniffing"
        // choisi dans la config : certains serveurs attendent l'adresse IP brute.
        val sniffing = j.optJSONArray("inbounds")?.optJSONObject(0)?.optJSONObject("sniffing")
            ?: JSONObject().put("enabled", true).put("destOverride", JSONArray().put("http").put("tls"))
        val inb = JSONObject()
            .put("tag", "socks-in")
            .put("listen", "127.0.0.1")
            .put("port", TchiromaVpnService.SOCKS_PORT)
            .put("protocol", "socks")
            .put("settings", JSONObject().put("auth", "noauth").put("udp", true).put("ip", "127.0.0.1"))
            .put("sniffing", sniffing)
        j.remove("inbound")
        j.put("inbounds", JSONArray().put(inb))

        val outs = j.optJSONArray("outbounds")
        if (outs != null) for (k in 0 until outs.length()) {
            val ob = outs.optJSONObject(k) ?: continue
            migrateChain(ob)              // proxySettings -> sockopt.dialerProxy
            if (isChained(ob)) continue   // sortie relayée : adresse laissée telle quelle
            resolveOutbound(ob)
        }
        if (dropInsecure) stripKey(j, "allowInsecure")

        setupRelays(outs)
        cleanRouting(j)

        // DNS : une seule famille d'adresses (IPv4). Supprime une requête AAAA
        // inutile par domaine — chacune coûte un aller-retour complet dans le
        // tunnel — et évite les tentatives IPv6 qui expirent sur réseau mobile.
        val dns = j.optJSONObject("dns")
        if (dns == null) {
            j.put("dns", JSONObject()
                .put("servers", JSONArray().put("8.8.8.8").put("1.1.1.1"))
                .put("queryStrategy", "UseIPv4"))
        } else if (dns.optString("queryStrategy").isEmpty()) {
            dns.put("queryStrategy", "UseIPv4")
        }
        return j.toString()
    }

    /**
     * Passerelles HTTP à en-têtes imposés (« payload »).
     *
     * Xray réécrit lui-même l'en-tête « Host » de sa requête CONNECT : celui de
     * la configuration est perdu, et la passerelle ne reconnaît plus sa
     * signature. On intercale donc notre propre relais, qui écrit le CONNECT
     * octet par octet comme la configuration le demande. Xray se connecte au
     * relais en local et ne voit plus qu'un proxy HTTP ordinaire.
     *
     * Ne concerne que les sorties HTTP utilisées comme relais ET porteuses
     * d'en-têtes : tout le reste des configurations passe par Xray comme avant.
     */
    private fun setupRelays(outs: JSONArray?) {
        stopRelays()
        if (outs == null) return
        val log = File(ctx.filesDir, RELAY_LOG)
        try { log.delete() } catch (_: Throwable) {}

        val usedAsDialer = HashSet<String>()
        for (k in 0 until outs.length()) {
            val tag = outs.optJSONObject(k)?.optJSONObject("streamSettings")
                ?.optJSONObject("sockopt")?.optString("dialerProxy").orEmpty()
            if (tag.isNotEmpty()) usedAsDialer.add(tag)
        }
        if (usedAsDialer.isEmpty()) return

        for (k in 0 until outs.length()) {
            val ob = outs.optJSONObject(k) ?: continue
            if (!usedAsDialer.contains(ob.optString("tag"))) continue
            if (!ob.optString("protocol").equals("http", true)) continue
            val st = ob.optJSONObject("settings") ?: continue
            val hdr = st.optJSONObject("headers") ?: continue
            if (hdr.length() == 0) continue
            val srv = st.optJSONArray("servers")?.optJSONObject(0) ?: continue
            val host = srv.optString("address")
            if (host.isEmpty()) continue

            // L'ordre des en-têtes est conservé : certaines passerelles y sont sensibles.
            val list = ArrayList<Pair<String, String>>()
            val keys = hdr.keys()
            while (keys.hasNext()) { val key = keys.next(); list.add(Pair(key, hdr.optString(key))) }

            val relay = PayloadRelay(host, srv.optInt("port", 8080), list, basicAuth(srv), log)
            val localPort = try { relay.start() } catch (_: Throwable) { continue }
            relays.add(relay)
            srv.put("address", "127.0.0.1").put("port", localPort)
            st.remove("headers")
        }
    }

    private fun basicAuth(srv: JSONObject): String? {
        val u = srv.optJSONArray("users")?.optJSONObject(0) ?: return null
        val user = u.optString("user").ifEmpty { u.optString("username") }
        if (user.isEmpty()) return null
        val pass = u.optString("pass").ifEmpty { u.optString("password") }
        return android.util.Base64.encodeToString(
            "$user:$pass".toByteArray(), android.util.Base64.NO_WRAP
        )
    }

    /**
     * "proxySettings" a été supprimé de Xray et remplacé par
     * "streamSettings.sockopt.dialerProxy". Même comportement : la sortie se
     * connecte à travers la sortie dont le tag est indiqué.
     */
    private fun migrateChain(ob: JSONObject) {
        if (!ob.has("proxySettings")) return
        val tag = ob.optJSONObject("proxySettings")?.optString("tag").orEmpty()
        ob.remove("proxySettings")
        if (tag.isEmpty()) return
        val ss = ob.optJSONObject("streamSettings") ?: JSONObject().also { ob.put("streamSettings", it) }
        val so = ss.optJSONObject("sockopt") ?: JSONObject().also { ss.put("sockopt", it) }
        if (so.optString("dialerProxy").isEmpty()) so.put("dialerProxy", tag)
    }

    /**
     * Sortie relayée par une autre sortie. Son adresse doit rester telle quelle :
     * c'est le relais qui résout le nom, et la passerelle filtre sur ce nom d'hôte.
     */
    private fun isChained(ob: JSONObject): Boolean {
        val so = ob.optJSONObject("streamSettings")?.optJSONObject("sockopt") ?: return false
        return so.optString("dialerProxy").isNotEmpty()
    }

    /** Retire uniquement les règles qui réclament geoip.dat / geosite.dat. */
    private fun cleanRouting(j: JSONObject) {
        val routing = j.optJSONObject("routing") ?: return
        val rules = routing.optJSONArray("rules")
        if (rules == null) {
            val s = routing.toString()
            if (s.contains("geoip:") || s.contains("geosite:")) j.remove("routing")
            return
        }
        val keep = JSONArray()
        for (i in 0 until rules.length()) {
            val r = rules.opt(i) ?: continue
            val s = r.toString()
            if (s.contains("geoip:") || s.contains("geosite:")) continue
            keep.put(r)
        }
        if (keep.length() == 0) j.remove("routing") else routing.put("rules", keep)
    }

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
        HostResolver.resolve(h).hostAddress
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
