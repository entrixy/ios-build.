# Scoped server integration

These are server sources and patch records, not iOS bundled resources. Deploy only
runtime PHP via the existing website `scripts/deploy-prod.sh` dry-run/apply with an
explicit file list and prepared source directory. Never copy this entire repository
or server directory to webroot. SQL is applied on the master only, over SSH.

Runtime files deployed on both app origins:

- ajax/ios_geo.php, lib/ios_geo.php
- ajax/ios_push.php, lib/ios_push.php
- lib/trip_geo_visibility.php

Existing `lib/notification.php` and `lib/trip_live_geo.php` were merged per server
using the corresponding patches in `patches/`; unrelated changes preserved. These
patches are review/rollback records, not permission to overwrite newer server files.

`js/profile-page.js` has iOS-only native settings/mode commands and accurate text:
active departure starts during-trip transmission, pre-pickup visibility is limited
to 1 km; working-hours mode uses the explicit schedule. Android descriptions and
commands are preserved. `_app_layout.php` skips leisure SSO only for the native iOS
User-Agent marker; that marker never authenticates an account. Both shared files
were merged/deployed per server and patch records are in `patches/`.

`ios_push_schema.sql` describes the final binding table. An intermediate deployment
was upgraded by adding `state ENUM('prepared','bound','revoked') DEFAULT 'prepared'`.
An empty unused intermediate `ios_push_revocation` table was removed; current code
does not need it. Prepared records are not delivery-enabled; only bound, unrevoked
records matching the current normal nanny user are selected for iOS notifications.

No existing Android geo endpoint or authentication fallback was changed. iOS never
uses their posted user_id/FCM authentication. Android token selection was compared
for 27 users and its payload structure tested without sending a notification.

Tests:

```
php tests/ios_geo_test.php
php tests/ios_push_test.php
php tests/trip_visibility_test.php
```

These use SQLite memory fixtures. Additional actual MySQL checks used verified
connection-local TEMPORARY tables shadowing every library table, on the master;
no persistent production fixture, queue, order or outbound delivery was created.
Private runner: `/home/tyotya/audits/ios-completion-20261112/mysql-isolated.php`.

Rollback requires restoring the matching previous shared functions before removing
their helper files. The two iOS endpoints can be disabled independently; iOS stops
geo on API failure, while Android endpoints remain available. Keep schema until
the corresponding code and legitimate binding state have been assessed.
