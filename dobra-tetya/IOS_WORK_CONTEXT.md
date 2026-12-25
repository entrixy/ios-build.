# iOS work context — 2026-11-12

Задание: прочитать docs/IOS_CODEX_HANDOFF.md и начать реализацию.
Handoff и требуемые AGENTS/CLAUDE/infrastructure/chat/billing/Claude memory прочитаны.
Проект — для автонянь. Родительская PWA и Entrixy не являются продуктовой основой.

## Stage 1: isolated source foundation

- New standalone private-local Git root: /home/tyotya/projects/dobra_tetya_ios.
- Baseline Play 1.1.44+46; main.dart предыдущего клиента отличается только версией
  1.1.42 → 1.1.44. Discussion files identical. Native Android hooks hashed in manifest.
- Selected source assets copied, no Google config, keystore, build/cache or credentials.
- Flutter 3.47.9, framework c197ca5199e9ee5661e865596c9c07294dfab51c,
  Dart 3.13.7, Linux host. SDK working tree clean. Xcode absent.
- Temporary local iOS Bundle ID ru.tyotya.nanny.ios, not a registered App Store claim.
- Native WKWebView uses frame/securityOrigin checks unavailable in the previous
  string-only Dart JavascriptChannel callbacks. Main-frame-only document-start JS.
- WK cookie jar is the only auth store at this stage. No native geo uploads yet.
- Foreground CoreLocation callback only. No Always permission/background mode declared.
  No push dependency/config, no misleading FCM token or APNs entitlement.
- UI handles error/loading/retry, JS dialogs, URL allowlist and initial GET failover.
- Brand icon exported to all iOS AppIcon sizes on opaque service background.
- macOS CI source prepared; no remote repository configured; no actual CI run.

Stage 1 source commit: `049a0388500f7deccc6108720bbf245113c01e75`.
Following documentation-only commit records that SHA.

## Actual validation

- flutter pub get: passed.
- flutter analyze: no issues.
- flutter test: 2 widget tests passed (native platform view mocked; NOT iOS device QA).
- node test/bridge_test.cjs: passed. Both app origins, six denied contexts, method
  contract and readiness timing, unavailable capabilities explicitly false.
- python3 -m py_compile scripts/test_simulators.py: passed.
- Native Swift policy executable and RunnerTests: authored, NOT run on Linux.
- Simulator/device build, E2E, screenshots on iOS, signing, push/geo background:
  NOT performed. No IPA or TestFlight build exists from this stage.
- Production webroot/DB/orders/users and Android sources were not changed.

## Confirmed migration issues (read-only inspection)

1. templates/_app_layout.php bridge FCM registration hard-codes platform=android.
   iOS must not expose a token before that integration is corrected.
2. ajax/trip_geo.php accepts posted user_id if it belongs to any nanny, bypassing
   cookie auth. nanny_geo.php also allows user_id/FCM identity fallback. Do not reuse
   as native iOS authentication. New native flow requires cookie-verified scope or
   revocable restricted device credential and authorization for the active trip.
3. nanny_geo updates nanny position before any geo_tracking/working schedule gate;
   iOS background uploads must enforce the server's actual never/during_trip/
   working_hours policy before saving anything, not trust JS service options.
4. app_orders native start code has Android-only platform checks; iOS needs explicit
   lifecycle integration after secure authenticated location coordinator exists.
5. account_delete only deactivates; no claim of full data erasure.

## Next implementation sequence

1. Obtain private repo remote/macOS runner and run exact-SHA simulator build. Fix
   any Swift compilation or runtime failures before claiming WK functionality works.
2. Add isolated cookie-verified nanny session endpoint; native device credential
   in Keychain (device-only), hashed server-side, bounded/revocable. Ignore posted
   uid/role/trip for authorization. Test using isolated DB/mocked delivery, no live QA
   rows which crons could send to real people.
3. Native geo coordinator with fresh server-authorized policy, active own trip,
   working schedule, cancellation/completion/logout stop and stale-fix rejection.
   CoreLocation background behavior cannot be inferred from Android or simulator.
