import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app/design_tokens.dart';
import '../app/models.dart';
import '../app/state.dart';
import '../l10n/strings.dart';
import '../services/export_service.dart';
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
  bool _saving = false;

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

  Future<void> _saveQr(String code) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _writeQr(code);
    } catch (_) {
      if (mounted) showMsg(context, S.esportazioneNonRiuscita, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _writeQr(String code) async {
    const size = 768;
    const inset = 64.0;
    final painter = QrPainter(
      data: code,
      version: QrVersions.auto,
      errorCorrectionLevel: QrErrorCorrectLevel.M,
      gapless: true,
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..drawColor(Colors.white, BlendMode.src)
      ..translate(inset, inset);
    painter.paint(canvas, const Size(size - 2 * inset, size - 2 * inset));
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(size, size);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (!mounted) return;
        if (data == null) {
          showMsg(context, S.esportazioneNonRiuscita, error: true);
          return;
        }
        final saved = await ExportService.saveSingle(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          'n-studio-preset-qr.png',
        );
        if (saved != null && mounted) showMsg(context, saved.message);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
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
          NGroupedCard(
            padding: const EdgeInsets.all(AppSpace.lg),
            children: [
              Column(
                children: [
                  Container(
                    key: const ValueKey('qr-code'),
                    padding: const EdgeInsets.all(AppSpace.md),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: QrImageView(
                      data: code,
                      size: 220,
                      backgroundColor: Colors.white,
                      errorCorrectionLevel: QrErrorCorrectLevel.M,
                    ),
                  ),
                  const SizedBox(height: AppSpace.md),
                  Text(
                    _preset.name,
                    textAlign: TextAlign.center,
                    style: UiText.sectionTitle(context),
                  ),
                  const SizedBox(height: AppSpace.md),
                  Row(
                    children: [
                      Expanded(
                        child: NSecondaryButton(
                          key: const ValueKey('qr-copy'),
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: code));
                            if (context.mounted) showMsg(context, S.xtQrCopied);
                          },
                          icon: Icons.copy_rounded,
                          label: S.xtQrCopy,
                          expand: true,
                        ),
                      ),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: NPrimaryButton(
                          onPressed: _saving ? null : () => _saveQr(code),
                          busy: _saving,
                          icon: Icons.save_alt_rounded,
                          label: S.salvaPng,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
        const SizedBox(height: AppSpace.md),
        Text(S.xtQrSub, style: TextStyle(color: t.text2)),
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
