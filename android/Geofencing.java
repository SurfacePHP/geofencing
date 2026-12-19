package dev.surfacephp.plugins.geofencing;

import android.app.*;
import android.content.*;
import android.net.Uri;
import android.os.*;
import dev.surfacephp.app.SurfacePlugin;
import java.util.function.Consumer;
import org.json.*;
import com.google.android.gms.location.*;
import com.google.android.gms.tasks.Task;

public final class Geofencing implements SurfacePlugin {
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
            GeofencingEvent e = GeofencingEvent.fromIntent(intent);
            if (e == null || e.hasError() || e.getTriggeringGeofences() == null) return;
            int kind = e.getGeofenceTransition();
            if (kind != Geofence.GEOFENCE_TRANSITION_ENTER && kind != Geofence.GEOFENCE_TRANSITION_EXIT) return;
            try {
                JSONArray records = events(context);
                for (Geofence fence : e.getTriggeringGeofences()) {
                    records.put(new JSONObject().put("id",fence.getRequestId()).put("time",System.currentTimeMillis())
                        .put("event",kind == Geofence.GEOFENCE_TRANSITION_ENTER ? "enter" : "exit"));
                    while (records.length() > 100) records.remove(0);
                }
                prefs(context).edit().putString("queue",records.toString()).apply();
            } catch (JSONException invalid) { prefs(context).edit().remove("queue").apply(); }
        }
    }

    public void call(Activity host, String op, JSONObject args, Consumer<JSONObject> done) {
        try {
            if ("drain".equals(op)) {
                JSONArray records = events(host);
                prefs(host).edit().remove("queue").apply();
                done.accept(result(records,null));
                return;
            }
            String id = args.getString("id");
            if (!id.matches("[a-zA-Z0-9_-]{1,64}")) throw new IllegalArgumentException();
            GeofencingClient client = LocationServices.getGeofencingClient(host);
            Task<Void> task;
            if ("remove".equals(op)) {
                task = client.removeGeofences(java.util.Collections.singletonList(id));
            } else if ("add".equals(op)) {
                if (host.checkSelfPermission("android.permission.ACCESS_FINE_LOCATION") != 0
                        || host.checkSelfPermission("android.permission.ACCESS_BACKGROUND_LOCATION") != 0) {
                    done.accept(result(null,"background_location_required")); return;
                }
                int radius = args.getInt("radius");
                if (radius < 100 || radius > 100000) throw new IllegalArgumentException();
                Geofence fence = new Geofence.Builder().setRequestId(id)
                    .setCircularRegion(args.getDouble("latitude"),args.getDouble("longitude"),radius)
                    .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_ENTER | Geofence.GEOFENCE_TRANSITION_EXIT)
                    .setExpirationDuration(Geofence.NEVER_EXPIRE).build();
                PendingIntent target = PendingIntent.getBroadcast(host,0,new Intent(host,Receiver.class),
                    PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_MUTABLE);
                task = client.addGeofences(new GeofencingRequest.Builder().addGeofence(fence)
                    .setInitialTrigger(0).build(),target);
            } else throw new IllegalArgumentException();
            task.addOnCompleteListener(t -> done.accept(t.isSuccessful() ? result(true,null) : result(null,"fence_failed")));
        } catch (Exception invalid) { done.accept(result(null,"invalid_fence")); }
    }
}
