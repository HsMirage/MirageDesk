# Keep MirageDesk JNI callbacks intact if minification is ever enabled.
-keepclassmembers class com.miragedesk.app.bridge.MirageNative {
    public static void onNativeEvent(java.lang.String);
    public static void onNativeClipboard(java.lang.String);
    public static void onVideoSizeChanged(int, int);
}
