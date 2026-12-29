import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'config.dart';
import 'ibercivis_account.dart';

enum H3AggregationSource {
  radiation,
  lightPollution,
}

/// The server no longer accepts this build.
class RequiredUpdate {
  const RequiredUpdate({this.downloadPage});

  /// [address] is offered only when it is a web page.
  factory RequiredUpdate.at(Object? address) {
    final page = address is String ? Uri.tryParse(address) : null;
    return RequiredUpdate(downloadPage: page?.scheme == 'https' ? page : null);
  }

  /// Where to get a newer build, or null when the server names no usable page.
  final Uri? downloadPage;
}

/// The server answered 401. Told apart by the status, because the API writes
/// [detail] in Spanish.
class _TokenRefused implements Exception {
  const _TokenRefused(this.detail);

  final String detail;

  @override
  String toString() => 'Exception: $detail';
}

class ApiService {
  static String get baseUrl => Config.apiBaseUrl;
  static String get authBaseUrl => Config.authBaseUrl;

  static const String _prefsAuthTokenKey = 'auth_token';
  static const String _prefsAuthUserIdKey = 'auth_user_id';
  
  // Set to false to use real API
  static const bool useMockApi = false;

  /// `name` in pubspec.yaml, which the phone does not report.
  /// test/app_header_test.dart fails when the two differ.
  static const String _appName = 'open_red';

  /// The headers of every request to the API: [headers], and `X-Citsci-App`
  /// with the version installed on the phone. The API tells this build from
  /// older ones by it, because they send no such header.
  static Future<Map<String, String>> _apiHeaders([
    Map<String, String> headers = const {},
  ]) async {
    final installed = await PackageInfo.fromPlatform();
    return {
      ...headers,
      'X-Citsci-App': '$_appName/${installed.version}+${installed.buildNumber}',
    };
  }
  
  // Get stored auth token
  Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefsAuthTokenKey);
  }
  
  // Save auth token
  Future<void> saveToken(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsAuthTokenKey, token);
  }
  
  // Remove auth token (logout)
  Future<void> removeToken() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsAuthTokenKey);
    await prefs.remove(_prefsAuthUserIdKey);
  }

  Future<int?> getStoredUserId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_prefsAuthUserIdKey);
  }

  Future<void> saveUserId(int userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_prefsAuthUserIdKey, userId);
  }

  Future<void> removeUserId() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsAuthUserIdKey);
  }

  /// Called after the server refused the stored token and the app forgot it.
  /// The app root opens the sign-in screen from here. The tracks on the phone
  /// stay where they are, under the user id they were recorded for.
  static void Function()? onStoredTokenRefused;

  /// Each device page on screen adds a check that says whether it has recorded
  /// points that are in no file yet. Leaving the page loses them, and saving
  /// them needs the stored user id.
  static final Set<bool Function()> unsavedRecordingChecks = {};

  /// Keeps the token of a sign-in, and the user id the server answers for it.
  /// The id of an earlier sign-in is dropped first, so it never outlives the
  /// token it belonged to.
  Future<void> _keepSignIn(String token) async {
    await saveToken(token);
    await removeUserId();
    await getProfile();
  }

  /// [response] answered a request sent with `Token [token]`. A 401 there means
  /// the server no longer accepts that token, for example after it revoked
  /// every sign-in. A 403 is a refusal of the request, not of the token.
  ///
  /// The token is forgotten only while it is still the stored one: a late
  /// answer about an old token does not sign out whoever signed in since.
  ///
  /// It is also kept while a recording is not saved. The next request after the
  /// recording is saved or discarded is refused again, and forgets it then.
  Future<void> _forgetIfRefused(http.Response response, String token) async {
    if (response.statusCode != 401) return;
    if (await getToken() != token) return;
    if (unsavedRecordingChecks.any((hasUnsaved) => hasUnsaved())) return;
    await removeToken();
    onStoredTokenRefused?.call();
  }

  /// Whether the app can start signed in. False when no token is stored, or
  /// when the server refuses it. The splash forgets a refused token, and only
  /// if this build can go on: one that has to update keeps it. True when the
  /// server does not answer: the app starts as usual, because recording in the
  /// field needs no network.
  Future<bool> keepsStoredToken() async {
    final token = await getToken();
    if (token == null || token.isEmpty) return false;
    if (useMockApi) return true;
    try {
      final response = await http.get(
        Uri.parse('$authBaseUrl/dj-rest-auth/user/'),
        headers: await _apiHeaders({'Authorization': 'Token $token'}),
      ).timeout(const Duration(seconds: 5));
      if (response.statusCode == 401) return false;
      if (response.statusCode == 200) await _saveUserIdFrom(response.body);
      return true;
    } catch (_) {
      return true;
    }
  }

  Future<void> _saveUserIdFrom(String body) async {
    final data = jsonDecode(body);
    if (data is! Map) return;
    final idRaw = data['id'] ?? data['pk'];
    final id = (idRaw is int) ? idRaw : int.tryParse(idRaw?.toString() ?? '');
    if (id != null) await saveUserId(id);
  }

  /// Returns the stable backend user id for the currently logged-in user.
  /// Uses a cached value when possible; falls back to `getProfile()`.
  Future<int?> getCurrentUserId({bool refresh = false}) async {
    print('[ApiService.getCurrentUserId] Starting (refresh: $refresh)');
    
    if (!refresh) {
      final cached = await getStoredUserId();
      print('[ApiService.getCurrentUserId] Cached user ID: $cached');
      if (cached != null) return cached;
    }

    print('[ApiService.getCurrentUserId] Calling getProfile()...');
    final profile = await getProfile();
    print('[ApiService.getCurrentUserId] getProfile result: $profile');
    
    if (profile['success'] == true) {
      final user = profile['user'];
      if (user is Map) {
        final idRaw = user['id'] ?? user['pk'];
        final id = (idRaw is int) ? idRaw : int.tryParse(idRaw?.toString() ?? '');
        print('[ApiService.getCurrentUserId] Extracted user ID: $id');
        if (id != null) {
          await saveUserId(id);
          return id;
        }
      }
    }

    print('[ApiService.getCurrentUserId] Returning null');
    return null;
  }

  Future<http.Response> _authorizedGet(Uri uri, {required String token}) async {
    Future<http.Response> doGet(String authorizationHeader) async {
      return http.get(
        uri,
        headers: await _apiHeaders({
          'Content-Type': 'application/json',
          'Authorization': authorizationHeader,
        }),
      ).timeout(const Duration(seconds: 15));
    }

    try {
      // Prefer Bearer auth (matches the curl example)
      var response = await doGet('Bearer $token');
      if (response.statusCode == 401 || response.statusCode == 403) {
        response = await doGet('Token $token');
        await _forgetIfRefused(response, token);
      }
      return response;
    } catch (e) {
      // Si hay timeout u otro error de red, lanzar para que el caller lo maneje
      rethrow;
    }
  }

  Future<http.Response> _authorizedDelete(Uri uri, {required String token}) async {
    Future<http.Response> doDelete(String authorizationHeader) async {
      return http.delete(
        uri,
        headers: await _apiHeaders({
          'Content-Type': 'application/json',
          'Authorization': authorizationHeader,
        }),
      ).timeout(const Duration(seconds: 15));
    }

    // Prefer Bearer auth (matches the curl example)
    var response = await doDelete('Bearer $token');
    if (response.statusCode == 401 || response.statusCode == 403) {
      response = await doDelete('Token $token');
      await _forgetIfRefused(response, token);
    }
    return response;
  }

  Map<String, dynamic> _decodeMapOrDetail(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return {'detail': decoded.toString()};
    } catch (_) {
      return {'detail': body};
    }
  }

  Future<List<dynamic>> _fetchAllPages({
    required Uri initialUri,
    required String token,
  }) async {
    final items = <dynamic>[];
    Uri? uri = initialUri;

    while (uri != null) {
      final response = await _authorizedGet(uri, token: token);
      if (response.statusCode != 200) {
        final data = _decodeMapOrDetail(response.body);
        final detail = '${data['detail'] ?? 'Request failed (${response.statusCode})'}';
        if (response.statusCode == 401) throw _TokenRefused(detail);
        throw Exception(detail);
      }

      final decoded = jsonDecode(response.body);
      if (decoded is List) {
        items.addAll(decoded);
        break;
      }

      if (decoded is Map) {
        final m = Map<String, dynamic>.from(decoded);
        final results = m['results'];
        if (results is List) {
          items.addAll(results);
        }

        final next = m['next'];
        if (next is String && next.trim().isNotEmpty) {
          uri = Uri.parse(next);
          continue;
        }
        break;
      }

      break;
    }

    return items;
  }
  
  // Check if user is logged in
  Future<bool> isLoggedIn() async {
    final token = await getToken();
    final result = token != null && token.isNotEmpty;
    print('ApiService.isLoggedIn() - token: ${token?.substring(0, 10)}..., result: $result');
    return result;
  }
  
  /// The ways in the server reports open. When the server does not answer, or
  /// has no such route, they are the ones the app has always shown.
  Future<SignInOptions> signInOptions() async {
    if (useMockApi) return SignInOptions.ownWaysIn;
    try {
      final response = await http
          .get(
            Uri.parse('$authBaseUrl/dj-rest-auth/sign-in-options/'),
            headers: await _apiHeaders(),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return SignInOptions.ownWaysIn;
      return SignInOptions.fromJson(jsonDecode(response.body) as Map);
    } catch (_) {
      return SignInOptions.ownWaysIn;
    }
  }

  /// The update this build needs before the server accepts it, or null when it
  /// needs none. Null too when the server does not answer or has no such route:
  /// the app starts as usual, because recording in the field needs no network.
  Future<RequiredUpdate?> requiredUpdate() async {
    if (useMockApi) return null;
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrl/minimum-app-build/'),
            headers: await _apiHeaders(),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return null;
      final answer = jsonDecode(response.body) as Map;
      final installed = int.parse((await PackageInfo.fromPlatform()).buildNumber);
      if (installed >= (answer['minimum_build'] as int)) return null;
      return RequiredUpdate.at(answer['download_url']);
    } catch (_) {
      return null;
    }
  }

  // Login user
  Future<Map<String, dynamic>> login(String email, String password) async {
    if (useMockApi) {
      // Mock API response
      await Future.delayed(const Duration(seconds: 1));
      
      // Simulate login validation
      if (email.isNotEmpty && password.length >= 6) {
        final mockToken = 'mock_token_${DateTime.now().millisecondsSinceEpoch}';
        await saveToken(mockToken);
        
        return {
          'success': true,
          'token': mockToken,
          'user': {
            'id': 1,
            'name': 'Test User',
            'email': email,
          }
        };
      } else {
        return {
          'success': false,
          'message': 'Invalid credentials'
        };
      }
    }
    
    // Real API call
    try {
      final response = await http.post(
        Uri.parse('$authBaseUrl/dj-rest-auth/login/'),
        headers: await _apiHeaders({'Content-Type': 'application/json'}),
        body: jsonEncode({
          'email': email,
          'password': password,
        }),
      ).timeout(const Duration(seconds: 15));
      
      final data = jsonDecode(response.body);
      
      if (response.statusCode == 200) {
        // dj-rest-auth returns token in 'key' field
        final token = data['key'] ?? data['token'];
        if (token != null) {
          await _keepSignIn(token);
          return {'success': true, 'token': token, 'user': data['user']};
        }
      }
      
      return {
        'success': false,
        'message': data['non_field_errors']?[0] ?? data['detail'] ?? 'Login failed'
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: $e'
      };
    }
  }

  // Login/register using Google OAuth access token (dj-rest-auth + allauth)
  // POST /dj-rest-auth/google/ { "access_token": "ya29..." }
  // Successful response: { "key": "...", "user": { ... } }
  Future<Map<String, dynamic>> loginWithGoogleAccessToken(String accessToken) async {
    if (useMockApi) {
      await Future.delayed(const Duration(seconds: 1));
      final mockToken = 'mock_google_token_${DateTime.now().millisecondsSinceEpoch}';
      await saveToken(mockToken);
      return {
        'success': true,
        'token': mockToken,
        'user': {
          'id': 1,
          'email': 'test@example.com',
          'username': 'test_example_com',
        },
      };
    }

    try {
      final response = await http.post(
        Uri.parse('$authBaseUrl/dj-rest-auth/google/'),
        headers: await _apiHeaders({'Content-Type': 'application/json'}),
        body: jsonEncode({'access_token': accessToken}),
      ).timeout(const Duration(seconds: 15));

      final data = jsonDecode(response.body);

      if (response.statusCode == 200) {
        final token = data['key'] ?? data['token'];
        if (token != null) {
          await _keepSignIn(token);
          return {'success': true, 'token': token, 'user': data['user']};
        }
        return {
          'success': false,
          'message': 'Login succeeded but no token returned',
        };
      }

      return {
        'success': false,
        'message': data is Map
            ? (data['non_field_errors']?[0] ?? data['detail'] ?? 'Google login failed')
            : 'Google login failed',
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: $e',
      };
    }
  }

  /// Signs in with an Ibercivis account and has the backend redeem the code.
  ///
  /// The browser's half is `ibercivis_account.dart`; this is the API's half. What
  /// comes back is the same `key` `login` above stores, and no token from the
  /// service passes through here.
  ///
  /// Returns `null` when signed in, or an [IbercivisSignInFailure] which the
  /// login screens turn into a message in the person's language.
  ///
  /// [confirmOffer] answers an [IbercivisAccountOffer], if the backend makes
  /// one, and an account is linked or created only if it answers true.
  Future<IbercivisSignInFailure?> loginWithIbercivisAccount(
    IbercivisAccountService service, {
    required ConfirmIbercivisAccountOffer confirmOffer,
  }) async {
    final IbercivisAccountCode signIn;
    try {
      signIn = await startIbercivisAccountSignIn(service);
    } on IbercivisAccountCancelled {
      return IbercivisSignInFailure.cancelled;
    } catch (e) {
      debugPrint('Ibercivis account authorization failed: $e');
      return IbercivisSignInFailure.failed;
    }
    return redeemIbercivisAccountCode(signIn, confirmOffer: confirmOffer);
  }

  /// The backend's half of [loginWithIbercivisAccount], from the code onwards.
  Future<IbercivisSignInFailure?> redeemIbercivisAccountCode(
    IbercivisAccountCode signIn, {
    required ConfirmIbercivisAccountOffer confirmOffer,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$authBaseUrl/dj-rest-auth/ibercivis/'),
        headers: await _apiHeaders({'Content-Type': 'application/json'}),
        body: jsonEncode({
          'code': signIn.code,
          'code_verifier': signIn.codeVerifier,
          // Named, because the backend serves more than one callback.
          'redirect_uri': signIn.redirectUri,
        }),
      ).timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        return await _keepIbercivisToken(response);
      }

      if (response.statusCode == 202) {
        final body = _decodeMapOrDetail(response.body);
        final email = body['email'] as String;
        final newAccountTicket = body['new_account_ticket'];
        final offer = newAccountTicket is String
            ? IbercivisNewAccountOffer(ticket: newAccountTicket, email: email)
            : IbercivisAccountLinkOffer(linkTicket: body['link_ticket'] as String, email: email);
        final (path, answer, declined) = switch (offer) {
          IbercivisAccountLinkOffer() => (
            'link',
            {'link_ticket': offer.linkTicket, 'wording': ibercivisAccountLinkWording},
            IbercivisSignInFailure.declined,
          ),
          IbercivisNewAccountOffer() => (
            'new-account',
            {'new_account_ticket': offer.ticket, 'wording': ibercivisNewAccountWording},
            IbercivisSignInFailure.newAccountDeclined,
          ),
        };
        if (!await confirmOffer(offer)) return declined;
        final accepted = await http.post(
          Uri.parse('$authBaseUrl/dj-rest-auth/ibercivis/$path/'),
          headers: await _apiHeaders({'Content-Type': 'application/json'}),
          body: jsonEncode(answer),
        ).timeout(const Duration(seconds: 15));
        if (accepted.statusCode == 200) return await _keepIbercivisToken(accepted);
        debugPrint('Ibercivis account acceptance refused: ${accepted.statusCode} ${accepted.body}');
        return IbercivisSignInFailure.failed;
      }

      // The backend refuses an address an account here already holds, and says
      // so under `email`, which nothing posted above carries. So this refusal is
      // told apart by where it arrives rather than by the words it arrives in.
      if (response.statusCode == 400 &&
          _decodeMapOrDetail(response.body)['email'] != null) {
        return IbercivisSignInFailure.emailInUse;
      }

      debugPrint('Ibercivis account login error: ${response.statusCode} ${response.body}');
      return IbercivisSignInFailure.failed;
    } catch (e) {
      debugPrint('Ibercivis account login exception: $e');
      return IbercivisSignInFailure.failed;
    }
  }

  Future<IbercivisSignInFailure?> _keepIbercivisToken(http.Response response) async {
    final token = _decodeMapOrDetail(response.body)['key'];
    if (token is String && token.isNotEmpty) {
      await _keepSignIn(token);
      return null;
    }
    debugPrint('Ibercivis account sign-in answered without a token');
    return IbercivisSignInFailure.failed;
  }

  // Register new user
  Future<Map<String, dynamic>> register(
    String name,
    String email,
    String password,
  ) async {
    if (useMockApi) {
      // Mock API response
      await Future.delayed(const Duration(seconds: 1));
      
      // Simulate registration validation
      if (name.isNotEmpty && email.contains('@') && password.length >= 6) {
        final mockToken = 'mock_token_${DateTime.now().millisecondsSinceEpoch}';
        await saveToken(mockToken);
        
        return {
          'success': true,
          'token': mockToken,
          'user': {
            'id': DateTime.now().millisecondsSinceEpoch,
            'name': name,
            'email': email,
          }
        };
      } else {
        return {
          'success': false,
          'message': 'Invalid registration data'
        };
      }
    }
    
    // Real API call
    try {
      final response = await http.post(
        Uri.parse('$authBaseUrl/dj-rest-auth/registration/'),
        headers: await _apiHeaders({'Content-Type': 'application/json'}),
        body: jsonEncode({
          'username': email.split('@')[0], // Use email prefix as username
          'email': email,
          'password1': password,
          'password2': password,
        }),
      ).timeout(const Duration(seconds: 15));
      
      final data = jsonDecode(response.body);
      
      print('Register response status: ${response.statusCode}');
      print('Register response body: $data');
      
      if (response.statusCode == 201 || response.statusCode == 200) {
        final token = data['key'] ?? data['token'] ?? data['access_token'];
        if (token != null) {
          await _keepSignIn(token);
          return {'success': true, 'token': token, 'user': data['user']};
        } else {
          // Success but no token - might need verification
          return {
            'success': true,
            'message': data['detail'] ?? 'Registration successful',
            'user': data['user']
          };
        }
      }
      
      // Handle validation errors
      String errorMessage = 'Registration failed';
      if (data['email'] != null) {
        errorMessage = data['email'][0];
      } else if (data['password1'] != null) {
        errorMessage = data['password1'][0];
      } else if (data['username'] != null) {
        errorMessage = data['username'][0];
      } else if (data['non_field_errors'] != null) {
        errorMessage = data['non_field_errors'][0];
      }
      
      return {
        'success': false,
        'message': errorMessage
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: $e'
      };
    }
  }
  
  // Get user profile
  Future<Map<String, dynamic>> getProfile() async {
    final token = await getToken();
    
    if (token == null) {
      return {
        'success': false,
        'message': 'Not authenticated'
      };
    }
    
    if (useMockApi) {
      // Mock API response
      await Future.delayed(const Duration(milliseconds: 500));
      
      return {
        'success': true,
        'user': {
          'id': 1,
          'name': 'Test User',
          'email': 'test@example.com',
          'created_at': '2025-01-01',
        }
      };
    }
    
    // Real API call
    try {
      final uri = Uri.parse('$authBaseUrl/dj-rest-auth/user/');
      final response = await _authorizedGet(uri, token: token);

      final data = jsonDecode(response.body);

      if (response.statusCode == 200) {
        if (data is Map) {
          final idRaw = data['id'] ?? data['pk'];
          final id = (idRaw is int) ? idRaw : int.tryParse(idRaw?.toString() ?? '');
          if (id != null) {
            await saveUserId(id);
          }
        }
        return {'success': true, 'user': data};
      }

      final message = (data is Map)
          ? (data['detail'] ?? data['message'] ?? 'Failed to fetch profile')
          : 'Failed to fetch profile';
      return {
        'success': false,
        'message': message,
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: $e'
      };
    }
  }
  
  // Get user's tracks
  Future<Map<String, dynamic>> getMyTracks() async {
    final token = await getToken();
    
    if (token == null) {
      return {
        'success': false,
        'message': 'Not authenticated'
      };
    }
    
    try {
      final items = await _fetchAllPages(
        initialUri: Uri.parse('$baseUrl/tracks/my_tracks/'),
        token: token,
      );
      return {
        'success': true,
        'tracks': items,
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: $e'
      };
    }
  }

  // Get tracks (preferred). Falls back to /tracks/my_tracks/ if /tracks/ isn't available.
  Future<Map<String, dynamic>> getTracks() async {
    final token = await getToken();

    if (token == null) {
      return {
        'success': false,
        'message': 'Not authenticated'
      };
    }

    try {
      try {
        final items = await _fetchAllPages(
          initialUri: Uri.parse('$baseUrl/tracks/'),
          token: token,
        );
        return {'success': true, 'tracks': items};
      } catch (e) {
        // Don't retry on auth errors — my_tracks/ will fail the same way.
        if (e is _TokenRefused) rethrow;
        final items = await _fetchAllPages(
          initialUri: Uri.parse('$baseUrl/tracks/my_tracks/'),
          token: token,
        );
        return {'success': true, 'tracks': items};
      }
    } catch (e) {
      if (e is _TokenRefused) {
        return {'success': false, 'message': 'Unauthorized'};
      }
      return {'success': false, 'message': 'Network error: $e'};
    }
  }

  Future<Map<String, dynamic>> deleteTrack(int trackId) async {
    final token = await getToken();

    if (token == null) {
      return {
        'success': false,
        'message': 'Not authenticated'
      };
    }

    try {
      final response = await _authorizedDelete(
        Uri.parse('$baseUrl/tracks/$trackId/'),
        token: token,
      );

      // DRF typically returns 204 No Content on delete.
      if (response.statusCode == 204 || response.statusCode == 200) {
        return {
          'success': true,
        };
      }

      final data = _decodeMapOrDetail(response.body);
      return {
        'success': false,
        'message': data['detail'] ?? 'Failed to delete track',
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: $e'
      };
    }
  }

  // Get available missions (used when saving/syncing local tracks)
  // List missions in a project: GET /api/projects/{project_id}/missions/
  Future<Map<String, dynamic>> getMissions({required int projectId}) async {
    final token = await getToken();

    if (token == null) {
      return {
        'success': false,
        'message': 'Not authenticated'
      };
    }

    try {
      final uri = Uri.parse('$baseUrl/projects/$projectId/missions/');
      final response = await _authorizedGet(uri, token: token);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final List missions;
        if (data is List) {
          missions = data;
        } else if (data is Map && data['results'] is List) {
          missions = data['results'] as List;
        } else {
          missions = const [];
        }
        return {
          'success': true,
          'missions': missions,
        };
      } else {
        final data = _decodeMapOrDetail(response.body);
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': (data['detail'] ?? data['message'] ?? 'Failed to fetch missions').toString(),
        };
      }
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: $e'
      };
    }
  }

  // Get campaigns filtered by mission + project
  Future<Map<String, dynamic>> getCampaigns({
    required int missionId,
  }) async {
    final token = await getToken();

    if (token == null) {
      return {
        'success': false,
        'message': 'Not authenticated'
      };
    }

    try {
      final uri = Uri.parse('$baseUrl/missions/$missionId/campaigns/');

      final response = await _authorizedGet(uri, token: token);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final List campaigns;
        if (data is List) {
          campaigns = data;
        } else if (data is Map && data['results'] is List) {
          campaigns = data['results'] as List;
        } else {
          campaigns = const [];
        }
        return {
          'success': true,
          'campaigns': campaigns,
        };
      } else {
        final data = _decodeMapOrDetail(response.body);
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': (data['detail'] ?? data['message'] ?? 'Failed to fetch campaigns').toString(),
        };
      }
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: $e'
      };
    }
  }
  
  // Get radiation measurements for a track
  Future<Map<String, dynamic>> getTrackMeasurements(int trackId) async {
    final token = await getToken();
    
    if (token == null) {
      return {
        'success': false,
        'message': 'Not authenticated'
      };
    }
    
    try {
      final items = await _fetchAllPages(
        initialUri: Uri.parse('$baseUrl/radiation-measurements/?track=$trackId'),
        token: token,
      );
      return {
        'success': true,
        'measurements': items,
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: $e'
      };
    }
  }

  /// Downloads the raw JSON file for a light track from the given [fileUrl].
  /// Returns the decoded list of measurement maps on success.
  Future<Map<String, dynamic>> getLightTrackFile(String fileUrl) async {
    final token = await getToken();
    if (token == null) {
      return {'success': false, 'message': 'Not authenticated'};
    }
    try {
      final response = await _authorizedGet(Uri.parse(fileUrl), token: token);
      if (response.statusCode != 200) {
        return {'success': false, 'message': 'HTTP ${response.statusCode}'};
      }
      final decoded = jsonDecode(response.body);
      final List<dynamic> items;
      if (decoded is List) {
        items = decoded;
      } else if (decoded is Map) {
        final results = decoded['results'] ?? decoded['measurements'] ?? decoded['points'];
        items = results is List ? results : [];
      } else {
        items = [];
      }
      return {'success': true, 'measurements': items};
    } catch (e) {
      return {'success': false, 'message': 'Network error: $e'};
    }
  }

  /// Backend data source for H3 aggregation.
  ///
  /// - [H3AggregationSource.radiation] uses `/api/radiation-measurements/h3-aggregation-vertex/`
  /// - [H3AggregationSource.lightPollution] uses `/api/light-pollution-measurements/h3-aggregation-vertex/`
  ///
  /// Both are queried with the same bounding-box + resolution parameters.
  /// Some sources may ignore optional params like `measurementType`.
  ///
  /// Note: declared inside this file so callers can use a typed selector.
  static const _h3SourceRadiationPath = 'radiation-measurements';
  static const _h3SourceLightPath = 'light-pollution-measurements';

  static String _h3PathForSource(H3AggregationSource source) {
    switch (source) {
      case H3AggregationSource.radiation:
        return _h3SourceRadiationPath;
      case H3AggregationSource.lightPollution:
        return _h3SourceLightPath;
    }
  }

  /// Fetch H3 aggregation (hexagons) for a given source.
  ///
  /// Endpoint (radiation example):
  /// `/api/radiation-measurements/h3-aggregation-vertex/?resolution=..&project=..&measurementType=..&north=..&south=..&east=..&west=..`
  ///
  /// Endpoint (light pollution):
  /// `/api/light-pollution-measurements/h3-aggregation-vertex/?resolution=..&project=..&north=..&south=..&east=..&west=..`
  ///
  /// This method returns the decoded JSON payload as `data` and leaves
  /// interpretation of the response shape to callers.
  Future<Map<String, dynamic>> getH3Aggregation({
    required H3AggregationSource source,
    required int resolution,
    required int projectId,
    String? measurementType,
    required double north,
    required double south,
    required double east,
    required double west,
  }) async {
    try {
      final queryParameters = <String, String>{
        'resolution': resolution.toString(),
        'project': projectId.toString(),
        'north': north.toString(),
        'south': south.toString(),
        'east': east.toString(),
        'west': west.toString(),
      };

      final mt = measurementType?.trim();
      if (mt != null && mt.isNotEmpty) {
        queryParameters['measurementType'] = mt;
      }

      final path = _h3PathForSource(source);
      final uri = Uri.parse('$baseUrl/$path/h3-aggregation-vertex/').replace(
        queryParameters: queryParameters,
      );

      final token = await getToken();
      final http.Response response;
      if (token != null && token.isNotEmpty) {
        response = await _authorizedGet(uri, token: token);
      } else {
        response = await http.get(
          uri,
          headers: await _apiHeaders({'Content-Type': 'application/json'}),
        ).timeout(const Duration(seconds: 15));
      }

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        return {
          'success': true,
          'data': decoded,
        };
      }

      final detail = _decodeMapOrDetail(response.body)['detail'];
      return {
        'success': false,
        'message': detail?.toString() ?? 'Failed to fetch h3 aggregation (${response.statusCode})',
        'statusCode': response.statusCode,
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: $e',
      };
    }
  }

  // Create a new track (used for syncing local tracks)
  Future<Map<String, dynamic>> createTrack({
    required String name,
    DateTime? startedAt,
    DateTime? endedAt,
    int? campaignId,
  }) async {
    final token = await getToken();

    if (token == null) {
      return {
        'success': false,
        'message': 'Not authenticated'
      };
    }

    try {
      final body = <String, dynamic>{
        'name': name,
      };

      if (campaignId != null) {
        body['campaign'] = campaignId;
      }

      // These field names match typical REST patterns; if the server uses
      // different names it will return a validation error which we surface.
      if (startedAt != null) {
        body['start_time'] = startedAt.toUtc().toIso8601String();
      }
      if (endedAt != null) {
        body['end_time'] = endedAt.toUtc().toIso8601String();
      }

      final response = await http.post(
        Uri.parse('$baseUrl/tracks/'),
        headers: await _apiHeaders({
          'Content-Type': 'application/json',
          'Authorization': 'Token $token',
        }),
        body: jsonEncode(body),
      ).timeout(const Duration(seconds: 15));
      await _forgetIfRefused(response, token);

      final data = jsonDecode(response.body);
      if (response.statusCode == 201 || response.statusCode == 200) {
        return {
          'success': true,
          'track': data,
        };
      }

      return {
        'success': false,
        'message': data is Map
            ? (data['detail']?.toString() ?? data.toString())
            : 'Failed to create track',
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: $e'
      };
    }
  }

  // Upload one radiation measurement
  Future<Map<String, dynamic>> createRadiationMeasurement({
    required int trackId,
    required Map<String, dynamic> measurement,
  }) async {
    final token = await getToken();

    if (token == null) {
      return {
        'success': false,
        'message': 'Not authenticated'
      };
    }

    try {
      final payload = <String, dynamic>{
        ...measurement,
        // Many APIs use `track` as FK field.
        'track': trackId,
      };

      final response = await http.post(
        Uri.parse('$baseUrl/radiation-measurements/'),
        headers: await _apiHeaders({
          'Content-Type': 'application/json',
          'Authorization': 'Token $token',
        }),
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 15));
      await _forgetIfRefused(response, token);

      final data = jsonDecode(response.body);
      if (response.statusCode == 201 || response.statusCode == 200) {
        return {
          'success': true,
          'measurement': data,
        };
      }

      return {
        'success': false,
        'message': data is Map
            ? (data['detail']?.toString() ?? data.toString())
            : 'Failed to create measurement',
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: $e'
      };
    }
  }

  // Upload a full track as JSON (single request)
  // POST /api/tracks/upload_json/ (expects Authorization: Bearer <token> per spec)
  // We also fall back to Token auth for compatibility with dj-rest-auth TokenAuthentication.
  Future<Map<String, dynamic>> uploadTrackJson({
    required Map<String, dynamic> trackJson,
  }) async {
    final token = await getToken();

    if (token == null) {
      return {
        'success': false,
        'message': 'Not authenticated',
      };
    }

    Future<http.Response> doPost(String authorizationHeader) async {
      return http.post(
        Uri.parse('$baseUrl/tracks/upload_json/'),
        headers: await _apiHeaders({
          'Content-Type': 'application/json',
          'Authorization': authorizationHeader,
        }),
        body: jsonEncode(trackJson),
      ).timeout(const Duration(seconds: 15));
    }

    Map<String, dynamic> decodeBody(String body) {
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
        return {'detail': decoded.toString()};
      } catch (_) {
        return {'detail': body};
      }
    }

    String extractErrorMessage(Map<String, dynamic> data) {
      // Common DRF/dj-rest-auth shapes.
      final nonField = data['non_field_errors'];
      if (nonField is List && nonField.isNotEmpty) {
        return nonField.first.toString();
      }

      final campaignPassword = data['campaign_password'] ?? data['campaignPassword'];
      if (campaignPassword is List && campaignPassword.isNotEmpty) {
        return campaignPassword.first.toString();
      }

      final detail = data['detail'];
      if (detail != null) return detail.toString();

      // Fallback: first stringy field.
      for (final entry in data.entries) {
        final v = entry.value;
        if (v is String && v.trim().isNotEmpty) return v;
        if (v is List && v.isNotEmpty) return v.first.toString();
      }

      return data.toString();
    }

    try {
      // Prefer Bearer auth (matches provided curl example)
      var response = await doPost('Bearer $token');
      var data = decodeBody(response.body);

      // Fallback to Token auth if server rejects Bearer.
      if (response.statusCode == 401 || response.statusCode == 403) {
        response = await doPost('Token $token');
        data = decodeBody(response.body);
        await _forgetIfRefused(response, token);
      }

      // Some backends enqueue processing and respond with 202 Accepted.
      if (response.statusCode == 200 || response.statusCode == 201 || response.statusCode == 202) {
        return {
          'success': true,
          'track': data,
        };
      }

      return {
        'success': false,
        'message': extractErrorMessage(data),
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Network error: $e',
      };
    }
  }
  
  // Logout user
  Future<void> logout() async {
    await removeToken();
  }
}
