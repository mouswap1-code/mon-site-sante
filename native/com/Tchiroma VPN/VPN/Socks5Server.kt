package com.tchiroma.vpn

import com.jcraft.jsch.ChannelDirectTCPIP
import java.io.DataInputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * Serveur SOCKS5 local (127.0.0.1) : chaque CONNECT devient un canal SSH direct-tcpip.
 * UDP : seul le DNS (port 53) est relayé (en DNS-over-TCP via SSH).
 */
class Socks5Server(private val ssh: SshTunnel, private val port: Int) {
    /** Octets réellement transportés (sans les paquets UDP abandonnés). */
    val upBytes = java.util.concurrent.atomic.AtomicLong(0)
    val downBytes = java.util.concurrent.atomic.AtomicLong(0)

    /** Compte ce que JSch écrit vers l'appli (sens téléchargement). */
    private class CountingOut(out: OutputStream, private val n: java.util.concurrent.atomic.AtomicLong) :
        java.io.FilterOutputStream(out) {
        override fun write(b: ByteArray, off: Int, len: Int) {
            out.write(b, off, len)
            n.addAndGet(len.toLong())
        }
        override fun write(b: Int) {
            out.write(b)
            n.incrementAndGet()
        }
    }

    companion object {
        // Fenêtre de réception SSH par connexion : 128 Ko par défaut dans JSch,
        // ce qui plafonne chaque téléchargement sur réseau mobile. On passe à 4 Mo.
        private const val WINDOW = 4 * 1024 * 1024
        private const val PACKET = 32 * 1024

        fun enlargeWindow(ch: com.jcraft.jsch.Channel) {
            try {
                val k = com.jcraft.jsch.Channel::class.java
                for ((name, v) in listOf(
                    "setLocalWindowSizeMax" to WINDOW,
                    "setLocalWindowSize" to WINDOW,
                    "setLocalPacketSize" to PACKET,
                )) {
                    val m = k.getDeclaredMethod(name, Integer.TYPE)
                    m.isAccessible = true
                    m.invoke(ch, v)
                }
            } catch (_: Throwable) {
                // version de JSch différente : on garde les valeurs par défaut
            }
        }
    }
    private var server: ServerSocket? = null
    private val pool = Executors.newCachedThreadPool()
    private val loopback: InetAddress = InetAddress.getByName("127.0.0.1")
    @Volatile private var running = false

    fun start() {
        server = ServerSocket(port, 256, loopback)
        running = true
        thread(isDaemon = true, name = "socks-accept") {
            while (running) {
                val s = try { server?.accept() } catch (_: Throwable) { null } ?: break
                try {
                    pool.execute { handle(s) }
                } catch (_: Throwable) {
                    try { s.close() } catch (_: Throwable) {}
                }
            }
        }
    }

    fun stop() {
        running = false
        try { server?.close() } catch (_: Throwable) {}
        pool.shutdownNow()
    }

    private fun readAddr(i: DataInputStream): Pair<String, Int> {
        val host = when (i.readUnsignedByte()) {
            1 -> { val b = ByteArray(4); i.readFully(b); InetAddress.getByAddress(b).hostAddress!! }
            3 -> { val n = i.readUnsignedByte(); val b = ByteArray(n); i.readFully(b); String(b) }
            4 -> { val b = ByteArray(16); i.readFully(b); InetAddress.getByAddress(b).hostAddress!! }
            else -> throw IllegalStateException("atyp")
        }
        return Pair(host, i.readUnsignedShort())
    }

    private fun reply(o: OutputStream, code: Int, p: Int = 0) {
        o.write(byteArrayOf(5, code.toByte(), 0, 1, 127, 0, 0, 1, (p shr 8).toByte(), (p and 0xff).toByte()))
        o.flush()
    }

    private fun handle(c: Socket) {
        try {
            c.tcpNoDelay = true
            val i = DataInputStream(c.getInputStream())
            val o = c.getOutputStream()
            if (i.readUnsignedByte() != 5) return
            val n = i.readUnsignedByte()
            i.readFully(ByteArray(n))
            o.write(byteArrayOf(5, 0)); o.flush()
            i.readUnsignedByte()
            val cmd = i.readUnsignedByte()
            i.readUnsignedByte()
            val (host, p) = readAddr(i)
            when (cmd) {
                1 -> doConnect(c, i, o, host, p)
                3 -> doUdp(c, i, o)
                else -> reply(o, 7)
            }
        } catch (_: Throwable) {
        } finally {
            try { c.close() } catch (_: Throwable) {}
        }
    }