4. Configure iOS Firebase/APNs securely; add platform-specific server payloads,
   session binding/unbinding + rotation, foreground/tap/cold-start without duplicates.
5. Full test nanny E2E, attachment/media/keyboard/offline, map privacy 1000m including
   history/polyline, two actual simulator sizes and device background/push acceptance.
6. Privacy/account deletion, membership/Team ID/Bundle ID/signing and TestFlight.
   Store record/purchases/submission require separate instruction per handoff.

Server changes, when needed: existing dirty webroot must be preserved; use only
scripts/deploy-prod.sh dry-run then scoped apply and verify both normal app origins.
No handoff, source repo or secrets under production webroot.

## Continuation: macOS CI connected

- Private simfly777/project has isolated branch codex/ios-nanny with iOS-only tree.
  Main web branch untouched. Local Git history is independent; compare tree SHA.
- Initial remote c4de6f287a76a13b077195a9062d0e8afd25a9c6 matches local
  6395c74d6f86f8f28888dc7e265eef3b0a3496ad tree ec7cf49db601e16997af5058faae645b85b2bef8.
- Run 43230387148: Xcode 16.4 (16F6), Swift 6.1.2, macOS arm64. Failed before
  native build: shallow commit checkout lacked Flutter release tag, SDK became
  0.0.0-unknown. Fixed fetch of 3.47.9 tag, still checking pinned framework SHA.
- Repeat source 72bd228c3f7c1abb315ff0d30e7c933b404d6893, run 43231049741.
  PASSED: native simulator build, OriginPolicy checks, 2 RunnerTests on each
  iPhone 11 and iPhone 16 / iOS 26.2. Logs artifact 13949379838.
  Later commits require their own run; these results apply only to this source.
- Location callback now rejects >5s future samples, nonfinite/invalid coordinates;
  changing nonzero user hint also stops prior callbacks, never authenticates new user.
- Simulator runner captures app launch on each tested phone (not authenticated E2E).
- Secure native session/upload remains next stage. Cookie-verified per-request
  native transport is permitted by handoff and avoids a second long-lived credential;
  no production endpoints or credentials have been added yet.

- Added real WKWebView bundled-bridge test with trusted/untrusted HTML base URLs,
  no network/users. Native dialogs fail closed with completed callbacks when no
  active presenter. Simulator boot/test bounded and parallel clones disabled.
- Latest local checks: flutter analyze, 2 widget tests, Node bridge tests, Python
  compilation and git diff --check passed. New native changes await CI rerun.

## Final validation of this continuation

- Remote source b7b75c9e722206a331d15cf66f22702386d9d23f equals local
  8727a08 tree. Run 43232334279 PASSED, artifact 13951416801 downloaded to
  .local-checks/run-43232334279/logs (ignored, no secrets/user login).
- Flutter analyze + 2 widget tests + Node bridge + Swift policy checks passed.
- Simulator build passed, 3 native XCTest methods passed on EACH iPhone 11 and 16.
  The new WebKit trusted/untrusted-origin test actually executed, not mocked.
- Actual runtime is iOS 26.2 according to devices.json. Previous reference to 18.5
  was the build SDK, not runtime; corrected above. Xcode 16.4 / Swift 6.1.2.
- Both launch PNGs inspected: branded loading screen only. They do not prove login,
  completed web navigation, trip functionality, background delivery or push.
- Android baseline manifest verified: 15 files, 0 changed.
- Backend session/geo work, device QA and store signing remain outstanding.

## Stage 2: foreground cookie-verified geo (implementation)

- Added separate server endpoint/library under server/ for scoped deployment only.
  Endpoint independently verifies current cookies against locked master user row;
  no legacy dev auth, posted user ID or FCM authentication. No new persistent token.
- Native ephemeral URLSession copies only origin-filtered current WK auth cookies
  per request, rejects redirects/status errors/malformed responses/account mismatch.
  No shared cookie store, copied preferences, disk cache or credential logging.
- Server rechecks nanny ownership, live trip, order cancellation, moderation and geo
  setting inside write transaction. JS trip/user fields are only scope comparisons.
- during_trip excludes scheduled. working_hours requires explicit valid ISO schedule
  and known nanny city timezone; never/unknown/empty schedule deny tracking.
