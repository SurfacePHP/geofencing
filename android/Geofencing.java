package dev.surfacephp.plugins.geofencing;

import android.app.*;
import android.content.*;
import android.os.*;
import dev.surfacephp.app.SurfacePlugin;
import java.util.Collections;
import java.util.Set;
import java.util.WeakHashMap;
import java.util.function.Consumer;
import org.json.*;
import com.google.android.gms.location.*;
import com.google.android.gms.tasks.Task;

public final class Geofencing implements SurfacePlugin {
    private static final String ID = "[a-zA-Z0-9_-]{1,64}";
    // All provider completions and plugin calls are delivered on the main
    // thread. Play Services has no cancellation API for an in-flight change.
    private static final Set<Change> abandoned = Collections.newSetFromMap(new WeakHashMap<>());
    private final Handler main = new Handler(Looper.getMainLooper());
    private Change active;
    private boolean destroyed;

    static JSONObject result(Object value, String error) {
        try {
            return new JSONObject().put("ok", error == null)
                .put(error == null ? "value" : "error", error != null ? error : value == null ? JSONObject.NULL : value);
        } catch (JSONException impossible) { throw new AssertionError(impossible); }
    }

    private static SharedPreferences prefs(Context c) { return c.getSharedPreferences("surface_fences",0); }
    private static JSONArray events(Context c) throws JSONException {
        return new JSONArray(prefs(c).getString("queue","[]"));
    }

    public static final class Receiver extends BroadcastReceiver {
        @Override public void onReceive(Context context, Intent intent) {
            try {
                GeofencingEvent e = GeofencingEvent.fromIntent(intent);
                if (e == null || e.hasError() || e.getTriggeringGeofences() == null) return;
                int kind = e.getGeofenceTransition();
                if (kind != Geofence.GEOFENCE_TRANSITION_ENTER && kind != Geofence.GEOFENCE_TRANSITION_EXIT) return;
                JSONArray records = events(context);
                for (Geofence fence : e.getTriggeringGeofences()) {
                    if (fence == null || fence.getRequestId() == null || !fence.getRequestId().matches(ID)) continue;
                    records.put(new JSONObject().put("id",fence.getRequestId()).put("time",System.currentTimeMillis())
                        .put("event",kind == Geofence.GEOFENCE_TRANSITION_ENTER ? "enter" : "exit"));
                    while (records.length() > 100) records.remove(0);
                }
                prefs(context).edit().putString("queue",records.toString()).apply();
            } catch (JSONException | RuntimeException invalid) {
                // Do not lose earlier events when the next broadcast is malformed.
            }
        }
    }

    private final class Change {
        final String id;
        final GeofencingClient client;
        final boolean adding;
        final Runnable timeout = () -> abandon("monitoring_timeout");
        Consumer<JSONObject> callback;

        Change(String id, GeofencingClient client, boolean adding, Consumer<JSONObject> callback) {
            this.id = id;
            this.client = client;
            this.adding = adding;
            this.callback = callback;
        }

        void finish(String error) {
            if (active != this) return;
            active = null;
            main.removeCallbacks(timeout);
            Consumer<JSONObject> done = callback;
            callback = null;
            done.accept(result(true, error));
        }

        void abandon(String error) {
            if (active != this) return;
            if (adding) abandoned.add(this);
            finish(error);
        }

        void completed(Task<Void> task) {
            if (active == this) {
                finish(task.isSuccessful() ? null : "fence_failed");
            } else if (abandoned.remove(this) && task.isSuccessful()) {
                // The user never received a successful registration. Request
                // cleanup unless another registration has reused the same ID.
                try { client.removeGeofences(Collections.singletonList(id)); }
                catch (RuntimeException ignored) {}
            }
        }
    }

    @Override public void onHostDestroyed() {
        destroyed = true;
        if (active != null) active.abandon("cancelled");
    }

    @Override public void call(Activity host, String op, JSONObject args, Consumer<JSONObject> done) {
        if (destroyed) { done.accept(result(null, "cancelled")); return; }
        if ("drain".equals(op)) {
            JSONObject response;
            try {
                JSONArray records = events(host);
                prefs(host).edit().remove("queue").apply();
                response = result(records, null);
            } catch (JSONException | RuntimeException invalid) {
                prefs(host).edit().remove("queue").apply();
                response = result(null, "invalid_events");
            }
            done.accept(response);
            return;
        }
        if (active != null) { done.accept(result(null, "busy")); return; }
        String id = args.optString("id");
        boolean adding = "add".equals(op);
        if (!(args.opt("id") instanceof String) || !id.matches(ID) || (!adding && !"remove".equals(op))) {
            done.accept(result(null, "invalid_fence"));
            return;
        }
        Context context = host.getApplicationContext();
        Geofence fence = null;
        if (adding) {
            int radius = args.optInt("radius");
            double lat = args.optDouble("latitude"), lon = args.optDouble("longitude");
            if (!(args.opt("radius") instanceof Integer) || radius < 100 || radius > 100000
                    || !(args.opt("latitude") instanceof Number) || !(args.opt("longitude") instanceof Number)
                    || !Double.isFinite(lat) || Math.abs(lat) > 90 || !Double.isFinite(lon) || Math.abs(lon) > 180) {
                done.accept(result(null, "invalid_fence"));
                return;
            }
            if (host.checkSelfPermission("android.permission.ACCESS_FINE_LOCATION") != 0
                    || host.checkSelfPermission("android.permission.ACCESS_BACKGROUND_LOCATION") != 0) {
                done.accept(result(null,"background_location_required"));
                return;
            }
            fence = new Geofence.Builder().setRequestId(id).setCircularRegion(lat, lon, radius)
                    .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_ENTER | Geofence.GEOFENCE_TRANSITION_EXIT)
                    .setExpirationDuration(Geofence.NEVER_EXPIRE).build();
        }
        try {
            GeofencingClient client = LocationServices.getGeofencingClient(context);
            Change change = new Change(id, client, adding, done);
            Task<Void> task;
            if (adding) {
                PendingIntent target = PendingIntent.getBroadcast(context, 0, new Intent(context, Receiver.class),
                    PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_MUTABLE);
                task = client.addGeofences(new GeofencingRequest.Builder().addGeofence(fence)
                    .setInitialTrigger(0).build(),target);
                abandoned.removeIf(previous -> id.equals(previous.id));
            } else {
                task = client.removeGeofences(Collections.singletonList(id));
            }
            active = change;
            main.postDelayed(change.timeout, 30000);
            task.addOnCompleteListener(change::completed);
        } catch (RuntimeException | LinkageError unavailable) {
            if (active != null) active.finish("monitoring_unavailable");
            else done.accept(result(null, "monitoring_unavailable"));
        }
    }
}
