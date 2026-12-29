# Notes for the App Store and Google Play reviewers

Paste the text below in the review notes of the first release that has the sign-in with an
Ibercivis account. **Never commit the passwords of the two accounts.**

Before you submit the release, do these things:

- Settle the text that offers to connect an account, and its version `ibercivisAccountLinkWording`.
  Settle also the text that asks whether to create one, and its version
  `ibercivisNewAccountWording`. The API refuses any other version, so neither can change once this
  release is published.
- Raise the build number in `pubspec.yaml` above the last one in each store, and the version in
  `download_page.html`. The minimum the API asks for compares that build number.
- Check that the sign-in with an Ibercivis account works in production. There,
  `GET /dj-rest-auth/sign-in-options/` has to answer with an `app_sign_in` that is not null. The API's
  `main` branch has no such sign-in: it comes with the merge of `federation`. Without it, the steps
  below end in "not available on this server yet", and a reviewer cannot check them.
- Ask the team of the Ibercivis sign-in to let in the Ibercivis account that you give the reviewers,
  until both stores approve the release. Before the change, that sign-in refuses everybody who is not
  in the team. Then try the four steps below with that account, on the build that you submit.
- Open the download page and download the APK from it. Its address is `download_url` in the answer of
  `GET /api/minimum-app-build/`, and the "Update OpenRed" screen sends people there. If it is empty,
  that screen names only the app store.
- After you paste the text in each store, replace the four `[FILL IN: ...]` values at its end. Then
  search the review notes for `FILL IN`, and submit only if you find none.

---

OpenRed currently signs people in with an email address and a password, or with Google. Later, a
sign-in with an Ibercivis account will replace both. Ibercivis is the foundation that runs OpenRed.

**This change needs no new release.** When the sign-in screen opens, the app asks our server which
ways to sign in are open. Today the server answers that the email, Google and sign-up are open, and
the app shows them. On the day of the change, the server will answer that only the Ibercivis account
is open, and the app will show one button, "Sign in with your Ibercivis account", in their place.

**You can use that button now, with a hidden gesture:**

1. Open the app, signed out. The sign-in screen shows the OpenRed logo at the top.
2. Press and hold the logo for about one second.
3. The button "Sign in with your Ibercivis account" appears at the bottom of the screen, after a
   note about the test.
4. Press it. The sign-in page opens in the system browser. Sign in with the Ibercivis account below.

The gesture is for our team, which tests the sign-in before the change. It opens nothing else.

At launch, the app also asks our server for the oldest build it accepts. An older build shows a
message to update. No build is refused today.

- Account for the email and password: [FILL IN: address], [FILL IN: password]
- Ibercivis account for the hidden gesture: [FILL IN: address], [FILL IN: password]. Its address has
  no OpenRed account, because the server refuses an address that has one until the day of the change.
