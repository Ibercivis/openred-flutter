// Every request to the API names the app and its installed version in
// `X-Citsci-App`, as `<name>/<version>`, with the name and the version of
// pubspec.yaml. Signed in or not.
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
  final pubspec = readPubspec();
  final header = '${pubspec.name}/${pubspec.version}';
  final api = ApiService();
  late List<http.Request> sent;

  setUp(() {
    installAsInPubspec();
    sent = [];
  });

  /// Answers like an API that ignores `Bearer`, as OpenRed's does, so the
  /// requests that try `Bearer` first send their second try too.
  http.Response answer(http.Request request) {
    if (request.headers['Authorization']?.startsWith('Bearer ') ?? false) {
      return http.Response(jsonEncode({'detail': 'Invalid token.'}), 401);
    }
    if (request.url.path == '/dj-rest-auth/ibercivis/') {
      return http.Response(
        jsonEncode({'link_ticket': 'one-answer', 'email': 'veteran@openred.invalid'}),
        202,
      );
    }
    return http.Response(jsonEncode({'key': 'new-token', 'pk': 12}), 200);
  }

  /// Runs [call], and checks that it sent at least one request and that each
  /// one carried the header.
  Future<void> expectHeaderOnEveryRequest(Future<Object?> Function() call) async {
    final client = MockClient((request) async {
      sent.add(request);
      return answer(request);
    });
    await http.runWithClient(call, () => client);

    expect(sent, isNotEmpty);
    for (final request in sent) {
      expect(
        request.headers['X-Citsci-App'],
        header,
        reason: '${request.method} ${request.url.path}',
      );
    }
  }

  group('signed out', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    final calls = <String, Future<Object?> Function()>{
      'the ways in the server reports open': () => api.signInOptions(),
      'the oldest build the server accepts': () => api.requiredUpdate(),
      'password sign-in': () => api.login('chiara@openred.invalid', 'a-password'),
      'Google sign-in': () => api.loginWithGoogleAccessToken('a-google-access-token'),
      'Ibercivis account sign-in, and linking the account': () =>
          api.redeemIbercivisAccountCode(
            const IbercivisAccountCode(
              code: 'an-authorization-code',
              codeVerifier: 'the-verifier',
              redirectUri: ibercivisAccountRedirectUri,
            ),
            confirmOffer: (_) async => true,
          ),
      'sign-up': () => api.register('Chiara', 'chiara@openred.invalid', 'a-password'),
      'the map': () => api.getH3Aggregation(
            source: H3AggregationSource.radiation,
            resolution: 6,
            projectId: 1,
            north: 43.8,
            south: 36.0,
            east: 3.3,
            west: -9.3,
          ),
    };
    calls.forEach((name, call) => test(name, () => expectHeaderOnEveryRequest(call)));

    test('a sign-in sends it on the profile request that follows', () async {
      await expectHeaderOnEveryRequest(
        () => api.login('chiara@openred.invalid', 'a-password'),
      );

      expect(sent.map((r) => r.url.path), contains('/dj-rest-auth/user/'));
    });
  });

  group('signed in', () {
    setUp(() => SharedPreferences.setMockInitialValues({'auth_token': 'old-token'}));

    final calls = <String, Future<Object?> Function()>{
      'the stored token at launch': () => api.keepsStoredToken(),
      'the profile': () => api.getProfile(),
      'the tracks': () => api.getTracks(),
      'my tracks': () => api.getMyTracks(),
      'deleting a track': () => api.deleteTrack(1),
      'the missions': () => api.getMissions(projectId: 1),
      'the campaigns': () => api.getCampaigns(missionId: 1),
      "a track's measurements": () => api.getTrackMeasurements(1),
      "a light track's file": () =>
          api.getLightTrackFile('http://openred-api.localtest.me:8080/media/track.json'),
      'the map': () => api.getH3Aggregation(
            source: H3AggregationSource.lightPollution,
            resolution: 6,
            projectId: 2,
            north: 43.8,
            south: 36.0,
            east: 3.3,
            west: -9.3,
          ),
      'creating a track': () => api.createTrack(name: 'A drive'),
      'uploading a measurement': () =>
          api.createRadiationMeasurement(trackId: 1, measurement: {'value': 0.1}),
      'uploading a track': () => api.uploadTrackJson(trackJson: {'name': 'A drive'}),
    };
    calls.forEach((name, call) => test(name, () => expectHeaderOnEveryRequest(call)));

    test('both tries carry it when the first is refused', () async {
      await expectHeaderOnEveryRequest(() => api.getProfile());

      expect(
        sent.map((r) => r.headers['Authorization']),
        ['Bearer old-token', 'Token old-token'],
      );
    });
  });
}
