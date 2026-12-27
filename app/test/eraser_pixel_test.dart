// **A cut may only remove ink. Not one pixel may appear where there was none.**
//
// Reported on 8d7ea79, after the cap standoff: *"It is not fixed"*, *"It is
// still pushed"*. In that clip the lit-pixel count only falls, so counting ink
// cannot see it - whatever he means by pushed, the amount is not the problem.
// Position is. After a cut, every lit pixel has to be a pixel that was lit
// before, in the same place: a survivor that is displaced, refitted, thickened
// or capped beyond its own ink shows up as pixels that were not there, whatever
// the total does.
//
// So this renders the ink block before the sweep, renders it after, and asks
// one question of every lit pixel in the second image: was it lit in the first,
// or is it a neighbour of one that was (one pixel of slack for the antialiasing
// on an edge that has moved by a fraction)?
//
// Four shapes, because the failures differ: a thin stroke, a thick one, one
// with no pressure channel at all (the painter simulates pressure from
// velocity, so a fragment's ends are re-derived), and a block of several
// strokes where the eraser cuts more than one.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
    if (x < 0 || y < 0 || x >= canvasSize.width.round()) return false;
    if (y >= canvasSize.height.round()) return false;
    return px[(y * canvasSize.width.round() + x) * 4 + 3] > 8;
  }

  /// Every pixel lit in [after] must be lit in [before], or touch one that is.
  ({int count, List<String> sample}) newPixels(
      Uint8List before, Uint8List after) {
    var count = 0;
    final sample = <String>[];
    for (var y = 0; y < canvasSize.height.round(); y++) {
      for (var x = 0; x < canvasSize.width.round(); x++) {
        if (!lit(after, x, y)) continue;
        var was = false;
        for (var dy = -1; dy <= 1 && !was; dy++) {
          for (var dx = -1; dx <= 1 && !was; dx++) {
            if (lit(before, x + dx, y + dy)) was = true;
          }
        }
        if (was) continue;
        count++;
        if (sample.length < 6) sample.add('($x, $y)');
      }
    }
    return (count: count, sample: sample);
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
    app.setEraserSize(24);
    await t.pump();
  }

  /// One sweep across the strokes at [sweepY], at realistic sample spacing.
  Future<void> sweep(WidgetTester t) async {
    final g = await t.startGesture(const Offset(60, sweepY),
        kind: PointerDeviceKind.mouse);
    await t.pump();
    for (var x = 100.0; x <= 420; x += 40) {
      await g.moveTo(Offset(x, sweepY));
      await t.pump();
    }
    await g.up();
    await t.pump();
    await t.pump();
  }

  Future<void> expectNothingNew(
    WidgetTester t,
    String what,
    List<Stroke> strokes,
  ) async {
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
    int litCount(Uint8List px) {
      var n = 0;
      for (var i = 3; i < px.length; i += 4) {
        if (px[i] > 8) n++;
      }
      return n;
    }

    expect(litCount(after), lessThan(litCount(before)),
        reason: 'the sweep took no ink for the $what case');
    final diff = newPixels(before, after);
    expect(diff.count, 0,
        reason: '$what: the cut lit ${diff.count} pixel(s) that were not ink '
            'before, e.g. ${diff.sample}. A cut may only remove ink, so every '
            'pixel it leaves has to have been lit in the same place beforehand');
    app.cancelPendingSave();
  }

  testWidgets('a thin stroke is only trimmed, never repainted', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await expectNothingNew(
        t, 'thin stroke', [strokeAt(x: 120, size: 4, withPressure: true)]);
  });

  testWidgets('a thick stroke is only trimmed, never repainted', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await expectNothingNew(
        t, 'thick stroke', [strokeAt(x: 120, size: 36, withPressure: true)]);
  });

  testWidgets('a stroke with no pressure channel is only trimmed', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await expectNothingNew(
        t, 'no pressure', [strokeAt(x: 120, size: 6, withPressure: false)]);
  });

  testWidgets('a block of several strokes is only trimmed', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await expectNothingNew(t, 'multi-stroke', [
      for (var i = 0; i < 4; i++)
        strokeAt(x: 100.0 + i * 60, size: 5, withPressure: true),
    ]);
  });
}
