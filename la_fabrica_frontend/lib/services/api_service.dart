import 'dart:convert';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ApiResult {
  const ApiResult(this.status, this.body);
  final int status;
  final Map<String, dynamic> body;

  bool get ok => status >= 200 && status < 300;
  String get message =>
      body['message']?.toString() ?? (ok ? '' : 'Request failed ($status)');
}

class AuthVerificationResult {
  final bool isAuthenticated;
  final bool isSessionExpired; // HTTP 401 or 403
  final bool isNetworkOrServerError; // 5xx, socket, timeout
  final Map<String, dynamic>? user;

  const AuthVerificationResult({
    required this.isAuthenticated,
    this.isSessionExpired = false,
    this.isNetworkOrServerError = false,
    this.user,
  });
}

class ApiService {
  static final navigatorKey = GlobalKey<NavigatorState>();

  static const String _env = String.fromEnvironment('API_BASE_URL');
  static String get baseUrl {
    if (_env.isNotEmpty) return _env;
    if (kReleaseMode) {
      throw StateError(
        'API_BASE_URL missing: build with --dart-define=API_BASE_URL=https://api.yourdomain.com/api',
      );
    }
    return 'http://localhost:5000/api';
  }

  Future<void> _clearLocalSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('jwt');
    await prefs.remove('userId');
    await prefs.remove('userName');
    await prefs.remove('userEmail');
    await prefs.remove('userRole');
    await prefs.remove('assignedDesignerId');
  }

  Future<ApiResult> _send(String method, String path, {Object? body}) async {
    final token = await getToken();
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
    try {
      final uri = Uri.parse('$baseUrl$path');
      final res = await (switch (method) {
        'GET' => http.get(uri, headers: headers),
        'POST' => http.post(uri, headers: headers, body: json.encode(body)),
        'PUT' => http.put(uri, headers: headers, body: json.encode(body)),
        _ => http.delete(uri, headers: headers),
      }).timeout(const Duration(seconds: 15));

      Map<String, dynamic> parsed = {};
      try {
        final decoded = json.decode(res.body);
        parsed = decoded is Map<String, dynamic> ? decoded : {'data': decoded};
      } catch (_) {}

      if (res.statusCode == 401 && token != null && token.isNotEmpty) {
        await _clearLocalSession();
        navigatorKey.currentState?.pushNamedAndRemoveUntil('/', (_) => false);
      }
      return ApiResult(res.statusCode, parsed);
    } catch (_) {
      return const ApiResult(
        0,
        {'message': 'Cannot reach the server. Check your connection and try again.'},
      );
    }
  }

  Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('jwt');
  }

  Future<String?> getUserRole() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('userRole');
  }

  Future<String?> getUserName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('userName');
  }

  Future<String?> getUserEmail() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('userEmail');
  }

  Future<String?> getUserId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('userId');
  }

  Future<void> saveUserSession(String token, Map<String, dynamic> user) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('jwt', token);
    await prefs.setString('userId', (user['id'] ?? user['_id'] ?? '').toString());
    await prefs.setString('userName', user['name'] ?? '');
    await prefs.setString('userEmail', user['email'] ?? '');
    await prefs.setString('userRole', user['role'] ?? 'designer');
    if (user['assignedDesignerId'] != null) {
      await prefs.setString('assignedDesignerId', user['assignedDesignerId'].toString());
    }
  }

  Future<void> logout() async {
    final token = await getToken();
    if (token != null && token.isNotEmpty) {
      try {
        await http.post(
          Uri.parse('$baseUrl/auth/logout'),
          headers: {'Authorization': 'Bearer $token'},
        ).timeout(const Duration(seconds: 10));
      } catch (_) {}
    }
    await _clearLocalSession();
  }

  /// Verifies current session against backend, explicitly distinguishing HTTP 401
  /// from network outages or server-side issues so temporary outages don't wipe local sessions.
  Future<AuthVerificationResult> verifyCurrentSession() async {
    final token = await getToken();
    if (token == null || token.isEmpty) {
      return const AuthVerificationResult(isAuthenticated: false, isSessionExpired: true);
    }
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/auth/me'),
        headers: {'Authorization': 'Bearer $token'},
      );
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['id'] != null || data['_id'] != null) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('userId', (data['id'] ?? data['_id']).toString());
          await prefs.setString('userName', data['name'] ?? '');
          await prefs.setString('userEmail', data['email'] ?? '');
          await prefs.setString('userRole', data['role'] ?? 'designer');
          if (data['assignedDesignerId'] != null) {
            await prefs.setString('assignedDesignerId', data['assignedDesignerId'].toString());
          }
          return AuthVerificationResult(isAuthenticated: true, user: data);
        }
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        return const AuthVerificationResult(isAuthenticated: false, isSessionExpired: true);
      } else {
        return const AuthVerificationResult(isAuthenticated: false, isNetworkOrServerError: true);
      }
    } catch (e) {
      debugPrint('verifyCurrentSession error: $e');
      return const AuthVerificationResult(isAuthenticated: false, isNetworkOrServerError: true);
    }
    return const AuthVerificationResult(isAuthenticated: false, isNetworkOrServerError: true);
  }

  Future<Map<String, dynamic>?> getCurrentUser() async {
    final result = await verifyCurrentSession();
    return result.user;
  }

  Future<Map<String, dynamic>> register({
    required String name,
    required String email,
    required String password,
    required String role,
    String? inviteCode,
    String? assignedDesignerId,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/auth/register'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'name': name,
          'email': email,
          'password': password,
          'role': role,
          if (inviteCode != null && inviteCode.isNotEmpty) 'inviteCode': inviteCode,
          if (assignedDesignerId != null && assignedDesignerId.isNotEmpty) 'assignedDesignerId': assignedDesignerId,
        }),
      );
      final body = json.decode(response.body);
      if (response.statusCode >= 200 && response.statusCode < 300 && body['token'] != null) {
        await saveUserSession(body['token'], body['user']);
      }
      return {'statusCode': response.statusCode, ...body};
    } catch (e) {
      return {'statusCode': 500, 'message': 'Network connection error. Is backend running?'};
    }
  }

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
    String? expectedRole,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'email': email,
          'password': password,
          'expectedRole': ?expectedRole,
        }),
      );
      final body = json.decode(response.body);
      if (response.statusCode >= 200 && response.statusCode < 300 && body['token'] != null) {
        await saveUserSession(body['token'], body['user']);
      }
      return {'statusCode': response.statusCode, ...body};
    } catch (e) {
      return {'statusCode': 500, 'message': 'Network connection error. Is backend running?'};
    }
  }

  // --- Invitations API ---

  Future<Map<String, dynamic>> createInvitation({String? invitedEmail}) async {
    final token = await getToken();
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/auth/invitations'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: json.encode({
          if (invitedEmail != null && invitedEmail.isNotEmpty) 'invitedEmail': invitedEmail,
        }),
      );
      final body = json.decode(response.body);
      return {'statusCode': response.statusCode, ...body};
    } catch (e) {
      return {'statusCode': 500, 'message': 'Network connection error creating invitation.'};
    }
  }

  Future<List<dynamic>> getInvitations() async {
    final token = await getToken();
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/auth/invitations'),
        headers: {'Authorization': 'Bearer $token'},
      );
      if (response.statusCode == 200) {
        return json.decode(response.body);
      }
    } catch (_) {}
    return [];
  }

  Future<Map<String, dynamic>> validateInvitation(String code) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/auth/invitations/validate?code=${Uri.encodeComponent(code)}'),
      );
      final body = json.decode(response.body);
      return {'statusCode': response.statusCode, ...body};
    } catch (e) {
      return {'statusCode': 500, 'message': 'Failed to validate invitation.'};
    }
  }

  // --- Designs API ---

  Future<List<dynamic>> getDesigns() async {
    final res = await _send('GET', '/designs');
    if (res.ok && res.body['data'] is List) {
      return res.body['data'] as List<dynamic>;
    }
    return [];
  }

  Future<Map<String, dynamic>> createDesign({
    required String name,
    required String apparelType,
    int initialStock = 50,
    double unitPrice = 700,
  }) async {
    final res = await _send('POST', '/designs', body: {
      'name': name,
      'apparelType': apparelType,
      'initialStock': initialStock,
      'unitPrice': unitPrice,
    });
    return {'statusCode': res.status, ...res.body};
  }

  Future<Map<String, dynamic>> updateDesign(
    String id, {
    String? name,
    String? apparelType,
    String? previewImage,
    String? designData,
  }) async {
    final res = await _send('PUT', '/designs/$id', body: {
      'name': ?name,
      'apparelType': ?apparelType,
      'previewImage': ?previewImage,
      'designData': ?designData,
    });
    return {'statusCode': res.status, ...res.body};
  }

  Future<Map<String, dynamic>?> getDesignById(String id) async {
    final res = await _send('GET', '/designs/$id');
    return res.ok ? res.body : null;
  }

  // --- Inventory API ---

  Future<List<dynamic>> getInventory() async {
    final res = await _send('GET', '/inventory');
    if (res.ok && res.body['data'] is List) {
      return res.body['data'] as List<dynamic>;
    }
    return [];
  }

  Future<Map<String, dynamic>> updateInventoryItem(
    String id, {
    int? stockQuantity,
    double? unitPrice,
    String? action,
    int? quantity,
    String? note,
    int? lowStockThreshold,
    int? expectedVersion,
  }) async {
    final res = await _send('PUT', '/inventory/$id', body: {
      'stockQuantity': ?stockQuantity,
      'unitPrice': ?unitPrice,
      'action': ?action,
      'quantity': ?quantity,
      'note': ?note,
      'lowStockThreshold': ?lowStockThreshold,
      'expectedVersion': ?expectedVersion,
    });
    return {'statusCode': res.status, ...res.body};
  }

  Future<Map<String, dynamic>> getInventorySummary() async {
    final res = await _send('GET', '/inventory/dashboard/summary');
    return res.ok ? res.body : {};
  }
}