- Native foreground policy polling, 30s maximum lease, cancel on background/navigation/
  logout/account hint change, stale/future/accuracy checks. Background remains false.
- Isolated SQLite tests: 43 passed. Native cookie/HTTP tests added; macOS run pending.
- Android geo routes unchanged. No live coordinates/orders or outbound notifications
  are used by tests. Server deployment and both-origin normal auth checks pending.

## Stage 2 validation and deployment

- Local implementation source 17adcc7a756e96eefc9535d8e5e5301a0642c4e8,
  exact tree 2287b697e047ea3990b6e67f5748cacacef44db0 matched remote source
  3ff693b543288a294b42d48904e4db352f78b373.
- CI run 43236592844 PASSED: server job (43 SQLite checks), Flutter analyze,
  2 widget tests, Node bridge, Swift policy, simulator build and 5 native XCTest
  methods on EACH iPhone 11/16, actual iOS 26.2, Xcode 16.4 / Swift 6.1.2.
  Native HTTP test uses URLProtocol + nonpersistent WK cookies, no live account.
- Additional server-only regression cases passed locally: total 49. These add
  working-hours/no-trip, stale trip scope, duplicate throttling and SQL rollback;
  they were added after the above CI source; no native/runtime code changed.
- Server ajax/ios_geo.php + lib/ios_geo.php deployed via deploy-prod.sh dry-run,
  then scoped apply from server/. No existing Android/PWA endpoints modified.
  Both-server hashes and PHP lint match. Standard deploy smoke: 12/12 passed.
- Both real app origins tested using ordinary is_test=1 account cookies in memory:
  guest / posted uid+FCM / parent128 / invalid cookie => 401 JSON;
  nanny129 => 200 JSON, correct uid, allowed=false (no active trip).
  No live GPS, test trip, chat message, queue or outbound notification created.
- Private evidence: /home/tyotya/audits/ios-geo-20261112/http-results.txt and
  check-http.php (no embedded credentials); .local-checks/run-43236592844/logs.
- Foreground geo lifecycle is implemented but physical-device GPS delivery is NOT
  verified by mocked transport/simulator checks. Background remains false.
- Rollback: remove ONLY the two new server files on both hosts; iOS will stop geo
  on API failure. Android's existing endpoints remain available.
- Next: ordinary nanny WK login/trip/chat E2E, physical iPhone foreground GPS,
  background permission/lifecycle and device QA, then APNs/FCM signing/configuration.

## Completion implementation — 12 November 2026

- User asked to finish all available app work, not only the first foundation.
- Implemented explicit background consent, CoreLocation background mode/indicator,
  RAM-only foreground cookie snapshot for locked-screen native requests, finite
  network task, logout/user-change/cancellation/permission/freshness stops.
- Navigator handoff waits for refreshed server policy; known maps JS window.open
  is accepted only from trusted main frame. Missing Yandex Navigator falls back to
  a validated HTTPS route. Permission callbacks survive inactive → active transition.
- Native settings + truthful location-active state; iOS profile hint and mode changes
  patched on both servers, while Android branches remain unchanged.
- Firebase iOS app created in existing project, provisional ru.tyotya.nanny.ios.
  GoogleService-Info.plist obtained and stored 0600 at /home/tyotya/secrets/ios-tyotya/.
  No APNs key/signing/profile/Apple Team ID was available or fabricated. Asked user
  asynchronously to confirm Женя developer access/owner; no reply at time of writing.
- Firebase Messaging exact 12.19.3 supports existing Xcode16.4/Swift6.1 toolchain;
  resolved dependencies pinned. CI does not bundle live Firebase configuration.
- Added explicit permission/APNs mapping, owner-checked foreground and tap/cold-start,
  safe internal routes, no duplicate local push, Keychain revocation receipts.
- Push bind is prepare → activate: cookie proof and acknowledged prepare are required;
  unknown anonymous revoke creates no rows. Revoked or lost requests cannot activate
  a token, old receipt cannot unbind a newly authenticated owner. Firebase token deletion
  is serialized; delayed token callbacks from an earlier identity are rejected.
