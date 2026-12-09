package com.tchiroma.vpn

/**
 * Pont JNI vers hev-socks5-tunnel (TUN -> SOCKS5 local).
 * Les signatures doivent correspondre EXACTEMENT à la table de src/hev-jni.c,
 * sinon Android arrête l'application au chargement de la bibliothèque.
 */
object TProxyService {
    init {
        System.loadLibrary("hev-socks5-tunnel")
    }

    @JvmStatic external fun TProxyStartService(configPath: String, fd: Int): Boolean
    @JvmStatic external fun TProxyStopService(): Boolean
    @JvmStatic external fun TProxyIsRunning(): Boolean
    @JvmStatic external fun TProxyGetStats(): LongArray?
}
