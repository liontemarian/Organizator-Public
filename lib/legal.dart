import 'package:flutter/material.dart';

import 'l10n.dart';

/// Termenii și politica de confidențialitate (aceleași texte sunt și în docs/,
/// pentru linkul public cerut de Google Play).
///
/// Nu sunt sfaturi juridice: înainte de o lansare cu plăți, textele trebuie verificate de un jurist.
class Legal {
  static const developer = 'Marian Lionte';

  /// TODO: pune adresa de email reală de contact înainte de publicare.
  static const contact = 'contact: organizator (de completat)';
  static const updated = '2026-12-06';

  static String terms() => L.en ? _termsEn : _termsRo;
  static String privacy() => L.en ? _privacyEn : _privacyRo;

  static const _termsRo = '''
Ultima actualizare: $updated

1. Ce este aplicația
Organizator este o aplicație gratuită de calendar și organizare (evenimente, program recurent, ture, notițe, statistici), dezvoltată de $developer, persoană fizică. Prin folosirea aplicației accepți acești termeni.

2. Folosire
Poți folosi aplicația în scop personal. Nu ai voie să o folosești pentru activități ilegale sau ca să încerci să afectezi funcționarea ei.

3. Asistentul AI și cheia proprie
Funcțiile AI (asistent, rezumat AI, import cu AI) sunt opționale și funcționează doar cu o cheie API pe care ți-o pui singur, de la un furnizor ales de tine (Google, OpenAI, Anthropic sau un server propriu, ex. Ollama). Relația cu acel furnizor, costurile și limitele lui sunt între tine și furnizor. Răspunsurile AI pot fi greșite: verifică datele și orele importante.

4. Importul din poze (OCR)
Recunoașterea textului din poze se face pe telefon. Rezultatul poate conține greșeli; aplicația îți arată ce a găsit ca să verifici înainte de salvare.

5. Datele tale
Datele stau pe telefonul tău. Ești responsabil să faci backup (din Setări → Backup). Detalii în Politica de confidențialitate.

6. Fără garanții
Aplicația este oferită „ca atare”, fără garanții. Dezvoltatorul nu răspunde pentru pierderi rezultate din folosirea aplicației, inclusiv notificări întârziate, ore greșite recunoscute din poze sau răspunsuri AI greșite, în limitele permise de lege.

7. Modificări
Termenii pot fi actualizați. Dacă se schimbă ceva important, aplicația îți va cere din nou acordul.

8. Contact
$developer · $contact
''';

  static const _termsEn = '''
Last updated: $updated

1. What the app is
Organizator is a free calendar and planning app (events, recurring schedule, shifts, notes, statistics), developed by $developer, an individual. By using the app you accept these terms.

2. Use
You may use the app for personal purposes. You may not use it for illegal activities or try to disrupt how it works.

3. AI assistant and your own key
AI features (assistant, AI summary, AI import) are optional and only work with an API key you add yourself, from a provider you choose (Google, OpenAI, Anthropic or your own server, e.g. Ollama). Your relationship with that provider, its costs and limits are between you and the provider. AI answers can be wrong: double-check important dates and times.

4. Import from photos (OCR)
Text recognition from photos runs on your phone. The result may contain mistakes; the app shows you what it found so you can check before saving.

5. Your data
Your data stays on your phone. You are responsible for making backups (Settings → Backup). Details in the Privacy policy.

6. No warranty
The app is provided "as is", without warranties. To the extent permitted by law, the developer is not liable for losses caused by using the app, including late notifications, wrongly recognized times or wrong AI answers.

7. Changes
These terms may be updated. If something important changes, the app will ask for your consent again.

8. Contact
$developer · $contact
''';

