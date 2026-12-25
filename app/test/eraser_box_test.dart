// **Ink outside the block's own box does not erase.**
//
// The eraser's first test per block is a cheap reject: the block's rect,
// inflated by the eraser radius, against the eraser's circle. For ink the rect
// is DERIVED from the strokes - `_refitInkBounds` recomputes it when a stroke is
// added - but nothing recomputes it when a page is loaded. So a block whose
// saved box is smaller than its ink keeps that box, and every stroke outside it
// is skipped before it is ever asked.
//
// The painter's cull pads the same box by 200 page units, the eraser's reject
// pads it by the eraser radius. That asymmetry is why the symptom is "I can see
// it and it will not rub out" rather than "it disappeared": the ink draws, and
// the eraser never looks at it.
//
// Reported shape: *"there are parts he passes over with the eraser that do not
// get erased at all"*, on a 700-page PDF that has been through several builds,
// sync and importers. A document saved while the box was being written wrong
// carries the wrong box for good.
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
    tmp = Directory.systemTemp.createTempSync('onote_erase_box_');
  });

  tearDown(() {
    AppState.syncLogEnabled = true;
    app.cancelPendingSave();
    repo.dispose();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  List<Offset> inkOnPage() {
    final out = <Offset>[];
    for (final b in app.blocks) {
      if (b.type != BlockType.ink) continue;
      for (final raw in InkStorage.strokesOf(b.content)) {
        final m = (raw as Map).cast<String, dynamic>();
        final xs = m['x'] as List;
        final ys = m['y'] as List;
        for (var i = 0; i < xs.length && i < ys.length; i++) {
          out.add(Offset((xs[i] as num).toDouble(), (ys[i] as num).toDouble()));
        }
      }
    }
    return out;
  }

  testWidgets('ink outside a stale block box still erases', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');

    late String page;
    await t.runAsync(() async {
      repo = await Repository.openAt(tmp);
      final nb = await repo.createNotebook('Ink');
      app = AppState(repo)..notebookId = nb.id;
      app.reloadNodes();
      page = app.nodes.firstWhere((n) => n.kind == NodeKind.page).id;
      await app.selectPage(page);
    });

    // Two strokes in one block. The block's box covers the first one only, the
    // way a document written by a build that refit the box from a single pass
    // of fragments stores it.
    const bandY = 73.0;
    Stroke vertical(double x) => Stroke(
          tool: 'pen',
          colorHex: '#211F1B',
          size: 4,
          x: List<double>.filled(21, x),
          y: [for (var k = 0; k <= 20; k++) 40.0 + k * 3.5],
          p: List<double>.filled(21, 0.5),
          t: [for (var k = 0; k <= 20; k++) k * 8],
        );
    final near = vertical(50);
    final far = vertical(200);

    await t.runAsync(() async {
      app.addBlock(
        Block(
          type: BlockType.ink,
          // The box as saved: it holds the near stroke and nothing else.
          x: 48,
          y: 40,
          w: 4,
          h: 70,
          content: {
            kStrokesKey: [near.toJson(), far.toJson()],
          },
        ),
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

    app.setTool(Tool.eraser);
    app.setEraserSize(30);
    await t.pump();

    // Rub out the stroke the box does not cover. Realistic spacing, and the
    // sweep stays on that stroke's x.
    final g = await t.startGesture(const Offset(200, 60),
        kind: PointerDeviceKind.mouse);
    await t.pump();
    for (var y = 90.0; y <= 160; y += 30) {
      await g.moveTo(Offset(200, y));
      await t.pump();
    }
    await g.up();
    await t.pump();
    await t.pump();

    // The far stroke ran from page y 40 to 110 at x 200; the sweep ran down
    // its own length, so most of it must be gone.
    final farLeft = inkOnPage().where((p) => (p.dx - 200).abs() < 0.5).length;
    expect(farLeft, lessThan(6),
        reason: 'the eraser went down the length of the stroke at x=200 and '
            '$farLeft of its 21 points are still there. The block box covers '
            'only the stroke at x=50, so the cheap reject skips the block '
            'before any stroke is asked.');

    app.cancelPendingSave();
  });
}
