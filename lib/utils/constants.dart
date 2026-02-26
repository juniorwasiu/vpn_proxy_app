class SecurityConstants {
  static const String ENCRYPTION_KEY = 'your-32-character-secret-key-here';
  static const int SESSION_TIMEOUT = 300; // 5 minutes
  static const int MAX_RETRY_ATTEMPTS = 3;
  static const bool ENFORCE_KILL_SWITCH = true;
  static const List<String> BLOCKED_IPS = [
    '10.0.0.0/8',
    '172.16.0.0/12',
    '192.168.0.0/16',
  ];
}
