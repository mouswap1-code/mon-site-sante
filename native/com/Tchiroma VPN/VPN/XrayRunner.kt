package com.tchiroma.vpn

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Proxy
import java.net.InetSocketAddress
import java.net.Socket

/**
 * Moteur V2Ray / Xray (bibliothèque libv2ray.aar de AndroidLibXrayLite).
 *
 * Xray ouvre un proxy SOCKS local (127.0.0.1:SOCKS_PORT) ; hev-socks5-tunnel
 * y envoie tout le trafic du téléphone, exactement comme pour le mode SSH.
 *
 * La bibliothèque est appelée par réflexion : si libv2ray.aar n'a pas pu être
 * ajoutée à l'APK, l'appli se compile et fonctionne quand même (SSH, etc.) et
 * seul le protocole V2Ray affiche « moteur absent ».
 */
class XrayRunner(private val ctx: Context) {
    private var controller: Any? = null
    @Volatile private var started = false
    @Volatile var lastStatus: String = ""
        private set

    companion object {
        fun available(): Boolean =
            try { Class.forName("libv2ray.Libv2ray"); true } catch (_: Throwable) { false }

        /** Plages privées : remplace « geoip:private » (qui demande geoip.dat, absent de l'appli). */
        private val PRIVATE_CIDRS = listOf(
            "0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16",
            "172.16.0.0/12", "192.168.0.0/16", "::1/128", "fc00::/7", "fe80::/10"
        )

        /**
         * L'appli n'embarque pas geoip.dat / geosite.dat : une config du panel qui
         * les cite (ex. « geoip:private ») ferait échouer Xray au démarrage.
         * « geoip:private » devient une liste de plages ; les autres références
         * geoip: / geosite: sont retirées, et une règle devenue vide est supprimée.
         */
        private fun sanitizeGeo(root: JSONObject) {
            val routing = root.optJSONObject("routing")
            val rules = routing?.optJSONArray("rules")
            if (rules != null) {
                val kept = JSONArray()
                for (i in 0 until rules.length()) {
                    val rule = rules.optJSONObject(i) ?: continue
                    cleanList(rule, "ip", expandPrivate = true)
                    cleanList(rule, "source", expandPrivate = true)
                    cleanList(rule, "domain", expandPrivate = false)
                    val hasCondition = listOf(
                        "ip", "source", "domain", "port", "sourcePort", "network",
                        "protocol", "inboundTag", "user", "attrs", "localIP", "localPort", "vlessRoute"
                    ).any { rule.has(it) }
                    if (hasCondition) kept.put(rule)
                }
                routing.put("rules", kept)
            }
            // Serveurs DNS : retire les domaines geosite:/geoip:
            val servers = root.optJSONObject("dns")?.optJSONArray("servers")
            if (servers != null) {
                for (i in 0 until servers.length()) {
                    val s = servers.optJSONObject(i) ?: continue
                    cleanList(s, "domains", expandPrivate = false)
                    cleanList(s, "expectIPs", expandPrivate = false)
                }
            }
        }

        private fun cleanList(obj: JSONObject, key: String, expandPrivate: Boolean) {
            val arr = obj.optJSONArray(key) ?: return
            val out = JSONArray()
            for (i in 0 until arr.length()) {
                val v = arr.optString(i)
                when {
                    v.equals("geoip:private", true) -> if (expandPrivate) PRIVATE_CIDRS.forEach { out.put(it) }
                    v.startsWith("geoip:", true) || v.startsWith("geosite:", true) || v.startsWith("ext:", true) -> {}
                    else -> out.put(v)
                }
            }
            if (out.length() == 0) obj.remove(key) else obj.put(key, out)
        }

        /**
         * Garde les sorties (outbounds) du panel mais impose NOTRE entrée SOCKS
         * locale : le JSON du panel peut contenir une autre entrée (http, port
         * différent, dokodemo...) que hev ne saurait pas utiliser.
         */
        fun prepare(raw: String, socksPort: Int): String {
            val root = try { JSONObject(raw) } catch (_: Throwable) {
                throw IllegalStateException("Configuration V2Ray illisible (JSON invalide).")
            }
            val outs = root.optJSONArray("outbounds")
            if (outs == null || outs.length() == 0)
                throw IllegalStateException("Configuration V2Ray sans serveur (outbounds vide).")

            val inbound = JSONObject()
                .put("tag", "kamer-socks-in")
                .put("listen", "127.0.0.1")
                .put("port", socksPort)
                .put("protocol", "socks")
                .put("settings", JSONObject().put("auth", "noauth").put("udp", true).put("ip", "127.0.0.1"))
                .put(
                    "sniffing",
                    JSONObject().put("enabled", true).put("destOverride", JSONArray().put("http").put("tls"))
                )
            // Les règles de routage du panel citent ses propres entrées (ex. « tun-inbound »,
            // « socks-inbound ») : on y ajoute la nôtre pour qu'elles s'appliquent toujours.
            val oldTags = HashSet<String>()
            root.optJSONArray("inbounds")?.let { arr ->
                for (i in 0 until arr.length()) arr.optJSONObject(i)?.optString("tag")?.takeIf { it.isNotEmpty() }?.let { oldTags.add(it) }
            }
            root.optJSONObject("routing")?.optJSONArray("rules")?.let { rules ->
                for (i in 0 until rules.length()) {
                    val tags = rules.optJSONObject(i)?.optJSONArray("inboundTag") ?: continue
                    var hit = false
                    for (k in 0 until tags.length()) if (tags.optString(k) in oldTags) hit = true
                    if (hit) tags.put("kamer-socks-in")
                }
            }
            root.put("inbounds", JSONArray().put(inbound))
            sanitizeGeo(root)
            // Pas de fichiers de journal du panel (chemins inexistants sur Android)
            root.put("log", JSONObject().put("loglevel", "warning"))
            return root.toString()
        }
    }

