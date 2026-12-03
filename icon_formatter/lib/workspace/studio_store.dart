import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../app/models.dart';
import '../src/rust/api/engine.dart';
import 'workspace_controller.dart';

/// Keeps the Studio list on disk: [restore] once at start, then [attach] saves
/// it after every change (debounced, written to a temp file and renamed, so a
/// crash never leaves half a file).
class StudioStore {
  StudioStore(this.file, {this.pause = const Duration(milliseconds: 400)});

  final String file;
  final Duration pause;
  Timer? _timer;

  /// Items whose source file was gone at the last restore.
  int dropped = 0;

  /// Loads the saved list into [c] (its items that still have a source file).
  /// Returns how many items were restored. Nothing is saved while this runs.
  Future<int> restore(WorkspaceController c) async {
    final f = File(file);
    if (!await f.exists()) return 0;
    final Map<String, dynamic> j;
    try {
      j = (jsonDecode(await f.readAsString()) as Map).cast<String, dynamic>();
    } catch (_) {
      // a damaged file is set aside, not overwritten by the next save
      await f.rename('$file.bad').catchError((_) => f);
      return 0;
    }
    // defaults for fields missing from an older file (no engine call here)
    const fallback = SegmentSettings(
      mode: SegMode.auto,
      tolerance: 0.5,
      removeHoles: true,
      refineEdges: true,
    );
    final its = <WorkItem>[];
    dropped = 0;
    for (final raw in (j['items'] as List? ?? const [])) {
      final m = (raw as Map).cast<String, dynamic>();
      final src = m['path'] as String?;
      if (src == null || !File(src).existsSync()) {
        dropped++;
        continue;
      }
      final it = WorkItem(
        id: m['id'] as String,
        name: m['name'] as String,
        rel: m['rel'] as String? ?? '',
        path: src,
        label: m['label'] as String?,
        package: m['package'] as String?,
        activity: m['activity'] as String?,
      );
      it.excluded = m['excluded'] == true;
      it.alphaForeground = m['alphaForeground'] == true;
      it.matchPlate = m['matchPlate'] == true;
      it.calendarDay = m['calendarDay'] as int?;
      final seg = m['seg'];
      if (seg is Map) {
        it.segOverride = segmentFromJson(seg.cast<String, dynamic>(), fallback);
      }
      final place = m['placement'];
      if (place is Map) {
        it.placementOverride = placementFromJson(
          place.cast<String, dynamic>(),
          c.settings.placement,
        );
      }
      final strategy = m['strategy'] as String?;
      if (strategy != null) {
        it.strategyOverride = LucentStrategy.values.firstWhere(
          (s) => s.name == strategy,
          orElse: () => LucentStrategy.auto,
        );
      }
      final out = m['output'] as String?;
      if (out != null && File(out).existsSync()) {
        it.result = ItemResult(
          id: it.id,
          name: it.name,
          ok: true,
          output: out,
          ambiguous: false,
          confidence: 1,
          method: 'restored',
          notes: const [],
        );
      }
      its.add(it);
    }
    c.adopt(its, selected: j['selected'] as String?);
    return its.length;
  }

  /// Saves [c] after every change, once it has been restored.
  void attach(WorkspaceController c) => c.addListener(() => _schedule(c));

  void _schedule(WorkspaceController c) {
    _timer?.cancel();
    _timer = Timer(pause, () => save(c));
  }

  /// Writes the list now: temp file first, then rename over the old one.
  Future<void> save(WorkspaceController c) async {
    _timer?.cancel();
    final data = {
      'v': 1,
      'selected': c.selectedId,
      'items': [for (final it in c.items) _itemJson(it)],
    };
    final tmp = File('$file.tmp');
    await Directory(p.dirname(file)).create(recursive: true);
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(file);
  }

  void dispose() => _timer?.cancel();

  static Map<String, dynamic> _itemJson(WorkItem it) {
    final out = it.outputPath;
    return {
      'id': it.id,
      'name': it.name,
      'rel': it.rel,
      'path': it.path,
      'label': it.label,
      'package': it.package,
      'activity': it.activity,
      'excluded': it.excluded,
      'alphaForeground': it.alphaForeground,
      'matchPlate': it.matchPlate,
      'calendarDay': it.calendarDay,
      if (it.segOverride != null) 'seg': segmentToJson(it.segOverride!),
      if (it.placementOverride != null)
        'placement': placementToJson(it.placementOverride!),
      if (it.strategyOverride != null) 'strategy': it.strategyOverride!.name,
      if (out != null) 'output': out,
    };
  }
}
