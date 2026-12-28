// What the app does when the server stops accepting its stored token, as it
// does once every sign-in is revoked: it forgets the token and the user id and
// opens its sign-in screen. And what every sign-in stores in their place.
//
// The API is `package:http`'s MockClient, so these cases run with no backend.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_red/api_service.dart';
import 'package:open_red/ibercivis_account.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'installed_version.dart';

void main() {
  late List<http.Request> sent;
  late int refusalsTold;

  setUp(() {
    installAsInPubspec();
    SharedPreferences.setMockInitialValues({'auth_token': 'old-token', 'auth_user_id': 7});
    sent = [];
    refusalsTold = 0;
    ApiService.onStoredTokenRefused = () => refusalsTold++;
  });

  /// Runs [body] against an API that answers every request with [answer].
  Future<T> against<T>(http.Response Function(http.Request) answer, Future<T> Function() body) {
    final client = MockClient((request) async {
      sent.add(request);
      return answer(request);
    });
    return http.runWithClient(body, () => client);
  }

  // The API answers in Spanish, whatever the language of the phone.
  http.Response invalidToken(http.Request _) =>
      http.Response(jsonEncode({'detail': 'Token no válido.'}), 401);

  test('a refused token is forgotten with the user id, and the app is told', () async {
    await against(invalidToken, () => ApiService().getMyTracks());

    expect(sent.last.headers['Authorization'], 'Token old-token');
    expect(await ApiService().getToken(), isNull);
    expect(await ApiService().getStoredUserId(), isNull);
    expect(refusalsTold, 1);
  });

  test('a refused upload forgets the token too', () async {
    await against(
      invalidToken,
      () => ApiService().createTrack(name: 'A drive'),
    );

    expect(await ApiService().getToken(), isNull);
    expect(refusalsTold, 1);
  });

  test('a refused token is kept while a recording is not saved, and forgotten afterwards', () async {
    var unsaved = true;
    bool hasUnsavedRecording() => unsaved;
    ApiService.unsavedRecordingChecks.add(hasUnsavedRecording);
    addTearDown(() => ApiService.unsavedRecordingChecks.remove(hasUnsavedRecording));

    await against(invalidToken, () => ApiService().getMyTracks());
    expect(await ApiService().getToken(), 'old-token');
    expect(await ApiService().getStoredUserId(), 7);
    expect(refusalsTold, 0);

    unsaved = false;
    await against(invalidToken, () => ApiService().getMyTracks());
    expect(await ApiService().getToken(), isNull);
    expect(refusalsTold, 1);
  });

  test('a track list refused during a recording asks to sign in, and reports no network error', () async {
    bool hasUnsavedRecording() => true;
    ApiService.unsavedRecordingChecks.add(hasUnsavedRecording);
    addTearDown(() => ApiService.unsavedRecordingChecks.remove(hasUnsavedRecording));

    final result = await against(invalidToken, () => ApiService().getTracks());

    expect(result, {'success': false, 'message': 'Unauthorized'});
    expect(await ApiService().getToken(), 'old-token');
  });

  test('a 403 refuses the request, not the token', () async {
    await against(
      (_) => http.Response(jsonEncode({'detail': 'You do not have permission.'}), 403),
      () => ApiService().getMyTracks(),
    );

    expect(await ApiService().getToken(), 'old-token');
    expect(refusalsTold, 0);
  });

  test('a late refusal of an old token signs out nobody who signed in since', () async {
    final client = MockClient((request) async {
      // Somebody signs in while this answer is on its way.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('auth_token', 'new-token');
      return invalidToken(request);
    });
    await http.runWithClient(() => ApiService().getMyTracks(), () => client);

    expect(await ApiService().getToken(), 'new-token');
    expect(refusalsTold, 0);
  });

  test('every sign-in replaces the user id with the one the server answers', () async {
    await against(
      (request) => request.url.path == '/dj-rest-auth/login/'
          ? http.Response(jsonEncode({'key': 'new-token'}), 200)
          : http.Response(jsonEncode({'pk': 12}), 200),
      () => ApiService().login('chiara@openred.invalid', 'a-password'),
    );

    expect(await ApiService().getToken(), 'new-token');
    expect(await ApiService().getStoredUserId(), 12);
  });

  test('a sign-in whose user id the server does not answer keeps no id at all', () async {
    await against(
      (request) => request.url.path == '/dj-rest-auth/login/'
          ? http.Response(jsonEncode({'key': 'new-token'}), 200)
          : http.Response('', 500),
      () => ApiService().login('chiara@openred.invalid', 'a-password'),
    );

    expect(await ApiService().getStoredUserId(), isNull);
  });

  group('at launch', () {
    test('a refused token starts signed out, and the splash opens the sign-in itself', () async {
      final signedIn = await against(invalidToken, () => ApiService().keepsStoredToken());

      expect(signedIn, isFalse);
      expect(await ApiService().getToken(), isNull);
      expect(refusalsTold, 0);
    });

    test('an accepted token starts signed in and refreshes the user id', () async {
      final signedIn = await against(
        (_) => http.Response(jsonEncode({'pk': 12}), 200),
        () => ApiService().keepsStoredToken(),
      );

      expect(signedIn, isTrue);
      expect(await ApiService().getStoredUserId(), 12);
    });

    test('no answer starts signed in, because recording needs no network', () async {
      final signedIn = await against(
        (_) => throw http.ClientException('no route to host'),
        () => ApiService().keepsStoredToken(),
      );

      expect(signedIn, isTrue);
      expect(await ApiService().getToken(), 'old-token');
      expect(await ApiService().getStoredUserId(), 7);
    });
  });

  group('the ways in the server reports open', () {
    const service = {'issuer': 'https://sign-in.openred.test/realms/a', 'client_id': 'openred'};

    Future<SignInOptions> answered(http.Response Function(http.Request) answer) =>
        against(answer, () => ApiService().signInOptions());

    test('only an Ibercivis account, and the service to open', () async {
      final options = await answered(
        (_) => http.Response(
          jsonEncode({'ibercivis_account_only': true, 'app_sign_in': service}), 200,
        ),
      );

      expect(options.ibercivisAccountOnly, isTrue);
      expect(options.ibercivisAccount?.issuer, 'https://sign-in.openred.test/realms/a');
      expect(options.ibercivisAccount?.clientId, 'openred');
      expect(sent.single.url.path, '/dj-rest-auth/sign-in-options/');
    });

    test("today's ways in, and the service for the people who test it", () async {
      final options = await answered(
        (_) => http.Response(
          jsonEncode({'ibercivis_account_only': false, 'app_sign_in': service}), 200,
        ),
      );

      expect(options.ibercivisAccountOnly, isFalse);
      expect(options.ibercivisAccount, isNotNull);
    });

    final showToday = <String, http.Response Function(http.Request)>{
      'a server without the route': (_) => http.Response('Not found', 404),
      'no answer': (_) => throw http.ClientException('no route to host'),
      'only an Ibercivis account, with no service to open': (_) => http.Response(
            jsonEncode({'ibercivis_account_only': true}), 200,
          ),
      'half a service': (_) => http.Response(
            jsonEncode({
              'ibercivis_account_only': true,
              'app_sign_in': {'issuer': '', 'client_id': 'openred'},
            }),
            200,
          ),
    };
    showToday.forEach((name, answer) {
      test("$name shows today's ways in", () async {
        final options = await answered(answer);

        expect(options.ibercivisAccountOnly, isFalse);
        expect(options.ibercivisAccount, isNull);
      });
    });
  });
}
