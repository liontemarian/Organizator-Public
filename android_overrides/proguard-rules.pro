# ML Kit: aplicația folosește doar recunoașterea pentru alfabetul latin.
# Pluginul face referire și la modelele pentru chineză / japoneză / coreeană / devanagari,
# care nu sunt incluse → R8 nu trebuie să le caute.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
-keep class com.google.mlkit.** { *; }
