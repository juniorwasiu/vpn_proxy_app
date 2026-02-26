import 'dart:io';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import '../models/proxy_config.dart';
import 'security_service.dart';

class ProxyService {
  static final ProxyService _instance = ProxyService._internal();
  factory ProxyService() => _instance;
  ProxyService._internal();

  final Dio _dio = Dio();
  final SecurityService _securityService = SecurityService();

  List<ProxyConfig> _availableProxies = [];
  ProxyConfig? _currentProxy;

  List<ProxyConfig> get availableProxies => _availableProxies;
  ProxyConfig? get currentProxy => _currentProxy;

  // Set active proxy explicitly (e.g., when connecting VPN)
  Future<void> setActiveProxy(ProxyConfig proxy) async {
    _currentProxy = proxy;
    await _configureDioProxy(proxy);
  }

  // Clear active proxy explicitly
  Future<void> clearActiveProxy() async {
    _currentProxy = null;
    await _clearDioProxy();
  }

  // Test proxy connection
  Future<bool> testProxyConnection(ProxyConfig proxy) async {
    try {
      print('Testing proxy connection to ${proxy.host}:${proxy.port}');

      // Test socket connection
      final socket = await Socket.connect(proxy.host, proxy.port,
          timeout: const Duration(seconds: 5));

      // SOCKS5 handshake
      // 0x05 = SOCKS5 version, 0x02 = 2 authentication methods
      socket.add([0x05, 0x02, 0x00, 0x02]);

      final response = await socket.first.timeout(const Duration(seconds: 3));

      if (response[1] == 0x02) {
        // Authentication required (0x02 = username/password)
        final usernameBytes = proxy.username.codeUnits;
        final passwordBytes = proxy.password.codeUnits;

        final authPacket = <int>[
          0x01, // Version
          usernameBytes.length,
          ...usernameBytes,
          passwordBytes.length,
          ...passwordBytes,
        ];

        socket.add(authPacket);

        final authResponse =
            await socket.first.timeout(const Duration(seconds: 3));
        if (authResponse[1] != 0x00) {
          print('Authentication failed');
          socket.destroy();
          return false;
        }
      }

      print('Socket connection successful');

      // Test HTTP request through proxy
      final httpTest = await _testHttpThroughProxy(proxy);

      socket.destroy();
      return httpTest;
    } on SocketException catch (e) {
      print('Socket connection failed: $e');
      return false;
    } catch (e) {
      print('Proxy test failed: $e');
      return false;
    }
  }

  // Test HTTP through proxy
  Future<bool> _testHttpThroughProxy(ProxyConfig proxy) async {
    try {
      final client = HttpClient();
      client.findProxy = (uri) {
        return 'PROXY ${proxy.host}:${proxy.port}';
      };
      client.badCertificateCallback = (cert, host, port) => true;
      client.connectionTimeout = const Duration(seconds: 10);

      final request = await client.getUrl(Uri.parse('http://httpbin.org/ip'));
      request.headers.add('Proxy-Authorization',
          'Basic ${base64Encode(utf8.encode('${proxy.username}:${proxy.password}'))}');

      final response = await request.close();
      final responseBody = await response.transform(utf8.decoder).join();

      client.close();

      // Parse response to verify IP changed
      final data = jsonDecode(responseBody);
      print('Proxy test response: $data');

      return response.statusCode == 200;
    } catch (e) {
      print('HTTP test failed: $e');
      return false;
    }
  }