  static const _privacyRo = '''
Ultima actualizare: $updated

Pe scurt: aplicația nu are server propriu și nu colectează date despre tine. Totul stă pe telefon.

1. Ce date folosește aplicația
• Evenimente, program recurent, ture, notițe, liste de bifat, poze atașate, conversația cu asistentul, istoricul acțiunilor AI, setări.
• Cheia API AI (dacă o pui), stocată criptat (Android Keystore).
Toate acestea sunt salvate doar pe telefonul tău.

2. Ce NU face aplicația
• Nu are conturi și nu trimite datele tale la vreun server al dezvoltatorului.
• Nu are reclame, nu urmărește activitatea, nu vinde date.

3. Când pleacă date de pe telefon
• Asistentul AI (opțional): când trimiți un mesaj, textul, pozele trimise și programul relevant (evenimente, reguli, notițe deschise) sunt trimise direct furnizorului AI ales de tine, cu cheia ta. Se aplică politica de confidențialitate a acelui furnizor (Google, OpenAI, Anthropic) sau, la Ollama, serverul tău.
• Rezumatul AI (opțional): programul de azi și de mâine e trimis furnizorului AI ales.
• Sincronizarea cu Google Calendar (opțională): evenimentele sunt scrise în calendarul ales de pe telefon; de acolo le sincronizează contul tău (ex. Google).
• Backup: fișierul .zip e salvat doar unde alegi tu.
• Backup automat Android: dacă e pornit în setările telefonului, Android poate salva baza de date în contul tău Google. Cheile AI nu intră.

4. Recunoașterea textului din poze
Se face pe telefon cu Google ML Kit, fără să trimită poza la vreun server.

5. Permisiuni
Notificări (remindere), alarme exacte (remindere la minut), calendar (doar dacă activezi sincronizarea), cameră/galerie (doar când alegi o poză), internet (doar pentru AI).

6. Drepturile tale (GDPR)
Pentru că datele stau la tine, le controlezi direct:
• Export: Setări → Backup și export → Salvează backup.
• Ștergere: Setări → Despre și confidențialitate → Șterge toate datele, sau dezinstalează aplicația.
• Datele trimise unui furnizor AI se gestionează la acel furnizor.

7. Copii
Aplicația nu se adresează copiilor sub 13 ani.

8. Contact
$developer · $contact
''';

  static const _privacyEn = '''
Last updated: $updated

In short: the app has no server of its own and does not collect data about you. Everything stays on your phone.

1. Data the app uses
• Events, recurring schedule, shifts, notes, checklists, attached photos, the assistant chat, AI action history, settings.
• Your AI API key (if you add one), stored encrypted (Android Keystore).
All of this is stored only on your phone.

2. What the app does NOT do
• It has no accounts and sends none of your data to a server of the developer.
• No ads, no tracking, no selling of data.

3. When data leaves your phone
• AI assistant (optional): when you send a message, the text, the photos you send and the relevant schedule (events, rules, open notes) go directly to the AI provider you chose, with your key. That provider's privacy policy applies (Google, OpenAI, Anthropic) or, with Ollama, your own server.
• AI summary (optional): today's and tomorrow's schedule is sent to the chosen AI provider.
• Google Calendar sync (optional): events are written to the calendar you chose on your phone; your account (e.g. Google) syncs them from there.
• Backup: the .zip file is saved only where you choose.
• Android auto-backup: if turned on in your phone settings, Android may save the database to your Google account. AI keys are not included.

4. Text recognition in photos
Runs on your phone with Google ML Kit, without sending the photo to a server.

5. Permissions
Notifications (reminders), exact alarms (on-time reminders), calendar (only if you turn on sync), camera/gallery (only when you pick a photo), internet (only for AI).

6. Your rights (GDPR)
Because the data stays with you, you control it directly:
• Export: Settings → Backup & export → Save backup.
• Deletion: Settings → About & privacy → Delete all data, or uninstall the app.
• Data sent to an AI provider is managed with that provider.

7. Children
The app is not directed at children under 13.

8. Contact
$developer · $contact
''';
}

class LegalPage extends StatelessWidget {
  final bool terms;
  const LegalPage({super.key, required this.terms});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Text(terms
                ? tr('Termeni și condiții', 'Terms and conditions')
                : tr('Politica de confidențialitate', 'Privacy policy'))),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SelectableText(terms ? Legal.terms() : Legal.privacy()),
        ),
      );
}
