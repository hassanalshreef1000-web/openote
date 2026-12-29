// **The autosave must never run in the middle of a stroke.**
//
// Reported: *"Openote lags when he makes strokes, more and more as he writes"*,
// on a Windows tablet with a bridged pen. One of the things that fired on that
// path was the save: 700 ms after any change, `_flushSaveOnce` gathers every
// stroke drawn in this session, re-parses them and deflates them at zlib level
// 9 — tens of milliseconds on a page of handwriting — on the UI thread. Written
// continuously, the 700 ms timer keeps landing between two strokes, so the
// stall arrives over and over while the pen is moving.
//
// `AppState.inkActive` is set at pen-down and cleared at pen-up, and the save
// waits for it. This holds both halves: nothing is written while the pen is
// down, and the same write lands as soon as it comes up.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';

import 'support/sqlite.dart';

void main() {
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());

  test('A SAVE WAITS FOR THE PEN TO COME UP', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    AppState.syncLogEnabled = false;
    final tmp = Directory.systemTemp.createTempSync('onote_pen_save_');
    final repo = await Repository.openAt(tmp);
    addTearDown(() async {
      await repo.flushWorkspace();
      repo.dispose();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final nb = await repo.createNotebook('T');
    final app = AppState(repo)
      ..notebookId = nb.id
      ..spellCheckEnabled = false;
    app.reloadNodes();
    final section = app.nodes.firstWhere((n) => n.kind == NodeKind.section);
    final page = app.importNode(
        nb.id,
        TreeNode(
            kind: NodeKind.page,
            parentId: section.id,
            title: 'Ink',
            position: 'b0'));
    app.importPage(nb.id, page.id, [
      Block(type: BlockType.ink, x: 0, y: 0, content: {
        'strokes': [
          Stroke(
            tool: 'pen',
            colorHex: '#211F1B',
            size: 2,
            x: const [0, 10, 20],
            y: const [100, 105, 110],
            p: const [1, 1, 1],
            t: const [0, 1, 2],
          ).toJson()
        ]
      })
    ], PageProps());
    await app.selectPage(page.id);

    // The pen goes down, and the page is changed the way a stroke changes it.
    app.inkActive = true;
    app.markDirty();
    await app.flushSave();
    expect(app.debugDirty, isTrue,
        reason: 'the page still owes the disk a write, and must not have made it');

    // The pen comes up: the same save now lands.
    app.inkActive = false;
    await app.flushSave();
    expect(app.debugDirty, isFalse);
    app.cancelPendingSave();
  });
}
