package __PKG__

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.tchiroma.vpn.CrashReporter
import com.tchiroma.vpn.TchiromaVpnService
import com.tchiroma.vpn.VpnState

class MainActivity : FlutterActivity() {
    private val reqVpn = 7001
    private var pendingResult: MethodChannel.Result? = null
    private var pendingCfg: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CrashReporter.install(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.tchiroma.vpn/engine")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startVpn" -> {
                        val cfg = call.argument<String>("cfg")
                        if (cfg == null) {
                            result.error("CONFIG", "Configuration manquante.", null)
                            return@setMethodCallHandler
                        }
                        if (android.os.Build.VERSION.SDK_INT >= 33 &&
                            checkSelfPermission("android.permission.POST_NOTIFICATIONS") !=
                            android.content.pm.PackageManager.PERMISSION_GRANTED) {
                            // Pour afficher la notification « Tchiroma VPN connecté ».
                            requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), 7002)
                        }
                        val prep = VpnService.prepare(this)
                        if (prep == null) {
                            launchService(cfg, result)
                        } else {
                            pendingResult = result
                            pendingCfg = cfg
                            startActivityForResult(prep, reqVpn)
                        }
                    }
                    "stopVpn" -> {
                        TchiromaVpnService.instance?.stopTunnel()
                        result.success(true)
                    }
                    "getStats" -> result.success(VpnState.snapshot())
                    "lastCrash" -> result.success(CrashReporter.takeReport())
                    "openUrl" -> {
                        val url = call.argument<String>("url") ?: ""
                        try {
                            val i = Intent(Intent.ACTION_VIEW, android.net.Uri.parse(url))
                            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(i)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("URL", "Aucune application pour ouvrir ce lien.", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun launchService(cfg: String, result: MethodChannel.Result) {
        VpnState.reset("starting")
        startService(Intent(this, TchiromaVpnService::class.java).putExtra("cfg", cfg))
        Thread {
            val end = System.currentTimeMillis() + 45000
            while (System.currentTimeMillis() < end && VpnState.phase == "starting") {
                Thread.sleep(150)
            }
            runOnUiThread {
                when (VpnState.phase) {
                    "running" -> result.success(true)
                    "starting" -> {
                        TchiromaVpnService.instance?.stopTunnel()
                        result.error("TIMEOUT", "Délai dépassé : le serveur ne répond pas.", null)
                    }
                    else -> result.error("FAILED", VpnState.error ?: "Connexion impossible.", null)
                }
            }
        }.start()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == reqVpn) {
            val res = pendingResult
            val cfg = pendingCfg
            pendingResult = null
            pendingCfg = null
            if (res != null && cfg != null) {
                if (resultCode == Activity.RESULT_OK) launchService(cfg, res)
                else res.error("PERMISSION", "Permission VPN refusée.", null)
            }
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }
}
