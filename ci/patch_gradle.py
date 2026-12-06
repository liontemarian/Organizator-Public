"""Ajustează proiectul Android generat de `flutter create` (minSdk + desugaring)."""
import pathlib
import re
import sys

kts = pathlib.Path("android/app/build.gradle.kts")
groovy = pathlib.Path("android/app/build.gradle")

if kts.exists():
    s = kts.read_text()
    s = re.sub(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 23", s)
    if "isCoreLibraryDesugaringEnabled" not in s:
        s = s.replace("compileOptions {",
                      "compileOptions {\n        isCoreLibraryDesugaringEnabled = true", 1)
    if "desugar_jdk_libs" not in s:
        s += '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")\n}\n'
    kts.write_text(s)
    path = kts
elif groovy.exists():
    s = groovy.read_text()
    s = re.sub(r"minSdk(Version)?\s*=?\s*flutter\.minSdkVersion", "minSdkVersion 23", s)
    if "coreLibraryDesugaringEnabled" not in s:
        s = s.replace("compileOptions {",
                      "compileOptions {\n        coreLibraryDesugaringEnabled true", 1)
    if "desugar_jdk_libs" not in s:
        s += "\ndependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'\n}\n"
    groovy.write_text(s)
    path = groovy
else:
    sys.exit("Nu găsesc android/app/build.gradle(.kts)")

# Reguli R8 (ML Kit): fișierul e copiat din android_overrides în workflow.
text = path.read_text()
if "proguard-rules.pro" not in text:
    if path.suffix == ".kts":
        text = text.replace('release {', 'release {\n            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")', 1)
    else:
        text = text.replace('release {', "release {\n            proguardFiles getDefaultProguardFile('proguard-android-optimize.txt'), 'proguard-rules.pro'", 1)
    path.write_text(text)
    if "proguard-rules.pro" not in text:
        sys.exit(f"Nu am putut adăuga regulile R8 în {path}")
for needle in ("23", "desugar_jdk_libs"):
    if needle not in text:
        sys.exit(f"Patch eșuat pentru {path}: lipsește {needle}")
print(f"Patch aplicat: {path}")

# Lint-ul Android are un bug cu unele versiuni de plugin (ex. image_picker_android:
# „Unexpected failure during lint analysis”). Nu e necesar pentru APK → îl oprim.
root_kts = pathlib.Path("android/build.gradle.kts")
root_groovy = pathlib.Path("android/build.gradle")
snippet_kts = '''
subprojects {
    tasks.matching { it.name.startsWith("lintVital") }.configureEach { enabled = false }
}
'''
snippet_groovy = '''
subprojects {
    tasks.matching { it.name.startsWith("lintVital") }.configureEach { enabled = false }
}
'''
if root_kts.exists():
    t = root_kts.read_text()
    if "lintVital" not in t:
        root_kts.write_text(t + snippet_kts)
    print(f"Lint oprit: {root_kts}")
elif root_groovy.exists():
    t = root_groovy.read_text()
    if "lintVital" not in t:
        root_groovy.write_text(t + snippet_groovy)
    print(f"Lint oprit: {root_groovy}")
