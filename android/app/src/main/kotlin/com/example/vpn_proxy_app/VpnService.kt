package com.example.vpn_proxy_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.system.OsConstants
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class VpnProxyService : VpnService() {
    
    private var vpnInterface: ParcelFileDescriptor? = null
    private val executor: ExecutorService = Executors.newCachedThreadPool()
    private var isRunning = false
    private val activeSockets = java.util.Collections.synchronizedList(mutableListOf<Socket>())
    
    private var proxyHost: String = ""
    private var proxyPort: Int = 0
    private var proxyUsername: String = ""
    private var proxyPassword: String = ""
    private var proxyProtocol: String = "SOCKS5"
    private var customAllowedApps: java.util.ArrayList<String> = ArrayList()
    
    companion object {
        var isServiceRunning = false
        var bytesSent: Long = 0
        var bytesReceived: Long = 0
        var localProxyPort: Int = -1
        
        fun getStatusMap(): Map<String, Any> {
            return mapOf(
                "isRunning" to isServiceRunning,
                "bytesSent" to bytesSent,
                "bytesReceived" to bytesReceived,
                "localPort" to localProxyPort
            )
        }
    }
    
    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }
    
    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                "VPN_CHANNEL",
                "VPN Service",
                NotificationManager.IMPORTANCE_LOW
            )
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
        }
    }
    
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        intent?.let {
            val host = it.getStringExtra("proxy_host")
            val port = it.getIntExtra("proxy_port", 0)

            if (host.isNullOrEmpty() || port == 0) {
                android.util.Log.e("VpnProxyService", "Proxy host or port not provided. Stopping service.")
                return START_NOT_STICKY
            }

            proxyHost = host
            proxyPort = port
            proxyUsername = it.getStringExtra("proxy_username") ?: ""
            proxyPassword = it.getStringExtra("proxy_password") ?: ""
            proxyProtocol = it.getStringExtra("proxy_protocol") ?: "SOCKS5"
            customAllowedApps = it.getStringArrayListExtra("proxy_allowed_apps") ?: ArrayList()
        } ?: run {
            android.util.Log.e("VpnProxyService", "Intent is null. Stopping service.")
            return START_NOT_STICKY
        }
        
        startVpn()
        return START_STICKY
    }
    
    private var localProxyServer: java.net.ServerSocket? = null
    private var proxyThread: Thread? = null

    private fun startVpn() {
        isServiceRunning = true
        bytesSent = 0
        bytesReceived = 0
        
        executor.execute {
            try {
                if (proxyHost.isNotEmpty()) {
                    try {
                        val address = java.net.InetAddress.getByName(proxyHost)
                        proxyHost = address.hostAddress ?: proxyHost
                    } catch (e: Exception) {
                        e.printStackTrace()
                    }
                }
                
                startSocksToHttpTranslator()
            } catch (e: Exception) {
                e.printStackTrace()
                stopSelf()
            }
        }
    }
    
    private fun startSocksToHttpTranslator() {
        localProxyServer = java.net.ServerSocket(0)
        val localPort = localProxyServer!!.localPort
        localProxyPort = localPort

        proxyThread = Thread {
            while (isServiceRunning && !localProxyServer!!.isClosed) {
                try {
                    val client = localProxyServer!!.accept()
                    executor.execute { handleProxyClient(client) }
                } catch (e: Exception) {
                    break
                }
            }
        }
        proxyThread!!.start()

        // Set up the VPN Interface directing traffic to our local proxy
        val builder = Builder()
        builder.setSession("GeoNode Secure Tunnel")
        builder.setMtu(1500)
        
        // Android requires at least one address
        builder.addAddress("10.0.0.2", 32)
        
        // Add a dummy route to activate VPN
        builder.addRoute("10.0.0.2", 32)
        
        // Route all traffic through our local proxy
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setHttpProxy(android.net.ProxyInfo.buildDirectProxy("127.0.0.1", localPort))
        }

        // Substantially restrict residential bandwidth by limiting tunnel to specific web browsers, the host app, and custom allowed apps
        try {
            builder.addAllowedApplication(packageName)
            val baseBrowsers = listOf(
                "com.android.chrome", 
                "org.mozilla.firefox",
                "com.brave.browser",
                "com.opera.browser",
                "com.neonmobile.app" // Priority override for the Neon application
            )
            
            val appsToAllow = mutableSetOf<String>()
            appsToAllow.addAll(baseBrowsers)
            appsToAllow.addAll(customAllowedApps)
            
            for (appPkg in appsToAllow) {
                try {
                    builder.addAllowedApplication(appPkg)
                } catch (e: Exception) {}
            }
        } catch (e: Exception) {}

        vpnInterface = builder.establish()
        startForeground(1, createNotification())
    }

    private fun createNotification(): android.app.Notification {
        val intent = android.content.Intent(this, MainActivity::class.java)
        val pendingIntent = android.app.PendingIntent.getActivity(
            this, 0, intent,
            android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
        )
        
        val builder = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
            android.app.Notification.Builder(this, "VPN_CHANNEL")
        } else {
            android.app.Notification.Builder(this)
        }
        
        return builder
            .setContentTitle("GeoNode VPN")
            .setContentText("Secure tunnel active - $proxyHost:$proxyPort")
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setContentIntent(pendingIntent)
            .build()
    }

    // Helper to read exactly one line from InputStream without buffering extra bytes
    private fun readLineStr(input: java.io.InputStream): String? {
        val sb = StringBuilder()
        while (true) {
            val b = input.read()
            if (b == -1) {
                return if (sb.isNotEmpty()) sb.toString() else null
            }
            val c = b.toChar()
            if (c == '\n') {
                return sb.toString()
            }
            if (c != '\r') {
                sb.append(c)
            }
        }
    }

    // Custom extension to read fully without using DataInputStream, which can over-buffer
    private fun java.io.InputStream.readExact(b: ByteArray) {
        var offset = 0
        while (offset < b.size) {
            val bytesRead = this.read(b, offset, b.size - offset)
            if (bytesRead == -1) throw java.io.EOFException("Unexpected end of stream")
            offset += bytesRead
        }
    }

    private fun handleProxyClient(client: Socket) {
        var trackedRemoteSocket: Socket? = null
        try {
            activeSockets.add(client)
            val clientIn = client.getInputStream()
            val clientOut = client.getOutputStream()

            // Read HTTP request line
            val requestLine = readLineStr(clientIn)
            if (requestLine == null || !requestLine.startsWith("CONNECT")) {
                client.close()
                return
            }

            val parts = requestLine.split(" ")
            if (parts.size < 2) {
                client.close()
                return
            }

            val hostPort = parts[1].split(":")
            val destHost = hostPort[0]
            val destPort = if (hostPort.size > 1) hostPort[1].toInt() else 443

            android.util.Log.d("VpnProxy", "Connecting to $destHost:$destPort")

            // Consume remaining headers to flush the request buffer, no BufferedReader used.
            while (true) {
                val headerLine = readLineStr(clientIn)
                if (headerLine.isNullOrEmpty()) break 
            }

            // Connect to SOCKS5
            val remoteSocket = Socket()
            trackedRemoteSocket = remoteSocket
            activeSockets.add(remoteSocket)
            protect(remoteSocket) // CRITICAL: Bypass VPN tunnel for the proxy socket itself
            remoteSocket.connect(InetSocketAddress(proxyHost, proxyPort), 10000)
            val remoteIn = remoteSocket.getInputStream()
            val remoteOut = remoteSocket.getOutputStream()

            if (proxyProtocol.uppercase() == "HTTP") {
                // Send HTTP Proxy CONNECT request with Basic Auth
                var authHeader = ""
                if (proxyUsername.isNotEmpty()) {
                    val credentials = "$proxyUsername:$proxyPassword"
                    val base64Auth = android.util.Base64.encodeToString(credentials.toByteArray(), android.util.Base64.NO_WRAP)
                    authHeader = "Proxy-Authorization: Basic $base64Auth\r\n"
                }

                val connectStr = "CONNECT $destHost:$destPort HTTP/1.1\r\n" +
                                 "Host: $destHost:$destPort\r\n" +
                                 authHeader +
                                 "\r\n"
                                 
                remoteOut.write(connectStr.toByteArray())
                remoteOut.flush()

                // Read HTTP Response securely without over-reading bytes into a buffer
                val statusLineBuilder = StringBuilder()
                var d = 0
                while (true) {
                    val b = remoteIn.read()
                    if (b == -1) throw Exception("Stream closed by HTTP proxy")
                    val c = b.toChar()
                    statusLineBuilder.append(c)

                    if (d == 0 && c == '\r') d = 1
                    else if (d == 1 && c == '\n') d = 2
                    else if (d == 2 && c == '\r') d = 3
                    else if (d == 3 && c == '\n') break
                    else if (c == '\r') d = 1
                    else d = 0
                }

                val statusStr = statusLineBuilder.toString()
                if (!statusStr.contains("200")) {
                    throw Exception("HTTP Proxy failed: ${statusStr.substringBefore("\r\n")}")
                }

            } else {
                // SOCKS5 Handshake
                if (proxyUsername.isNotEmpty()) {
                    authenticateSocks5(remoteOut, remoteIn)
                }

                // Send SOCKS5 CONNECT (Domain format)
                val hostBytes = destHost.toByteArray()
                val connectReq = ByteArray(5 + hostBytes.size + 2)
                connectReq[0] = 0x05
                connectReq[1] = 0x01
                connectReq[2] = 0x00
                connectReq[3] = 0x03 // Domain type
                connectReq[4] = hostBytes.size.toByte()
                System.arraycopy(hostBytes, 0, connectReq, 5, hostBytes.size)
                connectReq[connectReq.size - 2] = (destPort shr 8).toByte()
                connectReq[connectReq.size - 1] = destPort.toByte()

                remoteOut.write(connectReq)

                // Read SOCKS5 Response
                val resHeader = ByteArray(4)
                remoteIn.readExact(resHeader)
                if (resHeader[1] != 0x00.toByte()) {
                    val errorCode = String.format("0x%02X", resHeader[1])
                    throw Exception("SOCKS5 Connect Failed with error code: $errorCode")
                }
                
                // Skip the bound address string to align buffers
                val atyp = resHeader[3].toInt()
                if (atyp == 1) {
                    val buf = ByteArray(6)
                    remoteIn.readExact(buf) // IPv4 + port
                } else if (atyp == 3) { // Domain
                    val len = remoteIn.read()
                    if (len == -1) throw java.io.EOFException()
                    val buf = ByteArray(len + 2)
                    remoteIn.readExact(buf)
                } else if (atyp == 4) {
                    val buf = ByteArray(18)
                    remoteIn.readExact(buf) // IPv6
                }
            }

            // Tell client connection is established
            clientOut.write("HTTP/1.1 200 Connection Established\r\n\r\n".toByteArray())
            clientOut.flush()

            // Start bidirectional piping
            val t1 = Thread { pipeStreams(clientIn, remoteOut, true) }
            val t2 = Thread { pipeStreams(remoteIn, clientOut, false) }
            t1.start()
            t2.start()
            
            t1.join()
            t2.join()

            android.util.Log.d("VpnProxy", "Connection closed for $destHost:$destPort")
            remoteSocket.close()
            client.close()
            
        } catch (e: Exception) {
            android.util.Log.e("VpnProxy", "Error handling proxy client: ${e.message}", e)
            e.printStackTrace()
        } finally {
            try { client.close() } catch (ignored: Exception) {}
            activeSockets.remove(client)
            if (trackedRemoteSocket != null) {
                try { trackedRemoteSocket.close() } catch (ignored: Exception) {}
                activeSockets.remove(trackedRemoteSocket)
            }
        }
    }

    private fun pipeStreams(input: java.io.InputStream, output: java.io.OutputStream, isSend: Boolean) {
        try {
            val buffer = ByteArray(8192)
            var read: Int
            while (input.read(buffer).also { read = it } != -1) {
                output.write(buffer, 0, read)
                output.flush()
                if (isSend) bytesSent += read else bytesReceived += read
            }
        } catch (e: Exception) {
            // Stream naturally closed by external peer
        }
    }
    
    private fun authenticateSocks5(output: java.io.OutputStream, input: java.io.InputStream) {
        // SOCKS5 authentication implementation
        output.write(byteArrayOf(0x05, 0x02, 0x00, 0x02)) // Version, 2 methods: no auth, user/pass
        
        val response = ByteArray(2)
        input.readExact(response)
        
        if (response[1] == 0x02.toByte()) {
            // User/Pass auth
            val usernameBytes = proxyUsername.toByteArray()
            val passwordBytes = proxyPassword.toByteArray()
            
            val authPacket = ByteArray(3 + usernameBytes.size + passwordBytes.size)
            authPacket[0] = 0x01 // Version
            authPacket[1] = usernameBytes.size.toByte()
            System.arraycopy(usernameBytes, 0, authPacket, 2, usernameBytes.size)
            authPacket[2 + usernameBytes.size] = passwordBytes.size.toByte()
            System.arraycopy(passwordBytes, 0, authPacket, 3 + usernameBytes.size, passwordBytes.size)
            
            output.write(authPacket)
            
            val authResponse = ByteArray(2)
            input.readExact(authResponse)
            
            if (authResponse[1] != 0x00.toByte()) {
                throw Exception("Authentication failed")
            }
        }
    }
    
    override fun onDestroy() {
        super.onDestroy()
        isServiceRunning = false
        isRunning = false
        localProxyPort = -1
        try { localProxyServer?.close() } catch (ignored: Exception) {}
        try { proxyThread?.interrupt() } catch (ignored: Exception) {}
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        vpnInterface?.close()
        vpnInterface = null

        try {
            activeSockets.toList().forEach { socket ->
                try { socket.close() } catch (e: Exception) {}
            }
            activeSockets.clear()
        } catch (ignored: Exception) {}

        executor.shutdownNow()
    }

    override fun onRevoke() {
        super.onRevoke()
        isServiceRunning = false
        stopSelf()
    }
}
