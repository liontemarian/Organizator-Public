import 'package:flutter/material.dart';

import '../app_settings.dart';
import '../l10n.dart';
import '../legal.dart';

/// Primul ecran: limba, ce face aplicația și acordul pentru termeni.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key});
  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  bool _agree = false;

  Widget _feature(IconData icon, String title, String sub) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: CircleAvatar(child: Icon(icon)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(sub),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(24), children: [
          Row(children: [
            Icon(Icons.calendar_month, size: 40, color: cs.primary),
            const Spacer(),
            DropdownButton<String>(
              value: L.setting,
              underline: const SizedBox.shrink(),
              items: [
                DropdownMenuItem(value: 'system', child: Text(tr('Limba telefonului', 'Phone language'))),
                const DropdownMenuItem(value: 'ro', child: Text('Română')),
                const DropdownMenuItem(value: 'en', child: Text('English')),
              ],
              onChanged: (v) => L.set(v ?? 'system'),
            ),
          ]),
          const SizedBox(height: 16),
          Text('Organizator', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 4),
          Text(tr('Pentru cine lucrează în ture și învață în același timp.',
              'For people who work shifts and study at the same time.')),
          const SizedBox(height: 24),
          _feature(Icons.document_scanner_outlined, tr('Orarul dintr-o poză', 'Your timetable from a photo'),
              tr('Faci poză la orar sau la programul de ture și apare în calendar. Fără internet.',
                  'Snap your timetable or shift roster and it lands in your calendar. Offline.')),
          _feature(Icons.work_history_outlined, tr('Ture + facultate', 'Shifts + school'),
              tr('Vezi imediat când se suprapune o tură cu un curs sau un examen.',
                  'Instantly see when a shift overlaps a class or an exam.')),
          _feature(Icons.insights_outlined, tr('Cât timp liber ai', 'How much free time you have'),
              tr('Statistici pe zi, săptămână și lună.', 'Stats by day, week and month.')),
          _feature(Icons.auto_awesome_outlined, tr('Asistent AI (opțional)', 'AI assistant (optional)'),
              tr('Cu cheia ta de la Gemini, ChatGPT, Claude sau Ollama.',
                  'With your own Gemini, ChatGPT, Claude or Ollama key.')),
          _feature(Icons.lock_outline, tr('Datele rămân pe telefon', 'Your data stays on your phone'),
              tr('Fără cont, fără reclame, fără server.', 'No account, no ads, no server.')),
          const SizedBox(height: 16),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _agree,
            onChanged: (v) => setState(() => _agree = v ?? false),
            title: Text(tr('Am citit și accept Termenii și condițiile și Politica de confidențialitate.',
                'I have read and accept the Terms and conditions and the Privacy policy.')),
          ),
          Wrap(spacing: 8, children: [
            TextButton(
              onPressed: () => Navigator.push(
                  context, MaterialPageRoute(builder: (_) => const LegalPage(terms: true))),
              child: Text(tr('Termeni', 'Terms')),
            ),
            TextButton(
              onPressed: () => Navigator.push(
                  context, MaterialPageRoute(builder: (_) => const LegalPage(terms: false))),
              child: Text(tr('Confidențialitate', 'Privacy')),
            ),
          ]),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: !_agree
                ? null
                : () async {
                    // Aplicația trece singură la ecranul principal.
                    await AppSettings.acceptTerms();
                  },
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(tr('Începe', 'Get started')),
            ),
          ),
        ]),
      ),
    );
  }
}
