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

The values for signing in with an Ibercivis account are **not** in that file, so the file did not
have to change for it: they are build-time `--dart-define`s, read by the tracked
`lib/ibercivis_account.dart`.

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
is a third way in, beside the email and password and the Google button, and it is off unless both
of these are given:

```sh
flutter run \
  --dart-define=IBERCIVIS_ACCOUNT_ISSUER=https://broker.localtest.me:8443/realms/citsci \
  --dart-define=IBERCIVIS_ACCOUNT_CLIENT_ID=openred
```

With both, **"Sign in with your Ibercivis account"** appears under the Google button, with the same
note the web app shows: an address with no account here gets a new and separate OpenRed account, and
an address that already has one may be offered a link to it. Without them the button is not shown and nothing else
changes.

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
  `lib/features/auth/ibercivis_account_link_dialog.dart`, and only on **Link my account** posts the
  offer back to `POST /dj-rest-auth/ibercivis/link/` with the version of the text it showed,
  `ibercivisAccountLinkWording`. That constant changes with the text, together with the web app's
  and the API's. Declining posts nothing. The text names the terms of service and the privacy
  policy without linking them: the app has no page or address for either.

`android:taskAffinity=""` is gone from `MainActivity`: with it, AppAuth drops the code on its way
back. The manifest says why.

**Signing out forgets the `key` and nothing more.** The service's session survives in the system
browser, so the next sign-in may not ask for a password.

**Registration stays open, and that is a decision.** The sign-up screen still posts to
`POST /dj-rest-auth/registration/`, and the Google button still creates accounts. Closing either is
a separate change, made once this sign-in has shipped.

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

`flutter analyze` and `flutter pub get` on 3.38.10. The link step is covered by
`test/ibercivis_account_link_test.dart` (against a fake API) and
`test/ibercivis_account_link_dialog_test.dart`, run with Flutter 3.50.1 and not yet on a device. The
API's half has tests in its own repository,
and the service's half in [`Ibercivis/citsci-federation`](https://github.com/Ibercivis/citsci-federation).

The sign-in was run on 8 December 2026, debug build, Flutter 3.38.10, on a Nothing Phone (3a) Pro
with Android 17 (API 37), against a local stack reached as described above. The button appeared; the
service opened in a Custom Tab; the code came back at the app's scheme; the API answered with a
`key`, and the app entered with the profile of the account it signed in to. Closing the tab without
signing in showed the cancellation message. The app has not been built for iOS.