- Added scoped GPS buffer to avoid losing every point if a periodic policy request
  coincides with GPS delivery. A completed trip's 403 is not treated as a 401 logout.
- Native and server work eligibility now matches existing web: active, approved,
  docs_submitted. Rejected/parent/deactivated/impersonated scopes are denied.
- Shared parent visibility gate closes malformed-pickup, waiting and cancelled-status
  bypasses of 1000m; hides stale positions. Active kid_in_car stays visible.
- Geo read audit: ajax/trip_live_point.php + templates/app_trip-map.php use common
  visibility; ajax/nanny_positions.php is admin-only. No other active PHP parent
  raw track read endpoint found. Existing cron/db_cleanup.php defines 30-day geo-log
  retention; this is a code rule, not proof of actual cron execution or full erasure.
- Native iOS User-Agent marker skips only leisure SSO redirect in app_sync_leisure_once;
  app domains already share normal cookies. Marker is not used as authentication.
- Own privacy manifest: consent defaults CA92.1 and monotonic timers 35F9.1; native
  location/user/device ID app functionality. Build inventory verifies actual manifests.

## Completion evidence before final GPS-buffer run

- d9de5ab90b0817aff36bf29d92b26b0224e49e9b / run43246827374:
  build passed, real Keychain test failed -34018 because simulator signing disabled.
  Fixed actual simulator entitlements/ad-hoc signature; did not substitute preferences.
- b28d0c07e589070c08a8eaafc2bccd09a7c9f4e7 / run43249013066 PASSED,
  8 tests per phone including real Keychain. No distribution signing.
- d2f0b588f123fe56442e7f6e25eb764c66fdbcff / run43250764949 PASSED,
  10 tests per phone including prepare/bind/revoke with mocked transport.
- 94a0b872182ef366557f51b6fb2d578231f8af27 / run43253821420:
  native build passed; host test could not compile because template had no Swift DEBUG
  compilation condition. Added DEBUG for Runner Debug only; Release diagnostic excluded.
- b25d54b0f8161b8e1f7320daf907039f9ea7d323 / run43255592035 PASSED:
  11 tests on EACH iPhone11/16, iOS26.2, including actual Dart → native factory/start,
  Keychain, WebKit, HTTP and push binding. Guest login loaded in the real WK host after
  25 seconds; both screenshots/artifacts fetched. 16 app/SDK privacy manifests present;
  no Firebase config bundled in CI. Artifacts .local-checks/run-43255592035/.
- f1043313f5583b1ce23223cb9d7371aae98428ab / run43258199808 PASSED,
  same native tests plus serialized Firebase-reset model checks.
- Current server tests locally: 51 geo + 35 push + 18 visibility = 104.
  Additional actual MySQL checks on master used verified connection-local TEMPORARY
  schemas shadowing every used table; no persistent fixtures/queues/messages.
- Browser: 16 dashboard/orders/profile/logout checks (UID129), both origins, 360/390px,
  no page errors/overflow. Completed test order5388 UID382 details and chat module
  opened read-only programmatically on both sizes/hosts; chat button is intentionally
  hidden for completed orders. No sends/uploads/status changes were performed.
- iOS-profile mocked bridge checks: start/stop/start for working_hours/never/during_trip,
  correct iPhone hint, actual saved preference unchanged, both origins.
- 10 additional HTTP access checks: guest/parent push denied; another test pair's trip
  and admin positions inaccessible; off-trip GPS POST rejected and position unchanged.
- Backend runtime deployed through scoped dry-run/apply on BOTH hosts; per-server merges
  and backups in /home/tyotya/audits/ios-completion-20261112/. Corresponding patches in
  server/patches. Standard deployment smoke repeatedly passed after actual changes.
- Android token selection compared for27 users and payload structure unchanged, no
  actual notification sent. Production iOS token count0; no fixture token registered.
- Android provenance rechecked: 15 source hashes unchanged.
- Code/CI is not a signed device build, physical background/push/camera acceptance,
  completed positive WK login by password, privacy-label finalization or full erasure.
  Existing insecure Android uid/FCM fallback is unchanged and must not be described
  as globally fixed by the new cookie-only iOS endpoint.

