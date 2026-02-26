package com.example.vpn_proxy_app

import android.content.Intent
import android.net.VpnService
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.Result
import android.content.pm.PackageManager
import android.content.pm.ApplicationInfo

class MainActivity : FlutterActivity() {
    
    private val CHANNEL = "com.example.vpn_proxy_app/vpn"
    
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "prepareVpn" -> prepareVpn(result)
                    "startVpn" -> startVpn(call.arguments as Map<String, Any>, result)
                    "stopVpn" -> stopVpn(result)
                    "getVpnStatus" -> getVpnStatus(result)
                    "isVpnRunning" -> isVpnRunning(result)
                    "getInstalledApps" -> getInstalledApps(result)
                    else -> result.notImplemented()
                }
            }
    }
    
    private fun prepareVpn(result: Result) {
        val intent = VpnService.prepare(this)
        if (intent != null) {
            startActivityForResult(intent, 0)
            result.success(false)
        } else {
            result.success(true)
        }
    }
    
    private fun startVpn(args: Map<String, Any>, result: Result) {
        try {
            val intent = Intent(this, VpnProxyService::class.java).apply {
                putExtra("proxy_host", args["host"] as String)
                putExtra("proxy_port", args["port"] as Int)
                putExtra("proxy_username", args["username"] as String)
                putExtra("proxy_password", args["password"] as String)
                putExtra("proxy_protocol", args["protocol"] as? String ?: "SOCKS5")
                
                val allowedApps = args["allowed_apps"] as? List<String>
                if (allowedApps != null) {
                    putStringArrayListExtra("proxy_allowed_apps", ArrayList(allowedApps))
                }
            }
            
            if (VpnService.prepare(this) == null) {
                startService(intent)
                result.success(true)
            } else {
                result.error("VPN_ERROR", "VPN not prepared", null)
            }
        } catch (e: Exception) {
            result.error("VPN_ERROR", e.message, null)
        }
    }
    
    private fun stopVpn(result: Result) {
        try {
            VpnProxyService.isServiceRunning = false
            val intent = Intent(this, VpnProxyService::class.java)
            stopService(intent)
            result.success(true)
        } catch (e: Exception) {
            result.error("VPN_ERROR", e.message, null)
        }
    }
    
    private fun getVpnStatus(result: Result) {
        result.success(VpnProxyService.getStatusMap())
    }
    
    private fun isVpnRunning(result: Result) {
        result.success(VpnProxyService.isServiceRunning)
    }

    private fun getInstalledApps(result: Result) {
        java.util.concurrent.Executors.newSingleThreadExecutor().execute {
            try {
                val pm: PackageManager = packageManager
                val packages = pm.getInstalledApplications(PackageManager.GET_META_DATA)
                val appsList = ArrayList<Map<String, String>>()

                for (appInfo in packages) {
                    // Return all non-system apps, plus some key browsers
                    val isSystemApp = (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0
                    val isUpdatedSystemApp = (appInfo.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0
                    val packageName = appInfo.packageName ?: ""
                    val appLabel = pm.getApplicationLabel(appInfo).toString()
                    
                    val isBrowser = packageName in listOf("com.android.chrome", "org.mozilla.firefox", "com.brave.browser", "com.opera.browser")

                    if (!isSystemApp || isUpdatedSystemApp || isBrowser) {
                        val appMap = HashMap<String, String>()
                        appMap["name"] = appLabel
                        appMap["package"] = packageName
                        appsList.add(appMap)
                    }
                }

                // Sort alphabetically by app name
                appsList.sortBy { it["name"]?.lowercase() }
                
                runOnUiThread {
                    result.success(appsList)
                }
            } catch (e: Exception) {
                runOnUiThread {
                    result.error("APP_LIST_ERROR", "Failed to retrieve installed apps", e.message)
                }
            }
        }
    }
}
