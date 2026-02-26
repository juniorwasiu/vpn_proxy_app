import 'package:flutter/material.dart';
import '../services/security_service.dart';
import '../services/vpn_service.dart';

class SettingsScreen extends StatefulWidget {
  @override
  _SettingsScreenState createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _securityService = SecurityService();
  final _vpnService = VpnService();

  final _hostController = TextEditingController();
  final _portController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _countryController = TextEditingController();
  final _allowedAppsController = TextEditingController();
  final _quickImportController = TextEditingController();

  bool _obscurePassword = true;
  bool _isLoadingApps = false;
  bool _isSaving = false;
  bool _isLoadingConfig = true;

  String _protocolValue = 'SOCKS5';

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  Future<void> _loadConfig() async {
    final config = await _securityService.getProxyCredentials();
    if (!mounted) return;
    setState(() {
      _hostController.text = config['host']!;
      _portController.text = config['port']!;
      _usernameController.text = config['username']!;
      _passwordController.text = config['password']!;
      _countryController.text = config['country']!;
      _protocolValue = config['protocol'] ?? 'SOCKS5';
      
      final allowedAppsList = config['allowedApps'] as List<String>?;
      if (allowedAppsList != null && allowedAppsList.isNotEmpty) {
        _allowedAppsController.text = allowedAppsList.join(', ');
      } else {
        _allowedAppsController.text = '';
      }
      _isLoadingConfig = false;
    });
  }