## User screenshot instruction and current final run

- User explicitly requested screenshots at every implementation stage, clearing
  the current gallery and placing new frames there (12 November 2026).
- Old 34 screenshots archived outside each webroot under
  `/home/tyotya/audits/ios-gallery-20261112/old/`, removed RU first then DE.
  Non-image documents were preserved. New files always copied RU first then DE
  because screenshot sync can delete DE-only files.
- 12 current browser-stage frames added with explicit browser/mock labels and
  personal contact values hidden: dashboard, orders, profile, three geo modes on
  both origins. Save requests intercepted during mode tests; preferences unchanged.
- First native-login session checks on both hosts: no leisure SSO bounce, ordinary
  browser SSO retained, native marker alone does not authenticate. All passed.
- Profile iOS descriptions now match active-trip server scope and 1 km visibility;
  deployed with scoped dry-run/apply, 12/12 deployment smoke checks passed.
- Final native source local c48d3ee8ba2fe49308aa7b75ef03668b03bbf325,
  remote ac0d6220882257d268860edcd374b6e31108ab2e,
  exact tree75d21a5dec76a8c5761f139fab7bc412ec7bf8d2.
  Run43263317273 PASSED: server104, Flutter analyze/tests, JS bridge,
  config preparation, Foundation checks, native13 on EACH iPhone11/16 (iOS26.2).
  Added13th native test capturing actual guest/native settings UI, not mocked views.
  Swift settings helper is DEBUG-only; screenshot pipeline fails if frame absent.
- Prior run43262753326 superseded by screenshot test source. Do not cite it as final.
- Rechecked all15 Android provenance hashes unchanged.

## Final verified artifact and gallery

- Run43263317273 result.json confirms remote source ac0d6220882257d268860edcd374b6e31108ab2e,
  success, distribution_signed=false, device_push_geo_verified=false.
- Artifact13964424647 downloaded to `.local-checks/run-43263317273/`; inspected actual
  guest-after-load and native settings frames for BOTH phones. Correct native/WK UI,
  no live user credentials. Own and SDK privacy manifests bundled; CI has no client plist.
- Gallery now16 new screenshots on BOTH hosts:12 browser-stage +4 native simulator
  frames. Native files `ios-01-iphone11-simulator.png`, `ios-02-iphone11-simulator.png`,
  same for16. Explicit comments identify simulator vs browser vs mocked bridge.
  Native frames copied to RU first, DE second. Old screenshots remain only in archive.
- Screenshots cover available implemented UI stages, not physical-device background
  tracking, real push, camera/audio acceptance or positive WK password-form login.
  These still require the device/signing/APNs and test credentials/access described
  in docs/RELEASE_ACCEPTANCE.md. Apple access async question remains unanswered.
- Final documentation/patch-only commit after this source intentionally uses [skip ci];
  runtime iOS source exactly matches the successful run above.

## 12 November — preparation before membership, no personal Mac/iPhone

User explicitly has neither a Mac nor an iPhone, plans to pay membership tomorrow
and asks to finish whatever can be done now. Cloud macOS runners are available;
a personal Mac is not a prerequisite for this upload path. Physical-device proof
remains unavailable. Do not equate payment with completed membership activation.

- Found SDK upload gap: previous checks defaulted to Xcode16.4, whereas Apple's
  current rule (since28April2026) requires Xcode26+/iOS26SDK+. Explicit26.2 selected.
- Local b8805e6 / remote31a0574a23c381f6383e6c18b7646487097ac0f6,
  tree def0c2eb1b7a09c003de7a520d0a1c176bca2e04, run43270641339.
  Unsigned arm64 Release archive check PASSED, actual SDKiphoneos26.2, version1.1.44(46).
  Artifact13967239473 downloaded .local-checks/run-43270641339/release/.
  Synthetic Firebase client fixture explicitly used only to compile resource phase;
  no IPA export/upload, no live Firebase config/secrets sent through Git.
- Release compile caught Flutter stock1×1 transparent launch images. Replaced with
  exact existing service logo bytes (no new drawing), constrained200×77pt centred
  on brand background. Russian development/manual bundle localization declared
  instead of stockEnglish. Release check asserts final localized Info.plist.
