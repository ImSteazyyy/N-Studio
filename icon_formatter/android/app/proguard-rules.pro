# Flutter & flutter_rust_bridge / JNA
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.util.** { *; }
-keep class com.sun.jna.** { *; }
-keepclassmembers class * extends com.sun.jna.** { *; }
-dontwarn com.sun.jna.**

# App & native bridges
-keep class com.iconformatter.** { *; }
-keepclasseswithmembernames class * {
    native <methods>;
}

# Shizuku & apksig
-keep class rikka.shizuku.** { *; }
-keep class moe.shizuku.server.** { *; }
-dontwarn rikka.shizuku.**
-keep class com.android.apksig.** { *; }
-dontwarn com.android.apksig.**
