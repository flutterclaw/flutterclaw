# R8 keeps everything that the manifest and the plugins name. What is left:

# ML Kit reads barcodes and finds its parts by name.
-keep class com.google.mlkit.common.internal.** { *; }
-keep class * implements com.google.firebase.components.ComponentRegistrar { *; }

# Stack traces of crashes stay readable with the mapping file of the release.
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile
