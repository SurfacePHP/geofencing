<p align="center">
  <a href="https://github.com/SurfacePHP/surface"><img src="docs/banner.svg" alt="SurfacePHP Geofencing" width="100%"></a>
</p>

<p align="center"><strong>Region entry and exit events via Google Play Services and Core Location</strong></p>

<p align="center"><a href="LICENSE">MIT</a> · <a href="https://opencollective.com/surfacephp">Sponsor SurfacePHP</a></p>

Android and iOS region entry and exit events.

With the private catalog configured, run `surface plugin add geofencing`
in the project. Rebuild the native app. The `places` example tests entry,
exit and removal with a synthetic route on a disposable emulator.

```php
use Surface\Geofencing\Geofencing;

Geofencing::add('office', 52.52, 13.405)->then($registered, $failed);
// On resume, after registration:
Geofencing::drain()->then($showEvents, $failed);
// When the user switches monitoring off:
Geofencing::remove('office')->then($removed, $failed);
```

Obtain explicit consent and precise location permission first. On Android ask the user to enable “Allow all the time” in Settings. Android requires Play Services. Register again after reboot. drain consumes up to 100 records `{id,event,time}` (milliseconds); no coordinates are recorded. Events may be delayed. Remove fences when tracking ends. Check store background location policy before distributing.

Use a stable ASCII ID (1–64 letters, digits, underscores or hyphens) and
a radius of 100–100,000 metres. Await each `add()` or `remove()` before
starting the next change. The Android client rejects overlap with `busy`.
After upgrading, rebuild the native app. Handle `background_location_required`,
`fence_failed`, `monitoring_unavailable` and `monitoring_timeout`. A change
times out after 30 seconds. Cleanup of a late registration is best effort:
Play Services cannot cancel an in-flight change. Explicitly remove a known
ID after an uncertain outcome if the user no longer wants monitoring.
Confirmed fences survive activity destruction; the plugin stores only
events. Re-register from your application's consented settings when needed.

On iOS call `drain()` at launch to initialize the Core Location delegate. Only call `add()`
after a user action in the foreground (`foreground_required`). Without Always authorization it requests permission when possible
and returns `background_location_required`; retry once access is granted. Precise location
must be enabled. Add one region at a time (20 per app including other features).
Background App Refresh and system policy affect relaunch. Use the SDK's shared
location descriptions when combining with the Location plugin.
An iOS registration expires after 30 seconds. A retry with the same ID
ignores callbacks from the previous attempt. Closing the host cancels
pending registration (`host_closed`); previously confirmed regions stay
registered. Rebuild the app for these lifecycle changes.

Run `composer test` for the PHP bridge contract. Native behavior requires a device.
 Regenerate the manifest AAR with `php bin/manifest` after editing XML.
