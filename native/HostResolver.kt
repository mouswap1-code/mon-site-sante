package com.tchiroma.vpn

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONObject
import java.net.Inet4Address
import java.net.InetAddress
import java.net.URL
import java.net.UnknownHostException
import javax.net.ssl.HttpsURLConnection

/**
 * Trouve l'adresse IP d'un serveur, même quand le DNS de l'opérateur répond mal.
 *
 * Ordre :
 *   1. DNS du téléphone, 3 essais.
 *   2. DNS sécurisé de Cloudflare (1.1.1.1) puis de Google (8.8.8.8), joints
 *      directement par leur adresse IP.
 *   3. Dernière adresse qui a marché pour ce serveur (gardée sur le téléphone).
 *
 * L'adresse renvoyée garde le nom du serveur : le SNI et l'en-tête Host ne
 * changent pas.
 */
object HostResolver {
    @Volatile private var prefs: SharedPreferences? = null

    fun init(ctx: Context) {
        if (prefs == null) {
            prefs = ctx.applicationContext.getSharedPreferences("kamer_dns", Context.MODE_PRIVATE)
        }
    }

    private fun isIp(h: String) = h.contains(':') || Regex("^\\d{1,3}(\\.\\d{1,3}){3}$").matches(h)

    private fun named(host: String, ip: String): InetAddress =
        InetAddress.getByAddress(host, InetAddress.getByName(ip).address)

    fun resolve(host: String): InetAddress {
        val h = host.trim()
        if (h.isEmpty() || isIp(h)) return InetAddress.getByName(h)

        // 1) DNS du téléphone
        for (i in 0 until 3) {
            try {
                val all = InetAddress.getAllByName(h)
                val pick = all.firstOrNull { it is Inet4Address } ?: all.first()
                val ip = pick.hostAddress ?: continue
                save(h, ip)
                return named(h, ip)
            } catch (_: Throwable) {
                if (i < 2) try { Thread.sleep(700) } catch (_: Throwable) {}
            }
        }

        // 2) DNS sécurisé (HTTPS)
        doh(h)?.let { ip ->
            save(h, ip)
            CrashReporter.step("DNS opérateur en échec : adresse trouvée par DNS sécurisé")
            return named(h, ip)
        }

        // 3) Dernière adresse connue
        prefs?.getString(h, null)?.let { ip ->
            CrashReporter.step("DNS en échec : dernière adresse connue utilisée")
            return named(h, ip)
        }

        throw UnknownHostException("Unable to resolve host $h")
    }

    private fun save(h: String, ip: String) {
        try { prefs?.edit()?.putString(h, ip)?.apply() } catch (_: Throwable) {}
    }

    private fun doh(h: String): String? {
        val urls = listOf(
            "https://1.1.1.1/dns-query?name=$h&type=A",
            "https://8.8.8.8/resolve?name=$h&type=A"
        )
        for (u in urls) {
            try {
                val c = URL(u).openConnection() as HttpsURLConnection
                c.connectTimeout = 4000
                c.readTimeout = 4000
                c.setRequestProperty("Accept", "application/dns-json")
                val txt = c.inputStream.bufferedReader().use { it.readText() }
                c.disconnect()
                val ans = JSONObject(txt).optJSONArray("Answer") ?: continue
                for (k in 0 until ans.length()) {
                    val a = ans.optJSONObject(k) ?: continue
                    if (a.optInt("type") == 1) {
                        val ip = a.optString("data")
                        if (isIp(ip)) return ip
                    }
                }
            } catch (_: Throwable) {}
        }
        return null
    }
}
