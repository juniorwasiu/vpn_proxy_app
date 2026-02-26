import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'dart:io';

class SecurityService {
  static final SecurityService _instance = SecurityService._internal();
  factory SecurityService() => _instance;

  // Secure storage for credentials
  final _secureStorage = const FlutterSecureStorage(
    aOptions: AndroidOptions(
      encryptedSharedPreferences: true,
    ),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock,
    ),
  );

  // Local authentication
  final LocalAuthentication _localAuth = LocalAuthentication();

  // Encryption keys - In production, these should be generated per device
  late final encrypt.Key _encryptionKey;
  late final encrypt.IV _iv;

  // Session management
  String? _currentSessionId;
  DateTime? _sessionStartTime;
  static const Duration _sessionTimeout = Duration(minutes: 30);

  // Constructor
  SecurityService._internal() {
    // Initialize encryption
    _initializeEncryption();
  }

  // Initialize encryption with device-specific key
  void _initializeEncryption() {
    // In production, derive this from device ID or user password
    // Never hardcode keys in production!
    final keyString = 'my-32-character-ultra-secure-key'; // exactly 32 chars
    _encryptionKey = encrypt.Key.fromUtf8(keyString);
    _iv = encrypt.IV.fromLength(16);
  }

  // Generate device-specific encryption key
  Future<String> _generateDeviceKey() async {
    try {
      final deviceInfo = DeviceInfoPlugin();
      String deviceId = '';

      if (Platform.isAndroid) {
        final androidInfo = await deviceInfo.androidInfo;
        deviceId = androidInfo.id ??
            androidInfo.serialNumber ??
            androidInfo.fingerprint ??
            'android_default';
      } else if (Platform.isIOS) {
        final iosInfo = await deviceInfo.iosInfo;
        deviceId = iosInfo.identifierForVendor ?? iosInfo.name ?? 'ios_default';
      }

      // Hash the device ID to create a key
      final bytes = utf8.encode(deviceId);
      final digest = sha256.convert(bytes);
      return digest.toString().substring(0, 32);
    } catch (e) {
      print('Failed to generate device key: $e');
      return 'default_key_32_chars_123456789012';
    }
  }

  // Encrypt sensitive data with AES-256
  String encryptData(String plainText) {
    if (plainText.isEmpty) return '';
    try {
      final encrypter = encrypt.Encrypter(encrypt.AES(_encryptionKey));
      final encrypted = encrypter.encrypt(plainText, iv: _iv);
      return encrypted.base64;
    } catch (e) {
      print('Encryption failed: $e');
      return '';
    }
  }

  // Decrypt sensitive data
  String decryptData(String encryptedText) {
    if (encryptedText.isEmpty) return '';
    try {
      final encrypter = encrypt.Encrypter(encrypt.AES(_encryptionKey));
      final decrypted = encrypter.decrypt64(encryptedText, iv: _iv);
      return decrypted;
    } catch (e) {
      print('Decryption failed: $e');
      return '';
    }
  }

  // Store proxy credentials securely
  Future<void> storeProxyCredentials(
    String host,
    int port,
    String username,
    String password,
    String country,
    String protocol,
    List<String> allowedApps,
  ) async {
    try {
      final encryptedHost = encryptData(host);
      final encryptedPort = encryptData(port.toString());
      final encryptedUsername = encryptData(username);
      final encryptedPassword = encryptData(password);
      final encryptedCountry = encryptData(country);
      final encryptedProtocol = encryptData(protocol);
      final encryptedAllowedApps = encryptData(jsonEncode(allowedApps));

      await _secureStorage.write(key: 'proxy_host', value: encryptedHost);
      await _secureStorage.write(key: 'proxy_port', value: encryptedPort);
      await _secureStorage.write(
          key: 'proxy_username', value: encryptedUsername);
      await _secureStorage.write(
          key: 'proxy_password', value: encryptedPassword);
      await _secureStorage.write(key: 'proxy_country', value: encryptedCountry);
      await _secureStorage.write(
          key: 'proxy_protocol', value: encryptedProtocol);
      await _secureStorage.write(
          key: 'proxy_allowed_apps', value: encryptedAllowedApps);
      await _secureStorage.write(
          key: 'last_updated', value: DateTime.now().toIso8601String());

      print('Proxy credentials stored securely');
    } catch (e) {
      print('Failed to store credentials: $e');
    }
  }

  // Retrieve proxy credentials
  Future<Map<String, dynamic>> getProxyCredentials() async {
    try {
      final encryptedHost = await _secureStorage.read(key: 'proxy_host');
      final encryptedPort = await _secureStorage.read(key: 'proxy_port');
      final encryptedUsername =
          await _secureStorage.read(key: 'proxy_username');
      final encryptedPassword =
          await _secureStorage.read(key: 'proxy_password');
      final encryptedCountry = await _secureStorage.read(key: 'proxy_country');
      final encryptedProtocol =
          await _secureStorage.read(key: 'proxy_protocol');
      final encryptedAllowedApps =
          await _secureStorage.read(key: 'proxy_allowed_apps');

      return {
        'host': encryptedHost != null ? decryptData(encryptedHost) : '',
        'port': encryptedPort != null ? decryptData(encryptedPort) : '',
        'username':
            encryptedUsername != null ? decryptData(encryptedUsername) : '',
        'password':
            encryptedPassword != null ? decryptData(encryptedPassword) : '',
        'country': encryptedCountry != null
            ? decryptData(encryptedCountry)
            : 'Unknown',
        'protocol': encryptedProtocol != null
            ? decryptData(encryptedProtocol)
            : 'SOCKS5',
        'allowedApps': encryptedAllowedApps != null
            ? List<String>.from(jsonDecode(decryptData(encryptedAllowedApps)))
            : <String>[],
      };
    } catch (e) {
      print('Failed to retrieve credentials: $e');
      return {
        'host': '',
        'port': '',
        'username': '',
        'password': '',
        'country': 'Unknown',
        'protocol': 'SOCKS5',
        'allowedApps': <String>[],
      };
    }
  }

  // Clear all stored data
  Future<void> clearAllData() async {
    try {
      await _secureStorage.deleteAll();
      _currentSessionId = null;
      _sessionStartTime = null;
      print('All secure data cleared');
    } catch (e) {
      print('Failed to clear data: $e');
    }
  }

  // Generate secure random string for session
  String generateSessionId() {
    final random = Random.secure();
    final values = List<int>.generate(32, (i) => random.nextInt(256));
    return base64Url.encode(values);
  }

  // Start a new secure session
  Future<String> startSession() async {
    _currentSessionId = generateSessionId();
    _sessionStartTime = DateTime.now();

    // Store session ID securely
    await _secureStorage.write(key: 'session_id', value: _currentSessionId);
    await _secureStorage.write(
        key: 'session_start', value: _sessionStartTime!.toIso8601String());

    return _currentSessionId!;
  }

  // Validate current session
  Future<bool> validateSession() async {
    if (_currentSessionId == null || _sessionStartTime == null) {
      return false;
    }

    // Check session timeout
    final now = DateTime.now();
    if (now.difference(_sessionStartTime!) > _sessionTimeout) {
      await endSession();
      return false;
    }

    // Verify stored session matches
    final storedSession = await _secureStorage.read(key: 'session_id');
    return storedSession == _currentSessionId;
  }

  // End current session
  Future<void> endSession() async {
    _currentSessionId = null;
    _sessionStartTime = null;
    await _secureStorage.delete(key: 'session_id');
    await _secureStorage.delete(key: 'session_start');
  }

  // Hash data for integrity verification
  String hashData(String data) {
    final bytes = utf8.encode(data);
    final digest = sha256.convert(bytes);
    return digest.toString();
  }

  // Verify data integrity with hash
  bool verifyHash(String data, String hash) {
    final computedHash = hashData(data);
    return computedHash == hash;
  }

  // Create HMAC for message authentication
  String createHMAC(String message, String key) {
    final keyBytes = utf8.encode(key);
    final messageBytes = utf8.encode(message);
    final hmac = Hmac(sha256, keyBytes);
    final digest = hmac.convert(messageBytes);
    return digest.toString();
  }

  // Verify HMAC
  bool verifyHMAC(String message, String key, String hmac) {
    final computedHMAC = createHMAC(message, key);
    return computedHMAC == hmac;
  }

  // Biometric authentication
  Future<bool> authenticateWithBiometrics() async {
    try {
      // Check if biometrics are available
      final isAvailable = await _localAuth.canCheckBiometrics;
      if (!isAvailable) {
        print('Biometrics not available');
        return false;
      }

      // Get available biometrics
      final List<BiometricType> availableBiometrics =
          await _localAuth.getAvailableBiometrics();

      if (availableBiometrics.isEmpty) {
        print('No biometrics enrolled');
        return false;
      }

      // Authenticate
      final isAuthenticated = await _localAuth.authenticate(
        localizedReason: 'Authenticate to access VPN settings',
        options: const AuthenticationOptions(
          stickyAuth: true,
          biometricOnly: true,
        ),
      );

      return isAuthenticated;
    } catch (e) {
      print('Biometric authentication failed: $e');
      return false;
    }
  }

  // Check if biometrics are available
  Future<bool> isBiometricsAvailable() async {
    try {
      final isAvailable = await _localAuth.canCheckBiometrics;
      if (!isAvailable) return false;

      final availableBiometrics = await _localAuth.getAvailableBiometrics();
      return availableBiometrics.isNotEmpty;
    } catch (e) {
      return false;
    }
  }

  // Get device ID (anonymized)
  Future<String> getDeviceId() async {
    try {
      final deviceInfo = DeviceInfoPlugin();

      if (Platform.isAndroid) {
        final androidInfo = await deviceInfo.androidInfo;
        final deviceData =
            '${androidInfo.id}${androidInfo.board}${androidInfo.brand}';
        return sha256.convert(utf8.encode(deviceData)).toString();
      } else if (Platform.isIOS) {
        final iosInfo = await deviceInfo.iosInfo;
        final deviceData =
            '${iosInfo.identifierForVendor}${iosInfo.name}${iosInfo.model}';
        return sha256.convert(utf8.encode(deviceData)).toString();
      }

      return 'unknown_device';
    } catch (e) {
      print('Failed to get device ID: $e');
      return 'unknown_device';
    }
  }

  // Secure key derivation (PBKDF2-like)
  String deriveKey(String password, String salt, {int iterations = 10000}) {
    List<int> key = utf8.encode(password);
    final List<int> saltBytes = utf8.encode(salt);

    for (int i = 0; i < iterations; i++) {
      key = sha256.convert([...key, ...saltBytes]).bytes;
    }

    return base64.encode(key);
  }

  // Generate secure random password
  String generateSecurePassword({int length = 16}) {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!@#\$%^&*()_+';
    final random = Random.secure();

    return List.generate(length, (index) => chars[random.nextInt(chars.length)])
        .join();
  }

  // Encrypt file data
  Future<Uint8List> encryptFile(Uint8List fileData) async {
    try {
      final encrypter = encrypt.Encrypter(encrypt.AES(_encryptionKey));
      final encrypted = encrypter.encryptBytes(fileData, iv: _iv);
      return Uint8List.fromList(encrypted.bytes);
    } catch (e) {
      print('File encryption failed: $e');
      return Uint8List.fromList(fileData);
    }
  }

  // Decrypt file data
  Future<Uint8List> decryptFile(Uint8List encryptedData) async {
    try {
      final encrypter = encrypt.Encrypter(encrypt.AES(_encryptionKey));
      final encrypted =
          encrypt.Encrypted.fromBase64(base64.encode(encryptedData));
      final decrypted = encrypter.decryptBytes(encrypted, iv: _iv);
      return Uint8List.fromList(decrypted);
    } catch (e) {
      print('File decryption failed: $e');
      return Uint8List.fromList(encryptedData);
    }
  }

  // Secure memory wiping (for sensitive data)
  void secureWipe(List<int> data) {
    for (int i = 0; i < data.length; i++) {
      data[i] = 0;
    }
  }

  // Certificate pinning validation
  bool validateCertificate(String certificateHash, String expectedHash) {
    return certificateHash == expectedHash;
  }

  // Rate limiting check
  final Map<String, List<DateTime>> _requestTimestamps = {};

  bool checkRateLimit(String action,
      {int maxRequests = 10,
      Duration timeWindow = const Duration(minutes: 1)}) {
    final now = DateTime.now();

    if (!_requestTimestamps.containsKey(action)) {
      _requestTimestamps[action] = [now];
      return true;
    }

    // Remove old timestamps
    _requestTimestamps[action] = _requestTimestamps[action]!
        .where((timestamp) => now.difference(timestamp) < timeWindow)
        .toList();

    // Check if under limit
    if (_requestTimestamps[action]!.length < maxRequests) {
      _requestTimestamps[action]!.add(now);
      return true;
    }

    return false;
  }

  // JWT token handling
  String createJWT(String payload, String secret) {
    final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}'));
    final encodedPayload = base64Url.encode(utf8.encode(payload));
    final signature = createHMAC('$header.$encodedPayload', secret);

    return '$header.$encodedPayload.$signature';
  }

  bool verifyJWT(String token, String secret) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return false;

      final header = parts[0];
      final payload = parts[1];
      final signature = parts[2];

      final expectedSignature = createHMAC('$header.$payload', secret);
      return signature == expectedSignature;
    } catch (e) {
      return false;
    }
  }

  // Security event logging
  final List<Map<String, dynamic>> _securityEvents = [];

  void logSecurityEvent(String event, {Map<String, dynamic>? details}) {
    final logEntry = {
      'timestamp': DateTime.now().toIso8601String(),
      'event': event,
      'details': details ?? {},
      'session_id': _currentSessionId,
    };

    _securityEvents.add(logEntry);

    // Keep only last 100 events
    if (_securityEvents.length > 100) {
      _securityEvents.removeAt(0);
    }

    print('Security event: $event');
  }

  // Get security logs
  List<Map<String, dynamic>> getSecurityLogs() {
    return List.from(_securityEvents);
  }

  // Check for rooted/jailbroken device
  Future<bool> isDeviceSecure() async {
    try {
      final deviceInfo = DeviceInfoPlugin();

      if (Platform.isAndroid) {
        final androidInfo = await deviceInfo.androidInfo;

        // Check for root
        final isRooted = androidInfo.isPhysicalDevice == false ||
            androidInfo.fingerprint?.contains('test') == true ||
            androidInfo.tags?.contains('test-keys') == true;

        return !isRooted;
      } else if (Platform.isIOS) {
        final iosInfo = await deviceInfo.iosInfo;

        // Simple jailbreak detection
        final isJailbroken = iosInfo.isPhysicalDevice == false ||
            iosInfo.model?.contains('Simulator') == true;

        return !isJailbroken;
      }

      return true;
    } catch (e) {
      print('Device security check failed: $e');
      return false;
    }
  }

  // Two-factor authentication code generation
  String generateTOTP(String secret, {int timeStep = 30}) {
    final time =
        (DateTime.now().millisecondsSinceEpoch / 1000 / timeStep).floor();
    final timeBytes = Uint8List(8);

    for (int i = 0; i < 8; i++) {
      timeBytes[7 - i] = (time >> (i * 8)) & 0xFF;
    }

    final hmac = Hmac(sha1, utf8.encode(secret));
    final hash = hmac.convert(timeBytes).bytes;

    final offset = hash[hash.length - 1] & 0xF;
    final code = ((hash[offset] & 0x7F) << 24) |
        ((hash[offset + 1] & 0xFF) << 16) |
        ((hash[offset + 2] & 0xFF) << 8) |
        (hash[offset + 3] & 0xFF);

    return (code % 1000000).toString().padLeft(6, '0');
  }

  // Encrypt with password
  String encryptWithPassword(String data, String password) {
    try {
      final key = encrypt.Key.fromUtf8(password.padRight(32).substring(0, 32));
      final iv = encrypt.IV.fromSecureRandom(16);
      final encrypter = encrypt.Encrypter(encrypt.AES(key));

      final encrypted = encrypter.encrypt(data, iv: iv);
      return '${iv.base64}:${encrypted.base64}';
    } catch (e) {
      print('Password encryption failed: $e');
      return '';
    }
  }

  // Decrypt with password
  String decryptWithPassword(String encryptedData, String password) {
    try {
      final parts = encryptedData.split(':');
      if (parts.length != 2) return '';

      final iv = encrypt.IV.fromBase64(parts[0]);
      final encrypted = encrypt.Encrypted.fromBase64(parts[1]);
      final key = encrypt.Key.fromUtf8(password.padRight(32).substring(0, 32));
      final encrypter = encrypt.Encrypter(encrypt.AES(key));

      return encrypter.decrypt(encrypted, iv: iv);
    } catch (e) {
      print('Password decryption failed: $e');
      return '';
    }
  }

  // Memory protection - clear sensitive strings
  void clearString(StringBuffer buffer) {
    for (int i = 0; i < buffer.length; i++) {
      buffer.write(' ');
    }
    buffer.clear();
  }

  // Export encrypted backup
  Future<Map<String, String>> exportEncryptedBackup(String password) async {
    try {
      // Get all stored data
      final allData = await _secureStorage.readAll();

      // Convert to JSON
      final jsonData = jsonEncode(allData);

      // Encrypt with password
      final encrypted = encryptWithPassword(jsonData, password);

      return {
        'data': encrypted,
        'timestamp': DateTime.now().toIso8601String(),
        'version': '1.0',
      };
    } catch (e) {
      print('Backup export failed: $e');
      return {};
    }
  }

  // Import encrypted backup
  Future<bool> importEncryptedBackup(
      String encryptedData, String password) async {
    try {
      // Decrypt data
      final decrypted = decryptWithPassword(encryptedData, password);
      if (decrypted.isEmpty) return false;

      // Parse JSON
      final Map<String, dynamic> data = jsonDecode(decrypted);

      // Clear existing data
      await clearAllData();

      // Restore data
      for (var entry in data.entries) {
        await _secureStorage.write(
            key: entry.key, value: entry.value.toString());
      }

      return true;
    } catch (e) {
      print('Backup import failed: $e');
      return false;
    }
  }
}
