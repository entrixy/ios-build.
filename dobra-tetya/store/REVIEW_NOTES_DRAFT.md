# Draft only — complete before submission

Do not submit these notes until the real signed build and reviewer account have
been verified. Do not put the reviewer password, phone or Apple keys in Git.

## English notes for App Review

This is the working application for drivers providing child accompaniment services
through Dobraya Tyotya. Drivers manage their assigned trips, see route details,
update trip stages and communicate with the parent.

Native location is used to show the driver's progress to the parent during an
authorized trip. Background location is optional and starts from the foreground
with the driver's consent. It allows location updates to continue while the
driver uses a separate navigation application or locks the screen. A visible iOS
location indicator is enabled. Before pickup, the parent receives the driver's
position only within one kilometre of the pickup point.

Location settings are available in Profile. The options are Never, During a trip,
and Working hours. Working hours requires an explicitly configured schedule.
Location access is checked by the server for the authenticated driver. Logout,
ineligible trip state, expired authorization and revocation stop the old scope.

The gear button in the native toolbar opens notification and background location
settings. Notifications inform the driver about relevant service events; tapping
a notification opens the appropriate application screen for its current owner.

Review login: enter the dedicated nanny account credentials in App Store Connect's
separate account fields. The existing Google parent-only account is not suitable.
Supply an isolated review scenario with accessible trip details. Do not manipulate
real customer trips or queue fake messages to production customers for review.

## Internal fields still to complete

- Tested nanny credentials, phone/2FA instructions and accessible test scenario.
- English navigation steps checked on the final signed build (Russian UI).
- Owner's real review contact details and copyright.
- Actual account/data deletion fulfilment details, confirmed time and confirmation
  procedure. Existing button currently deactivates and notifies admins; this is
  not evidence that related personal data has been erased.
- Actual background/push test evidence. Simulator/mocked transport tests cannot
  be described to Apple as a real completed journey or APNs delivery test.
