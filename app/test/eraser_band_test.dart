// **Ink that survives inside the band the ring has already passed over.**
//
// Reported on the 11aa17e build, which already had the first-pass block decode:
// *"there are parts he passes over with the eraser that do not get erased at
// all"*, seen as ink left inside the swept band on a dense scribble.
//
// **The first version of this test swept the wrong line.** It pressed at screen
// y = 73 and asserted the band around page y = 100, on the belief - carried in
// a comment in eraser_durable_test.dart - that screen y = 73 is page y = 100.
// It is not: this canvas starts at scale 1 and offset zero, so screen and page
// coincide, and the durable test only passed because its stroke at page y = 100
// sits 27 units from a sweep at y = 73 while the eraser's reach is 32. The
// failing run then reported 142 survivors that were all outside the band the
// sweep actually covered. Read the coordinates, not just the assertion: the
// survivors were the edge of a disc at the press point, 73 + 32 = 105.0 at
// x = 40 and 73 + sqrt(32^2 - 16^2) = 100.7 at x = 56.
//
// Two things can produce that, and they look identical on screen:
//
//  1. the cut geometry leaves points inside the capsule, or
//  2. the cut is right in the document and the committed ink layer draws a
//     block from a stroke cache that was not invalidated when the cut changed
//     it.
//
// So this test asserts both. The model assertion is that no ink remains within
// the band, measured to the ink's edge (the eraser radius plus the stroke's own
// half width). The screen assertion is that the strokes the committed painter
// would draw are the strokes the block now holds — if the painter is handed a
// stale list, the two disagree and the second expectation says so.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/ink_painter.dart';
import 'package:openote/canvas/ink_tile_cache.dart';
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
    tmp = Directory.systemTemp.createTempSync('onote_erase_band_');
  });

  tearDown(() {
    AppState.syncLogEnabled = true;
    app.cancelPendingSave();
    repo.dispose();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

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

  /// The scribble the band tests share: twelve strokes running up and down
  /// through the line the sweep follows, so every one of them is crossed.
  List<Stroke> scribble() => [
        for (var i = 0; i < 12; i++)
          Stroke(
            tool: 'pen',
            colorHex: '#211F1B',
            size: 4,
            x: List<double>.filled(21, 40.0 + i * 16),
            y: [for (var k = 0; k <= 20; k++) 40.0 + k * 3.5],
            p: List<double>.filled(21, 0.5),
            t: [for (var k = 0; k <= 20; k++) k * 8],
          ),
      ];

  testWidgets('a fast sweep leaves no ink inside the band it passed over',
      (t) async {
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

    // **A dense scribble, not a clean line.** Twelve strokes running up and
    // down through the band at y = 100, four page units apart, all in one ink
    // block — the shape the report describes and the shape that leaves
    // fragments at every crossing.
    // The line the sweep actually runs along, in page units. Screen and page
    // are the same coordinate space here, so this is the gesture's own y.
    const bandY = 73.0;
    final strokes = <Stroke>[
      for (var i = 0; i < 12; i++)
        Stroke(
          tool: 'pen',
          colorHex: '#211F1B',
          size: 4,
          x: List<double>.filled(21, 40.0 + i * 16),
          y: [for (var k = 0; k <= 20; k++) 40.0 + k * 3.5],
          p: List<double>.filled(21, 0.5),
          t: [for (var k = 0; k <= 20; k++) k * 8],
        ),
    ];
    await t.runAsync(() async {
      app.addBlock(
        Block(type: BlockType.ink, x: 40, y: 40, w: 200, h: 70, content: {
          kStrokesKey: [for (final s in strokes) s.toJson()],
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

    app.setTool(Tool.eraser);
    app.setEraserSize(30);
    await t.pump();
    expect(inkOnPage(), isNotEmpty, reason: 'the scribble is on the page');

    // **A fast sweep, at the sample spacing a fast hand actually produces.**
    // 40 page units between samples is the top of the 20-40 the eraser's own
    // comments describe. It has to stay under six radii: `_eraseAt` treats a
    // longer gap as a fresh contact and sweeps nothing between the samples, so
    // a single 200-unit move tests that guard rather than the cut. The guard
    // is recorded in the round notes as a separate question.
    final g = await t.startGesture(const Offset(40, 73),
        kind: PointerDeviceKind.mouse);
    await t.pump();
    for (var x = 80.0; x <= 240; x += 40) {
      await g.moveTo(Offset(x, 73));
      await t.pump();
    }
    await g.up();
    await t.pump();
    await t.pump();

    // The band, measured to the ink's edge: the eraser's own radius plus the
    // stroke's half width (4 / 2 = 2). One unit of slack for the crossing
    // points that are placed exactly on the edge.
    const halfWidth = 2.0;
    const radius = 30.0;
    const reach = radius + halfWidth;
    final after = inkOnPage();

    final inside = after.where((p) => (p.dy - bandY).abs() < reach - 1.0).toList();
    expect(inside, isEmpty,
        reason: 'ink survived inside the band the eraser passed over: '
            '${inside.length} point(s), e.g. ${inside.take(5).toList()}. '
            'The cut either left them in the document or the painter is '
            'drawing a stale copy of the block.');

    // Not vacuous: the scribble reached well outside the band, and that ink is
    // still there. A test that erased everything would pass the line above
    // without proving anything about a partial cut.
    expect(after.where((p) => (p.dy - bandY).abs() > reach + 1.0), isNotEmpty,
        reason: 'the sweep took ink it should have left alone');

    // **And the screen agrees with the document.** The committed layer is the
    // InkPainter with no wet stroke; its strokes are what actually gets drawn.
    // A cache that was not invalidated shows up here as a different stroke list
    // from the one the block now holds.
    // The committed layer is the tile cache's painter now (`InkTileCache`); it
    // carries the same strokes the layer always did, so the question - does
    // the screen hold what the document holds - is asked of it in the same way.
    final painters = t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<CommittedInkPainter>()
        .toList();
    expect(painters, isNotEmpty, reason: 'no committed ink layer on the page');
    final drawnPoints = <Offset>[
      for (final p in painters)
        for (final s in p.strokes)
          for (var i = 0; i < s.x.length && i < s.y.length; i++)
            Offset(s.x[i], s.y[i]),
    ];
    expect(drawnPoints, isNotEmpty,
        reason: 'the committed layer is drawing no ink at all, so it cannot '
            'answer whether the screen matches the document');
    final drawnInside =
        drawnPoints.where((p) => (p.dy - bandY).abs() < reach - 1.0).toList();
    expect(drawnInside, isEmpty,
        reason: 'the document is cut but the committed layer still draws '
            '${drawnInside.length} point(s) inside the band, e.g. '
            '${drawnInside.take(5).toList()}: a stroke cache that the cut did '
            'not invalidate');

    app.cancelPendingSave();
  });

  // **The same band, swept by ONE long move with the pen still down.**
  //
  // `_eraseAt` throws the sweep away when the gap from the previous sample is
  // longer than six radii - 180 page units at eraser size 30 - and treats that
  // sample as a fresh contact, so a fast drag erases its two ends and nothing
  // in between. Nothing else needs the distance check: `_eraseFrom` is reset to
  // null on every pointer down, so a pen that leaves the page and comes back
  // cannot be mistaken for a sweep.
  //
  // This is the reported shape - *"there are parts he passes over with the
  // eraser that do not get erased at all"* - on a 700-page PDF at zoom, where
  // the same screen-space sample gap is a much larger gap in page units. The
  // eraser's radius is in page units with no zoom conversion anywhere, so the
  // guard tightens as the page is magnified.
  testWidgets('one long move with the pen down erases the ink between its ends',
      (t) async {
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

    const bandY = 73.0;
    final strokes = scribble();
    await t.runAsync(() async {
      app.addBlock(
        Block(type: BlockType.ink, x: 40, y: 40, w: 200, h: 70, content: {
          kStrokesKey: [for (final s in strokes) s.toJson()],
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

    app.setTool(Tool.eraser);
    app.setEraserSize(30);
    await t.pump();

    // 200 page units in one sample: the pen never left the page.
    final g = await t.startGesture(const Offset(40, 73),
        kind: PointerDeviceKind.mouse);
    await t.pump();
    await g.moveTo(const Offset(240, 73));
    await t.pump();
    await g.up();
    await t.pump();
    await t.pump();

    const reach = 30.0 + 2.0;
    final inside =
        inkOnPage().where((p) => (p.dy - bandY).abs() < reach - 1.0).toList();
    expect(inside, isEmpty,
        reason: 'the pen never left the page between these two samples, so the '
            'whole band between them is ink the eraser passed over: '
            '${inside.length} point(s) left, e.g. ${inside.take(5).toList()}');

    app.cancelPendingSave();
  });
}
