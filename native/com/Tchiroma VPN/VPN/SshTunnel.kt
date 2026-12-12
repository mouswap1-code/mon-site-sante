package com.tchiroma.vpn

import com.jcraft.jsch.JSch
import com.jcraft.jsch.Proxy
import com.jcraft.jsch.Session
import com.jcraft.jsch.SocketFactory
import org.json.JSONObject
import java.io.InputStream
import java.io.OutputStream
import java.io.PushbackInputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.security.SecureRandom
import java.security.cert.X509Certificate
import javax.net.ssl.SNIHostName
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

/**
 * Tunnel SSH. Le chemin réseau (TCP, TLS/SNI, payload HTTP, WebSocket...) est géré par PayloadProxy,
 * puis JSch fait la session SSH normale par-dessus.
 */
class SshTunnel(private val c: JSONObject) {
    lateinit var session: Session
    var connectMs: Int = 0

    val isAlive: Boolean get() = ::session.isInitialized && session.isConnected

    /** Plusieurs essais : le réseau mobile coupe parfois la première tentative. */
    fun connect() {
        var last: Throwable? = null
        for (attempt in 1..3) {
            try {
                connectOnce()
                return
            } catch (e: Throwable) {
                last = e
                val m = (e.message ?: "") + " " + (e.cause?.message ?: "")
                // Vieil Android (TV, box) sans courbes elliptiques : on repasse
                // en mode compatible (RSA + Diffie-Hellman) et on réessaie.
                if (!legacy && (m.contains("NoSuchAlgorithm", true) || m.contains("EC ", false) ||
                        m.contains("AlgorithmParameters", true) || m.contains("ECDH", false))) {
                    legacy = true
                    try { if (::session.isInitialized) session.disconnect() } catch (_: Throwable) {}
                    continue
                }
                val retryable = m.contains("reset", true) || m.contains("timed out", true) ||
                    m.contains("timeout", true) || m.contains("Broken pipe", true) ||
                    m.contains("banni", true) || m.contains("closed", true) || m.contains("ferm", true)
                if (!retryable || attempt == 3) throw e
                try { if (::session.isInitialized) session.disconnect() } catch (_: Throwable) {}
                Thread.sleep(700L * attempt)
            }
        }
        throw last ?: IllegalStateException("Connexion SSH impossible.")
    }

    // Mode compatible pour les vieux Android (TV, box) qui ne gèrent pas
    // les courbes elliptiques (erreur « EC AlgorithmParameters not available »).
    private var legacy: Boolean = !ecSupported()

    private fun ecSupported(): Boolean = try {
        val ap = java.security.AlgorithmParameters.getInstance("EC")
        ap.init(java.security.spec.ECGenParameterSpec("secp256r1"))
        java.security.KeyPairGenerator.getInstance("EC").initialize(256)
        javax.crypto.KeyAgreement.getInstance("ECDH")
        true
    } catch (_: Throwable) { false }

    private fun connectOnce() {
        val user = c.optString("user")
        val pass = c.optString("pass")
        if (user.isEmpty() || pass.isEmpty()) throw IllegalStateException("Identifiants SSH manquants sur ce serveur.")

        val proxy = PayloadProxy(
            connectHost = c.getString("connectHost"),
            connectPort = c.getInt("connectPort"),
            tls = c.optBoolean("tls"),
            sni = c.optString("sni"),
            payload = c.optString("payload"),
            payloadHost = c.optString("host"),
            payloadPort = c.optInt("port", 22),
        )
        val jsch = JSch()
        val s = jsch.getSession(user, c.optString("host", c.getString("connectHost")), c.optInt("port", 22))
        s.setPassword(pass)
        s.setProxy(proxy)
        s.setConfig("StrictHostKeyChecking", "no")
        s.setConfig("PreferredAuthentications", "password,keyboard-interactive")
        if (legacy) {
            // Vieil Android : uniquement RSA et Diffie-Hellman (pas de courbes elliptiques).
            s.setConfig("server_host_key", "rsa-sha2-512,rsa-sha2-256,ssh-rsa")
            s.setConfig("kex", "diffie-hellman-group14-sha256,diffie-hellman-group-exchange-sha256," +
                "diffie-hellman-group14-sha1,diffie-hellman-group16-sha512")
            CrashReporter.step("SSH en mode compatible (Android sans courbes elliptiques)")
        } else {
            try {
                s.setConfig("server_host_key", s.getConfig("server_host_key") + ",ssh-rsa")
            } catch (_: Throwable) {}
            // Échange de clés rapide sur téléphone (les DH 4096/8192 bits prennent plusieurs secondes).
            s.setConfig("kex", "ecdh-sha2-nistp256,curve25519-sha256,curve25519-sha256@libssh.org," +
                "ecdh-sha2-nistp384,diffie-hellman-group14-sha256,diffie-hellman-group-exchange-sha256,diffie-hellman-group14-sha1")
        }
        // AES matériel du téléphone = chiffrement le plus rapide.
        val ciphers = "aes128-gcm@openssh.com,aes128-ctr,aes256-gcm@openssh.com,aes256-ctr,chacha20-poly1305@openssh.com"
        s.setConfig("cipher.s2c", ciphers)
        s.setConfig("cipher.c2s", ciphers)
        s.setConfig("compression.s2c", "none")
        s.setConfig("compression.c2s", "none")
        // Maintien de la connexion : un message toutes les 15 s ; la connexion n'est
        // déclarée perdue qu'après 2 minutes sans réponse (réseau mobile instable).
        s.serverAliveInterval = 15000
        s.serverAliveCountMax = 8
        val t0 = System.currentTimeMillis()
        s.connect(15000)
        connectMs = (System.currentTimeMillis() - t0).toInt().coerceIn(1, 9999)
        session = s
    }

