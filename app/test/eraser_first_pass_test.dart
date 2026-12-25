// **The first pass over a block is the one that missed.**
//
// Reported on the 11aa17e build: *"while erasing, sometimes it feels like it
// does not erase, and there are parts he passes over with the eraser that do
// not get erased at all"* — the ring visibly crossed ink and left it.
//
// `_eraseAt` rejects a block whose stored box the eraser's circle does not
// reach, and it inflates that box by the ink's half width so the ink's outer
// band counts. But it read that half width from `_strokeCache`, the strokes
// already DECODED for the block — and a block the eraser has never cut has
// nothing decoded. So the first pass over a fresh scribble inflated by the
// radius alone, against a box that is the stroke's CENTRE LINE, and skipped
// every block whose only overlap was the outer half of a brush width. The
// second pass found the block decoded and cut it, which is why it felt random.
//
// This test is the first pass and nothing else: one untouched block, one wide
// stroke, and an eraser path that overlaps the ink but not the centre line.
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
    tmp = Directory.systemTemp.createTempSync('onote_erase_first_');
  });

  tearDown(() {
    AppState.syncLogEnabled = true;
    app.cancelPendingSave();
    repo.dispose();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// Every point of ink still on the page, in page coordinates.
  List<Offset> inkLeft() {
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

  testWidgets('a wide stroke is cut on the FIRST pass, not the second',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');

    await t.runAsync(() async {
      repo = await Repository.openAt(tmp);
      final nb = await repo.createNotebook('Ink');
      app = AppState(repo)..notebookId = nb.id;
      app.reloadNodes();
      await app.selectPage(
          app.nodes.where((n) => n.kind == NodeKind.page).first.id);
    });

    // One stroke along y = 0, drawn 200 wide, so its ink reaches 100 either
    // side of the line its points describe - far enough that the miss window
    // is wide, whatever scale the canvas happens to fit the page at.
    const brush = 200.0;
    final stroke = Stroke(
      tool: 'pen',
      colorHex: '#211F1B',
      size: brush,
      x: [for (var x = 0.0; x <= 200; x += 4) x],
      y: List<double>.filled(51, 0),
      p: List<double>.filled(51, 0.5),
      t: [for (var i = 0; i < 51; i++) i * 8],
    );
    await t.runAsync(() async {
      app.addBlock(
        Block(type: BlockType.ink, x: 0, y: 0, w: 200, h: 0, content: {
          kStrokesKey: [stroke.toJson()],
        }),
        recordUndo: false,
      );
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
    app.setEraserSize(12);
    await t.pump();

    final before = inkLeft().length;
    expect(before, 51, reason: 'the stroke is on the page before the rub');

    // The ring is dragged 40 SCREEN px above the stroke's centre line. At any
    // fit scale between a half and one that is 40-80 PAGE px away: beyond the
    // `box.inflate(radius)` the old reject tested (24 px, because the circle is
    // inflated too) and well inside the ink's edge (100 + 12). So the ink is
    // under the ring, the box is not, and the old code skipped the block.
    final g = await t.startGesture(const Offset(40, 40),
        kind: PointerDeviceKind.mouse);
    await t.pump();
    for (var x = 60.0; x <= 220; x += 20) {
      await g.moveTo(Offset(x, 40));
      await t.pump();
    }
    await g.up();
    await t.pump();
    await t.pump();

    final left = inkLeft();
    // **The ink the ring crossed has to go on this pass.** Before the fix the
    // block was rejected before any stroke was decoded, so the whole stroke
    // came back untouched and this count did not move.
    expect(left.length, lessThan(before),
        reason: 'the ring went over ink and the first pass erased none of it: '
            'the block was rejected against the box that is the centre line');
    app.cancelPendingSave();
  });
}
