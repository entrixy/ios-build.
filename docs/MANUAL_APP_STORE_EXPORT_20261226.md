# Entrixy 0.1.2 (7): manual App Store archive/export

This entry point builds a signed local archive and IPA, then verifies both. It never uploads, submits for review, changes Apple identifiers or enables backend erasure. Signing preparation is not publication readiness.

Application source is identical to reviewed native `73f232c6639a84222ff769f734ac296468d30193` / public mirror `fb173198a591e386a3de41a95461c70a44d3c5c3`. Later native `dc1128e78234a5bf3a5d2ad57c651e9898c54001` adds only real scrolling to the two UI tests; archive helper additions do not alter app resources, project settings or permissions. The separate handoff gives the exact final commit to check out. Do not mix in Dobraya sources, personal/sideload project generation or build6 products.

## Selected signing contract

Team/prefix `CP46V8S2XP`; shared group `group.com.entrixy.ios`.

| Target | Bundle ID | Manual profile | Profile UUID |
|---|---|---|---|
| Entrixy | com.entrixy.ios | Entrixy App Store 2026 | 211c7025-0fee-4b84-b898-3687c85ffd91 |
| EntrixyWidget | com.entrixy.ios.widget | Entrixy Widget App Store 2026 | 12e6f110-c2c8-4aab-ac38-fc38247a4acf |

Desktop reports existing Distribution certificate resource `3YYSJ74NLV`, expiry2027-12-24. The script does not mistake that portal resource ID for a signing identity: it derives the common certificate SHA-1 from the two actual decoded profiles, requires its Distribution private key in the local keychain, and verifies the leaf certificate of each archived/exported bundle against it.

Both profiles require exact identifiers/team/group and get-task-allow=false, no development/ad-hoc devices, valid expiration and iOS platform. Main requires production APNs, Wi-Fi information and Associated Domains. The signed app must contain `applinks:entrixy.com`; a wildcard permission in the provisioning profile is not accepted as a signed app domain. Widget uses its own profile, with no app APNs entitlement. Source entitlements are unchanged.

## Option A: authorized local Mac

Xcode26.3 selected, XcodeGen>=2.45.1, Python3+PyYAML6.0.3. Use a clean dedicated checkout at the exact handoff SHA. Keep the existing Distribution key and two profiles in desktop private signing storage; never commit them. No ASC API key is needed for archive/export.

Run from that checkout, substituting only actual protected profile paths and the exact handoff SHA:

```sh
python3 scripts/test_app_store_signing_contract.py
python3 scripts/archive_app_store.py --source-sha EXACT_COMMIT_SHA --main-profile /protected/main.mobileprovision --widget-profile /protected/widget.mobileprovision
```

The tool creates a separate `EntrixyStore.xcodeproj`; the main project.yml is unchanged. Target-level profile settings avoid applying the main profile to the widget. Temporary profile installations are removed only if the tool created them; existing installations must match byte-for-byte and are preserved. No account login, key import, provisioning updates or ASC authentication is performed by this local entry point.

It refuses existing output/private project, dirty tracked/untracked source, unexpected Xcode, wrong signing or simulator binaries. The output folder `.local-checks/store-archive` contains archive, exported IPA, ExportOptions.plist and `verified-export.json` with source SHA, signing identity, bundle/profile/entitlement records and actual IPA SHA-256. A failure must not be reported as a verified export. Keep Xcode logs local/protected; failed partial products are not release artifacts.

## Option B: manual GitHub macOS runner

Public mirror: `entrixy/ios-build.` (trailing dot). Workflow `.github/workflows/app-store-signed-export.yml`. It is staged on the handoff branch and is NOT automatically dispatched there. No repository signing secrets existed at server inspection. Desktop may provision ONLY its already authorized Entrixy material as:

- ENTRIXY_STORE_CERTIFICATE_P12_BASE64
- ENTRIXY_STORE_CERTIFICATE_PASSWORD
- ENTRIXY_STORE_MAIN_PROFILE_BASE64
- ENTRIXY_STORE_WIDGET_PROFILE_BASE64

Base64 file content must be one unwrapped line. Keep raw/encoded values out of chat, Git, Shared and logs. No ASC key is needed. The wrapper creates a temporary dedicated keychain, restores the existing search list and deletes the temporary keychain/files in finally. It does not import into the login keychain. The build child receives no signing-secret environment values. This runner should not host unrelated untrusted jobs.

After provisioning secrets, start by pushing the exact reviewed handoff commit to the dedicated trigger branch `ci/store-signed-export-20261226`. Do not push another source commit to that branch. The workflow source gate checks that app/project/entitlement trees still match fb17319; actual GITHUB_SHA is written to the export report. Alternatively workflow_dispatch is available only after this workflow is intentionally registered on the repository default branch; it is NOT assumed registered now. No default/private-main branch merge was performed by server Codex.

The workflow creates just one signed export artifact (7-day retention) on success. No upload step, upload destination, ASC credentials or App Review action exists. Embedded public provisioning profiles in signed products are expected; private keys/P12/standalone secret files are not included. Retain generated artifacts in protected desktop storage rather than publishing raw CI logs.

## Actual verification and remaining gates

Linux: five synthetic contract tests cover valid selected profiles and rejection of wrong names/UUID/team/prefix/platform, expired/ad-hoc/enterprise profiles, invalid distribution entitlements, wildcard signed domains and swapped widget/main profiles. Python/workflow syntax and source diff checks pass. These are not a macOS signed archive test. Actual archive/export and key cleanup on macOS remain unverified until the desktop-authorized invocation succeeds.

Previously normal Release compilation passed;56 original App Store screenshots are complete. Four hosted cleanup/Keychain tests passed in an earlier run. The two real UI confirmation tests still require a successful separate run; archive success cannot replace that result. Review access is not yet a prepared verified Apple guest: no synthetic UI fixture may be passed off as a working production demo. Backend erasure remains OFF in production; deployment, real deletions and retention policy require separate approval. APNs delivery, AASA deployment and actual-device behaviour remain separate checks.

Apple references: [manual distribution and export](https://developer.apple.com/documentation/xcode/customizing-your-distribution-method), [local signing and export options](https://developer.apple.com/videos/play/wwdc2021/10204/). Inspect `xcodebuild -help` on the selected Mac for supported export keys if the toolchain differs; do not silently switch method to upload. Current options explicitly use method app-store-connect, destination export, manual signing and manageAppVersionAndBuildNumber=false.