    fun close() {
        try { if (::session.isInitialized) session.disconnect() } catch (_: Throwable) {}
    }
}

class PayloadProxy(
    private val connectHost: String,
    private val connectPort: Int,
    private val tls: Boolean,
    private val sni: String,
    private val payload: String,
    private val payloadHost: String,
    private val payloadPort: Int,
) : Proxy {
    private var socket: Socket? = null
    private var input: InputStream? = null
    private var output: OutputStream? = null

    override fun connect(sf: SocketFactory?, host: String?, port: Int, timeout: Int) {
        val raw = Socket()
        raw.tcpNoDelay = true
        // Tampons plus grands = meilleur débit en téléchargement / streaming.
        try { raw.receiveBufferSize = 2 * 1024 * 1024 } catch (_: Throwable) {}
        try { raw.sendBufferSize = 512 * 1024 } catch (_: Throwable) {}
        raw.connect(InetSocketAddress(HostResolver.resolve(connectHost), connectPort), 12000)
        var sock: Socket = raw
        if (tls) {
            val tm = arrayOf<TrustManager>(object : X509TrustManager {
                override fun checkClientTrusted(chain: Array<X509Certificate>?, authType: String?) {}
                override fun checkServerTrusted(chain: Array<X509Certificate>?, authType: String?) {}
                override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
            })
            val ctx = SSLContext.getInstance("TLS")
            ctx.init(null, tm, SecureRandom())
            val ssl = ctx.socketFactory.createSocket(raw, if (sni.isNotEmpty()) sni else connectHost, connectPort, true) as SSLSocket
            if (sni.isNotEmpty()) {
                val p = ssl.sslParameters
                p.serverNames = listOf(SNIHostName(sni))
                ssl.sslParameters = p
            }
            ssl.soTimeout = 12000
            ssl.startHandshake()
            sock = ssl
        }
        socket = sock
        val out = sock.getOutputStream()
        val pin = PushbackInputStream(sock.getInputStream(), 65536)

        if (payload.isNotBlank()) {
            val text = expand(payload)
            val parts = text.split("[split]")
            for ((i, p) in parts.withIndex()) {
                if (p.isNotEmpty()) {
                    out.write(p.toByteArray(Charsets.ISO_8859_1))
                    out.flush()
                }
                if (i < parts.size - 1) Thread.sleep(250)
            }
        }
        // Ignore les réponses HTTP (101, 200...) jusqu'à la bannière SSH.
        sock.soTimeout = 15000
        skipToSshBanner(pin)
        sock.soTimeout = 0
        input = pin
        output = out
    }

    private fun expand(p: String): String {
        val hostPort = "$payloadHost:$payloadPort"
        return p
            .replace("\\r\\n", "\r\n")
            .replace("[crlf]", "\r\n")
            .replace("[lfcr]", "\n\r")
            .replace("[cr]", "\r")
            .replace("[lf]", "\n")
            .replace("[host_port]", hostPort)
            .replace("[host]", payloadHost)
            .replace("[port]", payloadPort.toString())
            .replace("[protocol]", "HTTP/1.1")
            .replace("[ua]", "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36")
    }

    private fun skipToSshBanner(pin: PushbackInputStream) {
        val key = "SSH-".toByteArray()
        val acc = java.io.ByteArrayOutputStream()
        val buf = ByteArray(4096)
        while (acc.size() < 60000) {
            val n = pin.read(buf)
            if (n < 0) throw java.io.IOException("Le serveur a fermé la connexion avant la bannière SSH (payload / hôte incorrect ?).")
            acc.write(buf, 0, n)
            val all = acc.toByteArray()
            val idx = indexOf(all, key)
            if (idx >= 0) {
                pin.unread(all, idx, all.size - idx)
                return
            }
        }
        throw java.io.IOException("Pas de bannière SSH reçue : vérifiez le payload et l'hôte.")
    }

    private fun indexOf(h: ByteArray, k: ByteArray): Int {
        outer@ for (i in 0..h.size - k.size) {
            for (j in k.indices) if (h[i + j] != k[j]) continue@outer
            return i
        }
        return -1
    }

    override fun getInputStream(): InputStream? = input
    override fun getOutputStream(): OutputStream? = output
    override fun getSocket(): Socket? = socket
    override fun close() {
        try { socket?.close() } catch (_: Throwable) {}
    }
}
