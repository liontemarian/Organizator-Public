"""Semnează build-ul cu cheia de release dacă e configurată în GitHub Secrets.

Fără secrete, build-ul folosește cheia de debug din ci/debug.keystore (bună pentru
teste și instalare directă, dar NU pentru Google Play).
"""
import base64
import os
import pathlib
import re

b64 = os.environ.get("KEYSTORE_B64", "").strip()
if not b64:
    print("Fără cheie de release în Secrets → semnare cu cheia de debug.")
    raise SystemExit(0)

ks = pathlib.Path("android/app/release.jks")
ks.write_bytes(base64.b64decode(b64))
pathlib.Path("android/key.properties").write_text(
    f"storePassword={os.environ['KEYSTORE_PASS']}\n"
    f"keyPassword={os.environ.get('KEY_PASS') or os.environ['KEYSTORE_PASS']}\n"
    f"keyAlias={os.environ['KEY_ALIAS']}\n"
    f"storeFile=release.jks\n"
)

kts = pathlib.Path("android/app/build.gradle.kts")
s = kts.read_text()
header = '''import java.util.Properties
import java.io.FileInputStream

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}
'''
if "keystoreProperties" not in s:
    s = header + s
    s = s.replace("buildTypes {", '''signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String
            keyPassword = keystoreProperties["keyPassword"] as String
            storeFile = file(keystoreProperties["storeFile"] as String)
            storePassword = keystoreProperties["storePassword"] as String
        }
    }
    buildTypes {''', 1)
    s = re.sub(r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
               'signingConfig = signingConfigs.getByName("release")', s)
    kts.write_text(s)
print("Semnare cu cheia de release configurată.")
