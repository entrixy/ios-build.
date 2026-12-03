# iOS release acceptance — 12 November 2026

Product: nanny application «Добрая Тётя», Flutter 3.47.9 / Dart 3.13.7.
Provisional bundle: `ru.tyotya.nanny.ios`, version 1.1.44 (46).
No App Store record, membership purchase or review submission has been performed.

Latest verified run:43276869221, remote source97c391062bafd87b9c76134f6187b68881b4d7b8,
locald1bcb79639b90d7f69c15589939f0e38389e5526,
exact treef5377ca55c3ff92bd230f624151b687547f1bda1.
Xcode26.2/iOS26.2: unsigned arm64 Release archive; native13 tests on each of
iPhone11/16/16ProMax/iPadPro13; Flutter3, config/preflight5, server104 passed.
All16 current native visual frames reviewed before copying to both origins.
No signed IPA was produced; manual signing/upload path has not yet been executed.


## Native and server implementation

- WKWebView, native frame/origin-checked bridge, persistent website cookies,
  system attachment picker, JavaScript dialogs, loading/error/retry/back.
- Foreground and opt-in background CoreLocation, visible system indicator,
  server-authorized scope, fresh/accurate points, cancellation and logout stop.
  Start in foreground; no claim of tracking after force-quit/reboot or guaranteed
  timer delivery while iOS suspends the app. Working-hours mode needs an explicit
  schedule and known city timezone. No Always permission requested automatically.
- Current WK cookies are filtered and used by ephemeral native HTTP. Background
  uses only the last foreground snapshot in RAM, cleared on navigation/logout.
  No password/cookie copied to preferences or a second persistent credential store.
- Firebase Messaging 12.19.3 is pinned, including its resolved dependency graph.
  This version remains pinned. Current upload/check toolchain is explicitly
  Xcode26.2 / iOS26SDK; the earlier Xcode16.4 runs were compatibility evidence,
  not proof of current App Store upload eligibility. Only FirebaseMessaging is selected as a product;
  package resolution alone is not evidence that Analytics/Ads are linked.
- APNs token mapping, explicit notification consent, foreground system banner,
  owner-checked notification taps and cold-start pending route, no duplicate local
  notifications. Custom Android notification sounds remain Android-only.
- Push activation is two-phase: authenticated prepare, then bind. Revocation
  capability is persisted in device-only Keychain before prepare. Lost responses,
  logout and account/token changes revoke old receipts before rebinding. Unknown
  unauthenticated revocation creates no database row.
- Server payloads use APNs alert/sound for iOS; Android retains its data payload.
  Android service commands are never treated as a reliable iOS wake-up mechanism.
- Parent map never returns a pre-pickup point beyond 1000 m, an unknown pickup,
  stale point, or coordinates from a cancelled/completed trip. No parent history
  or raw-polyline endpoint exposing the approach origin was found in current routes.

## Configuration and signing facts

The Firebase iOS app was created in the existing service Firebase project with the
provisional bundle above. Client configuration is stored only at:
`/home/tyotya/secrets/ios-tyotya/GoogleService-Info.plist` (0600).
No service key, APNs private key, signing certificate or auth cookie is in Git.

Build phase `scripts/prepare_ios_config.py` injects `DT_FIREBASE_PLIST` from outside
the repository/webroot, checks the bundle and required fields, and removes stale
configuration from test builds when not provided. Device Release fails if config
is absent. CI test builds deliberately lack live Firebase configuration.

Actual Keychain simulator tests need a local ad-hoc simulator signature. Its
synthetic prefix `TYOTYASIM1` is not an Apple Team ID and cannot sign an iPhone app.
Debug APNs entitlement uses development, Release/Profile use production.

Still required externally:

1. Confirm the existing Apple Developer access discussed with Женя, Team ID,
   bundle registration/ownership and permission to use the team.
2. Provision the proper certificate/profile and APNs configuration securely.
   Do not send passwords, 2FA, p8 or p12 through chat or the public screenshot gallery.
3. Run a signed device archive/export with the matching Firebase configuration.
   No distribution-signed IPA or TestFlight build currently exists.

## Physical device acceptance (not simulated evidence)

Use only isolated test data, with real delivery/queues disabled. Existing two
production hosts share a database and are not an isolated staging environment.

1. Ordinary test nanny login, dashboard, active own trip, details and chat.
2. Camera/library attachment, microphone permission and voice playback; keyboard,
   large text, safe areas, back, offline retry, logout and relaunch.
3. Set during_trip; press «Выезжаю», open navigation immediately, lock the phone.
   Check that fresh server points arrive and the parent sees the car only within
   1 km before pickup. Native routing waits for fresh policy before handoff.
4. Child in car, waiting, completion/cancellation, change nanny and setting never:
   no further point is accepted for the old scope. Expired policy/network failure
   stops native tracking; last-known position is not relabelled as live.
5. Working-hours boundaries in Moscow and Ekaterinburg; empty schedule denies.
6. Push foreground/background/closed app/permission denied, tap/cold start, account
   switch and token rotation. Confirm one sound/banner and the correct owner.
7. Verify battery use and a representative complete trip on a real iPhone.

## Privacy and account lifecycle

App manifest declares its actual UserDefaults consent preference (CA92.1), local
monotonic timers (35F9.1), and native precise location/user/device identifiers for
app functionality. SDK manifests are inventoried from the actual build. This does
not replace a full App Store privacy-label audit of website/server flows: profile
and contact details, routes, children, chat/photos/audio, billing, website analytics
and service diagnostics must be included according to actual processing.

Confirmed existing limitation: `ajax/account_delete.php` deactivates the account,
marks the nanny profile deleted and notifies administrators; automatic erasure of
associated data is not implemented. Do not claim complete automatic deletion or
publish unverified retention periods. Confirm and implement the request fulfilment
and legally required retention workflow before claiming Store readiness.

Reviewer credentials must cover nanny-only flows; the existing Google parent
account 491 is not a replacement. Do not store credentials in this file. Explain
background location in English using a real tested scenario, not a simulation
presented as physical-device evidence.

## Evidence locations

- Private CI branch: `simfly777/project`, `codex/ios-nanny`; web main untouched.
- Exact source trees and run results: `IOS_WORK_CONTEXT.md`.
- Local CI artifacts: `.local-checks/` (ignored).
- Both-host ordinary account and browser evidence:
  `/home/tyotya/audits/ios-completion-20261112/`.
- Existing Android source provenance: 15 hashes rechecked, unchanged.

Upload without a personal Mac: see APPLE_UPLOAD_RUNBOOK.md.
The unsigned Release compile check uses a synthetic Firebase config and produces
no uploadable IPA. Manual distribution workflow still needs real Apple credentials.

Official references checked during implementation:

- https://developer.apple.com/documentation/corelocation/cllocationmanager/allowsbackgroundlocationupdates
- https://developer.apple.com/documentation/corelocation/cllocationmanager/requestwheninuseauthorization()
- https://firebase.google.com/docs/cloud-messaging/ios/get-started
- https://firebase.google.com/docs/cloud-messaging/ios/receive-messages
- https://firebase.google.com/support/release-notes/ios
- https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api
