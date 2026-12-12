package com.tchiroma.vpn

import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket

/**
 * Relais CONNECT local, pour les configurations qui sortent par une passerelle
 * HTTP avec des en-têtes imposés (« payload »).
 *
 * POURQUOI : la bibliothèque HTTP de Xray construit elle-même sa requête
 * CONNECT et réécrit l'en-tête « Host » à partir de l'adresse visée. L'en-tête
 * « Host » indiqué dans la configuration est donc perdu. Les passerelles de ce
 * type reconnaissent justement leur signature à cet en-tête : sans lui, elles
 * ne répondent pas. Le tunnel se monte, mais plus rien ne revient.
 *
 * CE QUE FAIT CE RELAIS : il écoute en local, reçoit le CONNECT de Xray, et
 * rouvre vers la vraie passerelle un CONNECT écrit octet par octet, avec
 * exactement les en-têtes de la configuration, dans leur ordre. Ensuite il
 * recopie le flux dans les deux sens, sans rien interpréter.
 *
 * Il note aussi la réponse exacte de la passerelle quand elle refuse : c'est
 * l'information qui manquait pour diagnostiquer ces configurations.
 */
class PayloadRelay(
    private val host: String,
    private val port: Int,
    private val headers: List<Pair<String, String>>,
    private val auth: String?,
    private val logFile: File?,
) {
    private var server: ServerSocket? = null
    @Volatile private var running = false
    @Volatile private var noted = 0

    /** Démarre le relais et renvoie le port local sur lequel Xray doit se connecter. */
    fun start(): Int {
        val s = ServerSocket(0, 128, InetAddress.getByName("127.0.0.1"))
        server = s
        running = true
        Thread {
            while (running) {
                val c = try { s.accept() } catch (_: Throwable) { break }
                Thread { handle(c) }.apply { isDaemon = true }.start()
            }
        }.apply { isDaemon = true; name = "kamer-relay" }.start()
        return s.localPort
    }

    fun stop() {
        running = false
        try { server?.close() } catch (_: Throwable) {}
        server = null
    }

    // ---- Une connexion ----

    private fun handle(client: Socket) {
        var up: Socket? = null
        try {
            client.tcpNoDelay = true
            client.soTimeout = 20000
            val head = readHead(client.getInputStream()) ?: return
            client.soTimeout = 0
            val target = targetOf(head) ?: run { note("CONNECT illisible de Xray"); return }

            up = Socket()
            up.tcpNoDelay = true
            up.connect(InetSocketAddress(HostResolver.resolve(host), port), 15000)
            up.soTimeout = 20000
            up.getOutputStream().apply { write(request(target)); flush() }

            val reply = readHead(up.getInputStream())
            val line = reply?.lineSequence()?.firstOrNull()?.trim().orEmpty()
            if (!Regex("^HTTP/\\d(\\.\\d)?\\s+2\\d\\d").containsMatchIn(line)) {
                note(if (line.isEmpty()) "La passerelle n'a pas répondu (aucune donnée)."
                     else "La passerelle a refusé : $line")
                return
            }

            up.soTimeout = 0
            client.getOutputStream().apply {
                write("HTTP/1.1 200 Connection established\r\n\r\n".toByteArray(Charsets.ISO_8859_1))
                flush()
            }
            pipe(client, up)
        } catch (e: Throwable) {
            note("Relais : " + (e.message ?: e.javaClass.simpleName))
        } finally {
            try { client.close() } catch (_: Throwable) {}
            try { up?.close() } catch (_: Throwable) {}
        }
    }

    /** La requête CONNECT, écrite exactement comme la configuration la décrit. */
    private fun request(target: String): ByteArray {
        val sb = StringBuilder()
        sb.append("CONNECT ").append(target).append(" HTTP/1.1\r\n")
        var hasHost = false
        for ((k, v) in headers) {
            if (k.equals("Host", true)) hasHost = true
            sb.append(k).append(": ").append(v).append("\r\n")
        }
        if (!hasHost) sb.append("Host: ").append(target).append("\r\n")
        if (auth != null) sb.append("Proxy-Authorization: Basic ").append(auth).append("\r\n")
        sb.append("Proxy-Connection: Keep-Alive\r\n\r\n")
        return sb.toString().toByteArray(Charsets.ISO_8859_1)
    }

    /**
     * Lit les en-têtes jusqu'à la ligne vide, octet par octet, pour ne pas
     * toucher aux données du tunnel qui suivent immédiatement.
     * Accepte les fins de ligne \r\n et \n : certaines passerelles répondent
     * avec des sauts de ligne simples.
     */
    private fun readHead(i: InputStream): String? {
        val sb = StringBuilder()
        while (sb.length < 16384) {
            val b = try { i.read() } catch (_: Throwable) { -1 }
            if (b < 0) return if (sb.isEmpty()) null else sb.toString()
            sb.append(b.toChar())
            if (b.toChar() == '\n' && (sb.endsWith("\r\n\r\n") || sb.endsWith("\n\n")))
                return sb.toString()
        }
        return sb.toString()
    }

    /** « CONNECT hôte:port HTTP/1.1 » -> « hôte:port ». */
    private fun targetOf(head: String): String? {
        val first = head.lineSequence().firstOrNull()?.trim() ?: return null
        val parts = first.split(' ')
        if (parts.size < 2 || !parts[0].equals("CONNECT", true)) return null
        val t = parts[1]
        return if (t.contains(':')) t else "$t:443"
    }

    private fun pipe(a: Socket, b: Socket) {
        val t = Thread { copy(a.getInputStream(), b.getOutputStream()) }
        t.isDaemon = true
        t.start()
        copy(b.getInputStream(), a.getOutputStream())
        try { a.close() } catch (_: Throwable) {}
        try { b.close() } catch (_: Throwable) {}
        try { t.join(1000) } catch (_: Throwable) {}
    }

    private fun copy(i: InputStream, o: OutputStream) {
        val buf = ByteArray(32768)
        try {
            while (true) {
                val n = i.read(buf)
                if (n < 0) break
                o.write(buf, 0, n)
                o.flush()
            }
        } catch (_: Throwable) {}
    }

    /** Quelques lignes au plus : le journal sert au diagnostic, pas au suivi. */
    private fun note(msg: String) {
        val f = logFile ?: return
        if (noted >= 5) return
        noted++
        try { f.appendText(msg.trim() + "\n") } catch (_: Throwable) {}
    }
}
