# Traceable plugin/renderer names, also used by packaging verification.
-keep class kr.geniu.id4bev.** { *; }
# The Filament libraries reach these classes by name (JNI).
-keep class com.google.android.filament.** { *; }
-dontwarn com.google.android.filament.**
