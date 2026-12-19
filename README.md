# Geofencing

Android and iOS region entry and exit events. Private development package, `composer require surfacephp/geofencing:dev-main`
after registering this repository as a Composer VCS source. Rebuild the native app.

```php
use Surface\Geofencing\Geofencing;

Geofencing::add('office', 52.52, 13.405);
Geofencing::drain();
Geofencing::remove('office');
```

Obtain explicit consent and precise location permission first. On Android ask the user to enable “Allow all the time” in Settings. Android requires Play Services. Register again after reboot. drain consumes up to 100 records `{id,event,time}` (milliseconds); no coordinates are recorded. Events may be delayed. Remove fences when tracking ends. Check store background location policy before distributing.

On iOS call `drain()` at launch to initialize the Core Location delegate. Only call `add()`
after a user action. Without Always authorization it requests permission when possible
and returns `background_location_required`; retry once access is granted. Precise location
must be enabled. Add one region at a time (20 per app including other features).
Background App Refresh and system policy affect relaunch. Use the SDK's shared
location descriptions when combining with the Location plugin.

Run `composer test` for the PHP bridge contract. Native behavior requires a device.
 Regenerate the manifest AAR with `python3 bin/manifest` after editing XML.
