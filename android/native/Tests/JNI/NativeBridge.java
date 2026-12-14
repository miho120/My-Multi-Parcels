package pl.homelabs.multiparcels;

import static java.nio.charset.StandardCharsets.UTF_8;

// Same package, class and method signature as the Kotlin object. No Android runtime required.
final class NativeBridge {
    static { System.loadLibrary("parcel_jni"); }
    private native byte[] request(byte[] data);
    private native byte[] refreshProgress();

    private String send(String payload) {
        String result = new String(request(payload.getBytes(UTF_8)), UTF_8);
        if (!result.contains("\"profiles\":") || result.contains("\"fatal\":true")) {
            throw new AssertionError("Expected snapshot");
        }
        return result;
    }

    public static void main(String[] args) {
        NativeBridge bridge = new NativeBridge();
        if (!new String(bridge.refreshProgress(), UTF_8).equals("{}")) throw new AssertionError("Unexpected progress");
        bridge.send("{\"op\":\"init\",\"lang\":\"pl\"}");
        String label = "Paczka dla Zuzi 📦 Łódź";
        String result = bridge.send("{\"op\":\"addProfile\",\"phone\":\"600111222\",\"alias\":\"" + label + "\"}");
        if (!result.contains(label)) throw new AssertionError("UTF-8 round trip failed");
        if (bridge.send("{\"op\":\"demo\"}").contains(label)) throw new AssertionError("Data leaked into demo");
        if (!bridge.send("{\"op\":\"exitDemo\"}").contains(label)) throw new AssertionError("Profile lost");
        if (!new String(bridge.refreshProgress(), UTF_8).equals("{}")) throw new AssertionError("Progress leaked");
        try {
            bridge.request(new byte[4]);
            throw new AssertionError("Accepted an invalid NUL in a JSON request");
        } catch (IllegalArgumentException expected) { }
        System.out.println("JNI round trip OK");
    }
}
