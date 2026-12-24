import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/grid_edits.dart';
import '../../services/grid_tables.dart';
import '../../state/app_state.dart';

/// Something done to a table's records, to take back and to do again.
sealed class GridStep {
  GridStep(this.label);

  /// What it was, in a few words: "Status · Amina Hassan".
  final String label;
}

/// Cells were changed.
class GridCellsStep extends GridStep {
  GridCellsStep(super.label);
  final parts = <GridBefore>[];
}

/// A record was added.
class GridAddedStep extends GridStep {
  GridAddedStep(this.rec, {this.inAirtable = false}) : super('New record');
  final String rec;

  /// Made there too, where the app deletes nothing.
  final bool inAirtable;
}

/// Records were deleted: their names, by their id.
class GridDeletedStep extends GridStep {
  GridDeletedStep(this.names)
    : super(
        names.length == 1
            ? 'Delete · ${names.values.single}'
            : 'Delete ${names.length} records',
      );
  final Map<String, String> names;
}

/// One record's part of a change of cells.
class GridBefore {
  GridBefore(this.rec, this.cells, this.after);
  final String rec;

  /// What the cells held.
  final Map<String, Object?> cells;

  /// What the change left in them.
  final Map<String, Object?> after;

  /// What came of it: a cell someone else had changed wasn't, and the
  /// database may have written another a little differently.
  void kept(GridSaved saved) {
    for (final k in saved.clashes.keys) {
      cells.remove(k);
      after.remove(k);
    }
    if (saved.cells case final now?) {
      for (final k in cells.keys) {
        after[k] = now[k];
      }
    }
  }
}

/// Whether a change is a new one, or takes back or does again another.
enum GridDid { now, undone, redone }

/// What was done to one table since the app was started. It outlives the
/// table's page: opened again, the last change can still be taken back.
class GridUndo extends ChangeNotifier {
  static const _most = 50;

  final _undo = <GridStep>[];
  final _redo = <GridStep>[];

  /// Changes of many records still being sent, and those of them to stop.
  final _going = Map<GridStep, Completer<void>>.identity();
  final _stopped = Set<GridStep>.identity();
  bool _gone = false;

  /// The next one to take back.
  GridStep? get last => _undo.lastOrNull;

  /// The next one to do again.
  GridStep? get next => _redo.lastOrNull;

  bool has(GridStep step) => _undo.contains(step) || _redo.contains(step);

  void add(GridStep step, GridDid did) {
    switch (did) {
      case GridDid.now:
        _undo.add(step);
        _redo.clear();
      case GridDid.undone:
        _redo.add(step);
      case GridDid.redone:
        _undo.add(step);
    }
    if (_undo.length > _most) _undo.removeAt(0);
    _tell();
  }

  /// It came to nothing, or is being taken back. False: it wasn't there.
  bool forget(GridStep step) {
    final there = _undo.remove(step) | _redo.remove(step);
    if (there) _tell();
    return there;
  }

  void started(GridStep step) => _going[step] = Completer<void>();

  /// When [step] is no longer being sent; null: it isn't.
  Future<void>? going(GridStep step) => _going[step]?.future;

  /// No more of [step] is sent.
  void stop(GridStep step) => _stopped.add(step);

  bool stopping(GridStep step) => _stopped.contains(step);

  /// [step] is sent, or as much of it as was. True: it was stopped.
  bool ended(GridStep step) {
    _going.remove(step)?.complete();
    return _stopped.remove(step);
  }

  void _tell() {
    if (!_gone) notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}

final gridUndoProvider = Provider.family<GridUndo, int>((ref, table) {
  // Another person starts afresh.
  ref.watch(currentUserProvider.select((u) => u?.id));
  final undo = GridUndo();
  ref.onDispose(undo.dispose);
  return undo;
});
