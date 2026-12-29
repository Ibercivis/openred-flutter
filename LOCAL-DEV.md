The app against an API and a sign-in service on your own machine, with **nothing from production**.
The API's local environment is described in `LOCAL-DEV.md` of
[`Ibercivis/OpenRed`](https://github.com/Ibercivis/OpenRed), on its `federation` branch.

## Building from a fresh clone

**A fresh clone does not build.** `lib/config.dart` is gitignored and nothing tracked says what it
holds, so the first build fails on a missing import. Write it yourself; these are the fields the
code reads:

| Field | Type | |
|---|---|---|
| `apiBaseUrl` | `String` | The API, ending in `/api`. |
| `authBaseUrl` | `String` | The same host, without `/api`; the `dj-rest-auth/` paths hang off it. |
| `googleWebClientId` | `String` | The Google sign-in's web client. |
| `mapboxAccessToken` | `String` | Empty leaves the map blank, and nothing else. |
| `radiationProjectId`, `lightProjectId` | `int` | The two projects' ids. The local seed creates them as 1 and 2. |
| `telegramCommunityUrl` | `String` | Shown on the About page. |

```dart
class Config {
  static const String apiBaseUrl = 'http://openred-api.localtest.me:8080/api';
  static const String authBaseUrl = 'http://openred-api.localtest.me:8080';
  static const String googleWebClientId = '';
  static const String mapboxAccessToken = '';
  static const int radiationProjectId = 1;
  static const int lightProjectId = 2;
  static const String telegramCommunityUrl = 'https://t.me/';
}
```

The service for signing in with an Ibercivis account is not in that file, nor anywhere else in the
app: the API names it.

**Use Flutter 3.38.x.** `pubspec.lock` pins the exact versions of the packages the Flutter SDK pins
itself, and only the 3.38 line pins those; any other release either fails to resolve or rewrites
them. `flutter pub get` on 3.38.10 leaves the lock as it is.

**An Android build needs two JDKs.** Gradle 8.14 runs on 21 and fails on anything newer, with
nothing in the message but the version number; point Flutter at one with
`flutter config --jdk-dir`. `android/app/build.gradle.kts` then compiles with exactly 17
(`jvmToolchain(17)`), and Gradle finds a JDK only where `/usr/libexec/java_home` lists it. One
installed with Homebrew is not listed, so name it in `~/.gradle/gradle.properties`:

```properties
org.gradle.java.installations.paths=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
```

`test/widget_test.dart` fails on `main` as it does here: it expects a `BottomNavigationBar` on the
first screen, and the first screen is the splash.

## Signing in with an Ibercivis account

The Ibercivis citizen science sites share one sign-in service, reached over OpenID Connect. Here it
replaces the email and password, the Google button and the sign-up screen once the API accepts
only an Ibercivis account.

The sign-in screen asks the API which ways in are open, at `GET /dj-rest-auth/sign-in-options/`:

| The API answers | The screen shows |
|---|---|
| `ibercivis_account_only: true`, with `app_sign_in` | **"Sign in with your Ibercivis account"** alone |
| `ibercivis_account_only: false` | The password, Google and sign-up |
| No `app_sign_in`, an `issuer` that is not HTTPS, an error, or nothing at all | The same |

`app_sign_in` is `{"issuer": ..., "client_id": ...}`: the service to open, and the API's client
there. **The app has no copy of either**, because a published build cannot be changed and the
service's address can. The API names them once it has a service and accepts this app's callback.

**A hidden gesture shows the button early.** Press and hold the logo on the sign-in screen. The app
asks the API again and adds the button below the other ways in, after a note: an address that has an
OpenRed account is refused until the API accepts only an Ibercivis account. The people who test the
sign-in use it. `STORE-REVIEW.md` tells the stores' reviewers about it.

What happens when it is pressed:

- The sign-in happens in the **system browser** — a Custom Tab on Android, an
  `ASWebAuthenticationSession` on iOS — and never in a WebView. `flutter_appauth` puts the PKCE
  challenge in the request and keeps the verifier.
- The browser hands the authorization code back at `es.ibercivis.openred:/oauth2redirect`, a scheme
  of the app's own, registered in `android/app/build.gradle.kts` and in `ios/Runner/Info.plist`. On
  iOS the bundle identifier is `es.openred.openred`; the scheme reverses `ibercivis.es` instead,
  the domain the foundation holds, as Android's application id already does.
- The app posts that code, the verifier and that redirect URI to `POST /dj-rest-auth/ibercivis/`,
  and stores the `key` it gets back exactly where a password sign-in stores it. **The client secret
  and the ID token stay on the API**; the app reads neither.
- When an OpenRed account already holds the address, the API may answer `202` with an offer instead
  of a `key`, under the conditions its `LOCAL-DEV.md` lists. The app then asks, in
  `lib/features/auth/ibercivis_account_offer_dialog.dart`, and only on **Link my account** posts the
  offer back to `POST /dj-rest-auth/ibercivis/link/` with the version of the text it showed,
  `ibercivisAccountLinkWording`. Declining posts nothing.
- When no OpenRed account holds the address and the API accepts only an Ibercivis account, it
  answers `202` with another offer. The same dialog shows the terms and asks whether to create the
  account. Only **Create my account** posts that offer, to
  `POST /dj-rest-auth/ibercivis/new-account/`, with `ibercivisNewAccountWording`.

A published build keeps sending its two versions, so the API has to keep accepting them. The dialog
opens the terms of service and the privacy policy in the browser, at the web app's pages on
`map.open-red.es`.

`android:taskAffinity=""` is gone from `MainActivity`: with it, AppAuth drops the code on its way
back. The manifest says why.

**Signing out forgets the `key` and nothing more.** The service's session survives in the system
browser, so the next sign-in may not ask for a password.

**When the API stops accepting the stored `key`, the app signs out.** This happens when the API's
`end_every_sign_in` command deletes every token. A request sent with `Token <key>` then answers 401.
The app forgets the `key` and the stored user id, and opens the sign-in screen from whatever screen
is open. A 403 refuses one request and signs nobody out. At launch the app asks
`GET /dj-rest-auth/user/` once, for up to five seconds. With no answer it starts signed in as
before, because recording needs no network. Tracks on the phone stay in `tracks/<user id>/`: the
same person signing in again gets the same user id, and finds them there.

**A recording that is not saved delays that.** Leaving the device page loses its points. So the app
keeps the refused `key` while a device page has points that are in no file. The next request after
the recording is saved or discarded is refused too, and signs the app out.

**Every sign-in stores the user id the API answers.** It drops the id of the previous sign-in
first, so an id never outlives its `key`.

## The oldest build the API accepts

At launch the app also asks `GET /api/minimum-app-build/`, which answers `minimum_build` and
`download_url`. A build whose number, the one after the `+` in `pubspec.yaml`, is lower shows a
message to update and goes no further. Its stored `key` and its tracks stay on the phone. With no
answer within five seconds, or from an API without the route, the app starts as usual.

To see the message locally, start the API with `MINIMUM_APP_BUILD` above the number in `pubspec.yaml`.

## Reaching a local stack from a device or emulator

The service's address is in the ID token the API checks, so **the phone has to reach the service at
the same address the API was told**. Three things, none of which needs root:

1. **Names the phone resolves.** Android resolves nothing under `.localhost`. `localtest.me` is
   public DNS for `127.0.0.1`, so start the stack in
   [`Ibercivis/citsci-federation`](https://github.com/Ibercivis/citsci-federation) serving the API
   under it:

   ```sh
   OPENRED_API_BASE_URL=http://openred-api.localtest.me:8080 pnpm apps:up
   ```

2. **The development machine's ports on the phone's loopback**: `adb reverse tcp:8080 tcp:8080` and
   `adb reverse tcp:8443 tcp:8443`.
3. **The local stack's certificate authority** (`proxy/data/ca/root.crt` in
   `Ibercivis/citsci-federation`), installed on the phone by hand (Settings asks for the screen
   lock) *and* trusted by the app. Debug builds trust it through
   `android/app/src/debug/res/xml/network_security_config.xml`, which also allows plain HTTP to the
   local API. That file is merged into debug builds only.

An **Android emulator** uses the same `adb reverse` and `localtest.me` setup; an **iOS simulator**
shares the Mac's network stack and needs only `proxy/data/ca/root.crt` trusted on the simulator.
Neither has been exercised.

## What has been run

`flutter analyze` and `flutter pub get` on 3.38.10. The API's half has tests in its own repository,
and the service's half in [`Ibercivis/citsci-federation`](https://github.com/Ibercivis/citsci-federation).

The link step is covered by `test/ibercivis_account_link_test.dart`, against a fake API, and
`test/ibercivis_account_link_dialog_test.dart`. `test/ibercivis_new_account_test.dart` covers the
question to a person with no OpenRed account. The ways in and the refused `key` are covered by
`test/stored_token_test.dart`, and what the sign-in screen shows, with the hidden gesture, by
`test/ways_in_test.dart`. `test/minimum_build_test.dart` covers the check at launch. All six run on Flutter 3.38.10, and so
does `test/app_header_test.dart`. That test checks the header that every request to the API carries:
`X-Citsci-App: open_red/<version>+<build number>`, which is the `name` and `version` in
`pubspec.yaml`. The phone reports the version and the build number, but not the name, so
`lib/api_service.dart` writes the name itself. The test fails when the two names differ. The two
questions, the refused `key`, the hidden gesture and the message to update have not been run on a device.

The sign-in was run on 8 December 2026, debug build, Flutter 3.38.10, on a Nothing Phone (3a) Pro
with Android 17 (API 37), against a local stack reached as described above. The button appeared; the
service opened in a Custom Tab; the code came back at the app's scheme; the API answered with a
`key`, and the app entered with the profile of the account it signed in to. Closing the tab without
signing in showed the cancellation message. The app has not been built for iOS.
