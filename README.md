# Organizator — instalare pe Android

Aplicație Flutter: calendar + asistent Gemini (text și poze) + citire email + notificări pentru evenimentele prioritare.

## Varianta ușoară: APK construit de GitHub (nu instalezi nimic)
1. Creează un repository privat pe github.com (ex. `organizator`).
2. „Add file → Upload files” și trage în el **tot conținutul** folderului (inclusiv `.github`, `ci`, `android_overrides`, `lib`, `pubspec.yaml`).
   Dacă `.github` nu apare la upload, creează manual fișierul `.github/workflows/build.yml` și lipește conținutul.
3. Tab **Actions** → așteaptă ~10 min să devină verde.
4. Pe telefon: deschide repo-ul → **Releases** → descarcă `organizator-N.apk` → instalează (permite „surse necunoscute”).
La fiecare modificare urcată, apare automat un APK nou, care se instalează peste cel vechi fără să pierzi datele.

## Email (RCC + concursuri)
- Gmail: contul Google → Securitate → **Verificarea în 2 pași** pornită → myaccount.google.com/apppasswords → creează o parolă (16 litere).
- În aplicație: Setări → Email → adresa + parola de aplicație → Testează → pornește „Verifică emailul automat” → Salvează.
- Prima verificare se uită la ultimele 14 zile, apoi doar la emailurile noi (maxim 25 o dată). Emailurile nu sunt marcate ca citite.
- Gemini păstrează doar ce ține de filtrul din Setări (implicit: masterat RCC USV + concursuri/hackathoane/conferințe). Restul e ignorat.
- Evenimentele din email au iconița ✉ și, în notițe, subiectul și expeditorul emailului. Examenele, termenele și concursurile sunt puse automat ca prioritare (notificare cu o zi înainte).
- Butonul ✉ din calendar verifică imediat.

## Varianta manuală (build pe laptop)

## Ce îți trebuie (o singură dată)
- Flutter SDK: https://docs.flutter.dev/get-started/install/windows/mobile
- Android Studio (pentru Android SDK). Rulează `flutter doctor` până e totul verde la Android.
- Pe telefon: Setări → Despre telefon → apasă de 7 ori pe „Număr build” → Opțiuni dezvoltator → **Depanare USB** pornită.

## Pași
1. Într-un folder de lucru (PowerShell):
   ```
   flutter create --org ro.marian --platforms android organizator
   ```
2. Din arhiva asta, copiază peste proiectul nou creat:
   - folderul `lib/` (înlocuiește tot)
   - `pubspec.yaml`
   - `android_overrides/AndroidManifest.xml` → `organizator/android/app/src/main/AndroidManifest.xml`
3. Șterge `organizator/test/widget_test.dart` (face referire la aplicația demo).
4. Deschide `organizator/android/app/build.gradle.kts` și modifică:
   ```kotlin
   android {
       // ...
       compileOptions {
           isCoreLibraryDesugaringEnabled = true      // <- adaugă linia asta
           sourceCompatibility = JavaVersion.VERSION_11
           targetCompatibility = JavaVersion.VERSION_11
       }
       defaultConfig {
           // ...
           minSdk = 23                                // <- în loc de flutter.minSdkVersion
       }
   }

   dependencies {                                     // <- adaugă blocul la final
       coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
   }
   ```
   (Dacă ai `build.gradle` fără `.kts`: `coreLibraryDesugaringEnabled true` și
   `coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'`.)
5. În folderul `organizator`:
   ```
   flutter pub get
   flutter run --release        # cu telefonul conectat prin USB
   ```
   sau `flutter build apk --release` și instalezi
   `build/app/outputs/flutter-apk/app-release.apk` pe telefon.

## Prima pornire
- Acceptă permisiunea de notificări.
- Tab **Setări** → lipește cheia Gemini → Salvează → Testează.
- La „Alarme exacte” apasă **Permite**, ca notificările să vină la minut.
- Pe Samsung/Xiaomi: pune aplicația pe „Fără restricții” la baterie, altfel sistemul poate omorî notificările.

## Cum funcționează
- **Calendar**: lună / 2 săptămâni / săptămână. Puncte colorate pe zile (roșu = prioritar). Apasă pe o zi ca să vezi lista, `+` pentru eveniment nou.
- **Eveniment**: titlu, zi, oră start/sfârșit (ține apăsat pe „Până” ca să scoți sfârșitul), categorie (Job / Master / Personal / Altele), prioritar + reminder, notițe, poze atașate.
- **Asistent**: scrii sau trimiți poze (orar, afiș, bilet), Gemini extrage evenimentele și le pune direct în calendar. Fiecare apare ca un card cu buton **Anulează**. Dacă poza e utilă la eveniment (bilet, afiș), o atașează automat. Poți și întreba „ce am mâine?”.
- **Notificări**: doar pentru evenimentele prioritare — una la reminder-ul ales și una la ora de start. Supraviețuiesc restartului telefonului.

## Unde sunt datele
Totul e local pe telefon (baza de date SQLite + poze în folderul aplicației). Dezinstalarea șterge datele.
