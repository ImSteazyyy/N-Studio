import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../widgets/menu_sheet.dart';
import '../widgets/n_components.dart';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../app/design_tokens.dart';
import '../app/state.dart';
import '../app/storage.dart';
import '../l10n/strings.dart';
import '../screens/pack/pb_controller.dart';
import '../screens/pack/pb_model.dart';
import '../services/gemini_client.dart';
import '../services/gemini_key_store.dart';
import '../services/gemini_settings.dart';
import '../widgets/common.dart'
    show
        Checkerboard,
        ChipSurface,
        confirm,
        kButtonHeight,
        kPageGutter,
        kRowMinHeight,
        kTouchMin,
        showMsg;
import '../widgets/liquid_glass.dart' show GlassInsets;

/// A picked reference file: its name and size are known before it is read.
class GeminiPicked {
  const GeminiPicked({
    required this.name,
    required this.length,
    required this.read,
  });

  final String name;
  final int length;
  final Future<Uint8List> Function() read;
}

/// Picks a reference image; null when nothing was picked.
typedef GeminiPickReference = Future<GeminiPicked?> Function();

/// Saves a candidate PNG for the Studio; returns the path the Studio imports.
typedef GeminiSaveForStudio = Future<String> Function(Uint8List png);

const _kMaxPrompt = 500;

/// Generator page (Extras). One flow: set up the key and the consent once,
/// then write the prompt, tap Generate and pick a result. Nothing is sent
/// before the user taps Generate after accepting the consent.
class GeminiPage extends StatefulWidget {
  const GeminiPage({
    super.key,
    this.client,
    this.settings,
    this.pickReference,
    this.saveForStudio,
  });

  final GeminiClient? client;
  final GeminiSettings? settings;
  final GeminiPickReference? pickReference;
  final GeminiSaveForStudio? saveForStudio;

  @override
  State<GeminiPage> createState() => GeminiPageState();
}

class GeminiPageState extends State<GeminiPage> {
  /// The key and consent sheet; the page header calls it from its top-right button.
  void openKeySheet() => _manage();

  late final GeminiClient _client = widget.client ?? GeminiClient();
  late final GeminiSettings _settings = widget.settings ?? GeminiSettings.app();
  final _prompt = TextEditingController();
  final _model = TextEditingController();

  bool _loaded = false;
  bool _hasKey = false;

  // first and last characters only, kept in memory for the summary
  String? _maskedKey;
  Uint8List? _ref;
  int _count = 1;
  bool _busy = false;
  GeminiCancel? _cancel;
  List<Uint8List> _results = const [];
  int _selected = 0;
  GeminiErrorKind? _errorKind;
  // the model's own text when it sent no image (a refusal, for example)
  String? _errorDetail;

