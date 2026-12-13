#!/usr/bin/env bash
# Request GPS readings on a clean emulator, as a mapping app does during a drive.
# This separate test package cannot send notifications or communicate with Multi Parcels.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && $(adb shell getprop ro.kernel.qemu | tr -d '\r') == 1 ]]
d="$(mktemp -d)"
cd "$d"
jar="$ANDROID_HOME/platforms/android-35/android.jar"
export PATH="$ANDROID_HOME/build-tools/35.0.0:$PATH"
cat > AndroidManifest.xml <<'EOF'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="test.emulator.gps">
    <uses-sdk android:minSdkVersion="29" android:targetSdkVersion="30"/>
    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
    <application android:label="Emulator GPS">
        <activity android:name=".Drive" android:exported="true"/>
    </application>
</manifest>
EOF
cat >Drive.java <<'EOF'
package test.emulator.gps;
import android.app.Activity;
import android.location.*;
import android.os.Bundle;
import android.widget.TextView;

public class Drive extends Activity implements LocationListener {
    TextView view;
    LocationManager manager;
    public void onCreate(Bundle state) {
        super.onCreate(state);
        view = new TextView(this);
        view.setText("Waiting for emulator GPS");
        view.setGravity(17);
        setContentView(view);
        manager = getSystemService(LocationManager.class);
    }
    public void onResume() {
        super.onResume();
        manager.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000, 0, this);
    }
    public void onPause() {
        manager.removeUpdates(this);
        super.onPause();
    }
    public void onLocationChanged(Location location) {
        String fix = location.getLatitude() + ", " + location.getLongitude();
        view.setText("Emulator GPS\\n" + fix);
        android.util.Log.i("EmulatorGPS", fix);
    }
}
EOF
javac --release 11 -cp "$jar" -d . Drive.java
d8 --lib "$jar" --min-api 29 test/emulator/gps/Drive.class
aapt package -f -M AndroidManifest.xml -I "$jar" -F gps.apk
aapt add gps.apk classes.dex
zipalign 4 gps.apk aligned.apk
# Fresh disposable emulator-only key, independent of any signing account.
keytool -genkeypair -keystore simulator.p12 -alias emulator -keyalg RSA -validity 1 -storepass simulator -dname "CN=Emulator"
apksigner sign --ks simulator.p12 --ks-pass pass:simulator --out test.apk aligned.apk
adb install -g test.apk
