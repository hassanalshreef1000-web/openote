// **Erasing must not move or thicken the ink that survives.**
//
// Reported on 6e17b08, right after the skipping was fixed: *"Eraser now way
// better than before"* then *"When I erase it pushed the lines I don't know why
// and how"*. The recording shows the ink shifting and ballooning as the eraser
// is dragged: the drawing's outline grows into a solid mass instead of the
// crossed part simply disappearing.
//
// Two things can look like that, and they need different fixes:
//
//  1. the cut hands back surviving points that are not where they were - an
//     offset picked up from the erased segment, the block box, or a scale; or
//  2. the geometry is right and the stroke is drawn wider - a lost pressure
//     channel makes the painter simulate pressure from velocity, and a lost or
//     changed size does the same thing more bluntly.
//
// So these tests assert the two invariants directly. Every surviving point is
// either a point of the original stroke or a splice point on the capsule's own
// edge, and every surviving stroke keeps its brush: same size, pressure still
// present when it was present before.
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
    tmp = Directory.systemTemp.createTempSync('onote_erase_shift_');
  });

  tearDown(() {
    AppState.syncLogEnabled = true;
    app.cancelPendingSave();
    repo.dispose();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// The line the sweep follows, in page units. Screen and page coincide in
  /// this canvas, so this is the gesture's own y - and it is well below the
  /// page's title band, which claims pointers up there and drops them.
  const bandY = 135.0;
  const eraserSize = 30.0;
  const strokeSize = 4.0;
  const halfWidth = strokeSize / 2;
  const reach = eraserSize + halfWidth;
  const sweepFrom = 40.0;
  const sweepTo = 240.0;

  List<Stroke> scribble() => [
        for (var i = 0; i < 12; i++)
          Stroke(
            tool: 'pen',
            colorHex: '#211F1B',
            size: strokeSize,
            x: List<double>.filled(21, 40.0 + i * 16),
            y: [for (var k = 0; k <= 20; k++) 100.0 + k * 3.5],
            p: List<double>.filled(21, 0.5),
            t: [for (var k = 0; k <= 20; k++) k * 8],
          ),
      ];

  List<Stroke> strokesOnPage() => [
        for (final b in app.blocks)
          if (b.type == BlockType.ink)
            for (final raw in InkStorage.strokesOf(b.content))
              Stroke.fromJson((raw as Map).cast<String, dynamic>()),
      ];

  double distanceToSweep(Offset p) {
    // Distance from the point to the swept segment, which is the band's axis.
    final a = Offset(sweepFrom, bandY);
    final b = Offset(sweepTo, bandY);
    final ab = b - a;
    final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) /
            (ab.dx * ab.dx + ab.dy * ab.dy))
        .clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }

  Future<void> openPage(WidgetTester t, List<Stroke> strokes) async {
    late String page;
    await t.runAsync(() async {
      repo = await Repository.openAt(tmp);
      final nb = await repo.createNotebook('Ink');
      app = AppState(repo)..notebookId = nb.id;
      app.reloadNodes();
      page = app.nodes.firstWhere((n) => n.kind == NodeKind.page).id;
      await app.selectPage(page);
    });
    await t.runAsync(() async {
      app.addBlock(
        Block(type: BlockType.ink, x: 40, y: 100, w: 200, h: 70, content: {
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
    app.setEraserSize(eraserSize);
    await t.pump();
  }

  /// One fast sweep along [bandY], at the sample spacing a fast hand produces.
  Future<void> sweep(WidgetTester t) async {
    final g = await t.startGesture(const Offset(sweepFrom, bandY),
        kind: PointerDeviceKind.mouse);
    await t.pump();
    for (var x = sweepFrom + 40; x <= sweepTo; x += 40) {
      await g.moveTo(Offset(x, bandY));
      await t.pump();
    }
    await g.up();
    await t.pump();
    await t.pump();
  }

  testWidgets('erasing leaves the surviving points where they were',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await openPage(t, scribble());

    final before = strokesOnPage();
    final originals = <Offset>[
      for (final s in before)
        for (var i = 0; i < s.x.length; i++) Offset(s.x[i], s.y[i]),
    ];
    expect(originals, isNotEmpty, reason: 'the scribble is on the page');

    await sweep(t);

    final after = strokesOnPage();
    final pointsLeft = after.fold<int>(0, (n, s) => n + s.x.length);
    expect(pointsLeft, lessThan(originals.length),
        reason: 'the sweep took nothing, so this test proves nothing yet');

    final moved = <String>[];
    for (final s in after) {
      for (var i = 0; i < s.x.length; i++) {
        final p = Offset(s.x[i], s.y[i]);
        // A surviving point is either one of the original points, or a splice
        // point the cut inserted at the capsule's own edge - and since the fix
        // for the bushy survivors, that splice point is pulled back along the
        // survivor by the ink's half width, so the round cap the outline draws
        // on it stops at the cut instead of reaching back into the band.
        final onOriginal = originals.any((o) => (o - p).distance <= 0.75);
        final d = distanceToSweep(p);
        final onEdge = d >= reach - 1.5 && d <= reach + halfWidth + 1.5;
        if (!onOriginal && !onEdge) {
          moved.add('(${p.dx.toStringAsFixed(2)}, ${p.dy.toStringAsFixed(2)}) '
              'is ${d.toStringAsFixed(2)} from the sweep axis, outside the '
              'cut band, and matches no original point');
        }
      }
    }
    expect(moved, isEmpty,
        reason: 'erasing moved ink that it did not erase: ${moved.length} '
            'point(s), e.g. ${moved.take(4).toList()}');

    app.cancelPendingSave();
  });

  testWidgets('erasing does not thicken or drop the brush of a survivor',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await openPage(t, scribble());

    final before = strokesOnPage();
    final beforeSizes = {for (final s in before) s.size};
    expect(beforeSizes, {strokeSize});

    await sweep(t);

    final after = strokesOnPage();
    expect(after, isNotEmpty, reason: 'something has to survive the sweep');

    for (final s in after) {
      expect(s.size, strokeSize,
          reason: 'a surviving stroke changed its brush size, which draws it '
              'thicker or thinner than the person drew it');
      expect(s.p, isNotEmpty,
          reason: 'a surviving stroke lost its pressure channel. The painter '
              'falls back to simulating pressure from velocity when p is '
              'empty, which redraws a fast stroke as a fat blob: exactly the '
              '"it pushed the lines" shape');
      for (final v in s.p) {
        expect(v, inInclusiveRange(0.0, 1.0),
            reason: 'a pressure value outside 0..1 draws an outline wider than '
                'the pen');
      }
      expect(s.tool, 'pen');
      expect(s.x.length, lessThanOrEqualTo(21),
          reason: 'a cut cannot add points to a stroke');
      expect(s.x.length, s.y.length);
      expect(s.x.length, s.p.length);
    }

    app.cancelPendingSave();
  });

  testWidgets('a cut survives a save and a page switch unchanged', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await openPage(t, scribble());
    await sweep(t);

    final cut = strokesOnPage();
    expect(cut, isNotEmpty);

    final pages = app.nodes.where((n) => n.kind == NodeKind.page).toList();
    late String first;
    late String second;
    await t.runAsync(() async {
      first = pages.first.id;
      await repo.createNotebook('Elsewhere');
      app.reloadNodes();
      second = app.nodes.firstWhere((n) => n.kind == NodeKind.page).id;
      await app.selectPage(first);
      await app.flushSave();
      await app.selectPage(second);
      await app.selectPage(first);
    });
    await t.pump();
    await t.pump();

    final reloaded = strokesOnPage();
    expect(reloaded.length, cut.length,
        reason: 'the page came back with a different number of strokes');
    for (var i = 0; i < cut.length; i++) {
      final a = cut[i];
      final b = reloaded[i];
      expect(b.size, a.size, reason: 'stroke $i came back with another size');
      expect(b.p.length, a.p.length,
          reason: 'stroke $i came back with a different pressure channel');
      expect(b.x.length, a.x.length,
          reason: 'stroke $i came back with a different point count');
      for (var k = 0; k < a.x.length; k++) {
        expect(b.x[k], closeTo(a.x[k], 0.001),
            reason: 'stroke $i point $k moved across a save');
        expect(b.y[k], closeTo(a.y[k], 0.001),
            reason: 'stroke $i point $k moved across a save');
      }
    }

    app.cancelPendingSave();
  });

  // **A block that goes empty must stay gone.**
  //
  // The recording's first half is exactly this: the ink disappears completely,
  // the page is blank for about three seconds, and then ink comes back and
  // grows into a mass denser than the drawing that went away. If the empty
  // block is only gone from memory and comes back from the store on the next
  // page load, that is what it would look like.
  testWidgets('erasing the last stroke leaves the page empty for good',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await openPage(t, scribble());

    // Sweep the whole band, then a second pass higher up, until nothing is
    // left. Three passes because the first leaves fragments at the edges.
    await sweep(t);
    for (var pass = 0; pass < 4; pass++) {
      if (strokesOnPage().isEmpty) break;
      // Below the title band, which claims pointers near the top of the page
      // and drops them - the same trap the durable erase test records.
      final g = await t.startGesture(Offset(40, 100 + pass * 20),
          kind: PointerDeviceKind.mouse);
      await t.pump();
      for (var x = 80.0; x <= 240; x += 40) {
        await g.moveTo(Offset(x, 100 + pass * 20));
        await t.pump();
      }
      await g.up();
      await t.pump();
      await t.pump();
    }
    expect(strokesOnPage(), isEmpty,
        reason: 'the passes were meant to take every stroke; if ink is left, '
            'this test has not reached the state the recording shows');

    late String first;
    late String second;
    await t.runAsync(() async {
      await app.flushSave();
      first = app.nodes.firstWhere((n) => n.kind == NodeKind.page).id;
      await repo.createNotebook('Elsewhere');
      app.reloadNodes();
      second = app.nodes.firstWhere((n) => n.kind == NodeKind.page).id;
      await app.selectPage(second);
      await app.selectPage(first);
    });
    await t.pump();
    await t.pump();

    expect(strokesOnPage(), isEmpty,
        reason: 'ink came back on a page it had been erased off: the empty '
            'block was removed in memory but not in the store, so the next '
            'load put the old drawing back');

    app.cancelPendingSave();
  });
}
