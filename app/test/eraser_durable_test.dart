// **What the eraser took must stay taken.**
//
// Reported on the shipped build: *"sometimes when he erases strokes that are all
// together, a part he already erased earlier comes back on screen again, and he
// has to erase it from scratch."* Ink that returns after it was rubbed out is
// not a cutting problem — the cut is a list of points, and the only way it comes
// back is that the document still holds the old geometry and something reloads
// it.
//
// So this test rubs out one end of a stroke, saves, leaves the page and comes
// back, and asks whether the page is still what the person left. It is the
// instrument that separates the three ways it could fail: the cut never reached
// the block's content, the save wrote a reference that still described the old
// strokes, or the reload re-decoded a stale source.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/page_canvas.dart';
import 'package:openote/ink/ink_storage.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';

import 'support/app.dart';
import 'support/sqlite.dart';

void main() {
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());

  late Directory tmp;
  late Repository repo;
  late AppState app;

  setUp(() {
    AppState.syncLogEnabled = false;
    tmp = Directory.systemTemp.createTempSync('onote_erase_durable_');
  });

  tearDown(() {
    AppState.syncLogEnabled = true;
    app.cancelPendingSave();
    repo.dispose();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// Every point of ink in [content], the shape the canvas reads.
  List<Offset> pointsOf(Map<String, dynamic> content) {
    final out = <Offset>[];
    for (final raw in InkStorage.strokesOf(content)) {
      final m = (raw as Map).cast<String, dynamic>();
      final xs = m['x'] as List;
      final ys = m['y'] as List;
      for (var i = 0; i < xs.length && i < ys.length; i++) {
        out.add(Offset((xs[i] as num).toDouble(), (ys[i] as num).toDouble()));
      }
    }
    return out;
  }

  List<Offset> inkOnPage() => [
        for (final b in app.blocks)
          if (b.type == BlockType.ink) ...pointsOf(b.content),
      ];

  testWidgets('ink rubbed out is still gone after a save and a page switch',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');

    late String firstPage;
    late String secondPage;
    await t.runAsync(() async {
      repo = await Repository.openAt(tmp);
      final nb = await repo.createNotebook('Ink');
      app = AppState(repo)..notebookId = nb.id;
      app.reloadNodes();
      final pages = app.nodes.where((n) => n.kind == NodeKind.page).toList();
      firstPage = pages.first.id;
      secondPage = pages.last.id;
      await app.selectPage(firstPage);
    });

    // One stroke along y = 100, and the page left unsaved on purpose: this is a
    // fresh stroke in the inline form, which is what a save has to encode.
    final stroke = Stroke(
      tool: 'pen',
      colorHex: '#211F1B',
      size: 4,
      x: [for (var x = 0.0; x <= 200; x += 4) x],
      y: List<double>.filled(51, 100),
      p: List<double>.filled(51, 0.5),
      t: [for (var i = 0; i < 51; i++) i * 8],
    );
    await t.runAsync(() async {
      app.addBlock(
        Block(type: BlockType.ink, x: 0, y: 100, w: 200, h: 0, content: {
          kStrokesKey: [stroke.toJson()],
        }),
        recordUndo: false,
      );
      await app.flushSave();
    });

    await t.pumpWidget(testApp(Scaffold(
      body: SizedBox(
        width: 800,
        height: 600,
        child: ListenableBuilder(
          listenable: app,
          builder: (_, __) => PageCanvas(state: app),
        ),
      ),
    )));
    await t.pump();
    await t.pump();

    // Rub out the left end only, so a fragment survives and the block is not
    // simply removed: a removed block would hide the defect behind the delete.
    app.setTool(Tool.eraser);
    app.setEraserSize(30);
    await t.pump();
    final before = inkOnPage();
    expect(before, isNotEmpty, reason: 'the stroke is on the page to begin with');

    // The stroke sits at page y = 100, so the rub happens well away from the
    // top-left corner: the first version of this test dragged at screen (10, 4)
    // and the canvas never saw the press at all — the page's own title band and
    // the canvas's claiming listeners live up there, and a claimed pointer is
    // deliberately dropped. At the fit scale this drag is on the stroke.
    final g = await t.startGesture(const Offset(40, 73),
        kind: PointerDeviceKind.mouse);
    await t.pump();
    for (var x = 60.0; x <= 200; x += 20) {
      await g.moveTo(Offset(x, 73));
      await t.pump();
    }
    await g.up();
    await t.pump();
    await t.pump();

    final afterCut = inkOnPage();
    expect(afterCut.length, lessThan(before.length),
        reason: 'the rub has to take something before this test means anything');

    // What the person sees now is the truth. It must survive the save and the
    // reload exactly.
    await t.runAsync(() async {
      await app.flushSave();
      await app.selectPage(secondPage);
      await app.selectPage(firstPage);
    });
    await t.pump();
    await t.pump();

    final reloaded = inkOnPage();
    expect(reloaded.length, afterCut.length,
        reason: 'the page came back with different ink from the one that was '
            'saved: the cut did not reach what the document kept');
    expect(reloaded.length, lessThan(before.length),
        reason: 'erased ink came back after a save and a page switch');
    app.cancelPendingSave();
  });
}
