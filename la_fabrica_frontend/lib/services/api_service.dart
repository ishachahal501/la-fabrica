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
        _ => http.delete(
            uri,
            headers: headers,
            body: body == null ? null : json.encode(body),
          ),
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

  Future<String> getUserPhone() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('userPhone') ?? '';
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
    await prefs.setString('userPhone', (user['phone'] ?? '').toString());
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
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['id'] != null || data['_id'] != null) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('userId', (data['id'] ?? data['_id']).toString());
          await prefs.setString('userName', data['name'] ?? '');
          await prefs.setString('userEmail', data['email'] ?? '');
          await prefs.setString('userPhone', (data['phone'] ?? '').toString());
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
    String? phone,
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
          if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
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
          if (expectedRole != null) 'expectedRole': expectedRole,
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

  Future<List<dynamic>> getDesigns({int limit = 100, int skip = 0}) async {
    final res = await _send('GET', '/designs?limit=$limit&skip=$skip');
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
      if (name != null) 'name': name,
      if (apparelType != null) 'apparelType': apparelType,
      if (previewImage != null) 'previewImage': previewImage,
      if (designData != null) 'designData': designData,
    });
    return {'statusCode': res.status, ...res.body};
  }

  Future<Map<String, dynamic>?> getDesignById(String id) async {
    final res = await _send('GET', '/designs/$id');
    return res.ok ? res.body : null;
  }

  // --- Inventory API ---

  /// [designerId] narrows the list to one designer (inventory managers can work for several).
  Future<List<dynamic>> getInventory({String? designerId}) async {
    final res = await _send(
      'GET',
      designerId == null ? '/inventory' : '/inventory?designerId=$designerId',
    );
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
      if (stockQuantity != null) 'stockQuantity': stockQuantity,
      if (unitPrice != null) 'unitPrice': unitPrice,
      if (action != null) 'action': action,
      if (quantity != null) 'quantity': quantity,
      if (note != null) 'note': note,
      if (lowStockThreshold != null) 'lowStockThreshold': lowStockThreshold,
      if (expectedVersion != null) 'expectedVersion': expectedVersion,
    });
    return {'statusCode': res.status, ...res.body};
  }

  Future<Map<String, dynamic>> getInventorySummary({String? designerId}) async {
    final res = await _send(
      'GET',
      designerId == null
          ? '/inventory/dashboard/summary'
          : '/inventory/dashboard/summary?designerId=$designerId',
    );
    return res.ok ? res.body : {};
  }

  // --- Team: inventory managers <-> designers ---

  /// Inventory manager: designers this manager currently works for.
  Future<List<dynamic>> getMyDesigners() async {
    final res = await _send('GET', '/auth/my-designers');
    return res.ok && res.body['data'] is List ? res.body['data'] as List<dynamic> : [];
  }

  /// Inventory manager: join another designer with an invitation code.
  Future<ApiResult> acceptInvitation(String code) =>
      _send('POST', '/auth/invitations/accept', body: {'code': code.trim()});

  /// Update display name and/or phone. Returns the refreshed user.
  Future<ApiResult> updateProfile({String? name, String? phone}) async {
    final res = await _send('PUT', '/auth/profile', body: {
      if (name != null) 'name': name,
      if (phone != null) 'phone': phone,
    });
    if (res.ok) {
      final prefs = await SharedPreferences.getInstance();
      if (res.body['name'] != null) await prefs.setString('userName', res.body['name'].toString());
      await prefs.setString('userPhone', (res.body['phone'] ?? '').toString());
    }
    return res;
  }

  /// Designer: inventory managers with contact details and an activity summary.
  Future<List<dynamic>> getManagers() async {
    final res = await _send('GET', '/auth/managers');
    return res.ok && res.body['data'] is List ? res.body['data'] as List<dynamic> : [];
  }

  /// Designer: stop a manager from accessing this designer's inventory.
  Future<ApiResult> removeManager(String managerId) =>
      _send('DELETE', '/auth/managers/$managerId');

  /// Designer: manager activity feed, newest first. Pass [before] (the previous nextCursor) for more.
  Future<ApiResult> getActivity({
    String? before,
    String? managerId,
    String? action,
    int limit = 30,
  }) {
    final q = <String>['limit=$limit'];
    if (before != null) q.add('before=$before');
    if (managerId != null && managerId.isNotEmpty) q.add('managerId=$managerId');
    if (action != null && action.isNotEmpty) q.add('action=$action');
    return _send('GET', '/activity?${q.join('&')}');
  }

  /// Designer: number of manager actions since the feed was last opened (max 100).
  Future<int> getUnreadActivityCount() async {
    final res = await _send('GET', '/activity/unread-count');
    final c = res.body['count'];
    return res.ok && c is num ? c.toInt() : 0;
  }

  Future<void> markActivitySeen() async {
    await _send('POST', '/activity/mark-seen');
  }

  /// Permanently deletes the signed-in account; the password is required.
  Future<ApiResult> deleteAccount(String currentPassword) =>
      _send('DELETE', '/auth/me', body: {'currentPassword': currentPassword});
}