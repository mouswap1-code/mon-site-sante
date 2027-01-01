package __PKG__

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.tchiroma.vpn.CrashReporter
import com.tchiroma.vpn.SecureStore
import com.tchiroma.vpn.SecurityGuard
import com.tchiroma.vpn.TchiromaVpnService
import com.tchiroma.vpn.VpnState

class MainActivity : FlutterActivity() {
    private val reqVpn = 7001
    private var pendingResult: MethodChannel.Result? = null
    private var pendingCfg: String? = null
    private var currentDownloadId: Long = -1

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CrashReporter.install(this)
        VpnState.init(this)
        captureRef(intent)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.tchiroma.vpn/engine")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "securityCheck" -> {
                        // Vérification de l'environnement (triche, injection, capture…)
                        val level = (call.argument<Number>("level") ?: 1).toInt()
                        // Examen des applications installées : hors du fil principal
                        Thread {
                            val v = try {
                                SecurityGuard.inspect(this, level)
                            } catch (_: Throwable) {
                                SecurityGuard.Verdict(null, false, "err")
                            }
                            runOnUiThread {
                                result.success(mapOf<String, Any?>("block" to v.block, "rooted" to v.rooted, "tag" to v.tag))
                            }
                        }.start()
                    }
                    "appSignature" -> result.success(SecurityGuard.signature(this))
                    "secEncrypt" -> result.success(SecureStore.encrypt(call.argument<String>("data") ?: ""))
                    "secDecrypt" -> result.success(SecureStore.decrypt(call.argument<String>("data") ?: ""))
                    "startVpn" -> {
                        val cfg = call.argument<String>("cfg")
                        if (cfg == null) {
                            result.error("CONFIG", "Configuration manquante.", null)
                            return@setMethodCallHandler
                        }
                        // Garde-fou natif (même si le code Dart a été modifié) : on refuse
                        // de démarrer le tunnel tant qu'un outil d'attaque actif est présent.
                        SecurityGuard.inspect(this, 1).block?.let {
                            result.error("SECURITY", it, null)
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
                    "getStats" -> {
                        val m = HashMap<String, Any?>(VpnState.snapshot())
                        m["vpnUp"] = vpnInterfaceUp()   // Android a-t-il vraiment un VPN actif ?
                        result.success(m)
                    }
                    "lastCrash" -> result.success(CrashReporter.takeReport())
                    "takeReferral" -> {
                        result.success(pendingRef)
                        pendingRef = null
                    }
                    "dialUssd" -> {
                        // Paiement : compose le code USSD Orange Money / MoMo avec le montant.
                        val code = call.argument<String>("code") ?: ""
                        if (code.isBlank()) {
                            result.error("USSD", "Code vide.", null)
                        } else if (checkSelfPermission(android.Manifest.permission.CALL_PHONE) ==
                            android.content.pm.PackageManager.PERMISSION_GRANTED) {
                            result.success(launchUssd(code, true))
                        } else {
                            pendingUssd = code
                            pendingUssdResult = result
                            requestPermissions(arrayOf(android.Manifest.permission.CALL_PHONE), reqCall)
                        }
                    }
                    "clock" -> {
                        // Chronomètre interne (non modifiable dans les réglages) + nombre de démarrages
                        val boot = try {
                            android.provider.Settings.Global.getInt(contentResolver, android.provider.Settings.Global.BOOT_COUNT)
                        } catch (e: Exception) { -1 }
                        result.success(mapOf("elapsed" to android.os.SystemClock.elapsedRealtime(), "boot" to boot))
                    }
                    "setRemaining" -> {
                        // Met à jour la limite du tunnel en cours (forfait gratuit)
                        try {
                            val rem = (call.argument<Number>("remaining") ?: -1).toLong()
                            startService(Intent(this, TchiromaVpnService::class.java)
                                .setAction(TchiromaVpnService.ACTION_LIMIT).putExtra("remaining", rem))
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "appVersion" -> {
                        // Numéro de version (le numéro du build GitHub) et nom (1.0.0)
                        try {
                            val pi = packageManager.getPackageInfo(packageName, 0)
                            val code = if (android.os.Build.VERSION.SDK_INT >= 28) pi.longVersionCode else @Suppress("DEPRECATION") pi.versionCode.toLong()
                            result.success(mapOf("code" to code, "name" to (pi.versionName ?: "")))
                        } catch (e: Exception) {
                            result.success(mapOf("code" to 0L, "name" to ""))
                        }
                    }
                    "notify" -> {
                        // Notification Android pour un message envoyé depuis le panel
                        try {
                            val title = call.argument<String>("title") ?: "KAMER VPN"
                            val body = call.argument<String>("body") ?: ""
                            val nid = (call.argument<Number>("id")?.toInt() ?: 1) + 5000
                            if (android.os.Build.VERSION.SDK_INT >= 33 &&
                                checkSelfPermission("android.permission.POST_NOTIFICATIONS") !=
                                android.content.pm.PackageManager.PERMISSION_GRANTED) {
                                requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), 7003)
                            }
                            val nm = getSystemService(android.content.Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
                            val channelId = "kamer_news"
                            if (android.os.Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(channelId) == null) {
                                nm.createNotificationChannel(android.app.NotificationChannel(
                                    channelId, "Annonces KAMER VPN", android.app.NotificationManager.IMPORTANCE_HIGH))
                            }
                            val open = packageManager.getLaunchIntentForPackage(packageName) ?: Intent(this, javaClass)
                            val pi = android.app.PendingIntent.getActivity(
                                this, nid, open,
                                android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE)
                            val b = if (android.os.Build.VERSION.SDK_INT >= 26)
                                android.app.Notification.Builder(this, channelId)
                            else @Suppress("DEPRECATION") android.app.Notification.Builder(this)
                            b.setSmallIcon(applicationInfo.icon)
                                .setContentTitle(title)
                                .setContentText(body)
                                .setStyle(android.app.Notification.BigTextStyle().bigText(body))
                                .setAutoCancel(true)
                                .setContentIntent(pi)
                            nm.notify(nid, b.build())
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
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
                                val date = c.getHeaderField("Date") ?: ""
                                runOnUiThread { result.success(mapOf("status" to code, "body" to text, "date" to date)) }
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
                    "downloadAndInstall" -> {
                        // Télécharge l'APK de mise à jour (le gestionnaire Android reprend
                        // automatiquement sur mauvaise connexion), puis lance l'installation.
                        val url = call.argument<String>("url") ?: ""
                        if (url.isBlank()) {
                            result.error("URL", "Lien de mise à jour vide.", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val dm = getSystemService(DOWNLOAD_SERVICE) as android.app.DownloadManager
                            val file = java.io.File(getExternalFilesDir(android.os.Environment.DIRECTORY_DOWNLOADS), "KAMER-VPN-update.apk")
                            if (file.exists()) file.delete()
                            val req = android.app.DownloadManager.Request(android.net.Uri.parse(url))
                                .setTitle("Mise à jour KAMER VPN")
                                .setDescription("Téléchargement de la nouvelle version…")
                                .setNotificationVisibility(android.app.DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
                                .setDestinationUri(android.net.Uri.fromFile(file))
                                .setMimeType("application/vnd.android.package-archive")
                            val id = dm.enqueue(req)
                            currentDownloadId = id
                            val recv = object : android.content.BroadcastReceiver() {
                                override fun onReceive(ctx: android.content.Context, i: Intent) {
                                    if (i.getLongExtra(android.app.DownloadManager.EXTRA_DOWNLOAD_ID, -1) != id) return
                                    try { unregisterReceiver(this) } catch (_: Throwable) {}
                                    installApk(file)
                                }
                            }
                            val filter = android.content.IntentFilter(android.app.DownloadManager.ACTION_DOWNLOAD_COMPLETE)
                            if (android.os.Build.VERSION.SDK_INT >= 33) {
                                registerReceiver(recv, filter, android.content.Context.RECEIVER_EXPORTED)
                            } else {
                                @Suppress("UnspecifiedRegisterReceiverFlag")
                                registerReceiver(recv, filter)
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("DL", e.message ?: "Téléchargement impossible.", null)
                        }
                    }
                    "downloadProgress" -> {
                        // Progression du téléchargement en cours (pour la barre dans l'app).
                        try {
                            if (currentDownloadId < 0) {
                                result.success(mapOf<String, Any?>("status" to "idle", "progress" to 0))
                                return@setMethodCallHandler
                            }
                            val dm = getSystemService(DOWNLOAD_SERVICE) as android.app.DownloadManager
                            val cur = dm.query(android.app.DownloadManager.Query().setFilterById(currentDownloadId))
                            if (cur != null && cur.moveToFirst()) {
                                val status = cur.getInt(cur.getColumnIndexOrThrow(android.app.DownloadManager.COLUMN_STATUS))
                                val done = cur.getLong(cur.getColumnIndexOrThrow(android.app.DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR))
                                val total = cur.getLong(cur.getColumnIndexOrThrow(android.app.DownloadManager.COLUMN_TOTAL_SIZE_BYTES))
                                cur.close()
                                val pct = if (total > 0) ((done * 100) / total).toInt() else 0
                                val s = when (status) {
                                    android.app.DownloadManager.STATUS_SUCCESSFUL -> "done"
                                    android.app.DownloadManager.STATUS_FAILED -> "failed"
                                    android.app.DownloadManager.STATUS_PAUSED -> "paused"
                                    else -> "running"
                                }
                                result.success(mapOf<String, Any?>("status" to s, "progress" to pct, "downloaded" to done, "total" to total))
                            } else {
                                cur?.close()
                                result.success(mapOf<String, Any?>("status" to "idle", "progress" to 0))
                            }
                        } catch (e: Exception) {
                            result.success(mapOf<String, Any?>("status" to "error", "progress" to 0))
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Ouvre l'installateur Android pour l'APK téléchargé (via FileProvider). */
    private fun installApk(file: java.io.File) {
        try {
            val uri = androidx.core.content.FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val i = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(i)
        } catch (_: Throwable) {}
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
    // Lien revendeur kamervpn://achat?r=CODE (gardé jusqu'à ce que l'appli le lise)
    private var pendingRef: String? = null

    private fun captureRef(i: Intent?) {
        val d = i?.data ?: return
        if (d.scheme == "kamervpn") {
            val r = d.getQueryParameter("r")?.trim()?.uppercase()
            if (!r.isNullOrEmpty() && Regex("^[A-Z0-9_-]{3,20}$").matches(r)) pendingRef = r
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureRef(intent)
    }

    private val reqCall = 7004
    private var pendingUssd: String? = null
    private var pendingUssdResult: MethodChannel.Result? = null

    /** Lance le code : appel direct si autorisé, sinon le clavier s'ouvre avec le code déjà tapé. */
    private fun launchUssd(code: String, direct: Boolean): String {
        val uri = android.net.Uri.parse("tel:" + android.net.Uri.encode(code))
        if (direct) {
            try {
                startActivity(Intent(Intent.ACTION_CALL, uri))
                return "call"
            } catch (_: Exception) {}
        }
        return try {
            startActivity(Intent(Intent.ACTION_DIAL, uri))
            "dial"
        } catch (_: Exception) {
            "none"
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqCall) {
            val code = pendingUssd
            val res = pendingUssdResult
            pendingUssd = null
            pendingUssdResult = null
            if (code != null && res != null) {
                val ok = grantResults.isNotEmpty() && grantResults[0] == android.content.pm.PackageManager.PERMISSION_GRANTED
                res.success(launchUssd(code, ok))
            }
        }
    }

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

    /** true si Android a un VPN actif, false sinon, null si on ne peut pas savoir. */
    private fun vpnInterfaceUp(): Boolean? {
        return try {
            val cm = getSystemService(android.content.Context.CONNECTIVITY_SERVICE) as android.net.ConnectivityManager
            @Suppress("DEPRECATION")
            cm.allNetworks.any { n ->
                cm.getNetworkCapabilities(n)?.hasTransport(android.net.NetworkCapabilities.TRANSPORT_VPN) == true
            }
        } catch (e: Throwable) {
            null
        }
    }
}
