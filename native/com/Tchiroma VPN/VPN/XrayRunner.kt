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
            root.put("inbounds", JSONArray().put(inbound))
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
            val handlerCls = Class.forName("libv2ray.CoreCallbackHandler")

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
