# Text recognition (google_mlkit_text_recognition): only the Latin model is
# bundled. The plugin also references the Chinese, Devanagari, Japanese and
# Korean models, which are deliberately not included.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# Google finds the parts of ML Kit (the scanner, reading text) and Firebase
# by name and makes them with their empty constructor. Their own rules keep
# the classes but not that, and shrinking took it out: Scan didn't open.
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }
