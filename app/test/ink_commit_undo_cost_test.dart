// **What one pen lift costs, on a page that already has handwriting on it.**
//
// Reported: *"Openote lags when he makes strokes, more and more as he writes,
// until he has to delete his notes or his writing to make drawing smooth
// again. It happens on small PDFs as well as large ones."* File size ruled out
// the document, so what was left was the page's own content: the work done at
// every pen lift grew with the strokes already drawn.
//
// It did, and this file is the guard on the biggest part of it. `_inkUp` took
// `pushUndo`, whose `_snapshot` is a `jsonEncode` of the WHOLE page — every
// stroke's every point, written out as decimal text — synchronously on the UI
// thread, and the stack keeps a hundred of them. So each letter cost the page
// so far, and the hundred copies were held in memory on top.
//
// A stroke commits as a block of its own, so the step only has to name that
// block: `pushAddedBlockUndo`. This pins both halves of that — the step is the
// size of the stroke and not the page, and undo/redo still move exactly one
// stroke and lose none of it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:openote/ink/ink_storage.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';

import 'support/sqlite.dart';

void main() {
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());

  test('a pen lift records the stroke, not the page', () async {
    if (!haveSqlite) return;
    AppState.syncLogEnabled = false;
    final tmp = Directory.systemTemp.createTempSync('onote_undo_cost');
    final repo = await Repository.openAt(tmp);
    addTearDown(() async {
      await repo.flushWorkspace();
      repo.dispose();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final nb = await repo.createNotebook('Cost');
    final app = AppState(repo)..notebookId = nb.id;

    /// A stroke of 60 samples, about what a letter is.
    Stroke strokeAt(double x, double y) => Stroke(
          tool: 'pen',
          colorHex: '#211F1B',
          size: 2,
          x: [for (var k = 0; k < 60; k++) x + k],
          y: [for (var k = 0; k < 60; k++) y + (k % 3)],
          p: [for (var k = 0; k < 60; k++) 0.5],
          t: [for (var k = 0; k < 60; k++) k * 8],
        );

    // A page of handwriting: 400 strokes, one block each, which is exactly the
    // shape the canvas commits them in.
    app.blocks = [
      for (var i = 0; i < 400; i++)
        Block(type: BlockType.ink, x: 0, y: 0, content: {
          'strokes': [
            strokeAt(20.0 + (i % 20) * 40, 20.0 + (i ~/ 20) * 60).toJson()
          ]
        })
    ];
    final pageBytes = jsonEncode({
      'page': PageProps().toJson(),
      'blocks': [for (final b in app.blocks) b.toJson()],
    }).length;

    // The stroke under the pen, committed the way `_inkUp` commits it.
    final fresh = Block(type: BlockType.ink, x: 0, y: 0, content: {
      'strokes': [strokeAt(300, 900).toJson()]
    });
    app.pushAddedBlockUndo(fresh.id);
    app.addBlock(fresh, recordUndo: false);

    expect(app.blocks.length, 401);
    // The page has to be big enough for the comparison to mean anything.
    expect(pageBytes, greaterThan(200000));
    expect(app.debugUndoBytes, lessThan(pageBytes ~/ 20),
        reason: 'the step is the stroke, not the page');

    // Undo takes back the stroke and nothing else.
    app.undo();
    expect(app.blocks.any((b) => b.id == fresh.id), isFalse);
    expect(app.blocks.length, 400);

    // Redo puts it back whole.
    app.redo();
    final back = app.blocks.where((b) => b.id == fresh.id).toList();
    expect(back, hasLength(1));
    expect(InkStorage.strokesOf(back.first.content), hasLength(1));
    final restored = Stroke.fromJson(
        (InkStorage.strokesOf(back.first.content).first as Map)
            .cast<String, dynamic>());
    expect(restored.x.length, 60);
  });
}
