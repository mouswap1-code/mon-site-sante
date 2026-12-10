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
        VpnState.init(this)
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
                        TchiromaVpnService.requestStop(this)
                        result.success(true)
                    }
                    "getStats" -> result.success(VpnState.snapshot())
                    "lastCrash" -> result.success(CrashReporter.takeReport())
                    "hardwareId" -> {
                        // Identifiant Android stable (ne change pas à la réinstallation)
                        val id = try {
                            android.provider.Settings.Secure.getString(contentResolver, android.provider.Settings.Secure.ANDROID_ID)
                        } catch (e: Exception) { null }
                        result.success(if (id.isNullOrBlank()) null else "AID-$id")
                    }
                    "deviceModel" -> {
                        // Marque + modèle du téléphone, ex. « Tecno KI5k »
                        val brand = (android.os.Build.MANUFACTURER ?: "").trim()
                        val model = (android.os.Build.MODEL ?: "").trim()
                        val name = if (brand.isNotEmpty() && !model.lowercase().startsWith(brand.lowercase()))
                            "${brand.replaceFirstChar { it.uppercase() }} $model" else model.replaceFirstChar { it.uppercase() }
                        result.success(name.ifEmpty { "Téléphone Android" })
                    }
                    "httpPost" -> {
                        // Requête Supabase envoyée À TRAVERS le tunnel quand le VPN est actif
                        // (l'appli elle-même est exclue du VPN).
                        val url = call.argument<String>("url") ?: ""
                        val body = call.argument<String>("body") ?: ""
                        val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
                        Thread {
                            try {
                                VpnState.load()
                                val proxy = if (VpnState.phase == "running")
                                    java.net.Proxy(java.net.Proxy.Type.SOCKS, java.net.InetSocketAddress("127.0.0.1", 10808))
                                else java.net.Proxy.NO_PROXY
                                val c = java.net.URL(url).openConnection(proxy) as java.net.HttpURLConnection
                                c.requestMethod = "POST"
                                c.connectTimeout = 15000
                                c.readTimeout = 20000
                                c.doOutput = true
                                for ((k, v) in headers) c.setRequestProperty(k, v)
                                c.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
                                val code = c.responseCode
                                val stream = if (code >= 400) c.errorStream else c.inputStream
                                val text = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
                                c.disconnect()
                                runOnUiThread { result.success(mapOf("status" to code, "body" to text)) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("NET", e.message ?: "réseau", null) }
                            }
                        }.start()
                    }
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
            Thread.sleep(300)
            VpnState.load()
            while (System.currentTimeMillis() < end && VpnState.phase == "starting") {
                Thread.sleep(150)
                VpnState.load()
            }
            runOnUiThread {
                when (VpnState.phase) {
                    "running" -> {
                        result.success(true)
                        askBatteryExemptionOnce()
                    }
                    "starting" -> {
                        TchiromaVpnService.requestStop(this)
                        result.error("TIMEOUT", "Délai dépassé : le serveur ne répond pas.", null)
                    }
                    else -> result.error("FAILED", VpnState.error ?: "Connexion impossible.", null)
                }
            }
        }.start()
    }

    /**
     * Une seule fois : demande à Android de ne pas « endormir » KAMER VPN
     * (sinon certains téléphones coupent le VPN quand l'appli est fermée).
     */
    private fun askBatteryExemptionOnce() {
        try {
            val prefs = getSharedPreferences("kamer_native", MODE_PRIVATE)
            if (prefs.getBoolean("battery_asked", false)) return
            prefs.edit().putBoolean("battery_asked", true).apply()
            val pm = getSystemService(POWER_SERVICE) as android.os.PowerManager
            if (pm.isIgnoringBatteryOptimizations(packageName)) return
            @Suppress("BatteryLife")
            val i = Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                .setData(android.net.Uri.parse("package:$packageName"))
            startActivity(i)
        } catch (_: Throwable) {}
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
