# Organizator (versiunea publică, gratuită)

Calendar pentru oameni care lucrează în ture și învață în același timp.

- Import de orar / program de ture **dintr-o poză**, pe telefon, fără internet (Google ML Kit + parser propriu)
- Program recurent pe săptămâni pare / impare, ture din șabloane, **detectarea suprapunerilor**
- Notițe cu liste de bifat, text din poză, căutare, legate de evenimente
- **Asistent AI opțional cu cheia proprie** (Gemini, OpenAI, Claude, Ollama), cu permisiuni, confirmare și istoric
- Widget + rezumatul zilei (simplu sau scris de AI)
- Profil cu statistici: timp liber, muncă, facultate, pe zi / săptămână / lună
- Română și engleză, temă luminoasă / întunecată, fără cont, datele rămân pe telefon

## Build

Fiecare push rulează în GitHub Actions: analiză de cod, teste, APK + AAB, apoi pornește aplicația pe un
emulator Android și salvează capturi de ecran (artefactul `capturi-emulator`).

APK-ul pentru telefon apare în **Releases** (`organizator-N.apk`).

## Google Play

- `organizator-N.aab` din Releases e fișierul pentru Play Console.
- Pentru Play trebuie cheia de semnare de release în GitHub Secrets:
  `RELEASE_KEYSTORE_B64`, `RELEASE_KEYSTORE_PASSWORD`, `RELEASE_KEY_ALIAS`, `RELEASE_KEY_PASSWORD`.
  Fără ele, build-ul e semnat cu cheia de debug (bună pentru teste, nu pentru Play).
- Paginile publice cerute de Play (confidențialitate, termeni, ștergerea datelor) sunt în `docs/`.

## Teste

`test/` conține teste pentru parserul de orar (`schedule_parser_test.dart`) și statistici (`stats_test.dart`).