- Native test pipeline expanded to iPhone11/16/16ProMax and13inch iPad (support was
  already1,2 in Xcode). Added actual launch-storyboard presentation screenshot
  inside test host, explicitly not claiming a captured OS launch transition.
- Prepared manual ios-distribution workflow (trustedbranch, ios-release environment),
  temporary keychain/profile cleanup, exact cert/profile match, expiration/Team/
  bundle/APNs checks, signed entitlements verification, export, optional upload.
  Only explicit release-branch push (ios-sign / ios-upload) or future dispatch;
  ordinary app push/PR never signs. Upload branch is explicit; no review submission. Path not yet
  executed because actual distribution certificate/profile are unavailable.
- Prepared3 security preflight tests; local allpass.5 config/preflight tests total.
- Encrypted signing private key + CSR generated and verified outsidewebroot/Git:
  /home/tyotya/secrets/ios-tyotya/signing/, files0600, directory0700. No Apple
  certificate has been issued; private values not printed or published.
- Store metadata drafts lengths checked; runbook covers future browser/CI setup.
  No App Store record created, no purchase/upload/review operation performed.
- Read-only privacy audit found app_webvisor explicitly supplies uid/name/phone/
  email/level. app_metrika includes YandexWebvisor/clickmap. Do NOT call entire
  app collection anonymous/native-only or infer no analytics from absence of
  native FirebaseAnalytics. Facts/open classification in store/PRIVACY_DRAFT.md.
  No analytics removed and no bulk erasure run. Existing deactivation does not
  fulfil full data erasure; manual fulfilment needs actual process/time/confirmation.

- Additional responsive test reproduced a real Flutter failure: network-error
  overlay overflowed212px in844×390 landscape with200% text. Wrapped content in
  constrained scroll view so retry remains reachable; kept regression test.
- Native UI screenshot test now exercises the real failure path using a DEBUG-only
  NSURLErrorNotConnectedToInternet injection, captures Dart overlay and retries.
  Screenshot must be labelled a test-induced failure, not a real outage. Release
  check ensures all visual-test helper symbols are absent.

## Final first four-device run and screenshot review

- Run43273351372 on remote f4370bcf916d08fba1eecbc7a78bf52974af7235
  (local488cd79, tree243a6df025f73f67c14ff48969253832a1bb8926) PASSED all3 jobs.
  Actual Xcode26.2/iOS26.2; unsigned arm64 Release version1.1.44(46); no IPA/export.
  Native13 tests on EACH iPhone11,16,16ProMax and iPadPro13, zero failures.
  Flutter3 tests including landscape/200percent text,5 config/preflight checks,
  Foundation33 checks, JS bridge and server104 allpassed.
- Artifacts13969013271(release) and13970911225(simulator) downloaded into
  .local-checks/run-43273351372/{release,simulator}/. ResultSHA verified.
  Release no longer reports Flutter's placeholder launch warning.
- Visual review found launch-stage window capture still showed prior Flutter
  login frame despite storyboard layout assertions. Do NOT publish that file as
  launch proof. Test now directly renders actual UIKit LaunchScreen storyboard
  view/layers at window bounds; caption must say storyboard render, not OS launch.
  Runtime app source is unchanged by this screenshot-capture correction.
- Manual distribution helper corrected to modern Xcode profile install directory,
  not old MobileDevice. Explicit ios-sign / ios-upload branch triggers prepared
  because workflow_dispatch requires YAML on default branch; web main untouched.
  Neither release branch created, no signing/upload run yet. Source/reference
  Apple-Actions/download-provisioning-profiles and GitHub event documentation.

## Prepayment completion — final evidence and next signing source

- FINAL verified source remote97c391062bafd87b9c76134f6187b68881b4d7b8,
  locald1bcb79639b90d7f69c15589939f0e38389e5526,
  exact treef5377ca55c3ff92bd230f624151b687547f1bda1.
