import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app/design_tokens.dart';
import '../app/models.dart';
import '../app/state.dart';
import '../l10n/strings.dart';
import '../widgets/common.dart' show dockPadding, kTouchMin, showMsg;
import '../widgets/n_components.dart';
import 'extras_logic.dart';

/// Shares a style preset as a QR code (or as its text code, for pasting).
/// Import works by pasting the code: scanning with the camera is not offered,
/// because no camera scanner package is a dependency of this app.
class QrSharePage extends StatefulWidget {
  const QrSharePage({super.key});

  @override
  State<QrSharePage> createState() => _QrSharePageState();
}

class _QrSharePageState extends State<QrSharePage> {
  late StylePreset _preset = AppState.I.activePreset;
  final _paste = TextEditingController();

  @override
  void dispose() {
    _paste.dispose();
    super.dispose();
  }

  void _import() {
    try {
      final items = presetsFromCode(_paste.text, AppState.I.defaultTranslucent);
      AppState.I.importPresets(items);
      _paste.clear();
      showMsg(context, S.xtQrImported(items.length));
    } on FormatException {
      showMsg(context, S.xtQrBad, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final code = presetCode([_preset]);
    return ListView(
      padding: EdgeInsets.fromLTRB(
        AppSpace.lg,
        AppSpace.lg,
        AppSpace.lg,
        dockPadding(context).bottom,
      ),
      children: [
        Text(S.xtQrSub, style: TextStyle(color: t.text2)),
        const SizedBox(height: AppSpace.md),
        DropdownButtonFormField<StylePreset>(
          key: const ValueKey('qr-preset'),
          initialValue: _preset,
          isExpanded: true,
          decoration: InputDecoration(labelText: S.xtQrPreset),
          items: [
            for (final p in AppState.I.presets)
              DropdownMenuItem(
                value: p,
                child: Text(p.name, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (p) {
            if (p != null) setState(() => _preset = p);
          },
        ),
        const SizedBox(height: AppSpace.lg),
        if (code == null)
          Text(S.xtQrTooBig, style: TextStyle(color: t.warn))
        else ...[
          Center(
            child: Container(
              key: const ValueKey('qr-code'),
              padding: const EdgeInsets.all(AppSpace.md),
              decoration: BoxDecoration(
                color: AppTokens.light.card,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: QrImageView(
                data: code,
                size: 220,
                backgroundColor: AppTokens.light.card,
                errorCorrectionLevel: QrErrorCorrectLevel.M,
              ),
            ),
          ),
          const SizedBox(height: AppSpace.md),
          SizedBox(
            height: kTouchMin,
            child: NSecondaryButton(
              key: const ValueKey('qr-copy'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: code));
                if (context.mounted) showMsg(context, S.xtQrCopied);
              },
              icon: Icons.copy_rounded,
              label: S.xtQrCopy,
            ),
          ),
        ],
        const SizedBox(height: AppSpace.xl),
        Text(S.xtQrPaste, style: UiText.sectionTitle(context)),
        const SizedBox(height: AppSpace.sm),
        TextField(
          key: const ValueKey('qr-paste'),
          controller: _paste,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(hintText: presetCodePrefix),
        ),
        const SizedBox(height: AppSpace.md),
        SizedBox(
          height: kTouchMin,
          child: NPrimaryButton(
            key: const ValueKey('qr-import'),
            onPressed: _import,
            icon: Icons.file_download_outlined,
            label: S.xtQrImport,
          ),
        ),
      ],
    );
  }
}
