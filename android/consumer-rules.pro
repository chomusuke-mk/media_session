# Consumer ProGuard/R8 rules automatically merged into apps depending on media_session.

# Preserve media_session plugin classes, Android services, activities, and Pigeon codecs/DTOs.
-keep class dev.chomusuke.media_session.** { *; }
-keep interface dev.chomusuke.media_session.** { *; }

# Preserve Jetpack Media3 session, notification, and common player symbols used by media_session.
-keep class androidx.media3.session.** { *; }
-keep interface androidx.media3.session.** { *; }
-keep class androidx.media3.common.** { *; }
-keep interface androidx.media3.common.** { *; }

# Preserve generic signatures and annotations required by Pigeon and Media3 Kotlin interop.
-keepattributes Signature, InnerClasses, EnclosingMethod, RuntimeVisibleAnnotations
