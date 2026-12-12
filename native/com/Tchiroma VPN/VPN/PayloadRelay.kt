package com.tchiroma.vpn

import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.io.PushbackInputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.util.concurrent.ConcurrentHashMap

/**
 * Mode « Proxy -> Target » de DarkTunnel pour Xray.
 *
 * Xray se connecte en clair à 127.0.0.1:<port local>. Pour chaque connexion,
 * le relais :
 *   1. ouvre une connexion TCP vers le proxy ;
 *   2. envoie le payload tel quel ([split] = envoi en plusieurs morceaux) ;
 *   3. ignore la ou les réponses HTTP du proxy (101, 200, 403… peu importe) ;
 *   4. fait ensuite suivre les octets dans les deux sens (TLS + WebSocket de Xray).
 *
 * L'appli est exclue du tunnel VPN (addDisallowedApplication), donc ces
 * connexions sortent directement par le réseau mobile.
 */
class PayloadRelay(
    private val proxyHost: String,
    private val proxyPort: Int,
    private val payload: String,
    private val targetHost: String,
    private val targetPort: Int,
) {
    private var server: ServerSocket? = null
    private val sockets: MutableSet<Socket> = java.util.Collections.newSetFromMap(ConcurrentHashMap<Socket, Boolean>())
    @Volatile private var running = false

    val port: Int get() = server?.localPort ?: 0

    fun start(): Int {
        val ss = ServerSocket(0, 128, InetAddress.getByName("127.0.0.1"))
        server = ss
        running = true
        Thread({
            while (running) {
                val c = try { ss.accept() } catch (_: Throwable) { break }
                sockets.add(c)
                Thread({ handle(c) }, "payload-relay-conn").also { it.isDaemon = true; it.start() }
            }
        }, "payload-relay").also { it.isDaemon = true; it.start() }
        return ss.localPort
    }

    fun stop() {
        running = false
        try { server?.close() } catch (_: Throwable) {}
        server = null
        for (s in sockets.toList()) try { s.close() } catch (_: Throwable) {}
        sockets.clear()
    }

    private fun handle(client: Socket) {
        var remote: Socket? = null
        try {
            client.tcpNoDelay = true
            val r = Socket()
            remote = r
            sockets.add(r)
            r.tcpNoDelay = true
            try { r.receiveBufferSize = 2 * 1024 * 1024 } catch (_: Throwable) {}
            try { r.sendBufferSize = 512 * 1024 } catch (_: Throwable) {}
            r.connect(InetSocketAddress(HostResolver.resolve(proxyHost), proxyPort), 12000)

            val out = r.getOutputStream()
            val pin = PushbackInputStream(r.getInputStream(), 65536)

            sendPayload(out)

            // Réponse(s) HTTP du proxy : ignorées, quel que soit le code.
            // Si le proxy ne répond rien en 5 s, on continue quand même.
            r.soTimeout = 5000
            try { skipHttpResponses(pin, r) } catch (_: SocketTimeoutException) {}
            r.soTimeout = 0

            val t = Thread({ pipe(client.getInputStream(), out, r, client) }, "payload-relay-up")
            t.isDaemon = true
            t.start()
            pipe(pin, client.getOutputStream(), client, r)
        } catch (e: Throwable) {
            CrashReporter.step("relais payload : " + (e.message ?: e.javaClass.simpleName))
        } finally {
            close(client); close(remote)
        }
    }

    private fun sendPayload(out: OutputStream) {
        if (payload.isBlank()) return
        val parts = expand(payload).split(Regex("\\[(delay_|instant_)?split\\]", RegexOption.IGNORE_CASE))
        for ((i, p) in parts.withIndex()) {
            if (p.isNotEmpty()) {
                out.write(p.toByteArray(Charsets.ISO_8859_1))
                out.flush()
            }
            if (i < parts.size - 1) Thread.sleep(250)
        }
    }

    private fun expand(p: String): String {
        val hostPort = "$targetHost:$targetPort"
        var s = p
            .replace("\\r\\n", "\r\n")
            .replace("\\n", "\n")
        val map = linkedMapOf(
            "[crlf]" to "\r\n", "[lfcr]" to "\n\r", "[cr]" to "\r", "[lf]" to "\n",
            "[raw]" to "CONNECT $hostPort HTTP/1.0\r\n\r\n",
            "[real_raw]" to "CONNECT $hostPort HTTP/1.0\r\n\r\n",
            "[method]" to "CONNECT",
            "[host_port]" to hostPort,
            "[ssh]" to hostPort,
            "[host]" to targetHost,
            "[port]" to targetPort.toString(),
            "[protocol]" to "HTTP/1.1",
            "[ua]" to "Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36",
            "[user_agent]" to "Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36",
        )
        for ((k, v) in map) s = s.replace(k, v, ignoreCase = true)
        return s
    }

    /**
     * Saute les en-têtes de réponse HTTP envoyés par le proxy (il peut y en avoir
     * plusieurs, ex. « 200 » puis « 101 »). S'arrête dès que les données ne
     * commencent plus par « HTTP/ » : c'est alors le TLS du serveur.
     */
    private fun skipHttpResponses(pin: PushbackInputStream, sock: Socket) {
        var first = true
        while (true) {
            if (!first) sock.soTimeout = 700
            val head = ByteArray(5)
            var n = 0
            while (n < 5) {
                val k = try { pin.read(head, n, 5 - n) } catch (e: SocketTimeoutException) {
                    if (n > 0) pin.unread(head, 0, n)
                    return
                }
                if (k < 0) { if (n > 0) pin.unread(head, 0, n); if (first) throw IOException("Le proxy a fermé la connexion (payload refusé ?)."); return }
                n += k
            }
            if (String(head, Charsets.ISO_8859_1) != "HTTP/") { pin.unread(head, 0, n); return }
            // Lit jusqu'à la fin des en-têtes (\r\n\r\n), 32 Ko max.
            var last4 = 0
            var count = 0
            while (true) {
                val b = pin.read()
                if (b < 0) throw IOException("Le proxy a fermé la connexion après sa réponse.")
                last4 = (last4 shl 8) or b
                if (last4 == 0x0D0A0D0A) break
                if (++count > 32768) throw IOException("Réponse du proxy trop longue.")
            }
            first = false
        }
    }

    private fun pipe(inp: InputStream, out: OutputStream, a: Socket, b: Socket) {
        val buf = ByteArray(64 * 1024)
        try {
            while (true) {
                val n = inp.read(buf)
                if (n < 0) break
                out.write(buf, 0, n)
                out.flush()
            }
        } catch (_: Throwable) {
        } finally {
            try { a.shutdownOutput() } catch (_: Throwable) {}
            close(a); close(b)
        }
    }

    private fun close(s: Socket?) {
        if (s == null) return
        sockets.remove(s)
        try { s.close() } catch (_: Throwable) {}
    }
}
