import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import 'common.dart';
import 'n_components.dart';

/// Shows the in-app Privacy Policy or Terms of Service dialog.
Future<void> showLegalDocument(
  BuildContext context, {
  required bool isTerms,
}) {
  final it = Localizations.localeOf(context).languageCode == 'it';
  final title = isTerms
      ? (it ? 'Termini di servizio' : 'Terms of Service')
      : 'Privacy Policy';
  final body = isTerms ? _termsText(it: it) : _privacyText(it: it);
  final t = context.tokens;
  return showDialog<void>(
    context: context,
    builder: (ctx) => AppDialog(
      title: title,
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 420),
        child: SingleChildScrollView(
          child: Text(
            body,
            style: TextStyle(
              fontSize: AppType.body,
              height: 1.45,
              color: t.text2,
            ),
          ),
        ),
      ),
      actions: [
        NPrimaryButton(
          onPressed: () => Navigator.of(ctx).pop(),
          label: MaterialLocalizations.of(ctx).okButtonLabel,
        ),
      ],
    ),
  );
}

String _privacyText({required bool it}) => it
    ? 'N-Studio elabora icone, immagini, progetti .nip e pacchetti icon pack '
          'direttamente sul tuo dispositivo.\n\n'
          '• Nessun dato personale o elenco delle app installate viene inviato '
          'a server dello sviluppatore.\n'
          '• La lista delle app installate viene letta solo localmente su '
          'Android per abbinare e generare il tuo icon pack.\n'
          '• L\'eventuale chiave API Gemini che scegli di inserire viene '
          'salvata cifrata sul dispositivo (Android Keystore) ed è usata solo '
          'quando avvii manualmente il generatore.\n'
          '• Shizuku, se autorizzato, viene usato solo localmente per '
          'installare e selezionare il pack generato sul launcher.'
    : 'N-Studio processes icons, images, .nip projects, and icon packs '
          'directly on your device.\n\n'
          '• No personal data or installed-apps list is collected or sent to '
          'developer-owned servers.\n'
          '• Installed launcher activities are read locally on Android solely '
          'to match and build your custom icon pack.\n'
          '• Any optional Gemini API key you enter is stored encrypted on your '
          'device (Android Keystore) and used only when you manually invoke '
          'the generator.\n'
          '• Shizuku, if authorized, is used locally solely to install and '
          'apply your generated icon pack.';

String _termsText({required bool it}) => it
    ? 'Utilizzando N-Studio accetti i seguenti termini:\n\n'
          '• L\'app è destinata alla personalizzazione personale e creativa di '
          'icone, sfondi e icon pack Android.\n'
          '• Mantieni la piena proprietà dei tuoi progetti e delle grafiche '
          'originali. Sei responsabile dei diritti sui loghi o pack di terze '
          'parti che importi o esporti.\n'
          '• Se inserisci una tua chiave API Gemini, l\'uso del servizio è '
          'soggetto ai termini e alle quote del tuo account Google.\n'
          '• L\'app è fornita "così com\'è", senza garanzie implicite sulla '
          'compatibilità di launcher di terze parti.'
    : 'By using N-Studio, you agree to the following terms:\n\n'
          '• The app is provided for personal and creative customization of '
          'icons, wallpapers, and Android icon packs.\n'
          '• You retain full ownership of your original projects and artwork. '
          'You are responsible for ensuring you have rights to any third-party '
          'icons or packs you import or redistribute.\n'
          '• If you supply your own Google Gemini API key, your usage is '
          'governed by Google\'s API terms and your own account quotas.\n'
          '• The app is provided "as is", without implied warranties regarding '
          'third-party launcher behavior.';
