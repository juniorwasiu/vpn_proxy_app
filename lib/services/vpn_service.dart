import 'dart:io';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'security_service.dart';

class VpnService {
  static const platform = MethodChannel('com.example.vpn_proxy_app/vpn');

  bool _isVpnActive = false;
  String _currentStatus = 'Disconnected';

  bool get isVpnActive => _isVpnActive;
  String get currentStatus => _currentStatus;

  // Check and request VPN permission
  Future<bool> requestVpnPermission() async {
    try {
      final bool hasPermission = await platform.invokeMethod('prepareVpn');
      return hasPermission;
    } on PlatformException catch (e) {
      print('Failed to prepare VPN: ${e.message}');
      return false;
    }
  }

  // Start VPN with proxy configuration
  Future<bool> startVpn(String host, int port, String username, String password,
      String protocol, List<String> allowedApps) async {
    try {
      // Check VPN permission
      final hasPermission = await requestVpnPermission();
      if (!hasPermission) {
        Fluttertoast.showToast(msg: 'VPN permission denied');
        return false;
      }

      // Validate proxy configuration
      if (!await _validateProxyConnection(host, port, username, password)) {
        Fluttertoast.showToast(msg: 'Invalid proxy configuration');
        return false;
      }

      // Start VPN service
      await platform.invokeMethod('startVpn', {
        'host': host,
        'port': port,
        'username': username,
        'password': password,
        'protocol': protocol,
        'allowed_apps': allowedApps,
      });

      _isVpnActive = true;
      _currentStatus = 'Connected';

      // Store credentials securely
      final securityService = SecurityService();
      await securityService.storeProxyCredentials(
          host, port, username, password, 'Unknown', protocol, allowedApps);

      Fluttertoast.showToast(msg: 'VPN started successfully');
      return true;
    } on PlatformException catch (e) {
      print('Failed to start VPN: ${e.message}');
      Fluttertoast.showToast(msg: 'Failed to start VPN: ${e.message}');
      return false;
    }
  }

  // Stop VPN
  Future<bool> stopVpn() async {
    try {
      await platform.invokeMethod('stopVpn');
      _isVpnActive = false;
      _currentStatus = 'Disconnected';
      Fluttertoast.showToast(msg: 'VPN stopped');
      return true;
    } on PlatformException catch (e) {
      print('Failed to stop VPN: ${e.message}');
      return false;
    }
  }

  // Validate proxy connection
  Future<bool> _validateProxyConnection(
      String host, int port, String username, String password) async {
    try {
      final socket =
          await Socket.connect(host, port, timeout: const Duration(seconds: 5));

      // Send SOCKS5 greeting
      socket.add([0x05, 0x02, 0x00, 0x02]); // Version, 2 methods

      final response = await socket.first;

      if (response[1] == 0x02) {
        // Authentication required
        final usernameBytes = username.codeUnits;
        final passwordBytes = password.codeUnits;

        final authPacket = <int>[
          0x01, // Version
          usernameBytes.length,
          ...usernameBytes,
          passwordBytes.length,
          ...passwordBytes,
        ];

        socket.add(authPacket);

        final authResponse = await socket.first;
        if (authResponse[1] != 0x00) {
          socket.destroy();
          return false;
        }
      }

      socket.destroy();
      return true;
    } catch (e) {
      print('Proxy validation error: $e');
      return false;
    }
  }

  // Get VPN status
  Future<String> getVpnStatus() async {
    try {
      final isRunning = await platform.invokeMethod('isVpnRunning');
      final status = isRunning ? 'Connected' : 'Disconnected';
      _currentStatus = status;
      return status;
    } on PlatformException catch (_) {
      return 'Unknown';
    }
  }

  // Get VPN Metrics (bytes sent/received)
  Future<Map<String, int>> getVpnMetrics() async {
    try {
      final Map<dynamic, dynamic>? result =
          await platform.invokeMethod('getVpnStatus');
      if (result != null) {
        return {
          'bytesSent': result['bytesSent'] as int? ?? 0,
          'bytesReceived': result['bytesReceived'] as int? ?? 0,
        };
      }
      return {'bytesSent': 0, 'bytesReceived': 0};
    } on PlatformException catch (_) {
      return {'bytesSent': 0, 'bytesReceived': 0};
    }
  }

  // Check if VPN is running
  Future<bool> checkVpnRunning() async {
    try {
      final bool isRunning = await platform.invokeMethod('isVpnRunning');
      _isVpnActive = isRunning;
      return isRunning;
    } on PlatformException catch (_) {
      return false;
    }
  }

  // Get list of installed applications
  Future<List<Map<String, String>>> getInstalledApps() async {
    try {
      final List<dynamic>? result =
          await platform.invokeMethod('getInstalledApps');
      
      if (result != null) {
        return result.map((app) {
          final Map<dynamic, dynamic> appMap = app as Map<dynamic, dynamic>;
          return {
            'name': appMap['name']?.toString() ?? 'Unknown',
            'package': appMap['package']?.toString() ?? '',
          };
        }).toList();
      }
      return [];
    } on PlatformException catch (e) {
      print('Failed to get installed apps: ${e.message}');
      return [];
    }
  }
}
