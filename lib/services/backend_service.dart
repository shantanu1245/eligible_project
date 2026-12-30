import 'auth_service.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _CacheEntry {
  final dynamic data;
  final DateTime expiresAt;
  _CacheEntry(this.data, {Duration ttl = const Duration(minutes: 3)})
      : expiresAt = DateTime.now().add(ttl);
  bool get isValid => DateTime.now().isBefore(expiresAt);
}

class BackendService {
  static final BackendService _instance = BackendService._internal();
  factory BackendService() => _instance;
  BackendService._internal() {
    _initBaseUrl();
  }

  static const String _defaultCloudUrl = 'https://eligible-backend.onrender.com/api';
  String _baseUrl = _defaultCloudUrl;

  // Persistent HTTP client reuses TCP/TLS connections and avoids repeated DNS lookups
  final http.Client _client = http.Client();

  // In-memory client cache for lightning speed instantaneous responses (0ms)
  final Map<String, _CacheEntry> _cache = {};
  final Map<String, Future<Map<String, dynamic>>> _inFlightLiveSync = {};

  void clearMetaCache() {
    _cache.clear();
    debugPrint('[BackendService] 🧹 Meta client cache cleared');
  }

  void _initBaseUrl() {
    _baseUrl = _defaultCloudUrl;
    // Asynchronously and non-blockingly check if local server is active (without holding up UI requests)
    _probeLocalhostAsync();
  }

