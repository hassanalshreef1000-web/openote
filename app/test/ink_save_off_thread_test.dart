// **The save's deflate runs off the UI thread, and the page still opens.**
//
// The autosave gathers every stroke drawn this session, re-parses it and
// deflates it at zlib level 9: measured at 30 to 55 ms on a page of
// handwriting, on the UI thread, 700 ms after any change. It now runs on an
// isolate, with a placeholder where each content-addressed hash will go, and
// the placeholders are swapped for real hashes after the writes land.
//
// Two things could go wrong with that, and both are silent: the work could
// stay on the UI thread, or a placeholder could reach the store, in which case
// the page opens with its handwriting missing. This checks both.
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

  test('A SAVE ENCODES OFF THE UI THREAD AND WRITES REAL HASHES', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    AppState.syncLogEnabled = false;
    final tmp = Directory.systemTemp.createTempSync('onote_offthread_');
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
            x: [for (var k = 0; k < 40; k++) 20.0 + k],
            y: [for (var k = 0; k < 40; k++) 100.0 + (k % 3)],
            p: [for (var k = 0; k < 40; k++) 0.5],
            t: [for (var k = 0; k < 40; k++) k * 8],
          ).toJson()
        ]
      })
    ], PageProps());
    await app.selectPage(page.id);

    // A stroke drawn now, which is what has to be encoded.
    app.addBlock(Block(type: BlockType.ink, x: 0, y: 0, content: {
      'strokes': [
        Stroke(
          tool: 'pen',
          colorHex: '#211F1B',
          size: 2,
          x: [for (var k = 0; k < 40; k++) 200.0 + k],
          y: [for (var k = 0; k < 40; k++) 300.0 + (k % 3)],
          p: [for (var k = 0; k < 40; k++) 0.5],
          t: [for (var k = 0; k < 40; k++) k * 8],
        ).toJson()
      ]
    }));
    await app.flushSave();

    expect(AppState.debugLastInkEncodeWhere, isNot('main'),
        reason: 'the encode has to leave the UI thread');

    // What is on disk resolves: no placeholder survived, and every reference
    // names bytes the store actually has.
    final stored = repo.readPage(nb.id, page.id).blocks;
    final ink = [
      for (final b in stored)
        if (b.content[kInkKey] is Map) b.content[kInkKey] as Map
    ];
    expect(ink, isNotEmpty, reason: 'the ink was written as a reference');
    for (final m in ink) {
      final refs = <Object?>[m['base'], ...?(m['add'] as List?)];
      for (final r in refs) {
        if (r is! String || r.isEmpty) continue;
        expect(r.startsWith('pending:'), isFalse,
            reason: 'a placeholder hash reached the store: $r');
        expect(repo.getBlob(nb.id, r), isNotNull,
            reason: 'the reference names bytes the notebook does not hold: $r');
      }
    }
    // And the strokes come back.
    final strokes = [
      for (final b in InkStorage.workingAll(
          stored, (h) => repo.getBlob(nb.id, h)))
        ...InkStorage.strokesOf(b.content)
    ];
    expect(strokes, hasLength(2));
    app.cancelPendingSave();
  });
}
