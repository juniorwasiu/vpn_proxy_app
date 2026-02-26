import 'package:flutter/material.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';
import 'dart:async';

import '../services/vpn_service.dart';
import '../services/proxy_service.dart';
import '../models/proxy_config.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  @override
  _HomeScreenState createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  final VpnService _vpnService = VpnService();
  final ProxyService _proxyService = ProxyService();

  bool _isConnected = false;
  bool _isConnecting = false;

  ProxyConfig? _currentConfig;
  String _statusMessage = 'Disconnected';
  String _currentIp = 'Unknown';
  int _latency = 0;
  int _bytesSent = 0;
  int _bytesReceived = 0;

  Timer? _statusTimer;
  late AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    _initializeServices();
  }

  Future<void> _initializeServices() async {
    // Check if VPN is running natively
    final isRunning = await _vpnService.checkVpnRunning();
    final status = await _vpnService.getVpnStatus();

    // Load saved proxy configuration
    final savedProxy = await _proxyService.loadSavedProxy();

    if (mounted) {
      setState(() {
        _isConnected = isRunning;
        _statusMessage = isRunning ? 'Connected' : status;
        _currentConfig = savedProxy;
      });
    }

    if (isRunning) {
      _startStatusMonitoring();
    } else {
      _bytesSent = 0;
      _bytesReceived = 0;
    }
  }

  void _startStatusMonitoring() {
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(const Duration(seconds: 5), (timer) async {
      if (!_isConnected) {
        timer.cancel();
        return;
      }

      final ip = await _proxyService.getCurrentIP();
      final metrics = await _vpnService.getVpnMetrics();
      if (_currentConfig != null) {
        final latency = await _proxyService.measureLatency(_currentConfig!);
        if (mounted) {
          setState(() {
            _currentIp = ip;
            _latency = latency;
            _bytesSent = metrics['bytesSent'] ?? 0;
            _bytesReceived = metrics['bytesReceived'] ?? 0;
          });
        }
      }
    });
  }

  Future<void> _toggleVpn() async {
    if (_isConnected) {
      final stopped = await _vpnService.stopVpn();
      if (stopped && mounted) {
        _proxyService.clearActiveProxy();
        setState(() {
          _isConnected = false;
          _statusMessage = 'Disconnected';
          _latency = 0;
          _bytesSent = 0;
          _bytesReceived = 0;
        });
        _statusTimer?.cancel();
      }
    } else {
      // Connect
      if (_currentConfig == null) {
        // Force user to set up a proxy config first
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Please configure a GeoNode proxy first')),
        );
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => SettingsScreen()),
        ).then((_) => _initializeServices());
        return;
      }

      setState(() {
        _isConnecting = true;
        _statusMessage = 'Connecting to ${_currentConfig!.country}...';
      });

      final success = await _vpnService.startVpn(
        _currentConfig!.host,
        _currentConfig!.port,
        _currentConfig!.username,
        _currentConfig!.password,
        _currentConfig!.protocol,
        _currentConfig!.allowedApps,
      );

      if (mounted) {
        if (success) {
          _proxyService.setActiveProxy(_currentConfig!);
        }
        setState(() {
          _isConnected = success;
          _isConnecting = false;
          _statusMessage = success ? 'Connected securely' : 'Connection failed';
        });

        if (success) {
          _startStatusMonitoring();
        }
      }
    }
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0E21),
      appBar: AppBar(
        title: const Text(
          'GeoNode VPN',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.settings, color: Colors.blueAccent),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => SettingsScreen()),
              ).then((_) => _initializeServices());
            },
          )
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              flex: 3,
              child: _buildConnectionRing(),
            ),
            Expanded(
              flex: 4,
              child: _buildDashboardInfo(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConnectionRing() {
    Color ringColor = _isConnected
        ? Colors.tealAccent
        : (_isConnecting ? Colors.orangeAccent : Colors.redAccent);

    return Center(
      child: GestureDetector(
        onTap: _isConnecting ? null : _toggleVpn,
        child: AnimatedBuilder(
          animation: _pulseController,
          builder: (context, child) {
            return Container(
              width: 200,
              height: 200,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    ringColor.withOpacity(0.1 +
                        (_isConnected ? _pulseController.value * 0.2 : 0)),
                    Colors.transparent,
                  ],
                  stops: const [0.5, 1.0],
                ),
                boxShadow: _isConnected
                    ? [
                        BoxShadow(
                          color: ringColor
                              .withOpacity(0.5 * _pulseController.value),
                          blurRadius: 30,
                          spreadRadius: 10,
                        )
                      ]
                    : [],
              ),
              child: Container(
                margin: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF1D1E33),
                  border: Border.all(color: ringColor, width: 2),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.5),
                      blurRadius: 15,
                      offset: const Offset(0, 10),
                    )
                  ],
                ),
                child: Center(
                  child: _isConnecting
                      ? LoadingAnimationWidget.inkDrop(
                          color: Colors.orangeAccent,
                          size: 40,
                        )
                      : Icon(
                          Icons.power_settings_new,
                          size: 80,
                          color: ringColor,
                        ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildDashboardInfo() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      decoration: const BoxDecoration(
        color: Color(0xFF1D1E33),
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(40),
          topRight: Radius.circular(40),
        ),
      ),
      child: SingleChildScrollView(
        child: Column(
          children: [
            Text(
              _statusMessage,
              style: TextStyle(
                color: _isConnected ? Colors.tealAccent : Colors.white70,
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 30),
            _buildInfoRow(
              icon: Icons.public,
              title: 'Current IP',
              value: _isConnected ? _currentIp : 'Hidden',
              color: Colors.blueAccent,
            ),
            const SizedBox(height: 20),
            _buildInfoRow(
              icon: Icons.location_on,
              title: 'Location Route',
              value: _currentConfig?.country ?? 'Not Configured',
              color: Colors.purpleAccent,
            ),
            const SizedBox(height: 20),
            _buildInfoRow(
              icon: Icons.speed,
              title: 'Latency',
              value: _isConnected ? '${_latency} ms' : '--',
              color: _latency > 300 ? Colors.redAccent : Colors.tealAccent,
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.black26,
                borderRadius: BorderRadius.circular(15),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.security, color: Colors.green, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _isConnected
                              ? 'Traffic encrypted via GeoNode'
                              : 'Traffic is exposed',
                          style: TextStyle(
                            color: _isConnected ? Colors.white : Colors.white54,
                            fontSize: 14,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  if (_isConnected)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.arrow_upward,
                                  color: Colors.orangeAccent, size: 16),
                              const SizedBox(width: 4),
                              Text(
                                _formatBytes(_bytesSent),
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 14),
                              ),
                            ],
                          ),
                          Row(
                            children: [
                              const Icon(Icons.arrow_downward,
                                  color: Colors.tealAccent, size: 16),
                              const SizedBox(width: 4),
                              Text(
                                _formatBytes(_bytesReceived),
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 14),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            )
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow({
    required IconData icon,
    required String title,
    required String value,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0E21),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: color.withOpacity(0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: 24),
          ),
          const SizedBox(width: 16),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(color: Colors.white54, fontSize: 14),
              ),
              const SizedBox(height: 4),
              Text(
                value,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024)
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}