  void _probeLocalhostAsync() async {
    if (!kDebugMode && !kIsWeb) return;
    final localHost = (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
        ? 'http://10.0.2.2:5000/api'
        : 'http://localhost:5000/api';
    try {
      final res = await http.get(Uri.parse('$localHost/ping')).timeout(const Duration(milliseconds: 350));
      if (res.statusCode == 200) {
        _baseUrl = localHost;
        debugPrint('[BackendService] 🚀 Local backend active, switched to: $_baseUrl');
      }
    } catch (_) {
      // Localhost offline, stay on cloud backend at lightning speed
    }
  }

  String get baseUrl => _baseUrl;
  set baseUrl(String url) {
    _baseUrl = url.replaceAll(RegExp(r'/+$'), '');
  }

  Timer? _keepAliveTimer;

  /// Start automatic live server pinger in Flutter
  void startKeepAlivePinger({Duration interval = const Duration(minutes: 5)}) {
    _keepAliveTimer?.cancel();
    // Fire immediate ping to warm up backend on app launch
    pingServer();
    _keepAliveTimer = Timer.periodic(interval, (_) {
      pingServer();
    });
    debugPrint('[BackendService] 💓 Live server keep-alive pinger started (${interval.inMinutes}m interval)');
  }

  /// Stop keep-alive pinger
  void stopKeepAlivePinger() {
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
  }

  /// Fast ping to instance to keep it active and awake
  Future<Map<String, dynamic>> pingServer() async {
    try {
      final res = await http
          .get(
            Uri.parse('$_baseUrl/ping'),
            headers: {'X-Purpose': 'flutter-keep-alive'},
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        debugPrint('[BackendService] 💓 Server Awake: ${data['message']} (uptime: ${data['uptimeSeconds']}s)');
        return data;
      }
    } catch (e) {
      debugPrint('[BackendService] ⚠️ Ping note: $e');
      final alternate = _baseUrl.contains('localhost') || _baseUrl.contains('10.0.2.2')
          ? 'https://eligible-backend.onrender.com/api'
          : (kIsWeb || defaultTargetPlatform != TargetPlatform.android ? 'http://localhost:5000/api' : 'http://10.0.2.2:5000/api');
      try {
        final altRes = await http.get(Uri.parse('$alternate/ping')).timeout(const Duration(seconds: 4));
        if (altRes.statusCode == 200) {
          _baseUrl = alternate;
          debugPrint('[BackendService] 🔄 Auto-switched to active backend: $_baseUrl');
          return jsonDecode(altRes.body);
        }
      } catch (_) {}
    }
    return {'status': 'error'};
  }

  /// Fetch keep-alive diagnostics from backend
  Future<Map<String, dynamic>> getKeepAliveStatus() async {
    try {
      final res = await http
          .get(Uri.parse('$_baseUrl/keep-alive'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        return jsonDecode(res.body);
      }
    } catch (_) {}
    return {'success': false};
  }

  /// Check server health
  Future<bool> checkHealth() async {
    try {
      final res = await http
          .get(Uri.parse('$_baseUrl/health'))
          .timeout(const Duration(seconds: 4));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Get status of Meta and Firebase integrations
  Future<Map<String, dynamic>> getIntegrationStatus() async {
    try {
      final res = await http
          .get(Uri.parse('$_baseUrl/meta/status'))
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data['data'] ?? {};
      }
    } catch (e) {
      debugPrint('[BackendService] getIntegrationStatus error: $e');
    }
    return {
      'server': {'status': 'offline'},
      'firebase': {'connected': false, 'mode': 'local_storage'},
      'meta': {'configured': false, 'mode': 'simulation'},
    };
  }

  /// Test Meta API connection
  Future<Map<String, dynamic>> testMetaConnection() async {
    try {
      final res = await http
          .post(Uri.parse('$_baseUrl/meta/test-connection'))
          .timeout(const Duration(seconds: 6));
      return jsonDecode(res.body);
    } catch (e) {
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Fetch all campaigns from backend (Firebase + Meta live sync)
  Future<List<Map<String, dynamic>>> getCampaigns() async {
    try {
      final res = await http
          .get(Uri.parse('$_baseUrl/campaigns'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = data['data'] as List<dynamic>?;
        if (list != null) {
          return list.map((e) => Map<String, dynamic>.from(e)).toList();
        }
      }
    } catch (e) {
      debugPrint('[BackendService] getCampaigns error: $e');
    }
    return [];
  }

  /// Upload Ad Image to Meta Graph API via Backend
  /// Accepts image bytes and returns { success, hash, url }
  Future<Map<String, dynamic>> uploadAdImage({
    required List<int> imageBytes,
    String filename = 'ad_creative.jpg',
  }) async {
    try {
      final base64String = base64Encode(imageBytes);
      final res = await http
          .post(
            Uri.parse('$_baseUrl/meta/upload-image'),
            headers: {
              'Content-Type': 'application/json',
              'x-user-role': AuthService.instance.currentUser?.role.name ?? 'salesExecutive',
            },
            body: jsonEncode({
              'imageBase64': base64String,
              'filename': filename,
            }),
          )
          .timeout(const Duration(seconds: 45));

      if (res.statusCode == 200 || res.statusCode == 201) {
        final data = jsonDecode(res.body);
        return {
          'success': true,
          'hash': data['data']?['hash'],
          'url': data['data']?['url'],
        };
      } else {
        final err = jsonDecode(res.body);
        return {
          'success': false,
          'message': err['message'] ?? err['error'] ?? 'Image upload failed',
        };
      }
    } catch (e) {
      debugPrint('[BackendService] uploadAdImage error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Create a new Meta Ads Campaign from Eligible CRM
  Future<Map<String, dynamic>> createCampaign({
    required String name,
    required double dailyBudget,
    String platform = 'Facebook & Instagram',
    List<String> targetLocations = const ['IN'],
    String? headline,
    String? bodyText,
    String? imageUrl,
    String? imageHash,
    int? minAge,
    int? maxAge,
    String? gender,
    List<String>? interests,
    String? formId,
    String? pageId,
    String specialAdCategory = 'CREDIT',
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/campaigns'),
            headers: {
              'Content-Type': 'application/json',
              'x-user-role': AuthService.instance.currentUser?.role.name ?? 'salesExecutive',
            },
            body: jsonEncode({
              'name': name,
              'dailyBudget': dailyBudget,
              'platform': platform,
              'targetLocations': targetLocations,
              'headline': headline,
              'bodyText': bodyText,
              'imageUrl': imageUrl,
              'imageHash': imageHash,
              'minAge': minAge,
              'maxAge': maxAge,
              'gender': gender,
              'interests': interests,
              'formId': formId,
              'pageId': pageId,
              'specialAdCategory': specialAdCategory,
              'status': 'ACTIVE',
            }),
          )
          .timeout(const Duration(seconds: 18));

      final data = jsonDecode(res.body);
      return data;
    } catch (e) {
      debugPrint('[BackendService] createCampaign error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Toggle Campaign Status (ACTIVE / PAUSED)
  Future<bool> toggleCampaignStatus(String campaignId, String status) async {
    try {
      final res = await http
          .patch(
            Uri.parse('$_baseUrl/campaigns/$campaignId/status'),
            headers: {
              'Content-Type': 'application/json',
              'x-user-role': AuthService.instance.currentUser?.role.name ?? 'salesExecutive',
            },
            body: jsonEncode({'status': status}),
          )
          .timeout(const Duration(seconds: 6));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Edit Campaign Name, Daily Budget, Status, Bid Strategy, and/or Spend Cap
  Future<Map<String, dynamic>> updateCampaign(
    String campaignId, {
    String? name,
    double? dailyBudget,
    String? status,
    String? adSetId,
    String? bidStrategy,
    double? spendCap,
  }) async {
    try {
      final body = <String, dynamic>{};
      if (name != null) body['name'] = name;
      if (dailyBudget != null) body['dailyBudget'] = dailyBudget;
      if (status != null) body['status'] = status;
      if (adSetId != null) body['adSetId'] = adSetId;
      if (bidStrategy != null) body['bidStrategy'] = bidStrategy;
      if (spendCap != null) body['spendCap'] = spendCap;

      final res = await http
          .patch(
            Uri.parse('$_baseUrl/campaigns/$campaignId'),
            headers: {
              'Content-Type': 'application/json',
              'x-user-role': AuthService.instance.currentUser?.role.name ?? 'salesExecutive',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 12));

      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data is Map<String, dynamic>) {
        clearMetaCache();
        return data;
      }
      return {
        'success': false,
        'message': (data is Map ? data['message'] : null) ?? 'Failed to update campaign',
      };
    } catch (e) {
      debugPrint('[BackendService] updateCampaign error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Edit Meta Ad Set (name, status, budget, schedule, optimizationGoal, targeting)
  Future<Map<String, dynamic>> updateMetaAdSet(
    String adSetId, {
    String? name,
    String? status,
    double? dailyBudget,
    double? lifetimeBudget,
    String? endTime,
    String? optimizationGoal,
    Map<String, dynamic>? targeting,
  }) async {
    try {
      final body = <String, dynamic>{};
      if (name != null) body['name'] = name;
      if (status != null) body['status'] = status;
      if (dailyBudget != null) body['dailyBudget'] = dailyBudget;
      if (lifetimeBudget != null) body['lifetimeBudget'] = lifetimeBudget;
      if (endTime != null) body['endTime'] = endTime;
      if (optimizationGoal != null) body['optimizationGoal'] = optimizationGoal;
      if (targeting != null) body['targeting'] = targeting;

      final res = await http
          .patch(
            Uri.parse('$_baseUrl/meta/adsets/$adSetId'),
            headers: {
              'Content-Type': 'application/json',
              'x-user-role': AuthService.instance.currentUser?.role.name ?? 'salesExecutive',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));

      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data is Map<String, dynamic>) {
        clearMetaCache();
        return data;
      }
      return {
        'success': false,
        'message': (data is Map ? data['message'] : null) ?? 'Failed to update ad set',
      };
    } catch (e) {
      debugPrint('[BackendService] updateMetaAdSet error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Edit Meta Ad (name, status, and/or create & swap AdCreative)
  Future<Map<String, dynamic>> updateMetaAd(
    String adId, {
    String? name,
    String? status,
    String? adAccountId,
    String? pageId,
    String? headline,
    String? bodyText,
    String? linkUrl,
    String? callToAction,
    String? imageHash,
    String? imageUrl,
  }) async {
    try {
      final body = <String, dynamic>{};
      if (name != null) body['name'] = name;
      if (status != null) body['status'] = status;
      if (adAccountId != null) body['adAccountId'] = adAccountId;
      if (pageId != null) body['pageId'] = pageId;
      if (headline != null) body['headline'] = headline;
      if (bodyText != null) body['bodyText'] = bodyText;
      if (linkUrl != null) body['linkUrl'] = linkUrl;
      if (callToAction != null) body['callToAction'] = callToAction;
      if (imageHash != null) body['imageHash'] = imageHash;
      if (imageUrl != null) body['imageUrl'] = imageUrl;

      final res = await http
          .patch(
            Uri.parse('$_baseUrl/meta/ads/$adId'),
            headers: {
              'Content-Type': 'application/json',
              'x-user-role': AuthService.instance.currentUser?.role.name ?? 'salesExecutive',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 18));

      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data is Map<String, dynamic>) {
        clearMetaCache();
        return data;
      }
      return {
        'success': false,
        'message': (data is Map ? data['message'] : null) ?? 'Failed to update ad',
      };
    } catch (e) {
      debugPrint('[BackendService] updateMetaAd error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Safe HTTP GET with auto-discovery and seamless host fallback (Local <-> Cloud)
  Future<http.Response?> _safeGet(String path, {Map<String, String>? query, Duration timeout = const Duration(seconds: 15)}) async {
    final cleanPath = path.startsWith('/') ? path.substring(1) : path;
    final uri = Uri.parse('$_baseUrl/$cleanPath').replace(queryParameters: query?.isNotEmpty == true ? query : null);
    try {
      final res = await _client.get(uri).timeout(timeout);
      if (res.statusCode == 200) return res;
    } catch (e) {
      debugPrint('[BackendService] Request to $_baseUrl/$cleanPath note: $e');
    }

    // Try alternate host (local <-> cloud) with fast 3-second timeout
    final alternate = _baseUrl.contains('localhost') || _baseUrl.contains('10.0.2.2')
        ? 'https://eligible-backend.onrender.com/api'
        : (kIsWeb || defaultTargetPlatform != TargetPlatform.android ? 'http://localhost:5000/api' : 'http://10.0.2.2:5000/api');

    try {
      final altUri = Uri.parse('$alternate/$cleanPath').replace(queryParameters: query?.isNotEmpty == true ? query : null);
      final altRes = await _client.get(altUri).timeout(const Duration(seconds: 4));
      if (altRes.statusCode == 200) {
        _baseUrl = alternate;
        debugPrint('[BackendService] 🔄 Auto-switched to active backend: $_baseUrl');
        return altRes;
      }
    } catch (_) {}

    return null;
  }

  /// Retrieve accessible Meta Ad Accounts with client caching
  Future<List<Map<String, dynamic>>> getMetaAccounts({bool forceRefresh = false}) async {
    const cacheKey = 'meta_accounts';
    if (!forceRefresh && _cache.containsKey(cacheKey) && _cache[cacheKey]!.isValid) {
      return List<Map<String, dynamic>>.from(_cache[cacheKey]!.data as List);
    }

    try {
      final query = forceRefresh ? {'refresh': 'true'} : null;
      final res = await _safeGet('meta/accounts', query: query);
      if (res != null && res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = data['data'] as List<dynamic>?;
        if (list != null) {
          final result = list.map((e) => Map<String, dynamic>.from(e)).toList();
          _cache[cacheKey] = _CacheEntry(result);
          return result;
        }
      }
    } catch (e) {
      debugPrint('[BackendService] getMetaAccounts error: $e');
    }
    return [];
  }

  /// Consolidated real-time snapshot of Meta campaigns, ad sets, ads, billing, and insights
  Future<Map<String, dynamic>> getMetaLiveSync({
    String? adAccountId,
    String datePreset = 'maximum',
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'meta_live_sync_${adAccountId ?? ""}_$datePreset';
    if (!forceRefresh && _cache.containsKey(cacheKey) && _cache[cacheKey]!.isValid) {
      return Map<String, dynamic>.from(_cache[cacheKey]!.data as Map);
    }

    if (!forceRefresh && _inFlightLiveSync.containsKey(cacheKey)) {
      return _inFlightLiveSync[cacheKey]!;
    }

    final future = () async {
      try {
        final query = <String, String>{
          if (adAccountId != null && adAccountId.isNotEmpty) 'adAccountId': adAccountId,
          'datePreset': datePreset,
          'forceRefresh': forceRefresh.toString(),
        };
        final res = await _safeGet('meta/live-sync', query: query, timeout: const Duration(seconds: 20));
        if (res != null && res.statusCode == 200) {
          final data = jsonDecode(res.body);
          if (data['success'] == true && data['data'] is Map<String, dynamic>) {
            final result = Map<String, dynamic>.from(data['data']);
            _cache[cacheKey] = _CacheEntry(result, ttl: const Duration(minutes: 3));
            return result;
          }
        }
      } catch (e) {
        debugPrint('[BackendService] getMetaLiveSync error: $e');
      } finally {
        _inFlightLiveSync.remove(cacheKey);
      }
      return <String, dynamic>{};
    }();

    if (!forceRefresh) {
      _inFlightLiveSync[cacheKey] = future;
    }
    return future;
  }

  /// Retrieve Meta Campaigns with live metrics & date filters with client caching
  Future<List<Map<String, dynamic>>> getMetaCampaigns({
    String? adAccountId,
    String? datePreset,
    String? status,
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'meta_campaigns_${adAccountId ?? ""}_${datePreset ?? ""}_${status ?? ""}';
    if (!forceRefresh && _cache.containsKey(cacheKey) && _cache[cacheKey]!.isValid) {
      return List<Map<String, dynamic>>.from(_cache[cacheKey]!.data as List);
    }

    try {
      final query = <String, String>{};
      if (adAccountId != null) query['adAccountId'] = adAccountId;
      if (datePreset != null) query['datePreset'] = datePreset;
      if (status != null) query['status'] = status;
      if (forceRefresh) query['refresh'] = 'true';

      final res = await _safeGet('meta/campaigns', query: query, timeout: const Duration(seconds: 15));
      if (res != null && res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = data['data'] as List<dynamic>?;
        if (list != null) {
          final result = list.map((e) => Map<String, dynamic>.from(e)).toList();
          _cache[cacheKey] = _CacheEntry(result);
          return result;
        }
      }
    } catch (e) {
      debugPrint('[BackendService] getMetaCampaigns error: $e');
    }
    return [];
  }

  /// Retrieve Live Meta Ad Account Prepaid Balance & Billing Details
  Future<Map<String, dynamic>> getMetaBilling({String? adAccountId, bool forceRefresh = false}) async {
    try {
      final query = <String, String>{};
      final targetId = (adAccountId != null && adAccountId.trim().isNotEmpty)
          ? adAccountId.trim()
          : '1593227015623724';
      query['adAccountId'] = targetId;
      if (forceRefresh) query['refresh'] = 'true';
      final res = await _safeGet('meta/billing', query: query, timeout: const Duration(seconds: 15));
      if (res != null && res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return Map<String, dynamic>.from(data['data'] ?? {});
      }
    } catch (e) {
      debugPrint('[BackendService] getMetaBilling error: $e');
    }
    return {};
  }

  /// Retrieve Meta Ad Sets with client caching
  Future<List<Map<String, dynamic>>> getMetaAdSets({
    String? adAccountId,
    String? campaignId,
    String? datePreset,
    String? status,
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'meta_adsets_${adAccountId ?? ""}_${campaignId ?? ""}_${datePreset ?? ""}_${status ?? ""}';
    if (!forceRefresh && _cache.containsKey(cacheKey) && _cache[cacheKey]!.isValid) {
      return List<Map<String, dynamic>>.from(_cache[cacheKey]!.data as List);
    }

    try {
      final query = <String, String>{};
      if (adAccountId != null) query['adAccountId'] = adAccountId;
      if (campaignId != null) query['campaignId'] = campaignId;
      if (datePreset != null) query['datePreset'] = datePreset;
      if (status != null) query['status'] = status;
      if (forceRefresh) query['refresh'] = 'true';

      final res = await _safeGet('meta/adsets', query: query, timeout: const Duration(seconds: 15));
      if (res != null && res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = data['data'] as List<dynamic>?;
        if (list != null) {
          final result = list.map((e) => Map<String, dynamic>.from(e)).toList();
          _cache[cacheKey] = _CacheEntry(result);
          return result;
        }
      }
    } catch (e) {
      debugPrint('[BackendService] getMetaAdSets error: $e');
    }
    return [];
  }

  /// Retrieve Meta Ads with client caching
  Future<List<Map<String, dynamic>>> getMetaAds({
    String? adAccountId,
    String? campaignId,
    String? adSetId,
    String? datePreset,
    String? status,
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'meta_ads_${adAccountId ?? ""}_${campaignId ?? ""}_${adSetId ?? ""}_${datePreset ?? ""}_${status ?? ""}';
    if (!forceRefresh && _cache.containsKey(cacheKey) && _cache[cacheKey]!.isValid) {
      return List<Map<String, dynamic>>.from(_cache[cacheKey]!.data as List);
    }

    try {
      final query = <String, String>{};
      if (adAccountId != null) query['adAccountId'] = adAccountId;
      if (campaignId != null) query['campaignId'] = campaignId;
      if (adSetId != null) query['adSetId'] = adSetId;
      if (datePreset != null) query['datePreset'] = datePreset;
      if (status != null) query['status'] = status;
      if (forceRefresh) query['refresh'] = 'true';

      final res = await _safeGet('meta/ads', query: query, timeout: const Duration(seconds: 15));
      if (res != null && res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = data['data'] as List<dynamic>?;
        if (list != null) {
          final result = list.map((e) => Map<String, dynamic>.from(e)).toList();
          _cache[cacheKey] = _CacheEntry(result);
          return result;
        }
      }
    } catch (e) {
      debugPrint('[BackendService] getMetaAds error: $e');
    }
    return [];
  }

  /// Retrieve Performance Insights with client caching
  Future<Map<String, dynamic>> getMetaInsights({
    String? adAccountId,
    String level = 'account',
    String? id,
    String datePreset = 'maximum',
    String? timeIncrement,
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'meta_insights_${adAccountId ?? ""}_${level}_${id ?? ""}_${datePreset}_${timeIncrement ?? ""}';
    if (!forceRefresh && _cache.containsKey(cacheKey) && _cache[cacheKey]!.isValid) {
      return Map<String, dynamic>.from(_cache[cacheKey]!.data as Map);
    }

    try {
      final query = <String, String>{
        'level': level,
        'datePreset': datePreset,
      };
      if (adAccountId != null) query['adAccountId'] = adAccountId;
      if (id != null) query['id'] = id;
      if (timeIncrement != null) query['timeIncrement'] = timeIncrement;
      if (forceRefresh) query['refresh'] = 'true';

      final res = await _safeGet('meta/insights', query: query, timeout: const Duration(seconds: 15));
      if (res != null && res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final result = Map<String, dynamic>.from(data['data'] ?? {});
        _cache[cacheKey] = _CacheEntry(result);
        return result;
      }
    } catch (e) {
      debugPrint('[BackendService] getMetaInsights error: $e');
    }
    return {};
  }

  /// Retrieve Meta Diagnostics & Permissions with client caching
  Future<Map<String, dynamic>> getMetaDiagnostics({bool forceRefresh = false}) async {
    const cacheKey = 'meta_diagnostics';
    if (!forceRefresh && _cache.containsKey(cacheKey) && _cache[cacheKey]!.isValid) {
      return Map<String, dynamic>.from(_cache[cacheKey]!.data as Map);
    }

    try {
      final query = forceRefresh ? {'refresh': 'true'} : null;
      final res = await _safeGet('meta/diagnostics', query: query);
      if (res != null && res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final result = Map<String, dynamic>.from(data['data'] ?? {});
        _cache[cacheKey] = _CacheEntry(result);
        return result;
      }
    } catch (e) {
      debugPrint('[BackendService] getMetaDiagnostics error: $e');
    }
    return {};
  }

  /// Retrieve Meta Sync Status with client caching
  Future<Map<String, dynamic>> getMetaSyncStatus({bool forceRefresh = false}) async {
    const cacheKey = 'meta_sync_status';
    if (!forceRefresh && _cache.containsKey(cacheKey) && _cache[cacheKey]!.isValid) {
      return Map<String, dynamic>.from(_cache[cacheKey]!.data as Map);
    }

    try {
      final query = forceRefresh ? {'refresh': 'true'} : null;
      final res = await _safeGet('meta/sync-status', query: query);
      if (res != null && res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final result = Map<String, dynamic>.from(data['data'] ?? {});
        _cache[cacheKey] = _CacheEntry(result);
        return result;
      }
    } catch (_) {}
    return {};
  }

  /// Retrieve Meta Leadgen Forms with client caching
  Future<List<Map<String, dynamic>>> getMetaLeadForms({String? pageId, bool forceRefresh = false}) async {
    final cacheKey = 'meta_leadforms_${pageId ?? ""}';
    if (!forceRefresh && _cache.containsKey(cacheKey) && _cache[cacheKey]!.isValid) {
      return List<Map<String, dynamic>>.from(_cache[cacheKey]!.data as List);
    }

    try {
      final query = <String, String>{};
      if (pageId != null) query['pageId'] = pageId;
      if (forceRefresh) query['refresh'] = 'true';

      var res = await _safeGet('meta/lead-forms', query: query.isNotEmpty ? query : null);
      res ??= await _safeGet('meta/leadgen-forms', query: query.isNotEmpty ? query : null);
      if (res != null && res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = data['data'] as List<dynamic>?;
        if (list != null) {
          final result = list.map((e) => Map<String, dynamic>.from(e)).toList();
          _cache[cacheKey] = _CacheEntry(result);
          return result;
        }
      }
    } catch (e) {
      debugPrint('[BackendService] getMetaLeadForms error: $e');
    }
    return [];
  }

  /// Create a new Lead Form on Meta Facebook Page
  Future<Map<String, dynamic>> createMetaLeadForm({String? pageId, String name = 'Eligible Loan Application'}) async {
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/meta/lead-forms'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'pageId': pageId, 'name': name}),
          )
          .timeout(const Duration(seconds: 12));
      clearMetaCache();
      return jsonDecode(res.body);
    } catch (e) {
      debugPrint('[BackendService] createMetaLeadForm error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Loan Calculator Web App & Database Base URL (default local port 3000)
  String _loanCalculatorUrl = 'http://localhost:3000/api';

  String get loanCalculatorUrl => _loanCalculatorUrl;
  set loanCalculatorUrl(String url) {
    _loanCalculatorUrl = url.replaceAll(RegExp(r'/+$'), '');
  }

  /// Firebase Realtime Database REST endpoints
  static const String _firebaseRtdbRoot =
      'https://eligiblecrmdatabase-default-rtdb.firebaseio.com';
  static const String _firebaseRtdbLeadsUrl =
      '$_firebaseRtdbRoot/leads.json';
  static const String _firebaseRtdbBinUrl =
      '$_firebaseRtdbRoot/leads_bin.json';

  /// In-memory cache of deleted lead IDs to prevent stale reads
  static final Set<String> _deletedLeadIds = {};

  /// Map website/Firebase status values to the CRM's camelCase conventions.
  static String _normalizeLeadStatus(dynamic status) {
    final raw = status?.toString() ?? '';
    final key = raw.toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '');
    const statusMap = {
      'new': 'newLead',
      'newlead': 'newLead',
      'contacted': 'contacted',
      'qualified': 'qualified',
      'converted': 'converted',
      'lost': 'lost',
    };
    return statusMap[key] ?? (raw.isNotEmpty ? raw : 'newLead');
  }

  /// Fetch leads from backend AND Firebase Realtime Database, merged & deduped.
  Future<List<Map<String, dynamic>>> getLeads({String? status}) async {
    final merged = <String, Map<String, dynamic>>{};

    // 1. Primary backend (CRM-managed leads; wins on id conflicts)
    try {
      final uri = Uri.parse('$_baseUrl/leads').replace(
        queryParameters: status != null ? {'status': status} : null,
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = (data['data'] ?? data['leads']) as List<dynamic>?;
        if (list != null) {
          for (final e in list) {
            final lead = Map<String, dynamic>.from(e);
            final id = lead['id']?.toString();
            if (id != null && id.isNotEmpty) merged[id] = lead;
          }
          debugPrint('[BackendService] ✅ Fetched ${list.length} leads from primary backend');
        }
      }
    } catch (e) {
      debugPrint('[BackendService] Primary getLeads notice: $e.');
    }

    // 2. Leads written directly to Firebase RTDB by the Loan Calculator website.
    //    This guarantees website leads appear even when the app is talking to a
    //    backend that has not synced them yet.
    try {
      final res = await http
          .get(Uri.parse(_firebaseRtdbLeadsUrl))
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map<String, dynamic> && data.isNotEmpty) {
          final now = DateTime.now().toUtc().toIso8601String();
          var added = 0;
          data.forEach((key, value) {
            if (value is! Map) return;
            final lead = Map<String, dynamic>.from(value);
            final id = (lead['id']?.toString().isNotEmpty == true)
                ? lead['id']!.toString()
                : key.toString();
            lead['id'] = id;
            if ((lead['name']?.toString().trim().isEmpty) ?? true) {
              lead['name'] = 'Unnamed Lead';
            }
            lead['status'] = _normalizeLeadStatus(lead['status']);
            if (lead['createdAt'] == null) lead['createdAt'] = now;
            if (lead['updatedAt'] == null) lead['updatedAt'] = lead['createdAt'];
            if (!merged.containsKey(id)) {
              merged[id] = lead;
              added++;
            }
          });
          debugPrint('[BackendService] 🔥 Merged $added Firebase RTDB lead(s) (total ${merged.length}).');
        }
      }
    } catch (e) {
      debugPrint('[BackendService] Firebase RTDB fetch note: $e');
    }

    // 3. Fallback: Loan-Calculator website database if the sources above failed
    if (merged.isEmpty) {
      final loanCalculatorEndpoints = [
        '$_loanCalculatorUrl/leads',
        'http://10.0.2.2:3000/api/leads', // Android emulator localhost alias
        'http://localhost:3000/api/leads',
        'http://127.0.0.1:3000/api/leads',
      ];

      for (final ep in loanCalculatorEndpoints) {
        try {
          final uri = Uri.parse(ep).replace(
            queryParameters: status != null ? {'status': status} : null,
          );
          final res = await http.get(uri).timeout(const Duration(seconds: 3));
          if (res.statusCode == 200) {
            final data = jsonDecode(res.body);
            final list = (data['leads'] ?? data['data']) as List<dynamic>?;
            if (list != null) {
              for (final e in list) {
                final lead = Map<String, dynamic>.from(e);
                final id = lead['id']?.toString();
                if (id != null && id.isNotEmpty) merged[id] = lead;
              }
              debugPrint('[BackendService] 🎯 Successfully fetched ${list.length} real leads from Loan Calculator database ($ep)');
              break;
            }
          }
        } catch (_) {
          // Continue to next endpoint candidate
        }
      }
    }

    // Filter out deleted/bin leads so they never appear in active lists
    merged.removeWhere((id, lead) {
      if (_deletedLeadIds.contains(id)) return true;
      if (lead['isDeleted'] == true || lead['deletedAt'] != null) return true;
      return false;
    });

    var list = merged.values.toList()
      ..sort((a, b) {
        final at = DateTime.tryParse(a['createdAt']?.toString() ?? '');
        final bt = DateTime.tryParse(b['createdAt']?.toString() ?? '');
        final epoch = DateTime.fromMillisecondsSinceEpoch(0);
        return (bt ?? epoch).compareTo(at ?? epoch);
      });

    if (status != null && status.isNotEmpty) {
      list = list.where((l) => l['status'] == status).toList();
    }

    return list;
  }

  /// Create a new lead manually in the CRM (with instant targeted or broadcast notifications)
  Future<Map<String, dynamic>> createLead({
    required String name,
    required String phone,
    required String email,
    String source = 'Manual Entry',
    String campaign = 'Direct',
    String? ad,
    String status = 'newLead',
    String assignedTo = '',
    String note = '',
    String addedBy = 'Admin',
  }) async {
    try {
      debugPrint('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
      debugPrint('[BackendService:createLead] Sending request: "$name" ($phone), assignedTo="${assignedTo.isEmpty ? "Unassigned (Broadcast)" : assignedTo}"');

      final res = await http
          .post(
            Uri.parse('$_baseUrl/leads'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'name': name,
              'phone': phone,
              'email': email,
              'source': source,
              'campaign': campaign,
              'ad': ad,
              'status': status,
              'assignedTo': assignedTo,
              'note': note,
              'addedBy': addedBy,
            }),
          )
          .timeout(const Duration(seconds: 10));

      debugPrint('[BackendService:createLead] Status: ${res.statusCode}');
      debugPrint('[BackendService:createLead] Body: ${res.body}');
      debugPrint('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');

      final data = jsonDecode(res.body);
      return data is Map<String, dynamic> ? data : {'success': true, 'data': data};
    } catch (e) {
      debugPrint('❌ [BackendService:createLead] Error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Manually sync leads from Meta Form to Firebase
  Future<Map<String, dynamic>> syncMetaLeads({String? formId}) async {
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/leads/sync'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'formId': formId ?? '102938475601'}),
          )
          .timeout(const Duration(seconds: 10));
      return jsonDecode(res.body);
    } catch (e) {
      debugPrint('[BackendService] syncMetaLeads error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Trigger Seed of all dummy data to Firebase Realtime Database
  Future<Map<String, dynamic>> seedDatabase() async {
    try {
      final res = await http
          .post(Uri.parse('$_baseUrl/seed'))
          .timeout(const Duration(seconds: 10));
      return jsonDecode(res.body);
    } catch (e) {
      debugPrint('[BackendService] seedDatabase error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  // ===================== TASKS =====================
  Future<List<Map<String, dynamic>>> getTasks({String filter = 'All'}) async {
    try {
      final uri = Uri.parse('$_baseUrl/tasks').replace(
        queryParameters: filter != 'All' ? {'status': filter} : null,
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = data['data'] as List<dynamic>?;
        if (list != null) {
          return list.map((e) => Map<String, dynamic>.from(e)).toList();
        }
      }
    } catch (e) {
      debugPrint('[BackendService] getTasks error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>> saveTask(Map<String, dynamic> task) async {
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/tasks'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(task),
          )
          .timeout(const Duration(seconds: 6));
      return jsonDecode(res.body);
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<bool> updateTask(String id, Map<String, dynamic> updates) async {
    try {
      final res = await http
          .patch(
            Uri.parse('$_baseUrl/tasks/$id'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(updates),
          )
          .timeout(const Duration(seconds: 6));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  // ===================== TEAM =====================
  static const String _localTeamKey = 'local_team_members_cache';

  Future<List<Map<String, dynamic>>> getTeam() async {
    final Map<String, Map<String, dynamic>> teamMap = {};

    // 1. Primary backend
    try {
      final res = await http
          .get(Uri.parse('$_baseUrl/team'))
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = data['data'] as List<dynamic>?;
        if (list != null) {
          for (final item in list) {
            final m = Map<String, dynamic>.from(item);
            final key = m['email']?.toString().trim().toLowerCase() ?? m['id']?.toString();
            if (key != null) teamMap[key] = m;
          }
        }
      }
    } catch (e) {
      debugPrint('[BackendService] getTeam backend notice: $e');
    }

    // 2. Direct Firebase Realtime Database
    try {
      final res = await http
          .get(Uri.parse('$_firebaseRtdbRoot/team.json'))
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map<String, dynamic>) {
          data.forEach((k, v) {
            if (v is Map) {
              final m = Map<String, dynamic>.from(v);
              m['id'] = m['id'] ?? k;
              final key = m['email']?.toString().trim().toLowerCase() ?? m['id']?.toString() ?? k;
              if (!teamMap.containsKey(key)) {
                teamMap[key] = m;
              } else {
                if ((teamMap[key]!['password'] == null || teamMap[key]!['password'].toString().isEmpty) &&
                    m['password'] != null) {
                  teamMap[key]!['password'] = m['password'];
                }
              }
            }
          });
        }
      }
    } catch (e) {
      debugPrint('[BackendService] getTeam Firebase RTDB notice: $e');
    }

    // 3. Local SharedPreferences persistent cache
    try {
      final prefs = await SharedPreferences.getInstance();
      final localJson = prefs.getString(_localTeamKey);
      if (localJson != null && localJson.isNotEmpty) {
        final List<dynamic> localList = jsonDecode(localJson);
        for (final item in localList) {
          if (item is Map) {
            final m = Map<String, dynamic>.from(item);
            final key = m['email']?.toString().trim().toLowerCase() ?? m['id']?.toString();
            if (key != null && !teamMap.containsKey(key)) {
              teamMap[key] = m;
            } else if (key != null && (teamMap[key]!['password'] == null || teamMap[key]!['password'].toString().isEmpty) && m['password'] != null) {
              teamMap[key]!['password'] = m['password'];
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[BackendService] getTeam local cache notice: $e');
    }

    final result = teamMap.values.toList();

    // Cache the merged result locally for fast offline access
    try {
      if (result.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_localTeamKey, jsonEncode(result));
      }
    } catch (_) {}

    return result;
  }

  Future<Map<String, dynamic>?> loginTeamMember({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final cleanPassword = password.trim();

    // 1. Try Backend API login
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/team/login'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': cleanEmail,
              'password': cleanPassword,
            }),
          )
          .timeout(const Duration(seconds: 4));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['user'] != null) {
          return Map<String, dynamic>.from(data['user']);
        }
      }
    } catch (e) {
      debugPrint('[BackendService] loginTeamMember primary API notice: $e');
    }

    // 2. Direct Firebase RTDB verification
    try {
      final res = await http
          .get(Uri.parse('$_firebaseRtdbRoot/team.json'))
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map<String, dynamic>) {
          for (final entry in data.entries) {
            if (entry.value is Map) {
              final m = Map<String, dynamic>.from(entry.value);
              final mEmail = m['email']?.toString().trim().toLowerCase() ?? '';
              final mPass = m['password']?.toString().trim() ?? '';
              if (mEmail == cleanEmail && mPass == cleanPassword) {
                return {
                  'id': m['id'] ?? entry.key,
                  'name': m['name'] ?? 'Sales Agent',
                  'email': m['email'],
                  'role': m['role'] ?? 'Sales Executive',
                  'initial': m['initial'] ?? (m['name'] != null && m['name'].toString().isNotEmpty ? m['name'].toString()[0].toUpperCase() : 'A'),
                };
              }
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[BackendService] loginTeamMember Firebase RTDB notice: $e');
    }

    // 3. Local SharedPreferences verification (works even if completely offline!)
    try {
      final prefs = await SharedPreferences.getInstance();
      final localJson = prefs.getString(_localTeamKey);
      if (localJson != null && localJson.isNotEmpty) {
        final List<dynamic> localList = jsonDecode(localJson);
        for (final item in localList) {
          if (item is Map) {
            final mEmail = item['email']?.toString().trim().toLowerCase() ?? '';
            final mPass = item['password']?.toString().trim() ?? '';
            if (mEmail == cleanEmail && mPass == cleanPassword) {
              return {
                'id': item['id'] ?? 'user_${DateTime.now().millisecondsSinceEpoch}',
                'name': item['name'] ?? 'Sales Agent',
                'email': item['email'],
                'role': item['role'] ?? 'Sales Executive',
                'initial': item['initial'] ?? (item['name'] != null && item['name'].toString().isNotEmpty ? item['name'].toString()[0].toUpperCase() : 'A'),
              };
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[BackendService] loginTeamMember local cache notice: $e');
    }

    return null;
  }

  Future<Map<String, dynamic>> saveTeamMember(Map<String, dynamic> member) async {
    final memberCopy = Map<String, dynamic>.from(member);
    final id = memberCopy['id']?.toString() ?? 'user_${DateTime.now().millisecondsSinceEpoch}';
    memberCopy['id'] = id;
    memberCopy['initial'] = memberCopy['initial'] ?? (memberCopy['name'] != null && memberCopy['name'].toString().isNotEmpty ? memberCopy['name'].toString()[0].toUpperCase() : 'U');

    // 1. Instantly save to local persistent cache
    try {
      final prefs = await SharedPreferences.getInstance();
      final localJson = prefs.getString(_localTeamKey);
      final List<dynamic> list = (localJson != null && localJson.isNotEmpty) ? jsonDecode(localJson) : [];
      list.removeWhere((item) => item is Map && (item['id'] == id || item['email'] == memberCopy['email']));
      list.add(memberCopy);
      await prefs.setString(_localTeamKey, jsonEncode(list));
    } catch (e) {
      debugPrint('[BackendService] saveTeamMember local cache error: $e');
    }

    // 2. Direct sync to Firebase Realtime Database
    try {
      await http.put(
        Uri.parse('$_firebaseRtdbRoot/team/$id.json'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(memberCopy),
      ).timeout(const Duration(seconds: 4));
    } catch (e) {
      debugPrint('[BackendService] saveTeamMember Firebase RTDB notice: $e');
    }

    // 3. Primary backend API sync
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/team'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(memberCopy),
          )
          .timeout(const Duration(seconds: 6));
      return jsonDecode(res.body);
    } catch (e) {
      return {'success': true, 'data': memberCopy};
    }
  }

  Future<bool> updateTeamMember(String id, Map<String, dynamic> updates) async {
    // 1. Update local persistent cache
    try {
      final prefs = await SharedPreferences.getInstance();
      final localJson = prefs.getString(_localTeamKey);
      if (localJson != null && localJson.isNotEmpty) {
        final List<dynamic> list = jsonDecode(localJson);
        for (int i = 0; i < list.length; i++) {
          if (list[i] is Map && (list[i]['id'] == id || list[i]['email'] == updates['email'])) {
            list[i] = {...Map<String, dynamic>.from(list[i]), ...updates};
            break;
          }
        }
        await prefs.setString(_localTeamKey, jsonEncode(list));
      }
    } catch (_) {}

    // 2. Update Firebase Realtime Database
    try {
      await http.patch(
        Uri.parse('$_firebaseRtdbRoot/team/$id.json'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(updates),
      ).timeout(const Duration(seconds: 4));
    } catch (_) {}

    // 3. Update Primary backend API
    try {
      final res = await http
          .patch(
            Uri.parse('$_baseUrl/team/$id'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(updates),
          )
          .timeout(const Duration(seconds: 6));
      return res.statusCode == 200;
    } catch (_) {
      return true;
    }
  }

  Future<bool> deleteTeamMember(String id) async {
    // 1. Remove from local persistent cache
    try {
      final prefs = await SharedPreferences.getInstance();
      final localJson = prefs.getString(_localTeamKey);
      if (localJson != null && localJson.isNotEmpty) {
        final List<dynamic> list = jsonDecode(localJson);
        list.removeWhere((item) => item is Map && (item['id'] == id || item['name'] == id));
        await prefs.setString(_localTeamKey, jsonEncode(list));
      }
    } catch (_) {}

    // 2. Delete from Firebase Realtime Database
    try {
      await http.delete(
        Uri.parse('$_firebaseRtdbRoot/team/$id.json'),
      ).timeout(const Duration(seconds: 4));
    } catch (_) {}

    // 3. Delete from primary backend
    try {
      final res = await http
          .delete(Uri.parse('$_baseUrl/team/$id'))
          .timeout(const Duration(seconds: 6));
      return res.statusCode == 200;
    } catch (_) {
      return true;
    }
  }

  // ===================== DYNAMIC META CONFIGURATION =====================
  /// Discover user profile, ad accounts, pages, and forms using a token
  Future<Map<String, dynamic>> discoverMetaAssets(String accessToken) async {
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/meta/discover'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'accessToken': accessToken.trim()}),
          )
          .timeout(const Duration(seconds: 12));
      return jsonDecode(res.body);
    } catch (e) {
      debugPrint('[BackendService] discoverMetaAssets error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Save dynamic Meta configuration to Firebase Realtime Database
  Future<Map<String, dynamic>> saveMetaConfig({
    required String accessToken,
    String? adAccountId,
    String? pageId,
    String? appSecret,
    String? pageName,
    String? adAccountName,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/meta/config'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'accessToken': accessToken.trim(),
              'adAccountId': adAccountId,
              'pageId': pageId,
              'appSecret': appSecret,
              'pageName': pageName,
              'adAccountName': adAccountName,
            }),
          )
          .timeout(const Duration(seconds: 10));
      return jsonDecode(res.body);
    } catch (e) {
      debugPrint('[BackendService] saveMetaConfig error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Get active Meta configuration (masked)
  Future<Map<String, dynamic>> getMetaConfig() async {
    try {
      final res = await http
          .get(Uri.parse('$_baseUrl/meta/config'))
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data['data'] ?? {};
      }
    } catch (e) {
      debugPrint('[BackendService] getMetaConfig error: $e');
      final alternate = _baseUrl.contains('localhost') || _baseUrl.contains('10.0.2.2')
          ? 'https://eligible-backend.onrender.com/api'
          : (kIsWeb || defaultTargetPlatform != TargetPlatform.android ? 'http://localhost:5000/api' : 'http://10.0.2.2:5000/api');
      try {
        final altRes = await http
            .get(Uri.parse('$alternate/meta/config'))
            .timeout(const Duration(seconds: 8));
        if (altRes.statusCode == 200) {
          _baseUrl = alternate;
          final data = jsonDecode(altRes.body);
          return data['data'] ?? {};
        }
      } catch (_) {}
    }
    return {};
  }

  // ===================== NOTIFICATIONS (ADMIN & SALES) =====================

  /// Get notifications list from Firebase RTDB with unread count (strictly filtered by role & user)
  Future<Map<String, dynamic>> getNotifications({String? role, String? userName, int limit = 50}) async {
    try {
      final effectiveRole = role ?? (AuthService.instance.currentUser?.isAdmin == true ? 'admin' : 'sales_agent');
      final effectiveUserName = userName ?? AuthService.instance.currentUser?.name;
      final qParams = <String, String>{'limit': limit.toString()};
      qParams['role'] = effectiveRole;
      if (effectiveUserName != null) qParams['userName'] = effectiveUserName;

      final uri = Uri.parse('$_baseUrl/notifications').replace(
        queryParameters: qParams,
      );
      final res = await http.get(
        uri,
        headers: {
          'x-user-role': effectiveRole,
          if (effectiveUserName != null) 'x-user-name': effectiveUserName,
        },
      ).timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        return jsonDecode(res.body);
      }
    } catch (e) {
      debugPrint('[BackendService] getNotifications error: $e');
    }
    return {'success': false, 'count': 0, 'unreadCount': 0, 'data': []};
  }

  /// Mark a notification as read
  Future<bool> markNotificationRead(String id) async {
    try {
      final res = await http
          .patch(Uri.parse('$_baseUrl/notifications/$id/read'))
          .timeout(const Duration(seconds: 4));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[BackendService] markNotificationRead error: $e');
      return false;
    }
  }

  /// Mark all notifications as read
  Future<bool> markAllNotificationsRead({String? role, String? userName}) async {
    try {
      final effectiveRole = role ?? (AuthService.instance.currentUser?.isAdmin == true ? 'admin' : 'sales_agent');
      final effectiveUserName = userName ?? AuthService.instance.currentUser?.name;
      final body = <String, dynamic>{};
      body['role'] = effectiveRole;
      if (effectiveUserName != null) body['userName'] = effectiveUserName;

      final res = await http
          .post(
            Uri.parse('$_baseUrl/notifications/read-all'),
            headers: {
              'Content-Type': 'application/json',
              'x-user-role': effectiveRole,
              if (effectiveUserName != null) 'x-user-name': effectiveUserName,
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 4));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[BackendService] markAllNotificationsRead error: $e');
      return false;
    }
  }

  /// Permanently delete a single notification from database (Admin only)
  Future<bool> deleteNotification(String id) async {
    try {
      final effectiveRole = AuthService.instance.currentUser?.isAdmin == true ? 'admin' : 'sales_agent';
      final res = await http
          .delete(
            Uri.parse('$_baseUrl/notifications/$id'),
            headers: {
              'x-user-role': effectiveRole,
            },
          )
          .timeout(const Duration(seconds: 6));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[BackendService] deleteNotification error: $e');
      return false;
    }
  }

  /// Permanently clear ALL notifications from database for Admin & Agents (Admin only)
  Future<bool> clearAllNotifications() async {
    try {
      final effectiveRole = AuthService.instance.currentUser?.isAdmin == true ? 'admin' : 'sales_agent';
      final res = await http
          .delete(
            Uri.parse('$_baseUrl/notifications/clear-all'),
            headers: {
              'x-user-role': effectiveRole,
            },
          )
          .timeout(const Duration(seconds: 8));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[BackendService] clearAllNotifications error: $e');
      return false;
    }
  }

  /// Trigger a test notification to verify setup for Admin & Sales Agents
  Future<Map<String, dynamic>> sendTestNotification({
    String? customTitle,
    String? customBody,
    String role = 'both',
  }) async {
    try {
      final body = <String, dynamic>{'role': role};
      if (customTitle != null) body['customTitle'] = customTitle;
      if (customBody != null) body['customBody'] = customBody;

      final res = await http
          .post(
            Uri.parse('$_baseUrl/notifications/test'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 6));
      return jsonDecode(res.body);
    } catch (e) {
      debugPrint('[BackendService] sendTestNotification error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Allot lead to a specific sales agent and trigger targeted multi-device notification
  Future<Map<String, dynamic>> allotLead(
    String leadId, {
    required String assignedTo,
    String allottedBy = 'Admin',
  }) async {
    try {
      debugPrint('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
      debugPrint('[BackendService:allotLead] Alloting lead $leadId -> assignedTo: "$assignedTo" by "$allottedBy"');

      final res = await http
          .post(
            Uri.parse('$_baseUrl/leads/$leadId/allot'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'assignedTo': assignedTo,
              'allottedBy': allottedBy,
            }),
          )
          .timeout(const Duration(seconds: 8));

      debugPrint('[BackendService:allotLead] Status: ${res.statusCode}');
      debugPrint('[BackendService:allotLead] Body: ${res.body}');
      debugPrint('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');

      return jsonDecode(res.body);
    } catch (e) {
      debugPrint('❌ [BackendService:allotLead] Error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Bulk allot multiple leads to a sales agent and trigger a single consolidated notification
  Future<Map<String, dynamic>> bulkAllotLeads({
    required List<String> leadIds,
    required String assignedTo,
    String allottedBy = 'Admin',
  }) async {
    try {
      debugPrint('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
      debugPrint('[BackendService:bulkAllotLeads] Allotting ${leadIds.length} leads -> assignedTo: "$assignedTo" by "$allottedBy"');

      final res = await http
          .post(
            Uri.parse('$_baseUrl/leads/bulk-allot'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'leadIds': leadIds,
              'assignedTo': assignedTo,
              'allottedBy': allottedBy,
            }),
          )
          .timeout(const Duration(seconds: 12));

      debugPrint('[BackendService:bulkAllotLeads] Status: ${res.statusCode}');
      debugPrint('[BackendService:bulkAllotLeads] Body: ${res.body}');
      debugPrint('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');

      return jsonDecode(res.body);
    } catch (e) {
      debugPrint('❌ [BackendService:bulkAllotLeads] Error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Update the status of a lead and trigger high-priority alert to Admin
  Future<Map<String, dynamic>> updateLeadStatus({
    required String leadId,
    required String status,
    required String updatedBy,
    String? previousStatus,
    String note = '',
  }) async {
    try {
      debugPrint('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
      debugPrint('[BackendService:updateLeadStatus] Lead $leadId -> Status: "$status" by "$updatedBy" (Prev: "$previousStatus")');

      final res = await http
          .patch(
            Uri.parse('$_baseUrl/leads/$leadId/status'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'status': status,
              'updatedBy': updatedBy,
              'previousStatus': previousStatus,
              'note': note,
            }),
          )
          .timeout(const Duration(seconds: 8));

      debugPrint('[BackendService:updateLeadStatus] Status: ${res.statusCode}');
      debugPrint('[BackendService:updateLeadStatus] Body: ${res.body}');
      debugPrint('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');

      return jsonDecode(res.body);
    } catch (e) {
      debugPrint('❌ [BackendService:updateLeadStatus] Error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Add / update a note on a lead in Firebase Realtime Database & Backend
  Future<Map<String, dynamic>> addLeadNote({
    required String leadId,
    required String note,
    String author = 'Admin',
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();

    // 1. Direct atomic patch to Firebase Realtime Database
    try {
      final patchBody = {
        'leads/$leadId/note': note,
        'leads/$leadId/updatedAt': now,
      };
      await http
          .patch(
            Uri.parse('$_firebaseRtdbRoot/.json'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(patchBody),
          )
          .timeout(const Duration(seconds: 5));
      debugPrint('[BackendService:addLeadNote] 🔥 Updated note on Firebase RTDB for lead $leadId');
    } catch (e) {
      debugPrint('[BackendService:addLeadNote] ⚠️ Firebase RTDB direct patch note: $e');
    }

    // 2. Also notify Backend API
    try {
      final res = await http
          .patch(
            Uri.parse('$_baseUrl/leads/$leadId'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'note': note,
              'updatedBy': author,
              'updatedAt': now,
            }),
          )
          .timeout(const Duration(seconds: 5));
      return jsonDecode(res.body);
    } catch (_) {
      return {'success': true, 'note': note};
    }
  }

  /// Move a single lead to Recycle Bin (Direct Firebase RTDB atomic PATCH + Backend sync)
  /// Kept in bin for 30 days before permanent deletion.
  Future<Map<String, dynamic>> deleteLead(
    String leadId, {
    Map<String, dynamic>? leadData,
    String deletedBy = 'Admin',
  }) async {
    _deletedLeadIds.add(leadId);
    final now = DateTime.now().toUtc();
    final purgeAt = now.add(const Duration(days: 30));

    final binRecord = Map<String, dynamic>.from(leadData ?? {'id': leadId})
      ..addAll({
        'id': leadId,
        'deletedAt': now.toIso8601String(),
        'purgeAt': purgeAt.toIso8601String(),
        'deletedBy': deletedBy,
        'isDeleted': true,
      });

    // 1. Direct Atomic update to Firebase Realtime Database
    //    Atomically removes 'leads/$leadId' and sets 'leads_bin/$leadId'
    try {
      final patchBody = {
        'leads/$leadId': null,
        'leads_bin/$leadId': binRecord,
      };
      await http
          .patch(
            Uri.parse('$_firebaseRtdbRoot/.json'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(patchBody),
          )
          .timeout(const Duration(seconds: 5));
      debugPrint('[BackendService:deleteLead] 🔥 Atomically moved lead $leadId to Firebase RTDB leads_bin.');
    } catch (e) {
      debugPrint('[BackendService:deleteLead] ⚠️ Firebase RTDB direct patch note: $e');
    }

    // 2. Also notify Backend API (updates local_db.json & backend RTDB)
    try {
      final res = await http
          .delete(
            Uri.parse('$_baseUrl/leads/$leadId'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'deletedBy': deletedBy}),
          )
          .timeout(const Duration(seconds: 5));
      return jsonDecode(res.body);
    } catch (_) {
      return {'success': true, 'message': 'Lead moved to Recycle Bin (30-day retention)'};
    }
  }

  /// Bulk delete leads: Moves multiple leads to Recycle Bin (kept for 30 days)
  Future<Map<String, dynamic>> deleteLeadsBulk(
    List<String> leadIds, {
    List<Map<String, dynamic>>? leadsData,
    String deletedBy = 'Admin',
  }) async {
    if (leadIds.isEmpty) return {'success': true, 'deletedCount': 0};
    _deletedLeadIds.addAll(leadIds);

    final now = DateTime.now().toUtc();
    final purgeAt = now.add(const Duration(days: 30));

    // 1. Direct Atomic multi-path update to Firebase RTDB
    try {
      final patchBody = <String, dynamic>{};
      for (var i = 0; i < leadIds.length; i++) {
        final id = leadIds[i];
        final data = (leadsData != null && i < leadsData.length)
            ? leadsData[i]
            : {'id': id};
        final binRecord = Map<String, dynamic>.from(data)
          ..addAll({
            'id': id,
            'deletedAt': now.toIso8601String(),
            'purgeAt': purgeAt.toIso8601String(),
            'deletedBy': deletedBy,
            'isDeleted': true,
          });
        patchBody['leads/$id'] = null;
        patchBody['leads_bin/$id'] = binRecord;
      }

      await http
          .patch(
            Uri.parse('$_firebaseRtdbRoot/.json'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(patchBody),
          )
          .timeout(const Duration(seconds: 8));
      debugPrint('[BackendService:deleteLeadsBulk] 🔥 Atomically moved ${leadIds.length} leads to RTDB leads_bin.');
    } catch (e) {
      debugPrint('[BackendService:deleteLeadsBulk] ⚠️ Firebase RTDB patch note: $e');
    }

    // 2. Also notify Backend API
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/leads/bulk-delete'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'leadIds': leadIds, 'deletedBy': deletedBy}),
          )
          .timeout(const Duration(seconds: 8));
      return jsonDecode(res.body);
    } catch (_) {
      return {'success': true, 'deletedCount': leadIds.length};
    }
  }

  /// Delete leads by category: Moves all category leads to Recycle Bin (kept for 30 days)
  Future<Map<String, dynamic>> deleteLeadsByCategory(
    String category, {
    List<Map<String, dynamic>>? categoryLeads,
    String deletedBy = 'Admin',
  }) async {
    if (categoryLeads != null && categoryLeads.isNotEmpty) {
      final ids = categoryLeads
          .map((m) => m['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
      return await deleteLeadsBulk(ids, leadsData: categoryLeads, deletedBy: deletedBy);
    }

    // Fallback: Notify backend
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/leads/delete-by-category'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'category': category, 'deletedBy': deletedBy}),
          )
          .timeout(const Duration(seconds: 8));
      return jsonDecode(res.body);
    } catch (_) {
      return {'success': true, 'category': category};
    }
  }

  /// Fetch all leads currently in the Recycle Bin (auto-purging any older than 30 days)
  Future<List<Map<String, dynamic>>> getBinLeads() async {
    final binMap = <String, Map<String, dynamic>>{};
    final now = DateTime.now().toUtc();
    final expiredIds = <String>[];

    // 1. Fetch directly from Firebase RTDB leads_bin
    try {
      final res = await http
          .get(Uri.parse(_firebaseRtdbBinUrl))
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map<String, dynamic>) {
          data.forEach((k, v) {
            if (v is! Map) return;
            final map = Map<String, dynamic>.from(v);
            final id = map['id']?.toString() ?? k;
            map['id'] = id;

            // Check 30-day expiration
            final deletedAtStr = map['deletedAt']?.toString();
            final purgeAtStr = map['purgeAt']?.toString();
            bool isExpired = false;
            if (purgeAtStr != null) {
              final purgeAt = DateTime.tryParse(purgeAtStr);
              if (purgeAt != null && now.isAfter(purgeAt)) isExpired = true;
            } else if (deletedAtStr != null) {
              final deletedAt = DateTime.tryParse(deletedAtStr);
              if (deletedAt != null && now.difference(deletedAt).inDays >= 30) {
                isExpired = true;
              }
            }

            if (isExpired) {
              expiredIds.add(id);
            } else {
              binMap[id] = map;
            }
          });
        }
      }
    } catch (e) {
      debugPrint('[BackendService:getBinLeads] Firebase RTDB bin fetch note: $e');
    }

    // Auto-purge expired entries older than 30 days from RTDB
    if (expiredIds.isNotEmpty) {
      try {
        final purgePatch = <String, dynamic>{};
        for (final id in expiredIds) {
          purgePatch['leads_bin/$id'] = null;
        }
        http.patch(
          Uri.parse('$_firebaseRtdbRoot/.json'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(purgePatch),
        );
      } catch (_) {}
    }

    // 2. Also merge from Backend API
    try {
      final res = await http
          .get(Uri.parse('$_baseUrl/leads/bin'))
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        final list = json['data'] as List<dynamic>?;
        if (list != null) {
          for (final item in list) {
            if (item is Map) {
              final map = Map<String, dynamic>.from(item);
              final id = map['id']?.toString();
              if (id != null && !binMap.containsKey(id)) {
                binMap[id] = map;
              }
            }
          }
        }
      }
    } catch (_) {}

    final result = binMap.values.toList()
      ..sort((a, b) {
        final aTime = DateTime.tryParse(a['deletedAt']?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bTime = DateTime.tryParse(b['deletedAt']?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bTime.compareTo(aTime);
      });

    return result;
  }

  /// Restore a lead from Recycle Bin back to Active Leads
  Future<Map<String, dynamic>> restoreLeadFromBin(
    String leadId, {
    Map<String, dynamic>? leadData,
  }) async {
    _deletedLeadIds.remove(leadId);
    final restoredRecord = Map<String, dynamic>.from(leadData ?? {'id': leadId})
      ..remove('deletedAt')
      ..remove('purgeAt')
      ..remove('deletedBy')
      ..['isDeleted'] = false
      ..['status'] = 'newLead'
      ..['updatedAt'] = DateTime.now().toUtc().toIso8601String();

    // 1. Atomic restoration in Firebase RTDB
    try {
      final patchBody = {
        'leads_bin/$leadId': null,
        'leads/$leadId': restoredRecord,
      };
      await http
          .patch(
            Uri.parse('$_firebaseRtdbRoot/.json'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(patchBody),
          )
          .timeout(const Duration(seconds: 5));
      debugPrint('[BackendService:restoreLeadFromBin] 🔥 Restored lead $leadId to active leads');
    } catch (e) {
      debugPrint('[BackendService:restoreLeadFromBin] ⚠️ RTDB restore note: $e');
    }

    // 2. Also notify Backend API
    try {
      final res = await http
          .post(
            Uri.parse('$_baseUrl/leads/bin/$leadId/restore'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'id': leadId}),
          )
          .timeout(const Duration(seconds: 5));
      return jsonDecode(res.body);
    } catch (_) {
      return {'success': true, 'data': restoredRecord};
    }
  }

  /// Permanently delete a lead from Recycle Bin (before 30-day auto-purge)
  Future<Map<String, dynamic>> permanentDeleteFromBin(String leadId) async {
    // 1. Direct delete from Firebase RTDB
    try {
      await http
          .delete(Uri.parse('$_firebaseRtdbRoot/leads_bin/$leadId.json'))
          .timeout(const Duration(seconds: 5));
    } catch (_) {}

    // 2. Notify Backend API
    try {
      final res = await http
          .delete(Uri.parse('$_baseUrl/leads/bin/$leadId'))
          .timeout(const Duration(seconds: 5));
      return jsonDecode(res.body);
    } catch (_) {
      return {'success': true, 'id': leadId};
    }
  }

  /// Permanently empty the entire Recycle Bin
  Future<Map<String, dynamic>> emptyBin() async {
    try {
      await http
          .delete(Uri.parse(_firebaseRtdbBinUrl))
          .timeout(const Duration(seconds: 6));
    } catch (_) {}

    try {
      final res = await http
          .delete(Uri.parse('$_baseUrl/leads/bin'))
          .timeout(const Duration(seconds: 6));
      return jsonDecode(res.body);
    } catch (_) {
      return {'success': true};
    }
  }

  /// Register an FCM device token for push notifications (multi-device login support)
  Future<Map<String, dynamic>> registerFcmToken({
    required String userId,
    required String token,
    String role = 'sales_agent',
    String name = 'App User',
    String deviceName = 'Mobile App',
    String platform = 'android',
  }) async {
    try {
      debugPrint('[BackendService:registerFcmToken] Registering token for $name (ID: $userId, Role: $role, Device: $deviceName)...');

      final res = await http
          .post(
            Uri.parse('$_baseUrl/notifications/register-token'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'userId': userId,
              'token': token,
              'role': role,
              'name': name,
              'deviceName': deviceName,
              'platform': platform,
            }),
          )
          .timeout(const Duration(seconds: 6));

      debugPrint('[BackendService:registerFcmToken] Status: ${res.statusCode} | Response: ${res.body}');
      return jsonDecode(res.body);
    } catch (e) {
      debugPrint('❌ [BackendService:registerFcmToken] Error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Fetch live notification dispatch logs
  Future<List<Map<String, dynamic>>> getNotificationLogs({int limit = 50}) async {
    try {
      final res = await http
          .get(Uri.parse('$_baseUrl/notifications/logs?limit=$limit'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = data['data'] as List<dynamic>?;
        if (list != null) {
          return list.map((e) => Map<String, dynamic>.from(e)).toList();
        }
      }
    } catch (e) {
      debugPrint('❌ [BackendService:getNotificationLogs] Error: $e');
    }
    return [];
  }
}
