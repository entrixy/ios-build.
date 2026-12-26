# Device / guest erasure candidate — 2026-12-26

Source-only candidate, version0.1.2 build7. No production deployment or migration.

Preserves optional website-account association. Device and guest scopes require separate explicit confirmation; website users are not erased by either scope. A protected device-only Keychain receipt is written before HTTP submission. Retries reuse the same request; status recovery does not require the deleted registration. Success must match the request ID before local cleanup. Uncertain replies do not create a replacement device identity or claim completion.

Local checks:11 Swift core/HTTP-contract tests PASS on Swift6.0.3 Linux; modified application/test Swift grammar parse PASS; all1494 Product keys and format tokens agree across seven locales. These are not Apple framework typechecking or physical-device tests.

Pending: new Xcode Debug/Release and hosted/UI tests, real WebSocket runtime integration, approved retention and technical-file policy, publication and matching server activation. Existing build6 Release pass does not cover this candidate. Offline controllers, backups and other phones are explicitly outside this deletion guarantee; already transmitted physical commands cannot be recalled.

The DEBUG simulator-only UI transport is synthetic and must be absent in normal Release. It is not a review account and provides no evidence of real server erasure. API integration is separately tested against disposable MariaDB. No new permissions, App Groups or analytics were added. The receipt is new local technical storage and the candidate server receipt stores a hashed bearer plus minimal result and request fingerprint; retention remains to be approved.
