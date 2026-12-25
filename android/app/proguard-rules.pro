# Google ML Kit (on-device translation) discovers its components by
# reflection; R8 would otherwise strip their no-argument constructors and the
# plugin fails to register in release builds ("NoSuchMethodException ...
# NaturalLanguageTranslateRegistrar.<init>").
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_translate.** { *; }
-keep class com.google.android.gms.internal.mlkit_common.** { *; }
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }
-keep class com.google_mlkit_translation.** { *; }
-keep class com.google_mlkit_commons.** { *; }
-dontwarn com.google.mlkit.**

# ML Kit digital ink brings in WorkManager (model downloads). WorkManager
# starts before the app and creates its Room database by reflection; without
# these rules R8 strips WorkDatabase_Impl and the release app closes on launch
# ("Failed to create an instance of androidx.work.impl.WorkDatabase").
-keep class * extends androidx.room.RoomDatabase { <init>(); }
-keep class androidx.work.impl.WorkDatabase_Impl { *; }
-keep class androidx.work.impl.** { *; }
-keep class com.google_mlkit_digital_ink_recognition.** { *; }

# Tesseract: its native code looks up these classes and fields by name.
-keep class com.googlecode.tesseract.android.** { *; }
-keep class com.googlecode.leptonica.android.** { *; }
