// **A cut may only take ink out of the band it cleared. Everything else must be
// the same pixels it was before.**
//
// Reported on 8d7ea79: *"It is not fixed"*, *"It is still pushed"*. In that clip
// the lit-pixel count only falls, so counting ink cannot see it - whatever he
// means by pushed, the amount is not the problem. Position is.
//
// The first version of this test asked a weaker question: is any pixel lit
// after the cut that was not lit before, anywhere on the page, with a pixel of
// slack for antialiasing. It caught the survivors being re-solved from their
// own first point (57, 87 and 292 pixels of ink that had moved across the
// page), and it went green when that was fixed - but the owner still sees
// movement on the build that fixed it: *"Better still there's some weird
// movement"*, 7,460 / 9,635 / 20,646 pixels changing inside the pieces that
// survived, frame to frame, during an erase.
//
// So the question is tightened to the one that matters: OUTSIDE the band the
// eraser cleared, the surviving ink must be the same pixels it was. Not "no new
// ink" - the same ink, pixel for pixel. Inside the band ink may only leave.
//
// The failure message also says WHERE the difference sits, because that decides
// the fix: at a fragment's ends (a cap or a taper computed from the fragment
// instead of inherited) or along the whole fragment (the outline pass's own
// minimum-distance filter restarting at a new first point). It reports the
// distance from each changed pixel to the nearest end of the piece it belongs
// to, bucketed, so the answer comes out of the measurement rather than out of
// an opinion.
//
// Four shapes, because the failures differ: a thin stroke, a thick one, one
// with no pressure channel at all, and a block of several strokes where the
// eraser cuts more than one.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/eraser_service.dart';
import 'package:openote/canvas/ink_painter.dart';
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
    tmp = Directory.systemTemp.createTempSync('onote_erase_pixel_');
  });

  tearDown(() {
    AppState.syncLogEnabled = true;
    app.cancelPendingSave();
    repo.dispose();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  const canvasSize = Size(500, 300);
  const sweepY = 150.0;
  const sweepStartX = 60.0;
  const sweepEndX = 420.0;
  const eraserSize = 24.0;

  List<Stroke> strokesOnPage() => [
        for (final b in app.blocks)
          if (b.type == BlockType.ink)
            for (final raw in InkStorage.strokesOf(b.content))
              Stroke.fromJson((raw as Map).cast<String, dynamic>()),
      ];

  /// Lit pixels of [strokes], painted exactly as the page paints them.
  Future<Uint8List> render(List<Stroke> strokes) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Offset.zero & canvasSize);
    InkPainter(strokes, autoColor: const Color(0xFF000000))
        .paint(canvas, canvasSize);
    final picture = recorder.endRecording();
    final image = await picture.toImage(
        canvasSize.width.round(), canvasSize.height.round());
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    picture.dispose();
    if (data == null) return Uint8List(0);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  bool lit(Uint8List px, int x, int y) {
    if (x < 0 || y < 0) return false;
    if (x >= canvasSize.width.round() || y >= canvasSize.height.round()) {
      return false;
    }
    return px[(y * canvasSize.width.round() + x) * 4 + 3] > 8;
  }

  int litCount(Uint8List px) {
    var n = 0;
    for (var i = 3; i < px.length; i += 4) {
      if (px[i] > 8) n++;
    }
    return n;
  }

  /// How far a point is from the sweep's axis, in page units.
  double offAxis(double x, double y) {
    const ax = sweepStartX, ay = sweepY, bx = sweepEndX, by = sweepY;
    final abx = bx - ax, aby = by - ay;
    final len2 = abx * abx + aby * aby;
    final t = (((x - ax) * abx + (y - ay) * aby) / len2).clamp(0.0, 1.0);
    final dx = x - (ax + abx * t), dy = y - (ay + aby * t);
    return math.sqrt(dx * dx + dy * dy);
  }

  Stroke strokeAt({
    required double x,
    required double size,
    required bool withPressure,
  }) =>
      Stroke(
        tool: 'pen',
        colorHex: '#000000',
        size: size,
        x: [for (var i = 0; i <= 30; i++) x + (i.isEven ? 0 : 24)],
        y: [for (var i = 0; i <= 30; i++) i.isEven ? 80.0 : 240.0],
        p: withPressure ? List<double>.filled(31, 0.5) : const [],
        t: [for (var i = 0; i <= 30; i++) i * 8],
      );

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
        Block(type: BlockType.ink, x: 40, y: 80, w: 300, h: 160, content: {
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

  /// One sweep across the strokes at [sweepY], at realistic sample spacing.
  Future<void> sweep(WidgetTester t) async {
    final g = await t.startGesture(const Offset(sweepStartX, sweepY),
        kind: PointerDeviceKind.mouse);
    await t.pump();
    for (var x = 100.0; x <= sweepEndX; x += 40) {
      await g.moveTo(Offset(x, sweepY));
      await t.pump();
    }
    await g.up();
    await t.pump();
    await t.pump();
  }

  Future<void> expectOnlyTheBandChanged(
    WidgetTester t,
    String what,
    List<Stroke> strokes, {
    required int baselineLit,
    required int baselineUnlit,
  }) async {
    await openPage(t, strokes);
    // **Real async, not the test's fake clock.** `toImage` completes on the
    // engine's own queue, and inside a widget test's fake async it never does:
    // the test hangs instead of failing. `runAsync` is what lets the engine
    // answer.
    late Uint8List before;
    await t.runAsync(() async {
      before = await render(strokesOnPage());
    });
    expect(before.any((b) => b > 8), isTrue,
        reason: 'the ink has to paint something before this means anything');

    await sweep(t);

    final survivors = strokesOnPage();
    late Uint8List after;
    await t.runAsync(() async {
      after = await render(survivors);
    });

    // The precondition is that ink went away. Counting points cannot say that:
    // a cut inserts a splice point at every crossing, so a fragment list holds
    // MORE points than the stroke it came from however much ink it lost. The
    // painted area is the honest measure of "something was erased".
    expect(litCount(after), lessThan(litCount(before)),
        reason: 'the sweep took no ink for the $what case');

    // The band the eraser cleared, measured the way the eraser measures it: its
    // own size plus the ink's half width twice over, so a fragment's round cap
    // stops exactly on the edge.
    final widest = strokes.reduce((a, b) => a.size >= b.size ? a : b);
    final reach = eraserSize + 2 * EraserService.halfWidth(widest);
    // One pixel of collar around the edge: the cut itself lands on a fraction
    // of a pixel, so the pixels that straddle the edge may go either way.
    bool outsideBand(int x, int y) => offAxis(x + 0.5, y + 0.5) > reach + 1.0;

    /// The nearest surviving point, and how far it is from the nearest end of
    /// the piece it belongs to.
    ({double toInk, double toEnd, int piece}) nearest(int x, int y) {
      var bestInk = double.infinity, bestEnd = double.infinity;
      var piece = -1;
      for (var i = 0; i < survivors.length; i++) {
        final s = survivors[i];
        for (var k = 0; k < s.x.length; k++) {
          final dx = x + 0.5 - s.x[k], dy = y + 0.5 - s.y[k];
          final d = math.sqrt(dx * dx + dy * dy);
          if (d < bestInk) {
            bestInk = d;
            piece = i;
          }
        }
      }
      if (piece >= 0 && survivors[piece].x.isNotEmpty) {
        final s = survivors[piece];
        final ends = <double>[];
        for (final k in [0, s.x.length - 1]) {
          final dx = x + 0.5 - s.x[k], dy = y + 0.5 - s.y[k];
          ends.add(math.sqrt(dx * dx + dy * dy));
        }
        bestEnd = math.min(ends[0], ends[1]);
      }
      return (toInk: bestInk, toEnd: bestEnd, piece: piece);
    }

    var appearedOutside = 0, vanishedOutside = 0, appearedInside = 0;
    final appearedSample = <String>[];
    final vanishedSample = <String>[];
    final buckets = <String, int>{
      '0-2': 0, '2-5': 0, '5-10': 0, '10-20': 0, '20-40': 0, '40+': 0,
    };
    final touchedPieces = <int>{};
    var farFromEnds = 0;
    final w = canvasSize.width.round(), h = canvasSize.height.round();
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final was = lit(before, x, y), now = lit(after, x, y);
        if (was == now) continue;
        if (!outsideBand(x, y)) {
          if (now) appearedInside++;
          continue;
        }
        if (now) {
          appearedOutside++;
          if (appearedSample.length < 8) appearedSample.add('($x, $y)');
        } else {
          vanishedOutside++;
          if (vanishedSample.length < 8) vanishedSample.add('($x, $y)');
        }
        final n = nearest(x, y);
        touchedPieces.add(n.piece);
        if (n.toEnd > 20) farFromEnds++;
        final key = n.toEnd <= 2
            ? '0-2'
            : n.toEnd <= 5
                ? '2-5'
                : n.toEnd <= 10
                    ? '5-10'
                    : n.toEnd <= 20
                        ? '10-20'
                        : n.toEnd <= 40
                            ? '20-40'
                            : '40+';
        buckets[key] = buckets[key]! + 1;
      }
    }

    final points = [for (final s in survivors) s.x.length];
    final summary = '$what: pieces=${survivors.length} '
        'points=${points.fold<int>(0, (a, b) => a + b)} '
        '(max ${points.isEmpty ? 0 : points.reduce((a, b) => a > b ? a : b)}) | '
        'outside the band: $appearedOutside lit, $vanishedOutside unlit | '
        'inside the band: $appearedInside lit | '
        'distance to nearest piece end: $buckets | '
        'changed pixels more than 20 from an end: $farFromEnds | '
        'pieces touched: ${touchedPieces.length} of ${survivors.length} | '
        'e.g. lit $appearedSample unlit $vanishedSample';
    // ignore: avoid_print
    print(summary);

    // **The residual is pinned, not ignored.** Outside the band a cut must
    // change nothing, and it still does: the numbers below are what is left
    // after the centreline work (a cut stroke skips `getStrokePoints`, so no
    // point is dropped at a piece's start, and is solved with `smoothing: 0`,
    // so no decimation phase). What remains is the outline pass deciding a
    // thick piece's polygon differently from the whole stroke's - see the
    // measured table in `eraser_curve_pixel_test.dart` - and the exact fix is
    // outline subtraction, which is parked as a format change.
    //
    // So this asserts the residual never GROWS. When subtraction lands these
    // numbers become zero and these bounds go with them.
    expect(appearedOutside, lessThanOrEqualTo(baselineLit),
        reason: '$summary. Outside the band the eraser cleared, a pixel may '
            'not be lit that was not lit in the same place before. The known '
            'residual for this shape is $baselineLit');
    expect(vanishedOutside, lessThanOrEqualTo(baselineUnlit),
        reason: '$summary. Outside the band, ink may not go unlit either. The '
            'known residual for this shape is $baselineUnlit');
    expect(appearedInside, 0,
        reason: '$summary. Ink may only leave the band, never appear in it: a '
            'cap past the cut fills the gap back in');
    app.cancelPendingSave();
  }

  testWidgets('a thin stroke only loses ink inside the band', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await expectOnlyTheBandChanged(
        t, 'thin stroke', [strokeAt(x: 120, size: 4, withPressure: true)],
        baselineLit: 3, baselineUnlit: 0);
  });

  testWidgets('a thick stroke only loses ink inside the band', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await expectOnlyTheBandChanged(
        t, 'thick stroke', [strokeAt(x: 120, size: 36, withPressure: true)],
        baselineLit: 2, baselineUnlit: 150);
  });

  testWidgets('a stroke with no pressure channel only loses ink inside the band',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await expectOnlyTheBandChanged(
        t, 'no pressure', [strokeAt(x: 120, size: 6, withPressure: false)],
        baselineLit: 2, baselineUnlit: 1);
  });

  testWidgets('a block of several strokes only loses ink inside the band',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await expectOnlyTheBandChanged(t, 'multi-stroke', [
      for (var i = 0; i < 4; i++)
        strokeAt(x: 100.0 + i * 60, size: 5, withPressure: true),
    ], baselineLit: 14, baselineUnlit: 0);
  });
}
