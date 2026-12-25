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
    private companion object {
        const val MAX_BUFFER_KB = 64
    }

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
    /** Vrai si plusieurs serveurs tournent en rotation (le plus rapide est choisi). */
    var rotation = false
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

    /** Un lien vless:// vmess:// trojan:// ss:// converti en outbound par Xray lui-même. */
    private fun linkToOutbound(link: String, tag: String): JSONObject {
        if (!Libv2ray.isXrayURI(link)) throw IllegalStateException("Lien V2Ray non reconnu (vless://, vmess://, trojan://, ss://) : ${link.take(12)}…")
        val conv = Libv2ray.getXrayOutboundFromURI(link).trim()
        val parsed: Any = if (conv.startsWith("[")) JSONArray(conv) else JSONObject(conv)
        val ob: JSONObject = when {
            parsed is JSONArray -> parsed.getJSONObject(0)
            (parsed as JSONObject).has("outbounds") -> parsed.getJSONArray("outbounds").getJSONObject(0)
            parsed.has("outbound") -> parsed.getJSONObject("outbound")
            else -> parsed
        }
        ob.put("tag", tag)
        return ob
    }

    /**
     * Prépare la config comme TCHIROMA (V2Utilities.parseV2rayJsonFile) :
     * JSON complet gardé tel quel, port SOCKS lu dans les inbounds.
     * En plus pour KAMER :
     *  - plusieurs liens (un par ligne) : seul le premier est utilisé, sauf si la rotation est
     *    demandée dans un JSON avec "kamer": { "rotation": "leastLoad" } ;
     *  - DNS instantané (FakeDNS) : plus d'aller-retour vers le serveur pour chaque nom de site ;
     *  - IPv4 seulement (pas de fuite IPv6) ;
     *  - « stats » / « policy » activés pour le compteur.
     */
    /**
     * tuned = true  : réglages KAMER pour une vidéo fluide (QUIC coupé, tampons limités, logs réduits).
     * tuned = false : réglages d'origine, utilisés seulement si la version d'Xray refuse les nouveaux.
     */
    private fun prepare(raw: String, tuned: Boolean = true): Pair<String, String> {
        val txt = raw.trim()
        if (txt.isEmpty()) throw IllegalStateException("Ce serveur n'a pas de configuration V2Ray.")
        val cfg: JSONObject = if (!txt.startsWith("{")) {
            val links = txt.lines()
                .flatMap { it.trim().split(Regex("\\s+(?=[a-zA-Z0-9]+://)")) }
                .map { it.trim() }
                .filter { it.contains("://") }
            if (links.isEmpty()) throw IllegalStateException("Lien V2Ray non reconnu (vless://, vmess://, trojan://, ss://).")
            val outs = JSONArray()
            links.forEachIndexed { i, l -> outs.put(linkToOutbound(l, if (i == 0) "proxy" else "proxy${i + 1}")) }
            outs.put(JSONObject().put("protocol", "freedom").put("tag", "direct"))
            JSONObject()
                .put("log", JSONObject().put("loglevel", "warning"))
                .put("inbounds", JSONArray())
                .put("outbounds", outs)
        } else {
            try { JSONObject(txt) } catch (e: Throwable) { throw IllegalStateException("JSON V2Ray invalide : ${e.message}") }
        }

        // Port SOCKS des inbounds (comme TCHIROMA) ; s'il n'y en a pas, on en ajoute un.
        val inbounds: JSONArray = cfg.optJSONArray("inbounds") ?: JSONArray().also { cfg.put("inbounds", it) }
        var foundSocks: JSONObject? = null
        for (i in 0 until inbounds.length()) {
            val ib = inbounds.optJSONObject(i) ?: continue
            if (ib.optString("protocol") == "socks") { foundSocks = ib; break }
        }
        val socks: JSONObject = foundSocks ?: JSONObject()
            .put("port", 10808)
            .put("listen", "127.0.0.1")
            .put("protocol", "socks")
            .put("settings", JSONObject().put("auth", "noauth").put("udp", true).put("userLevel", 8))
            .also { inbounds.put(it) }
        socksPort = socks.optInt("port", 10808)
        val socksTag = socks.optString("tag").ifEmpty { "socks" }
        socks.put("tag", socksTag)
        val sst = socks.optJSONObject("settings") ?: JSONObject().also { socks.put("settings", it) }
        sst.put("udp", true) // indispensable : le DNS et l'UDP des applis passent par là

        // Adresse réellement jointe par le téléphone (setDomainName de TCHIROMA)
        val domain = try { firstHop(cfg.getJSONArray("outbounds")) } catch (_: Throwable) { "" }

        val obs = cfg.optJSONArray("outbounds") ?: JSONArray().also { cfg.put("outbounds", it) }
        val routing = cfg.optJSONObject("routing") ?: JSONObject().also { cfg.put("routing", it) }
        if (!routing.has("domainStrategy")) routing.put("domainStrategy", "AsIs")
        val rules = routing.optJSONArray("rules") ?: JSONArray().also { routing.put("rules", it) }

        // Options KAMER facultatives dans le JSON : "kamer": { "rotation": "off" (défaut) | "leastLoad" | "leastPing" | "roundRobin" | "random" }
        val kOpts = cfg.optJSONObject("kamer"); cfg.remove("kamer"); cfg.remove("remarks")
        // Rotation COUPÉE par défaut : tout le trafic passe par le premier serveur de la config.
        // Pour la réactiver sur un serveur précis : "kamer": { "rotation": "leastLoad" } dans son JSON.
        val strategy = kOpts?.optString("rotation")?.trim()?.ifEmpty { null } ?: "off"
        // Nombre de meilleurs serveurs utilisés en même temps (les connexions sont réparties entre eux)
        val expected = (kOpts?.optInt("expected", 2) ?: 2).coerceAtLeast(1)
        // Couper QUIC (UDP 443) : YouTube / Chrome repassent en TCP, bien plus stable dans un tunnel TCP
        val blockQuic = tuned && (kOpts?.optBoolean("blockQuic", true) ?: true)
        val observed = ArrayList<String>()

        // ROTATION DES PROXYS EN CHAÎNE (scripts du type Trojan_Main -> moodyibr1, moodyibr2 … moodyibr11) :
        // Xray ne sait chaîner qu'UN proxy par sortie. On crée donc une copie de la sortie principale
        // par proxy (Trojan_Main-1 -> moodyibr1, Trojan_Main-2 -> moodyibr2 …) et un balancer les fait tourner.
        rotation = false
        if (strategy != "off") {
            val snapshot = (0 until obs.length()).mapNotNull { obs.optJSONObject(it) }
            for (main in snapshot) {
                val mainTag = main.optString("tag")
                if (mainTag.isEmpty()) continue
                val ps = main.optJSONObject("proxySettings")
                val so = main.optJSONObject("streamSettings")?.optJSONObject("sockopt")
                val chain = ps?.optString("tag")?.ifEmpty { null } ?: so?.optString("dialerProxy")?.ifEmpty { null } ?: continue
                val base = chain.trimEnd { it.isDigit() }
                if (base == chain || base.isEmpty()) continue
                val re = Regex("^" + Regex.escape(base) + "(\\d+)$")
                val group = snapshot
                    .filter { re.matches(it.optString("tag")) && it.optString("protocol") in listOf("http", "socks") }
                    .sortedBy { re.find(it.optString("tag"))!!.groupValues[1].toInt() }
                if (group.size < 2) continue
                val clones = ArrayList<String>()
                group.forEachIndexed { k, px ->
                    val c = JSONObject(main.toString())
                    val ct = "$mainTag-${k + 1}"
                    c.put("tag", ct)
                    if (ps != null) c.getJSONObject("proxySettings").put("tag", px.optString("tag"))
                    else c.getJSONObject("streamSettings").getJSONObject("sockopt").put("dialerProxy", px.optString("tag"))
                    obs.put(c)
                    clones.add(ct)
                }
                val balTag = "kamer-rot-$mainTag"
                val bals = routing.optJSONArray("balancers") ?: JSONArray().also { routing.put("balancers", it) }
                val sel = JSONArray(); clones.forEach { sel.put(it) }
                bals.put(JSONObject()
                    .put("tag", balTag)
                    .put("selector", sel)
                    .put("strategy", strategyJson(strategy, expected, tuned))
                    .put("fallbackTag", clones[0]))
                // Les règles qui envoyaient vers la sortie principale passent par la rotation
                var used = false
                for (i in 0 until rules.length()) {
                    val r = rules.optJSONObject(i) ?: continue
                    if (r.optString("outboundTag") == mainTag) { r.remove("outboundTag"); r.put("balancerTag", balTag); used = true }
                }
                if (!used && obs.optJSONObject(0)?.optString("tag") == mainTag) {
                    rules.put(JSONObject().put("type", "field").put("network", "tcp,udp").put("balancerTag", balTag))
                }
                observed.addAll(clones)
                rotation = true
            }
        }

        // Sorties « proxy » comptées. Les proxys qui servent seulement de relais (proxySettings / dialerProxy)
        // ne sont PAS comptés, sinon les mêmes données seraient comptées deux fois.
        val relays = HashSet<String>()
        for (i in 0 until obs.length()) {
            val ob = obs.optJSONObject(i) ?: continue
            ob.optJSONObject("proxySettings")?.optString("tag")?.let { if (it.isNotEmpty()) relays.add(it) }
            ob.optJSONObject("streamSettings")?.optJSONObject("sockopt")?.optString("dialerProxy")?.let { if (it.isNotEmpty()) relays.add(it) }
        }
        proxyTags.clear()
        for (i in 0 until obs.length()) {
            val ob = obs.optJSONObject(i) ?: continue
            val proto = ob.optString("protocol")
            if (proto == "freedom" || proto == "blackhole" || proto == "dns" || proto == "loopback") continue
            var tag = ob.optString("tag")
            if (tag.isEmpty()) { tag = if (i == 0) "proxy" else "proxy${i + 1}"; ob.put("tag", tag) }
            if (tag in relays) continue
            if (!proxyTags.contains(tag)) proxyTags.add(tag)
        }

        // ROTATION SIMPLE : plusieurs liens / plusieurs serveurs, sans règles de routage à respecter.
        val hadRules = rules.length() > 0
        val bal = routing.optJSONArray("balancers")
        if (!rotation && strategy != "off" && proxyTags.size >= 2 && !hadRules && (bal == null || bal.length() == 0)) {
            val sel = JSONArray(); proxyTags.forEach { sel.put(it) }
            routing.put("balancers", JSONArray().put(JSONObject()
                .put("tag", "kamer-rotation")
                .put("selector", sel)
                .put("strategy", strategyJson(strategy, expected, tuned))
                .put("fallbackTag", proxyTags[0])))
            rules.put(JSONObject().put("type", "field").put("network", "tcp,udp").put("balancerTag", "kamer-rotation"))
            observed.addAll(proxyTags)
            rotation = true
        }
        if (observed.isNotEmpty()) {
            // Xray teste chaque chemin une fois par minute (quelques Ko) : les morts sont écartés,
            // et en « leastPing » le plus rapide est choisi.
            // Réglé : test toutes les 30 s, on garde les 4 derniers résultats → un relais qui meurt
            // est écarté en ~30-60 s au lieu de 1-2 min, sans faire sauter un bon serveur sur un seul raté.
            cfg.remove("observatory")
            val subj = JSONArray(); observed.forEach { subj.put(it) }
            cfg.put("burstObservatory", JSONObject()
                .put("subjectSelector", subj)
                .put("pingConfig", JSONObject()
                    .put("destination", "https://www.gstatic.com/generate_204")
                    .put("interval", if (tuned) "30s" else "1m")
                    .put("sampling", if (tuned) 4 else 2)
                    .put("timeout", if (tuned) "6s" else "8s")))
        }

        // QUIC coupé (avant les autres règles, juste après la règle DNS ajoutée plus bas)
        if (blockQuic) {
            if ((0 until obs.length()).none { obs.optJSONObject(it)?.optString("tag") == "kamer-block" }) {
                obs.put(JSONObject().put("protocol", "blackhole").put("tag", "kamer-block"))
            }
            prependRule(routing, JSONObject()
                .put("type", "field").put("network", "udp").put("port", "443").put("outboundTag", "kamer-block"))
        }

        // DNS INSTANTANÉ (FakeDNS) : les applis reçoivent une réponse tout de suite,
        // le vrai nom du site est envoyé au serveur avec la connexion (un aller-retour de moins).
        if (!cfg.has("fakedns")) {
            cfg.put("fakedns", JSONArray().put(JSONObject().put("ipPool", "198.18.0.0/15").put("poolSize", 65535)))
            val dns = cfg.optJSONObject("dns") ?: JSONObject().also { cfg.put("dns", it) }
            val old = dns.optJSONArray("servers") ?: JSONArray().put("1.1.1.1").put("8.8.8.8")
            val servers = JSONArray().put("fakedns")
            for (i in 0 until old.length()) { val v = old.opt(i); if (v != "fakedns") servers.put(v) }
            dns.put("servers", servers)
            if (!dns.has("queryStrategy")) dns.put("queryStrategy", "UseIPv4")
            obs.put(JSONObject().put("protocol", "dns").put("tag", "dns-out"))
            // Règle DNS en tout premier
            prependRule(routing, JSONObject()
                .put("type", "field").put("inboundTag", JSONArray().put(socksTag))
                .put("port", "53").put("network", "udp").put("outboundTag", "dns-out"))
            // Le sniffing retrouve le nom du site derrière l'adresse « fausse »
            val sn = socks.optJSONObject("sniffing") ?: JSONObject().also { socks.put("sniffing", it) }
            sn.put("enabled", true)
            val dov = sn.optJSONArray("destOverride") ?: JSONArray()
            val want = listOf("http", "tls", "quic", "fakedns")
            val have = (0 until dov.length()).map { dov.optString(it) }
            want.filter { it !in have }.forEach { dov.put(it) }
            sn.put("destOverride", dov)
            sn.put("routeOnly", false)
        }

        // Statistiques pour le compteur (les « levels » de la config sont gardés)
        cfg.put("stats", JSONObject())
        val pol = cfg.optJSONObject("policy") ?: JSONObject().also { cfg.put("policy", it) }
        val sys = pol.optJSONObject("system") ?: JSONObject().also { pol.put("system", it) }
        sys.put("statsOutboundUplink", true).put("statsOutboundDownlink", true)

        if (tuned) {
            // TAMPONS : 64 Ko par connexion au plus, même si la config demande davantage. Avec un gros
            // tampon (10240 = 10 Mo), Xray continue de télécharger les vidéos en pause ou préchargées
            // et prend le débit de la vidéo regardée.
            val levels = pol.optJSONObject("levels") ?: JSONObject().also { pol.put("levels", it) }
            val userLevel = sst.optInt("userLevel", 0).toString()
            for (lv in setOf("0", userLevel)) {
                val l = levels.optJSONObject(lv) ?: JSONObject().also { levels.put(lv, it) }
                if (l.optInt("bufferSize", -1) !in 0..MAX_BUFFER_KB) l.put("bufferSize", MAX_BUFFER_KB)
                if (!l.has("connIdle")) l.put("connIdle", 300)
            }
            // LOGS : « debug » / « info » et le journal d'accès ralentissent nettement Xray sur Android
            val log = cfg.optJSONObject("log") ?: JSONObject().also { cfg.put("log", it) }
            if (log.optString("loglevel") in listOf("", "debug", "info")) log.put("loglevel", "warning")
            log.put("access", "none")
            log.put("dnsLog", false)
        }
        return cfg.toString() to domain
    }

    /**
     * « adresse:port » de la première machine jointe. Avec un proxy devant le serveur
     * (dialerProxy / proxySettings), c'est le PROXY et non le serveur final : la librairie garde
     * l'IP de cette adresse en mémoire, sinon elle refait une recherche DNS à chaque connexion.
     */
    private fun firstHop(obs: JSONArray): String {
        var ob = obs.getJSONObject(0)
        for (depth in 0 until 5) {
            val next = ob.optJSONObject("streamSettings")?.optJSONObject("sockopt")?.optString("dialerProxy")?.ifEmpty { null }
                ?: ob.optJSONObject("proxySettings")?.optString("tag")?.ifEmpty { null }
                ?: break
            ob = (0 until obs.length()).mapNotNull { obs.optJSONObject(it) }.firstOrNull { it.optString("tag") == next } ?: break
        }
        val st = ob.getJSONObject("settings")
        val s = st.optJSONArray("vnext")?.optJSONObject(0) ?: st.optJSONArray("servers")?.optJSONObject(0) ?: return ""
        return s.optString("address") + ":" + s.optString("port")
    }

    private fun strategyJson(type: String, expected: Int, tuned: Boolean): JSONObject {
        val s = JSONObject().put("type", type)
        if (tuned && type == "leastLoad") {
            s.put("settings", JSONObject()
                .put("expected", expected)   // les N serveurs les plus réguliers se partagent les connexions
                .put("tolerance", 0.5)       // un relais qui rate plus d'1 test sur 2 est écarté
                .put("baselines", JSONArray())
                .put("costs", JSONArray()))
        }
        return s
    }

    /** Met une règle de routage en tête de liste. */
    private fun prependRule(routing: JSONObject, rule: JSONObject) {
        val old = routing.optJSONArray("rules") ?: JSONArray()
        val n = JSONArray().put(rule)
        for (i in 0 until old.length()) n.put(old.get(i))
        routing.put("rules", n)
    }

    // ---------------------------------------------------------------- démarrage

    fun start(rawConfig: String) {
        var (config, domain) = prepare(rawConfig, tuned = true)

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
            // Version d'Xray plus ancienne qui ne connaît pas un réglage : on repasse aux réglages d'origine
            CrashReporter.step("config optimisée refusée (${e.message}), retour aux réglages d'origine")
            val safe = prepare(rawConfig, tuned = false)
            try {
                Libv2ray.testConfig(safe.first)
            } catch (e2: Throwable) {
                throw IllegalStateException("Config V2Ray refusée : ${e2.message ?: e2.javaClass.simpleName}")
            }
            config = safe.first; domain = safe.second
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