- Run43276869221 PASSED all3 jobs: actual Xcode26.2(17C52), SDKiphoneos26.2,
  unsigned arm64 Release1.1.44(46); native13 EACH iPhone11,16,16ProMax,iPadPro13
  (iOS26.2), Flutter3 incl200percent landscape regression, config/preflight5,
  Foundation33, JS bridge, server104. No distribution signature/export/upload.
- Artifacts13971811001(release) and13971124325(simulator), downloaded and verified
  under .local-checks/run-43276869221/{release,simulator}/.
  Sixteen bundled app/SDK privacy manifests, no live Firebase config in simulator.
  Release uses clearly declared synthetic config only for compile verification.
- All16 native frames visually inspected: actual storyboard render now shows
  established logo centred on brand background at every size, no prior Flutter
  frame. Guest/settings/offline screens inspected for all4 models.
  These are simulator/view-render evidence, not real-device GPS/push proof.
- Gallery now30 images on BOTH hosts: native16 + prior browser12 + deletion
  dialog2. Native frames copied RU first then DE; old same-name native images
  replaced. Comments identify simulator vs browser, storyboard render vs OS launch,
  test-induced error vs real outage, and ordinary account read-only checks.
  Private publisher /home/tyotya/audits/ios-prepayment-20261112/publish-stages.py
  verifies artifact source/result before copy.
- Read-only profile-delete dialog check on both origins: opened, screenshot of
  modal only, cancelled. Ordinary testnanny129, zero delete requests, no JS errors;
  no account deactivated. Results/script/screens outsidewebroot in above audit.
- GitHub release branch existence verified: ios-sign and ios-upload both404.
  No Apple app record, certificate issuance, paid enrollment, signed pipeline,
  real push/message, Apple upload or review submission performed.
- NEXT: after membership activation/configuration, use exact verified source SHA
  above to create codex/ios-sign (export only) or explicitly codex/ios-upload,
  with ios-release environment secrets/vars. Do not use documentation HEAD if
  its commit says [skip ci], because that also suppresses release push workflows.
  create_branch tool accepts exact sha. Web main and Android source preserved.
- Owner has no Mac/iPhone; own Mac not necessary for CI/archive/upload. Physical
  device acceptance, positive WK password-form login/reviewer nanny scenario,
  real APNs delivery, full account-data erasure fulfilment and final privacy
  questionnaire remain unverified/unresolved; see release acceptance and Store drafts.

## 30 November — owner sideload IPA requested

Owner explicitly asked to create an IPA for iPhone tests. Existing November12 CI
produced unsigned xcarchive only; IPA not exported, old diagnostics expired.
Separate codex/ios-sideload branch based on verified97c391 source, adding explicit
arm64 Release1.1.44(47) IPA packaging for installation-time signing in Sideloadly/AltStore.
Firebase omitted only for CODE_SIGNING_ALLOWED=NO plus DT_SIDELOAD_NO_PUSH=1;
normal/signed release requirements stay enforced. No synthetic Firebase in artifact;
push unavailable. No Apple/TestFlight upload or private signing material used.
Local config/sideload checks passed; macOS CI and actual artifact validation pending.
Private evidence: /home/tyotya/audits/ios-sideload-20261130/.

- Sideload run46375973940 PASSED on source0af2befd4f6836755796c7db2a89df4172319da1.
  Artifact15356227674 downloaded/CRC+SHA checked. IPA1.1.44(47), actual arm64
  Mach-O, SDKiphoneos26.2, 7,779,189bytes, sha256
  e6d9719ecfbf34715e6ac5aa81250df9b3e6afc0a016ef057f9c0a8ebca1fc16.
  No Firebase config/provisioning profile; no fake config, no private signing data.
  Published on both servers at uploads/app/dobraya-tetya-ios-1.1.44-47-sideload.ipa.
  Install through Sideloadly/AltStore signing, not Safari directly. Push unavailable;
  physical-device installation/GPS remains for the owner's test.
  Later source1b80338eab81183e20fa6a49c1793c4a049ce402 adds only SIDELOAD_TEST docs;
  duplicate workflow run46376064392 was queued by that documentation push.

## 30 November — remove unsolicited native toolbar, build48

