part of 'pb_controller.dart';

/// Extras actions (lib/extras): they touch private builder state, so they live
/// here as part of the controller.
extension PbControllerExtras on PackBuilderController {
  /// "Smart Icon Suggester": gives [row] the icon [icon] already in the pack.
  /// The association is kept until the next full match, like a hand choice.
  void acceptSuggestion(PbRow row, PbIcon icon) {
    row.generatedId = icon.id;
    row.manual = true;
    row.reason = S.xtSugReason;
    notifyListeners();
  }

  /// "Quick start": the default preset, then every app and file is processed.
  Future<void> quickStart() async {
    AppState.I.update(() => AppState.I.packPresetId = kDefaultPresetId);
    await loadCatalog();
    await generateFromOriginals();
  }

  /// "Apply plate to these icons" of the Smart Dock: only [picked] are rendered.
  Future<void> renderPicked(List<PbRow> picked) async {
    if (picked.isEmpty) return;
    await generateFromOriginals(only: picked);
  }
}