    private fun doConnect(c: Socket, i: InputStream, o: OutputStream, host: String, p: Int) {
        // Réponse immédiate (optimiste) : on gagne un aller-retour par connexion.
        reply(o, 0)
        val ch = ssh.session.openChannel("direct-tcpip") as ChannelDirectTCPIP
        ch.setHost(host)
        ch.setPort(p)
        enlargeWindow(ch)
        // Sens serveur -> appli : JSch écrit directement dans la socket (pas de tube intermédiaire).
        // Quand le serveur ferme, JSch ferme aussi la socket (sinon l'appli attendrait pour rien).
        ch.setOutputStream(CountingOut(o, downBytes), false)
        val cout = ch.outputStream
        try {
            ch.connect(15000)
        } catch (e: Throwable) {
            return
        }
        try { copy(i, cout, upBytes) } catch (_: Throwable) {}
        try { cout.close() } catch (_: Throwable) {}
        // Laisse finir la réception (demi-fermeture) au plus 20 s.
        val end = System.currentTimeMillis() + 20000
        while (!ch.isClosed && !c.isClosed && System.currentTimeMillis() < end) {
            try { Thread.sleep(100) } catch (_: InterruptedException) { break }
        }
        try { ch.disconnect() } catch (_: Throwable) {}
    }

    private fun copy(a: InputStream, b: OutputStream, count: java.util.concurrent.atomic.AtomicLong? = null) {
        val buf = ByteArray(65536)
        while (true) {
            val n = a.read(buf)
            if (n < 0) break
            b.write(buf, 0, n)
            b.flush()
            count?.addAndGet(n.toLong())
        }
    }

    private fun doUdp(c: Socket, i: InputStream, o: OutputStream) {
        val ds = DatagramSocket(0, loopback)
        reply(o, 0, ds.localPort)
        thread(isDaemon = true, name = "socks-udp") {
            val buf = ByteArray(4096)
            while (true) {
                val pk = DatagramPacket(buf, buf.size)
                try { ds.receive(pk) } catch (_: Throwable) { break }
                try { onDatagram(ds, pk) } catch (_: Throwable) {}
            }
        }
        try { while (i.read() >= 0) { /* attend la fermeture */ } } catch (_: Throwable) {}
        ds.close()
    }

    private fun onDatagram(ds: DatagramSocket, pk: DatagramPacket) {
        val d = pk.data
        val len = pk.length
        if (len < 10 || d[2].toInt() != 0) return
        val off: Int
        val host: String
        when (d[3].toInt()) {
            1 -> { host = InetAddress.getByAddress(d.copyOfRange(4, 8)).hostAddress!!; off = 8 }
            3 -> { val n = d[4].toInt() and 0xff; host = String(d, 5, n); off = 5 + n }
            else -> return // IPv6 ignoré
        }
        val dport = ((d[off].toInt() and 0xff) shl 8) or (d[off + 1].toInt() and 0xff)
        if (dport != 53) return // seul le DNS est relayé en mode SSH
        val dataOff = off + 2
        val query = d.copyOfRange(dataOff, len)
        val header = d.copyOfRange(0, dataOff)
        val cAddr = pk.address
        val cPort = pk.port
        pool.execute {
            val ans = try { dnsOverTcp(host, query) } catch (_: Throwable) { null } ?: return@execute
            val out = header + ans
            try { ds.send(DatagramPacket(out, out.size, cAddr, cPort)) } catch (_: Throwable) {}
        }
    }

    private class DnsEntry(val answer: ByteArray, val until: Long)
    private val dnsCache = java.util.concurrent.ConcurrentHashMap<String, DnsEntry>()

    private fun dnsOverTcp(host: String, q: ByteArray): ByteArray? {
        if (q.size < 12) return null
        val key = android.util.Base64.encodeToString(q, 2, q.size - 2, android.util.Base64.NO_WRAP)
        val now = System.currentTimeMillis()
        dnsCache[key]?.let { e ->
            if (e.until > now) {
                val a = e.answer.copyOf()
                a[0] = q[0]; a[1] = q[1] // même identifiant que la question
                return a
            }
        }
        val ans = dnsQuery(host, q) ?: return null
        upBytes.addAndGet(q.size.toLong())
        downBytes.addAndGet(ans.size.toLong())
        if (ans.size >= 12 && (ans[3].toInt() and 0x0f) == 0) {
            if (dnsCache.size > 2000) dnsCache.clear()
            dnsCache[key] = DnsEntry(ans, now + 120_000)
        }
        return ans
    }

    private fun dnsQuery(host: String, q: ByteArray): ByteArray? {
        val ch = ssh.session.openChannel("direct-tcpip") as ChannelDirectTCPIP
        ch.setHost(host)
        ch.setPort(53)
        val cin = ch.inputStream
        val cout = ch.outputStream
        ch.connect(5000)
        val f = pool.submit<ByteArray?> {
            cout.write(byteArrayOf((q.size shr 8).toByte(), (q.size and 0xff).toByte()) + q)
            cout.flush()
            val din = DataInputStream(cin)
            val n = din.readUnsignedShort()
            val b = ByteArray(n)
            din.readFully(b)
            b
        }
        return try {
            f.get(6, TimeUnit.SECONDS)
        } catch (_: Throwable) {
            f.cancel(true); null
        } finally {
            try { ch.disconnect() } catch (_: Throwable) {}
        }
    }
}