Owner questioned top «Геолокация выключена» banner/settings login prompt. Removed
Flutter AppBar and unused tracking presentation state; native server authorization,
background consent/policy and web profile controls unchanged. No role/auth bypass.
4 workspace tests passed including toolbar absence and landscape/large-text retry.
Private Flutter test-render loading/error screenshots inspected (mock WK/Ahem font,
not actual iPhone screenshots). Run46378464629 PASSED, source
94f3730b7885336796a06e38645eb24a1d4933c0, artifact15357766605.
IPA1.1.44(48), arm64, SDK26.2, 7,710,948bytes, SHA256
5d8b922276664cc8091711d9ec8981908e594668c934b9d4c8ff78c96e762e23.
ZIP/CRC/Mach-O/plist/source verified, published DE+RU as
uploads/app/dobraya-tetya-ios-1.1.44-48-sideload.ipa; public download rechecked.
No push, local signing still required. Actual user role was not confirmed; absence
of geoPolicy is not evidence of a logged-in nanny authentication defect.

## 3 December — role geo, parent single fix and notification sounds

Own administrator choosing nanny persists role_chosen without altering level.
iOS permits own admin/god/editor in nanny role, approved application and existing
trip/working schedule policy. Other roles return allowed=false, point write403.
Native cookie whitelist now forwards modern ttimp; API rejects ttimp and legacy
sfuser_direct. Old48 omits modern mask marker; cannot claim mask-safe on old IPA.
openGeoSettings restores background consent access lost when toolbar48 removed.
Parent profile button uses explicit one-shot native/browser GPS, local sessionStorage
uid draft only. No parent background tracking, server storage or urgent order integration.
Push identity only for nanny policy, revoke once on role transition.
First-touch warmup uses muted separate audio instead of ignored iPhone volume=0.
Realtime bootstrap starts at latest server event to avoid old-history sound.
Tests:61 geo,35 push,18 visibility, bridge,4 Flutter widgets, analyze clean on
sdk/flutter-play. Browser regression and actual FPM authenticated isolated admin+nanny
on both origins passed. Parent explicit browser fix passed; denied mask passed.
QA deactivated, application and roles removed; no live-user QA writes.
Audit /home/tyotya/audits/ios-role-parent-20261203. Native source/build49 pipeline
prepared; Xcode NOT run and new IPA NOT published. Pipeline gates packaging on
native simulator tests + Foundation checks. GITHUB_PAT_TOKEN absent in current
exec environment. Owner specifies API repo entrixy/ios-build. including trailing dot.
Never print/store token in Git. Plugin currently returns Unknown tool.

API access confirmed 3Dec via owner-provided temporary transfer file (not in repo).
Build repository entrixy/ios-build., isolated codex/dobraya-tetya-ios-49 branch,
commit8bf99f59a558ac78e992cc20a7f7404dfa36cd72. Main Entrixy source/workflow
preserved. Sources under dobra-tetya/, dedicated workflow, existing main-only
Entrixy workflow does not trigger. Run47090831993 queued, no native result yet.


## Release configuration-only fix — 24 December 2026

Owner confirmed Team CP46V8S2XP, original Bundle ID ru.tyotya.nanny.ios, ASC app6851652438 and matching Distribution profile/certificate. Config-only Flutter preparation now passes --no-codesign so it does not attempt automatic signing before manual Distribution archive. Subsequent xcodebuild archive/export, profile checks and codesign verification remain unchanged. No signed build, upload or App Review is authorized for this change. Source-check CI must pass before updating the distribution workflow pinned SHA. Secrets already exist in protected ios-release; IOS_SIGNING_ENABLED and IOS_UPLOAD_TO_APPLE remain false. Exact-SHA CI result is recorded in the task audit rather than inferred from this source change.

## Runner-only Distribution signing — 25 December 2026

Archive arguments now use DT_RUNNER_* inputs, consumed only by the Runner target's
Release configuration. No global provisioning profile, signing style, identity,
team or signing flags are passed to Swift Package targets. Runner defaults retain
automatic development signing outside the distribution script. Distribution
certificate/profile matching, production APNs validation, signed archive checks,
manual export and config-only Flutter --no-codesign are unchanged. Signing and
upload remain disabled; unsigned CI does not prove a signed IPA was produced.