  // Get current public IP
  Future<String> getCurrentIP() async {
    try {
      if (_currentProxy != null) {
        await _configureDioProxy(_currentProxy!);
      } else {
        await _clearDioProxy();
      }

      final response = await _dio.get(
        'https://api.ipify.org?format=json',
        options: Options(
          responseType: ResponseType.json,
          sendTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      return response.data['ip'] ?? 'Unknown';
    } catch (e) {
      print('Failed to get IP: $e');
      return 'Unknown';
    }
  }

  // Get IP location
  Future<Map<String, dynamic>> getIPLocation(String ip) async {
    try {
      final response = await _dio.get(
        'http://ip-api.com/json/$ip',
        options: Options(
          responseType: ResponseType.json,
          sendTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      return {
        'country': response.data['country'] ?? 'Unknown',
        'city': response.data['city'] ?? 'Unknown',
        'isp': response.data['isp'] ?? 'Unknown',
        'lat': response.data['lat'] ?? 0,
        'lon': response.data['lon'] ?? 0,
      };
    } catch (e) {
      print('Failed to get location: $e');
      return {'country': 'Unknown', 'city': 'Unknown'};
    }
  }

  Future<void> _configureDioProxy(ProxyConfig proxy) async {
    // Check if VPN is running natively to get its local tunneling port
    try {
      if (Platform.isAndroid) {
        const platform = MethodChannel('com.example.vpn_proxy_app/vpn');
        final status = await platform.invokeMethod<Map>('getVpnStatus');

        if (status != null && status['isRunning'] == true) {
          final localPort = status['localPort'];
          if (localPort != null && localPort > 0) {
            print(
                'Routing Dart Dio through local VPN Android Tunnel port $localPort');
            _dio.httpClientAdapter = IOHttpClientAdapter(
              createHttpClient: () {
                final client = HttpClient();
                client.findProxy = (uri) {
                  return 'PROXY 127.0.0.1:$localPort';
                };
                client.badCertificateCallback =
                    (X509Certificate cert, String host, int port) => true;
                return client;
              },
            );
            return;
          }
        }
      }
    } catch (e) {
      print('Failed to check VPN status for Dio Proxy: $e');
    }

    _clearDioProxy();
  }

  Future<void> _clearDioProxy() async {
    _dio.httpClientAdapter = IOHttpClientAdapter();
  }

  // Fetch available proxies from GeoNode API
  Future<List<ProxyConfig>> fetchGeoNodeProxies(String apiKey) async {
    try {
      print('Fetching GeoNode proxies...');

      // Note: Replace with actual GeoNode API endpoint
      final response = await _dio.get(
        'https://api.geonode.com/api/v1/proxies',
        options: Options(
          headers: {
            'Authorization': 'Token $apiKey',
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          sendTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
        ),
      );

      if (response.statusCode == 200) {
        final Map<String, dynamic> responseData = response.data;
        final List<dynamic> data = responseData['results'] ??
            responseData['proxies'] ??
            responseData['data'] ??
            [];

        _availableProxies = data.map((item) {
          // Parse different possible response formats
          final host = item['proxy'] ??
              item['host'] ??
              item['ip'] ??
              item['address'] ??
              '';

          final port = item['port'] is String
              ? int.tryParse(item['port']) ?? 0
              : (item['port'] ?? 0);

          final username =
              item['username'] ?? item['user'] ?? item['auth_user'] ?? '';

          final password =
              item['password'] ?? item['pass'] ?? item['auth_pass'] ?? '';

          final country = item['country'] ??
              item['country_code'] ??
              item['location'] ??
              'Unknown';

          final city = item['city'] ?? 'Unknown';

          return ProxyConfig(
            host: host.toString(),
            port: port,
            username: username.toString(),
            password: password.toString(),
            country: country.toString(),
            city: city.toString(),
            isActive: false,
            latency: 0,
          );
        }).toList();

        print('Fetched ${_availableProxies.length} proxies');
        return _availableProxies;
      }

      print('Failed to fetch proxies: ${response.statusCode}');
      return [];
    } on DioError catch (e) {
      print('DIO Error fetching proxies: ${e.message}');
      if (e.response != null) {
        print('Response data: ${e.response?.data}');
        print('Response headers: ${e.response?.headers}');
      }
      return [];
    } catch (e) {
      print('Failed to fetch proxies: $e');
      return [];
    }
  }

  // Rotate proxy
  Future<bool> rotateProxy() async {
    if (_availableProxies.isEmpty) {
      // Try to load saved proxy
      final saved = await loadSavedProxy();
      if (saved != null) {
        _currentProxy = saved;
        return true;
      }
      Fluttertoast.showToast(msg: 'No proxies available');
      return false;
    }

    // Simple round-robin rotation
    if (_currentProxy == null) {
      _currentProxy = _availableProxies.first;
    } else {
      final currentIndex =
          _availableProxies.indexWhere((p) => p.host == _currentProxy!.host);

      if (currentIndex >= 0) {
        final nextIndex = (currentIndex + 1) % _availableProxies.length;
        _currentProxy = _availableProxies[nextIndex];
      } else {
        _currentProxy = _availableProxies.first;
      }
    }

    // Save current proxy
    await _saveCurrentProxy(_currentProxy!);

    Fluttertoast.showToast(
      msg: 'Rotated to ${_currentProxy!.country} proxy',
      gravity: ToastGravity.BOTTOM,
    );

    return true;
  }

  // Save current proxy
  Future<void> _saveCurrentProxy(ProxyConfig proxy) async {
    await _securityService.storeProxyCredentials(
      proxy.host,
      proxy.port,
      proxy.username,
      proxy.password,
      proxy.country,
      proxy.protocol,
      proxy.allowedApps,
    );
  }

  // Load saved proxy
  Future<ProxyConfig?> loadSavedProxy() async {
    final credentials = await _securityService.getProxyCredentials();

    if (credentials['host']!.isNotEmpty &&
        credentials['port']!.isNotEmpty &&
        credentials['username']!.isNotEmpty) {
      return ProxyConfig(
        host: credentials['host']!,
        port: int.parse(credentials['port']!),
        username: credentials['username']!,
        password: credentials['password']!,
        country: credentials['country'] ?? 'Unknown',
        protocol: credentials['protocol'] ?? 'SOCKS5',
        isActive: false,
        latency: 0,
        allowedApps: credentials['allowedApps'] as List<String>? ?? <String>[],
      );
    }
    return null;
  }

  // Check network connectivity
  Future<bool> hasInternetConnection() async {
    try {
      final connectivityResult = await Connectivity().checkConnectivity();
      if (connectivityResult == ConnectivityResult.none) {
        return false;
      }

      // Additional check by pinging a reliable host
      final result = await Process.run('ping', ['-c', '1', '8.8.8.8']);
      return result.exitCode == 0;
    } catch (e) {
      print('Connectivity check failed: $e');
      return false;
    }
  }

  // Measure proxy latency
  Future<int> measureLatency(ProxyConfig proxy) async {
    try {
      final stopwatch = Stopwatch()..start();

      final socket = await Socket.connect(proxy.host, proxy.port,
          timeout: const Duration(seconds: 3));

      stopwatch.stop();
      socket.destroy();

      return stopwatch.elapsedMilliseconds;
    } catch (e) {
      print('Latency measurement failed: $e');
      return -1; // Connection failed
    }
  }

  // Get fastest proxy
  Future<ProxyConfig?> getFastestProxy(List<ProxyConfig> proxies) async {
    if (proxies.isEmpty) return null;

    Map<ProxyConfig, int> latencies = {};

    for (var proxy in proxies) {
      final latency = await measureLatency(proxy);
      if (latency > 0) {
        latencies[proxy] = latency;
      }
    }

    if (latencies.isEmpty) return null;

    return latencies.entries.reduce((a, b) => a.value < b.value ? a : b).key;
  }

  // Filter proxies by country
  List<ProxyConfig> getProxiesByCountry(String country) {
    return _availableProxies
        .where((p) => p.country.toLowerCase() == country.toLowerCase())
        .toList();
  }

  // Validate proxy format
  bool isValidProxy(String host, int port) {
    // Validate host
    final hostRegex = RegExp(
        r'^(([a-zA-Z0-9]|[a-zA-Z0-9][a-zA-Z0-9\-]*[a-zA-Z0-9])\.)*([A-Za-z0-9]|[A-Za-z0-9][A-Za-z0-9\-]*[A-Za-z0-9])$');

    final ipRegex = RegExp(
        r'^(?:(?:25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(?:25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)$');

    if (!hostRegex.hasMatch(host) && !ipRegex.hasMatch(host)) {
      return false;
    }

    // Validate port
    if (port < 1 || port > 65535) {
      return false;
    }

    return true;
  }

  // Clear proxy data
  Future<void> clearProxyData() async {
    _currentProxy = null;
    _availableProxies.clear();
    await _securityService.clearAllData();
    Fluttertoast.showToast(msg: 'Proxy data cleared');
  }

  // Monitor connection quality
  Stream<Map<String, dynamic>> monitorConnectionQuality() async* {
    while (_currentProxy != null) {
      await Future.delayed(const Duration(seconds: 5));

      final latency = await measureLatency(_currentProxy!);
      final currentIP = await getCurrentIP();

      yield {
        'latency': latency,
        'ip': currentIP,
        'proxy': _currentProxy!.host,
        'country': _currentProxy!.country,
        'timestamp': DateTime.now().toIso8601String(),
      };
    }
  }

  // Auto-rotate on connection drop
  Future<void> enableAutoRotate() async {
    monitorConnectionQuality().listen((quality) {
      if (quality['latency'] == -1 || quality['latency'] > 2000) {
        // Connection dropped or too slow
        print('Connection quality poor, rotating proxy...');
        rotateProxy();
      }
    });
  }

  // Get proxy statistics
  Map<String, dynamic> getProxyStats() {
    int workingProxies = _availableProxies.where((p) => p.isActive).length;

    return {
      'totalProxies': _availableProxies.length,
      'workingProxies': workingProxies,
      'activeProxy': _currentProxy?.host ?? 'None',
      'activeCountry': _currentProxy?.country ?? 'Unknown',
      'activeLatency': _currentProxy?.latency ?? 0,
      'lastRotation': DateTime.now().toIso8601String(),
    };
  }

  // Export proxy configuration
  String exportProxyConfig() {
    if (_currentProxy == null) return '';

    final config = {
      'host': _currentProxy!.host,
      'port': _currentProxy!.port,
      'username': _currentProxy!.username,
      'password': _currentProxy!.password,
      'country': _currentProxy!.country,
      'protocol': 'SOCKS5',
      'timestamp': DateTime.now().toIso8601String(),
    };

    return base64Encode(utf8.encode(jsonEncode(config)));
  }

  // Import proxy configuration
  ProxyConfig? importProxyConfig(String encoded) {
    try {
      final decoded = utf8.decode(base64Decode(encoded));
      final config = jsonDecode(decoded);

      return ProxyConfig(
        host: config['host'],
        port: config['port'],
        username: config['username'],
        password: config['password'],
        country: config['country'] ?? 'Unknown',
        isActive: false,
        latency: 0,
      );
    } catch (e) {
      print('Failed to import config: $e');
      return null;
    }
  }

  // Check proxy anonymity level
  Future<String> checkAnonymityLevel(ProxyConfig proxy) async {
    try {
      final client = HttpClient();
      client.findProxy = (uri) {
        return 'PROXY ${proxy.host}:${proxy.port}';
      };
      client.badCertificateCallback = (cert, host, port) => true;

      // Check for proxy headers
      final request =
          await client.getUrl(Uri.parse('http://httpbin.org/headers'));
      request.headers.add('Proxy-Authorization',
          'Basic ${base64Encode(utf8.encode('${proxy.username}:${proxy.password}'))}');

      final response = await request.close();
      final responseBody = await response.transform(utf8.decoder).join();

      client.close();

      final Map<String, dynamic> data = jsonDecode(responseBody);
      final headers = data['headers'] ?? {};

      print('Proxy headers: $headers');

      // Check for proxy disclosure
      if (headers.containsKey('X-Forwarded-For') ||
          headers.containsKey('Via') ||
          headers.containsKey('X-Proxy-Id') ||
          headers.containsKey('Forwarded')) {
        return 'Transparent';
      } else if (headers.containsKey('X-Real-IP') ||
          headers.containsKey('X-Original-IP')) {
        return 'Anonymous';
      } else {
        return 'Elite';
      }
    } catch (e) {
      print('Anonymity check failed: $e');
      return 'Unknown';
    }
  }

  // Batch test multiple proxies
  Future<List<ProxyConfig>> batchTestProxies(List<ProxyConfig> proxies) async {
    List<ProxyConfig> workingProxies = [];

    for (var proxy in proxies) {
      print('Testing proxy: ${proxy.host}:${proxy.port}');
      final isWorking = await testProxyConnection(proxy);

      if (isWorking) {
        final latency = await measureLatency(proxy);
        final anonymity = await checkAnonymityLevel(proxy);

        proxy.isActive = true;
        proxy.latency = latency;
        proxy.anonymityLevel = anonymity;

        workingProxies.add(proxy);
        print('Proxy working - Latency: ${latency}ms, Anonymity: $anonymity');
      }

      // Small delay between tests
      await Future.delayed(const Duration(milliseconds: 500));
    }

    // Sort by latency
    workingProxies.sort((a, b) => a.latency.compareTo(b.latency));

    return workingProxies;
  }

  // Schedule proxy rotation
  void scheduleRotation(Duration interval) {
    Future.doWhile(() async {
      await Future.delayed(interval);
      await rotateProxy();
      return true;
    });
  }

  // Get proxy health status
  Future<Map<String, dynamic>> getProxyHealth(ProxyConfig proxy) async {
    final latency = await measureLatency(proxy);
    final anonymityLevel = await checkAnonymityLevel(proxy);
    final isWorking = await testProxyConnection(proxy);
    final location = await getIPLocation(proxy.host);

    return {
      'isWorking': isWorking,
      'latency': latency,
      'anonymityLevel': anonymityLevel,
      'country': location['country'],
      'city': location['city'],
      'isp': location['isp'],
      'lastChecked': DateTime.now().toIso8601String(),
    };
  }

  // Discover proxies automatically (proxy lists)
  Future<List<ProxyConfig>> discoverProxies() async {
    List<ProxyConfig> discovered = [];

    // List of free proxy sources (for discovery only)
    final sources = [
      'https://api.proxyscrape.com/v2/?request=displayproxies&protocol=http&timeout=10000&country=all&ssl=all&anonymity=all',
      'https://raw.githubusercontent.com/TheSpeedX/PROXY-List/master/http.txt',
      'https://raw.githubusercontent.com/ShiftyTR/Proxy-List/master/http.txt',
    ];

    for (var source in sources) {
      try {
        print('Discovering proxies from: $source');
        final response = await _dio.get(
          source,
          options: Options(
            sendTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 10),
          ),
        );

        if (response.statusCode == 200) {
          final lines = response.data.toString().split('\n');

          for (var line in lines) {
            if (line.contains(':')) {
              final parts = line.trim().split(':');
              if (parts.length >= 2) {
                final host = parts[0];
                final port = int.tryParse(parts[1]) ?? 0;

                if (isValidProxy(host, port)) {
                  discovered.add(ProxyConfig(
                    host: host,
                    port: port,
                    username: '',
                    password: '',
                    country: 'Unknown',
                    isActive: false,
                    latency: 0,
                  ));
                }
              }
            }
          }
        }
      } catch (e) {
        print('Failed to discover from $source: $e');
      }
    }

    // Remove duplicates
    discovered = discovered.toSet().toList();
    print('Discovered ${discovered.length} proxies');

    return discovered;
  }

  // Verify and clean proxy list
  Future<List<ProxyConfig>> verifyProxyList(List<ProxyConfig> proxies) async {
    List<ProxyConfig> verified = [];

    for (var proxy in proxies) {
      try {
        final socket = await Socket.connect(proxy.host, proxy.port,
            timeout: const Duration(seconds: 3));
        socket.destroy();

        proxy.isActive = true;
        proxy.latency = await measureLatency(proxy);
        verified.add(proxy);
      } catch (e) {
        // Proxy is dead, skip
        print('Proxy ${proxy.host}:${proxy.port} is dead');
      }
    }

    return verified;
  }

  // Get proxy by country
  Future<ProxyConfig?> getProxyByCountry(String country) async {
    // First check available proxies
    final countryProxies = getProxiesByCountry(country);

    if (countryProxies.isNotEmpty) {
      return await getFastestProxy(countryProxies);
    }

    // If no proxy found, try to discover new ones
    final discovered = await discoverProxies();
    final verified = await verifyProxyList(discovered);

    final newCountryProxies = verified
        .where((p) => p.country.toLowerCase() == country.toLowerCase())
        .toList();

    if (newCountryProxies.isNotEmpty) {
      _availableProxies.addAll(newCountryProxies);
      return await getFastestProxy(newCountryProxies);
    }

    return null;
  }
}
