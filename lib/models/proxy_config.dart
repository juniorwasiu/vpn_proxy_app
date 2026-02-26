class ProxyConfig {
  final String host;
  final int port;
  final String username;
  final String password;
  final String country;
  final String city;
  bool isActive;
  int latency;
  final String protocol;
  String anonymityLevel;
  List<String> allowedApps;

  ProxyConfig({
    required this.host,
    required this.port,
    required this.username,
    required this.password,
    required this.country,
    this.city = 'Unknown',
    this.isActive = false,
    this.latency = 0,
    this.protocol = 'SOCKS5',
    this.anonymityLevel = 'Unknown',
    this.allowedApps = const [],
  });

  Map<String, dynamic> toJson() => {
        'host': host,
        'port': port,
        'username': username,
        'password': password,
        'country': country,
        'city': city,
        'isActive': isActive,
        'latency': latency,
        'protocol': protocol,
        'anonymityLevel': anonymityLevel,
        'allowedApps': allowedApps,
      };

  factory ProxyConfig.fromJson(Map<String, dynamic> json) => ProxyConfig(
        host: json['host'],
        port: json['port'],
        username: json['username'],
        password: json['password'],
        country: json['country'],
        city: json['city'] ?? 'Unknown',
        isActive: json['isActive'] ?? false,
        latency: json['latency'] ?? 0,
        protocol: json['protocol'] ?? 'SOCKS5',
        anonymityLevel: json['anonymityLevel'] ?? 'Unknown',
        allowedApps: List<String>.from(json['allowedApps'] ?? []),
      );

  @override
  String toString() {
    return 'ProxyConfig(host: $host, port: $port, country: $country, latency: $latency ms)';
  }
}