    val isAlive: Boolean
        get() {
            if (!started) return false
            val c = controller ?: return false
            return try {
                c.javaClass.getMethod("getIsRunning").invoke(c) as? Boolean ?: true
            } catch (_: Throwable) {
                true // champ non lisible : on se fie au démarrage réussi
            }
        }

    fun start(rawJson: String, socksPort: Int) {
        if (!available())
            throw IllegalStateException("Le moteur V2Ray n'est pas inclus dans cet APK (libv2ray.aar absente).")
        val config = prepare(rawJson, socksPort)
        try {
            val lib = Class.forName("libv2ray.Libv2ray")
            // Ancienne version de la librairie (V2RayPoint), comme dans le projet TCHIROMA
            val handlerCls = try { Class.forName("libv2ray.CoreCallbackHandler") } catch (_: Throwable) {
                startLegacy(lib, config)
                waitSocks(socksPort)
                return
            }

            lib.getMethod("initCoreEnv", String::class.java, String::class.java)
                .invoke(null, ctx.filesDir.absolutePath, "")

            val handler = Proxy.newProxyInstance(handlerCls.classLoader, arrayOf(handlerCls)) { proxy, m, args ->
                when (m.name) {
                    "onEmitStatus" -> { lastStatus = args?.getOrNull(1)?.toString() ?: ""; 0L }
                    "startup", "shutdown" -> 0L
                    "toString" -> "KamerXrayHandler"
                    "hashCode" -> System.identityHashCode(proxy)
                    "equals" -> proxy === args?.getOrNull(0)
                    else -> null
                }
            }
            val c = lib.getMethod("newCoreController", handlerCls).invoke(null, handler)
                ?: throw IllegalStateException("Xray : contrôleur introuvable.")
            controller = c
            // tunFd = 0 : pas de TUN côté Xray, on passe par le proxy SOCKS + hev.
            c.javaClass.getMethod("startLoop", String::class.java, Int::class.javaPrimitiveType)
                .invoke(c, config, 0)
            started = true
        } catch (e: InvocationTargetException) {
            stop()
            throw IllegalStateException("Xray : ${e.targetException?.message ?: e.message}")
        }

        waitSocks(socksPort)
    }

    /** API « V2RayPoint » : initV2Env + newV2RayPoint + runLoop. */
    private fun startLegacy(lib: Class<*>, config: String) {
        try {
            lib.getMethod("initV2Env", String::class.java, String::class.java)
                .invoke(null, ctx.filesDir.absolutePath, "")
        } catch (_: NoSuchMethodException) {
            lib.getMethod("initV2Env", String::class.java).invoke(null, ctx.filesDir.absolutePath)
        }
        val supCls = Class.forName("libv2ray.V2RayVPNServiceSupportsSet")
        val sup = Proxy.newProxyInstance(supCls.classLoader, arrayOf(supCls)) { proxy, m, args ->
            when (m.name) {
                "protect" -> true // l'appli est exclue du tunnel : rien à protéger
                "onEmitStatus" -> { lastStatus = args?.getOrNull(1)?.toString() ?: ""; 0L }
                "setup", "prepare", "shutdown" -> 0L
                "toString" -> "KamerXraySupport"
                "hashCode" -> System.identityHashCode(proxy)
                "equals" -> proxy === args?.getOrNull(0)
                else -> null
            }
        }
        val point = lib.getMethod("newV2RayPoint", supCls, Boolean::class.javaPrimitiveType).invoke(null, sup, true)
            ?: throw IllegalStateException("Xray : moteur introuvable.")
        controller = point
        point.javaClass.getMethod("setConfigureFileContent", String::class.java).invoke(point, config)
        try {
            val o = JSONObject(config).optJSONArray("outbounds")?.optJSONObject(0)?.optJSONObject("settings")
            val srv = o?.optJSONArray("vnext")?.optJSONObject(0) ?: o?.optJSONArray("servers")?.optJSONObject(0)
            if (srv != null) point.javaClass.getMethod("setDomainName", String::class.java)
                .invoke(point, srv.optString("address") + ":" + srv.optString("port"))
        } catch (_: Throwable) {}
        point.javaClass.getMethod("runLoop", Boolean::class.javaPrimitiveType).invoke(point, false)
        started = true
    }

    private fun waitSocks(socksPort: Int) {
        // Attendre que le proxy SOCKS écoute vraiment (3 s max)
        val deadline = System.currentTimeMillis() + 3000
        while (System.currentTimeMillis() < deadline) {
            try {
                Socket().use { it.connect(InetSocketAddress("127.0.0.1", socksPort), 300) }
                return
            } catch (_: Throwable) {
                try { Thread.sleep(150) } catch (_: InterruptedException) { break }
            }
        }
        stop()
        throw IllegalStateException(
            "Le moteur V2Ray n'a pas démarré" + if (lastStatus.isNotEmpty()) " ($lastStatus)." else "."
        )
    }

    fun stop() {
        val c = controller
        controller = null
        started = false
        if (c != null) {
            try { c.javaClass.getMethod("stopLoop").invoke(c) } catch (_: Throwable) {}
        }
    }
}
