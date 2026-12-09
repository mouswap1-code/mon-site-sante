
package com.tchiroma.vpn

import android.content.Context
import android.content.Intent

object VpnBridge {
    fun startVpn(
        context: Context,
        serverId: String,
        serverName: String,
        type: String,
        config: String,
        killSwitch: Boolean
    ) {
        val intent = Intent(context, TchiromaVpnService::class.java).apply {
            putExtra("serverId", serverId)
            putExtra("serverName", serverName)
            putExtra("type", type)
            putExtra("config", config)
            putExtra("killSwitch", killSwitch)
        }
        context.startService(intent)
    }

    fun stopVpn(context: Context) {
        val intent = Intent(context, TchiromaVpnService::class.java)
        context.stopService(intent)
    }
}
