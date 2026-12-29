// Signing in with an Ibercivis account at an address an OpenRed account already
// holds: the API offers to link that account, and only an acceptance does.
//
// The API is `package:http`'s MockClient, so these cases run with no backend.
// The system browser's half is not exercised; a code is handed in directly.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_red/api_service.dart';
import 'package:open_red/ibercivis_account.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'installed_version.dart';

const code = IbercivisAccountCode(
  code: 'an-authorization-code',
  codeVerifier: 'the-verifier',
  redirectUri: ibercivisAccountRedirectUri,
);

const offer = {'link_ticket': 'one-answer', 'email': 'veteran@openred.invalid'};

void main() {
  late List<http.Request> sent;

  setUp(() {
    installAsInPubspec();
    SharedPreferences.setMockInitialValues({});
    sent = [];
  });

  /// Redeems [code] against an API that answers each request with [answers], in order.
  Future<IbercivisSignInFailure?> redeem(
    List<http.Response> answers, {
    required ConfirmIbercivisAccountOffer confirmOffer,
  }) {
    final client = MockClient((request) async {
      sent.add(request);
      return answers[sent.length - 1];
    });
    return http.runWithClient(
      () => ApiService().redeemIbercivisAccountCode(code, confirmOffer: confirmOffer),
      () => client,
    );
  }

  test('accepting the offer links the account and signs in', () async {
    IbercivisAccountOffer? shown;

    final failure = await redeem(
      [
        http.Response(jsonEncode(offer), 202),
        http.Response(jsonEncode({'key': 'the-token'}), 200),
        http.Response(jsonEncode({'pk': 12}), 200),
      ],
      confirmOffer: (o) async {
        shown = o;
        return true;
      },
    );

    expect(failure, isNull);
    expect(shown!.email, 'veteran@openred.invalid');
    expect(sent[1].url.path, '/dj-rest-auth/ibercivis/link/');
    expect(jsonDecode(sent[1].body), {
      'link_ticket': 'one-answer',
      'wording': ibercivisAccountLinkWording,
    });
    expect(await ApiService().getToken(), 'the-token');
    expect(await ApiService().getStoredUserId(), 12);
  });

  test('declining posts nothing more and signs nobody in', () async {
    final failure = await redeem(
      [http.Response(jsonEncode(offer), 202)],
      confirmOffer: (_) async => false,
    );

    expect(failure, IbercivisSignInFailure.declined);
    expect(sent, hasLength(1));
    expect(await ApiService().getToken(), isNull);
  });

  test('a refused acceptance signs nobody in', () async {
    final failure = await redeem(
      [http.Response(jsonEncode(offer), 202), http.Response(jsonEncode({'wording': ['Incorrect value']}), 400)],
      confirmOffer: (_) async => true,
    );

    expect(failure, IbercivisSignInFailure.failed);
    expect(await ApiService().getToken(), isNull);
  });

  test('without an offer the address in use is still told apart', () async {
    var asked = false;

    final failure = await redeem(
      [http.Response(jsonEncode({'email': ['in use']}), 400)],
      confirmOffer: (_) async => asked = true,
    );

    expect(failure, IbercivisSignInFailure.emailInUse);
    expect(asked, isFalse);
  });
}