  Future<void> _saveConfig() async {
    if (_formKey.currentState!.validate()) {
      setState(() {
        _isSaving = true;
      });

      final allowedAppsStr = _allowedAppsController.text.trim();
      final allowedAppsList = allowedAppsStr.isEmpty
          ? <String>[]
          : allowedAppsStr.split(',').map((e) => e.trim()).toList();

      await _securityService.storeProxyCredentials(
        _hostController.text,
        int.parse(_portController.text),
        _usernameController.text,
        _passwordController.text,
        _countryController.text,
        _protocolValue,
        allowedAppsList,
      );

      if (!mounted) return;
      setState(() {
        _isSaving = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Configuration saved securely')),
      );

      Navigator.pop(context);
    }
  }

  void _showAppSelector() async {
    setState(() {
      _isLoadingApps = true;
    });

    final apps = await _vpnService.getInstalledApps();
    
    if (!mounted) return;
    
    setState(() {
      _isLoadingApps = false;
    });

    if (apps.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No apps found')),
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1D1E33),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: const BoxDecoration(
                    border: Border(
                        bottom: BorderSide(color: Colors.white24, width: 1)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Select Target Apps',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white54),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Text(
                    'Tap an app to add its package name',
                    style: TextStyle(color: Colors.blueAccent, fontSize: 12),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: apps.length,
                    itemBuilder: (context, index) {
                      final app = apps[index];
                      return ListTile(
                        leading: const Icon(Icons.android, color: Colors.green),
                        title: Text(
                          app['name'] ?? 'Unknown',
                          style: const TextStyle(
                              color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          app['package'] ?? '',
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 12),
                        ),
                        onTap: () {
                          final currentText = _allowedAppsController.text;
                          final newPackage = app['package']!;
                          
                          if (currentText.isEmpty) {
                            _allowedAppsController.text = newPackage;
                          } else if (!currentText.contains(newPackage)) {
                            _allowedAppsController.text =
                                '$currentText, $newPackage';
                          }
                          
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Added ${app['name']}'),
                              duration: const Duration(seconds: 1),
                              backgroundColor: Colors.green,
                            )
                          );

                          // Auto-close modal after selection
                          Navigator.pop(context);
                        },
                      );
                    },
                  ),
                ),
              ],
            );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Color(0xFF0A0E21),
      appBar: AppBar(
        title: Text(
          'Proxy Settings',
          style: TextStyle(color: Colors.white),
        ),
        backgroundColor: Color(0xFF1D1E33),
        elevation: 0,
      ),
      body: _isLoadingConfig
          ? const Center(
              child: CircularProgressIndicator(color: Colors.blueAccent),
            )
          : SingleChildScrollView(
              padding: EdgeInsets.all(20),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Instructions
              Container(
                padding: EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: Color(0xFF1D1E33),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'GeoNode Proxy Configuration',
                      style: TextStyle(
                        color: Colors.blue,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'Enter your GeoNode residential proxy details below. '
                      'All data is encrypted locally on your device.',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
              ),

              SizedBox(height: 20),

              // Quick Import
              TextFormField(
                controller: _quickImportController,
                style: TextStyle(color: Colors.white),
                decoration: _buildInputDecoration(
                  'Quick Import',
                  Icons.flash_on,
                  'Paste host:port:username:password',
                ),
                onChanged: (value) {
                  final parts = value.split(':');
                  if (parts.length >= 4) {
                    setState(() {
                      _hostController.text = parts[0].trim();
                      _portController.text = parts[1].trim();
                      _usernameController.text = parts[2].trim();
                      _passwordController.text = parts[3].trim();
                      _quickImportController.clear();
                    });
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content:
                              Text('Proxy details extracted successfully!')),
                    );
                  }
                },
              ),

              SizedBox(height: 20),

              Row(
                children: [
                  Expanded(child: Divider(color: Colors.white24)),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10),
                    child: Text('OR MANUAL ENTRY',
                        style: TextStyle(color: Colors.white54, fontSize: 12)),
                  ),
                  Expanded(child: Divider(color: Colors.white24)),
                ],
              ),

              SizedBox(height: 20),

              // Protocol Selection
              DropdownButtonFormField<String>(
                value: _protocolValue,
                dropdownColor: const Color(0xFF1D1E33),
                style: const TextStyle(color: Colors.white),
                decoration: _buildInputDecoration(
                  'Proxy Protocol',
                  Icons.vpn_key,
                  'HTTP or SOCKS5',
                ),
                items: ['HTTP', 'SOCKS5'].map((String value) {
                  return DropdownMenuItem<String>(
                    value: value,
                    child: Text(value),
                  );
                }).toList(),
                onChanged: (newValue) {
                  setState(() {
                    _protocolValue = newValue!;
                  });
                },
              ),

              SizedBox(height: 15),

              // Proxy Host
              TextFormField(
                controller: _hostController,
                style: TextStyle(color: Colors.white),
                decoration: _buildInputDecoration(
                  'Proxy Host',
                  Icons.dns,
                  'e.g., proxy.geonode.com',
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Please enter proxy host';
                  }
                  return null;
                },
              ),

              SizedBox(height: 15),

              // Proxy Port
              TextFormField(
                controller: _portController,
                style: TextStyle(color: Colors.white),
                keyboardType: TextInputType.number,
                decoration: _buildInputDecoration(
                  'Proxy Port',
                  Icons.numbers,
                  'e.g., 1080',
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Please enter proxy port';
                  }
                  if (int.tryParse(value) == null) {
                    return 'Please enter a valid number';
                  }
                  return null;
                },
              ),

              SizedBox(height: 15),

              // Username
              TextFormField(
                controller: _usernameController,
                style: TextStyle(color: Colors.white),
                decoration: _buildInputDecoration(
                  'Username',
                  Icons.person,
                  'Your GeoNode username',
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Please enter username';
                  }
                  return null;
                },
              ),

              SizedBox(height: 15),

              // Password
              TextFormField(
                controller: _passwordController,
                style: TextStyle(color: Colors.white),
                obscureText: _obscurePassword,
                decoration: InputDecoration(
                  labelText: 'Password',
                  labelStyle: TextStyle(color: Colors.white70),
                  prefixIcon: Icon(Icons.lock, color: Colors.blue),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility
                          : Icons.visibility_off,
                      color: Colors.white70,
                    ),
                    onPressed: () {
                      setState(() {
                        _obscurePassword = !_obscurePassword;
                      });
                    },
                  ),
                  filled: true,
                  fillColor: Color(0xFF1D1E33),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Please enter password';
                  }
                  return null;
                },
              ),

              SizedBox(height: 15),

              // Country/Location
              TextFormField(
                controller: _countryController,
                style: TextStyle(color: Colors.white),
                decoration: _buildInputDecoration(
                  'Preferred Location',
                  Icons.location_on,
                  'e.g., US, UK, etc.',
                ),
              ),

              SizedBox(height: 15),

              // Allowed Apps
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _allowedAppsController,
                      style: TextStyle(color: Colors.white),
                      decoration: _buildInputDecoration(
                        'Target Apps (Comma-separated Packages)',
                        Icons.apps,
                        'e.g., com.neonmobile.app, com.whatsapp',
                      ),
                    ),
                  ),
                  SizedBox(width: 10),
                  Container(
                    height: 60, // Match typical input height
                    decoration: BoxDecoration(
                      color: Colors.blue.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.blue, width: 1),
                    ),
                    child: IconButton(
                      icon: _isLoadingApps
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.blueAccent,
                              ),
                            )
                          : const Icon(Icons.search, color: Colors.blueAccent),
                      tooltip: 'Select installed app',
                      onPressed: _isLoadingApps ? null : _showAppSelector,
                    ),
                  ),
                ],
              ),

              SizedBox(height: 30),

              // Save Button
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _saveConfig,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: _isSaving
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Save Configuration',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                ),
              ),

              SizedBox(height: 20),

              // Security Note
              Center(
                child: Text(
                  '🔒 All credentials are encrypted locally',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  InputDecoration _buildInputDecoration(
      String label, IconData icon, String hint) {
    return InputDecoration(
      labelText: label,
      labelStyle: TextStyle(color: Colors.white70),
      hintText: hint,
      hintStyle: TextStyle(color: Colors.white24),
      prefixIcon: Icon(icon, color: Colors.blue),
      filled: true,
      fillColor: Color(0xFF1D1E33),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
    );
  }

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _countryController.dispose();
    _allowedAppsController.dispose();
    _quickImportController.dispose();
    super.dispose();
  }
}
