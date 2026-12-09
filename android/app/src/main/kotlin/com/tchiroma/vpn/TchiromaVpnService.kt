
package com.tchiroma.vpn

import android.app.*
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat

class TchiromaVpnService : VpnService() {
    private val CHANNEL_ID = "tchiroma_vpn_channel"

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) return START_STICKY
        val type = intent.getStringExtra("type") ?: "SSH"
        val config = intent.getStringExtra("config") ?: ""

        Log.d("TchiromaVPN", "Type reçu : $type")
        Log.d("TchiromaVPN", "Config reçue : $config")

        startForeground(1, buildNotification(type))

        when (type.uppercase()) {
            "V2RAY", "XRAY" -> startV2Ray(config)
            "SSH", "WS", "SSH + WEBSOCKET", "SSH DIRECT", "SSH + PROXY", "SSH + SSL/SNI", "SSH + SSL + PAYLOAD" -> startSsh(config)
            "SLOWDNS" -> startSlowDns(config)
            else -> startSsh(config)
        }

        return START_STICKY
    }

    private fun startV2Ray(jsonConfig: String) {
        Log.d("TchiromaVPN", "Démarrage V2Ray avec config: $jsonConfig")
    }

    private fun startSsh(jsonConfig: String) {
        Log.d("TchiromaVPN", "Démarrage SSH avec config: $jsonConfig")
    }

    private fun startSlowDns(config: String) {
        Log.d("TchiromaVPN", "Démarrage SlowDNS avec config: $config")
    }

    override fun onDestroy() {
        stopForeground(true)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = super.onBind(intent)

    private fun buildNotification(type: String): Notification {
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Tchiroma VPN")
            .setContentText("Connecté ($type)")
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setOngoing(true)
            .build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val chan = NotificationChannel(
                CHANNEL_ID,
                "Tchiroma VPN",
                NotificationManager.IMPORTANCE_LOW
            )
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(chan)
        }
    }
}