  bool get _ready => _loaded && _hasKey && _settings.consent;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    // settings passed in by the caller are already loaded
    if (widget.settings == null) {
      try {
        await _settings.load();
      } catch (_) {}
    }
    await _refreshKey();
    if (!mounted) return;
    setState(() {
      _model.text = _settings.modelOverride ?? '';
      _loaded = true;
    });
  }

  @override
  void dispose() {
    _cancel?.cancel();
    _prompt.dispose();
    _model.dispose();
    super.dispose();
  }

  static Future<bool> _readHasKey() async {
    try {
      return await GeminiKeyStore.hasKey();
    } catch (_) {
      return false;
    }
  }

  static Future<String?> _readMask() async {
    try {
      final k = await GeminiKeyStore.load();
      return (k == null || k.trim().isEmpty) ? null : GeminiKeyStore.mask(k);
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshKey() async {
    final has = await _readHasKey();
    final masked = has ? await _readMask() : null;
    if (!mounted) return;
    setState(() {
      _hasKey = has;
      _maskedKey = masked;
    });
  }

  void _saveSettings() {
    // a failed write only loses the choice; the next start asks again
    unawaited(_settings.save().catchError((_) {}));
  }

  // ---- key

  Future<void> _addKey() async {
    final text = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _KeySheet(),
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    bool ok;
    try {
      ok = await GeminiKeyStore.save(text.trim());
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    showMsg(context, ok ? S.gemKeySavedMsg : S.gemKeyFailed, error: !ok);
    await _refreshKey();
  }

  Future<void> _removeKey() async {
    final ok = await confirm(
      context,
      S.gemKeyRemove,
      S.gemKeyRemoveConfirm,
      ok: S.gemKeyRemove,
      destructive: true,
    );
    if (!ok) return;
    try {
      await GeminiKeyStore.remove();
    } catch (_) {}
    if (!mounted) return;
    await _refreshKey();
  }

  // ---- consent

  Future<bool> _ensureConsent() async {
    if (_settings.consent) return true;
    final accepted = await confirm(
      context,
      S.gemConsentTitle,
      S.gemConsentBody,
      ok: S.gemConsentAccept,
      cancel: S.gemConsentDecline,
    );
    if (!accepted || !mounted) return false;
    setState(() => _settings.consent = true);
    _saveSettings();
    return true;
  }

  void _revokeConsent() {
    setState(() => _settings.consent = false);
    _saveSettings();
  }

  /// Key and consent in one sheet, opened from the status row.
  Future<void> _manage() async {
    final t = context.tokens;
    final action = await showMenuSheet<String>(
      context,
      title: S.gemManage,
      rows: (ctx) => [
        MenuRow(
          icon: Icons.key_rounded,
          title: S.gemKeyReplace,
          onTap: () => Navigator.pop(ctx, 'replace'),
        ),
        MenuRow(
          icon: Icons.delete_outline_rounded,
          title: S.gemKeyRemove,
          destructive: true,
          onTap: () => Navigator.pop(ctx, 'remove'),
        ),
        if (_settings.consent)
          MenuRow(
            icon: Icons.block_rounded,
            title: S.gemConsentRevoke,
            destructive: true,
            onTap: () => Navigator.pop(ctx, 'revoke'),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.sm),
          child: Text(
            S.gemConsentBody,
            style: TextStyle(color: t.text2, fontSize: AppType.label),
          ),
        ),
      ],
    );
    if (!mounted) return;
    switch (action) {
      case 'replace':
        await _addKey();
      case 'remove':
        await _removeKey();
      case 'revoke':
        _revokeConsent();
    }
  }

  // ---- prompt

  /// Adds a starter sentence after what is already written (or replaces an
  /// empty prompt), keeping the limit of [_kMaxPrompt] characters.
  void _insertStarter(String sentence) {
    final current = _prompt.text.trimRight();
    var next = current.isEmpty ? sentence : '$current $sentence';
    if (next.length > _kMaxPrompt) next = next.substring(0, _kMaxPrompt);
    _prompt.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  // ---- reference

  Future<void> _pickRef() async {
    try {
      final picked = await (widget.pickReference ?? _defaultPickReference)();
      if (picked == null || !mounted) return;
      if (picked.length > kGeminiMaxReferenceBytes) {
        showMsg(context, S.gemReferenceTooBig, error: true);
        return;
      }
      final bytes = await picked.read();
      if (!mounted) return;
      if (geminiImageMime(bytes) == null) {
        showMsg(context, S.gemReferenceBad, error: true);
        return;
      }
      setState(() {
        _ref = bytes;
      });
    } catch (_) {
      if (mounted) showMsg(context, S.gemErrUnknown, error: true);
    }
  }

  void _clearRef() => setState(() {
    _ref = null;
  });

  static Future<GeminiPicked?> _defaultPickReference() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = r?.files.single.path;
    if (path == null) return null;
    final file = File(path);
    return GeminiPicked(
      name: p.basename(path),
      length: await file.length(),
      read: file.readAsBytes,
    );
  }

  // ---- generate

  Future<void> _generate() async {
    final text = _prompt.text.trim();
    if (text.isEmpty) {
      showMsg(context, S.gemNeedPrompt, error: true);
      return;
    }
    if (!_hasKey) {
      showMsg(context, S.gemNeedKey, error: true);
      return;
    }
    if (!await _ensureConsent() || !mounted) return;

    final cancel = GeminiCancel();
    setState(() {
      _busy = true;
      _cancel = cancel;
      _results = const [];
      _selected = 0;
      _errorKind = null;
      _errorDetail = null;
    });
    try {
      final key = await GeminiKeyStore.load();
      if (key == null || key.trim().isEmpty) {
        throw const GeminiException(GeminiErrorKind.noKey);
      }
      final images = await _client.generateCandidates(
        apiKey: key,
        model: _settings.model,
        prompt: text,
        count: _count,
        reference: _ref,
        cancel: cancel,
      );
      if (mounted) setState(() => _results = images);
    } on GeminiException catch (e) {
      if (mounted) {
        setState(() {
          _errorKind = e.kind;
          _errorDetail = e.detail;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _errorKind = GeminiErrorKind.unknown);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _cancel = null;
        });
      }
    }
  }

  static String _errorText(GeminiErrorKind k) => switch (k) {
    GeminiErrorKind.noKey => S.gemErrNoKey,
    GeminiErrorKind.badKey => S.gemErrBadKey,
    GeminiErrorKind.quota => S.gemErrQuota,
    GeminiErrorKind.modelUnavailable => S.gemErrModel,
    GeminiErrorKind.blocked => S.gemErrBlocked,
    GeminiErrorKind.network => S.gemErrNetwork,
    GeminiErrorKind.timeout => S.gemErrTimeout,
    GeminiErrorKind.cancelled => S.gemErrCancelled,
    GeminiErrorKind.tooLarge => S.gemErrTooLarge,
    GeminiErrorKind.server => S.gemErrServer,
    GeminiErrorKind.badResponse => S.gemErrBadResponse,
    GeminiErrorKind.unknown => S.gemErrUnknown,
  };

  // ---- use the selected candidate

  Future<void> _sendToStudio(Uint8List png) async {
    try {
      final path = await (widget.saveForStudio ?? _defaultSaveForStudio)(png);
      AppState.I.pendingGeneratedImages.add(path);
      if (mounted) showMsg(context, S.gemSentStudio);
    } catch (_) {
      if (mounted) showMsg(context, S.gemErrUnknown, error: true);
    }
  }

  static Future<String> _defaultSaveForStudio(Uint8List png) async {
    final dir = Directory(p.join(AppPaths.I.root.path, 'generated'));
    await dir.create(recursive: true);
    final file = File(
      p.join(dir.path, 'gemini_${DateTime.now().microsecondsSinceEpoch}.png'),
    );
    await file.writeAsBytes(png, flush: true);
    return file.path;
  }

  Future<void> _sendToPack(Uint8List png) async {
    final c = PackBuilderController.I;
    try {
      if (c.rows.isEmpty) await c.loadCatalog();
    } catch (_) {}
    if (!mounted) return;
    final rows = c.rows;
    if (rows.isEmpty) {
      showMsg(context, S.gemPickRowEmpty, error: true);
      return;
    }
    final row = await showModalBottomSheet<PbRow>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.7,
          ),
          child: ListView.builder(
            itemCount: rows.length + 1,
            itemBuilder: (_, i) {
              if (i == 0) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.lg,
                    0,
                    AppSpace.lg,
                    AppSpace.sm,
                  ),
                  child: Text(
                    S.gemPickRow,
                    style: const TextStyle(fontSize: AppType.bodyLarge),
                  ),
                );
              }
              final row = rows[i - 1];
              return ListTile(
                minTileHeight: kTouchMin,
                title: Text(
                  row.original.title,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  row.original.package,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(ctx, row),
              );
            },
          ),
        ),
      ),
    );
    if (row == null || !mounted) return;
    try {
      await c.applyEdit(row, png);
      if (mounted) showMsg(context, S.gemSentPack);
    } catch (_) {
      if (mounted) showMsg(context, S.gemErrUnknown, error: true);
    }
  }

  // ---- developer model

  Future<void> _saveModel() async {
    final t = _model.text.trim();
    setState(
      () => _settings.modelOverride = (t.isEmpty || t == kGeminiDefaultModel)
          ? null
          : t,
    );
    _saveSettings();
  }

  // ---- build

  @override
  Widget build(BuildContext context) {
    final ready = _ready;
    final inset = GlassInsets.of(context);
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            key: const ValueKey('gem-scroll'),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(
              kPageGutter,
              AppSpace.sm,
              kPageGutter,
              inset + kButtonHeight + AppSpace.xxl,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_loaded) ...[
                  ready ? _statusRow(context) : _setupCard(context),
                  const SizedBox(height: AppSpace.lg),
                ],
                _generatorCard(context, ready),
                if (_errorKind != null) ...[
                  const SizedBox(height: AppSpace.lg),
                  _errorCard(context),
                ],
                if (_results.isNotEmpty) ...[
                  const SizedBox(height: AppSpace.lg),
                  _resultsCard(context),
                ] else if (!_busy && _errorKind == null) ...[
                  const SizedBox(height: AppSpace.lg),
                  _emptyCard(context),
                ],
                if (AppState.I.developerMode) ...[
                  const SizedBox(height: AppSpace.xl),
                  _modelCard(context),
                ],
              ],
            ),
          ),
        ),
        _bottomBar(context, ready),
      ],
    );
  }

  /// Setup, until both the key and the consent are done.
  Widget _setupCard(BuildContext context) {
    return _Card(
      title: S.gemSetupTitle,
      children: [
        _SetupStep(
          number: 1,
          done: _hasKey,
          title: S.gemStepKey,
          body: _hasKey
              ? (_maskedKey == null ? S.gemKeySaved : S.gemKeyDone(_maskedKey!))
              : S.gemStepKeyHelp,
          action: NSecondaryButton(
            onPressed: _addKey,
            label: _hasKey ? S.gemKeyReplace : S.gemKeyAdd,
          ),
        ),
        const SizedBox(height: AppSpace.lg),
        _SetupStep(
          number: 2,
          done: _settings.consent,
          title: S.gemStepSend,
          body: _settings.consent ? S.gemConsentGiven : S.gemStepSendHelp,
          action: _settings.consent
              ? null
              : NSecondaryButton(
                  onPressed: () => _ensureConsent(),
                  label: S.gemConsentAllow,
                ),
        ),
      ],
    );
  }

  /// Ready: one slim row with the key summary and Manage.
  Widget _statusRow(BuildContext context) {
    final t = context.tokens;
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      constraints: const BoxConstraints(minHeight: kRowMinHeight),
      padding: const EdgeInsets.fromLTRB(
        AppSpace.lg,
        AppSpace.xs,
        AppSpace.xs,
        AppSpace.xs,
      ),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle_rounded, color: accent),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Text(
              _maskedKey == null ? S.gemReady : S.gemReadyStatus(_maskedKey!),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: t.text,
                fontSize: AppType.bodyLarge,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(onPressed: _manage, child: Text(S.gemManage)),
        ],
      ),
    );
  }

  /// Prompt, starter chips, reference and count. Dimmed until ready.
  Widget _generatorCard(BuildContext context, bool ready) {
    final t = context.tokens;
    final starters = <(String, String)>[
      (S.gemPresetGlyph, S.gemPresetGlyphText),
      (S.gemPresetBadge, S.gemPresetBadgeText),
      (S.gemPresetOutline, S.gemPresetOutlineText),
      (S.gemPresetRound, S.gemPresetRoundText),
    ];
    return Opacity(
      opacity: ready ? 1 : 0.45,
      child: IgnorePointer(
        ignoring: !ready,
        child: _Card(
          children: [
            if (!ready) ...[
              Text(
                S.gemFinishSetup,
                style: TextStyle(color: t.text2, fontSize: AppType.body),
              ),
              const SizedBox(height: AppSpace.md),
            ],
            Text(S.gemPromptLabel, style: _titleStyle(t)),
            const SizedBox(height: AppSpace.sm),
            TextField(
              key: const ValueKey('gem-prompt'),
              controller: _prompt,
              minLines: 3,
              maxLines: 5,
              maxLength: _kMaxPrompt,
              decoration: InputDecoration(hintText: S.gemPromptHint),
            ),
            const SizedBox(height: AppSpace.sm),
            // one row that scrolls sideways, so the chips never wrap
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final s in starters)
                    Padding(
                      padding: const EdgeInsets.only(right: AppSpace.sm),
                      child: ChipSurface(
                        onTap: () => _insertStarter(s.$2),
                        color: t.control,
                        child: Text(
                          s.$1,
                          style: TextStyle(
                            fontSize: AppType.body,
                            fontWeight: FontWeight.w600,
                            color: t.text,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppSpace.lg),
            _RefCard(
              bytes: _ref,
              onPick: _busy ? null : _pickRef,
              onClear: _busy ? null : _clearRef,
            ),
            const SizedBox(height: AppSpace.lg),
            // one choice of 1..4 candidates: a full-width segmented control
            Text(
              S.gemCount,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.text2, fontSize: AppType.body),
            ),
            const SizedBox(height: AppSpace.sm),
            NSegmented<int>(
              segments: [
                for (var n = 1; n <= kGeminiMaxCandidates; n++)
                  NSegment(n, '$n'),
              ],
              selected: _count,
              onChanged: _busy ? null : (v) => setState(() => _count = v),
            ),
          ],
        ),
      ),
    );
  }

  Widget _errorCard(BuildContext context) {
    final t = context.tokens;
    final kind = _errorKind!;
    final cancelled = kind == GeminiErrorKind.cancelled;
    return _Card(
      children: [
        Text(
          _errorText(kind),
          style: TextStyle(
            color: cancelled ? t.text2 : t.danger,
            fontSize: AppType.body,
          ),
        ),
        if (_errorDetail != null && !cancelled) ...[
          const SizedBox(height: AppSpace.xs),
          Text(
            _errorDetail!,
            style: TextStyle(color: t.text2, fontSize: AppType.label),
          ),
        ],
        if (!cancelled) ...[
          const SizedBox(height: AppSpace.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: NSecondaryButton(
              onPressed: _generate,
              label: S.gemRetry,
            ),
          ),
        ],
      ],
    );
  }

  Widget _emptyCard(BuildContext context) {
    final t = context.tokens;
    return _Card(
      children: [
        Text(
          S.gemEmptyHint,
          style: TextStyle(color: t.text2, fontSize: AppType.body),
        ),
      ],
    );
  }

  Widget _resultsCard(BuildContext context) {
    final t = context.tokens;
    return _Card(
      title: S.gemResults,
      children: [
        Text(
          S.gemResultHint,
          style: TextStyle(color: t.text2, fontSize: AppType.body),
        ),
        const SizedBox(height: AppSpace.sm),
        _resultsGrid(context),
        const SizedBox(height: AppSpace.md),
        _wideButton(
          NPrimaryButton(
            onPressed: () => _sendToStudio(_results[_selected]),
            label: S.gemSendStudio,
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        _wideButton(
          NSecondaryButton(
            onPressed: () => _sendToPack(_results[_selected]),
            label: S.gemSendPack,
            expand: true,
          ),
        ),
        const SizedBox(height: AppSpace.md),
        Text(
          S.gemDisclaimer,
          style: TextStyle(color: t.text3, fontSize: AppType.label),
        ),
      ],
    );
  }

  /// Two columns of square candidates on a checkerboard; the selected one has
  /// an accent ring.
  Widget _resultsGrid(BuildContext context) {
    final t = context.tokens;
    final accent = Theme.of(context).colorScheme.primary;
    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 2,
      mainAxisSpacing: AppSpace.sm,
      crossAxisSpacing: AppSpace.sm,
      children: [
        for (var i = 0; i < _results.length; i++)
          Semantics(
            button: true,
            selected: _selected == i,
            label: '${S.gemResults} ${i + 1}',
            child: Material(
              color: t.card,
              borderRadius: BorderRadius.circular(AppRadius.md),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => setState(() => _selected = i),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    border: Border.all(
                      color: _selected == i ? accent : Colors.transparent,
                      width: _selected == i ? 3 : 1,
                    ),
                  ),
                  child: Checkerboard(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpace.sm),
                      child: Image.memory(
                        _results[i],
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _modelCard(BuildContext context) {
    return _Card(
      title: S.gemModelSection,
      children: [
        TextField(
          controller: _model,
          decoration: InputDecoration(hintText: S.gemModelHint),
          onSubmitted: (_) => _saveModel(),
        ),
        const SizedBox(height: AppSpace.sm),
        Wrap(
          spacing: AppSpace.sm,
          runSpacing: AppSpace.sm,
          children: [
            NPrimaryButton(
              expand: false,
              onPressed: _saveModel,
              label: S.gemKeySaveBtn,
            ),
            NSecondaryButton(
              onPressed: () {
                _model.text = '';
                _saveModel();
              },
              label: S.gemModelReset,
            ),
          ],
        ),
      ],
    );
  }

  /// Generate (or Cancel while running) pinned above the floating nav.
  Widget _bottomBar(BuildContext context, bool ready) {
    final t = context.tokens;
    // rises with the keyboard, so Generate and the prompt stay visible together
    return AnimatedPadding(
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          kPageGutter,
          AppSpace.sm,
          kPageGutter,
          GlassInsets.of(context) + AppSpace.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_busy) ...[
              Text(
                S.gemWorking,
                style: TextStyle(color: t.text2, fontSize: AppType.label),
              ),
              const SizedBox(height: AppSpace.xs),
              const LinearProgressIndicator(),
              const SizedBox(height: AppSpace.sm),
            ],
            SizedBox(
              height: kButtonHeight,
              child: _busy
                  ? NSecondaryButton(
                      onPressed: () => _cancel?.cancel(),
                      label: S.gemCancel,
                      expand: true,
                    )
                  : NPrimaryButton(
                      onPressed: ready ? _generate : null,
                      label: S.gemGenerate,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

TextStyle _titleStyle(AppTokens t) => TextStyle(
  fontSize: AppType.bodyLarge,
  fontWeight: FontWeight.w600,
  color: t.text,
);

Widget _wideButton(Widget child) =>
    SizedBox(width: double.infinity, height: kButtonHeight, child: child);

/// A titled card of the page (radius md, padding lg).
class _Card extends StatelessWidget {
  const _Card({this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Text(title!, style: _titleStyle(t)),
            const SizedBox(height: AppSpace.sm),
          ],
          ...children,
        ],
      ),
    );
  }
}

/// One step of the setup: a numbered (or checked) marker, a title, a line
/// of text and an inline action.
class _SetupStep extends StatelessWidget {
  const _SetupStep({
    required this.number,
    required this.done,
    required this.title,
    required this.body,
    this.action,
  });

  final int number;
  final bool done;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: done ? scheme.primary : null,
            border: done ? null : Border.all(color: t.text2),
          ),
          child: done
              ? Icon(Icons.check_rounded, size: 18, color: scheme.onPrimary)
              : Text(
                  '$number',
                  style: TextStyle(color: t.text, fontWeight: FontWeight.w700),
                ),
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: _titleStyle(t)),
              const SizedBox(height: AppSpace.xxs),
              Text(
                body,
                style: TextStyle(color: t.text2, fontSize: AppType.body),
              ),
              if (action != null) ...[
                const SizedBox(height: AppSpace.sm),
                Align(alignment: Alignment.centerLeft, child: action),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Reference mini-card: 44 dp thumbnail, the words "Reference style" (never the
/// file name) and a small remove button. Tap the card to pick when it is empty.
class _RefCard extends StatelessWidget {
  const _RefCard({required this.bytes, this.onPick, this.onClear});

  final Uint8List? bytes;
  final VoidCallback? onPick;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final chosen = bytes != null;
    return Material(
      color: t.control,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: chosen ? null : onPick,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: chosen
                      ? Image.memory(
                          bytes!,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                        )
                      : Icon(
                          Icons.add_photo_alternate_outlined,
                          color: t.text2,
                        ),
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Text(
                  chosen ? S.gemReferenceStyle : S.gemReferencePick,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: t.text, fontSize: AppType.body),
                ),
              ),
              if (chosen)
                IconButton(
                  tooltip: S.gemReferenceRemove,
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: onClear,
                  icon: Icon(Icons.close_rounded, color: t.text2),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet for the key: a masked field, paste, Cancel and Save. The text
/// is returned only on Save and is never shown in full.
class _KeySheet extends StatefulWidget {
  const _KeySheet();

  @override
  State<_KeySheet> createState() => _KeySheetState();
}

class _KeySheetState extends State<_KeySheet> {
  final _c = TextEditingController();
  bool _show = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    if (text == null || text.isEmpty || !mounted) return;
    _c.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpace.lg,
        0,
        AppSpace.lg,
        AppSpace.lg + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(S.gemKeyAdd, style: _titleStyle(t)),
          const SizedBox(height: AppSpace.xs),
          Text(
            S.gemStepKeyHelp,
            style: TextStyle(color: t.text2, fontSize: AppType.body),
          ),
          const SizedBox(height: AppSpace.md),
          TextField(
            key: const ValueKey('gem-key-field'),
            controller: _c,
            obscureText: !_show,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(
              hintText: S.gemKeyHint,
              suffixIcon: IconButton(
                tooltip: _show ? S.gemKeyHide : S.gemKeyShow,
                constraints: const BoxConstraints(
                  minWidth: kTouchMin,
                  minHeight: kTouchMin,
                ),
                onPressed: () => setState(() => _show = !_show),
                icon: Icon(
                  _show
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _paste,
              icon: const Icon(Icons.content_paste_rounded),
              label: Text(S.gemPaste),
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          Row(
            children: [
              Expanded(
                child: NSecondaryButton(
                  onPressed: () => Navigator.pop(context),
                  label: S.gemCancel,
                  expand: true,
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: NPrimaryButton(
                  onPressed: () => Navigator.pop(context, _c.text),
                  label: S.gemKeySaveBtn,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
