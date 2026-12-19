# Geofencing

Android background enter and exit events via Google Play Services. Private development package, `composer require surfacephp/geofencing:dev-main`
after registering this repository as a Composer VCS source. Rebuild the native app.

```php
use Surface\Geofencing\Geofencing;

Geofencing::add('office', 52.52, 13.405);
Geofencing::drain();
Geofencing::remove('office');
```

Obtain explicit consent and precise location permission first, then ask the user to enable “Allow all the time” in Settings. Requires Play Services. A fence lasts until removed or reboot; register again after reboot. drain consumes up to 100 records `{id,event,time}` (milliseconds); no coordinates are recorded. Events may be delayed. Remove fences when tracking ends. Check store background location policy before distributing.

Run `composer test` for the PHP bridge contract. Native behavior requires a device.
 Regenerate the manifest AAR with `python3 bin/manifest` after editing XML.
