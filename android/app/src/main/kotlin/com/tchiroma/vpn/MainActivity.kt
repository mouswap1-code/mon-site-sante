
package com.tchiroma.vpn

import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.tchiroma.vpn/engine"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startVpn" -> {
                        val serverId = call.argument<String>("serverId") ?: ""
                        val serverName = call.argument<String>("serverName") ?: ""
                        val type = call.argument<String>("type") ?: ""
                        val config = call.argument<String>("config") ?: ""
                        val killSwitch = call.argument<Boolean>("killSwitch") ?: true
                        VpnBridge.startVpn(
                            this, serverId, serverName, type, config, killSwitch
                        )
                        result.success(true)
                    }
                    "stopVpn" -> {
                        VpnBridge.stopVpn(this)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
