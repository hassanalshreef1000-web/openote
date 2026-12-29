// **The canvas actually uses the tile cache, and a new stroke only stamps.**
//
// `ink_tile_cache_test.dart` holds the cache on its own. This holds the wiring:
// that the committed ink layer is the cache's painter, that the page's strokes
// reach it, and that adding one stroke to a page that already has ink stamps a
// tile or two rather than re-baking the page.
//
// Counted, not timed: a CI runner's milliseconds are not a promise, but "how
// many tiles did this build bake" is.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/ink_tile_cache.dart';
import 'package:openote/canvas/page_canvas.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';

import 'support/app.dart';
import 'support/sqlite.dart';

void main() {
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());

  Future<AppState> page(WidgetTester tester, String name) async {
    late AppState app;
    late Repository repo;
    final tmp = Directory.systemTemp.createTempSync(name);
    addTearDown(() {
      repo.dispose();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    await tester.runAsync(() async {
      repo = await Repository.openAt(tmp);
      final nb = await repo.createNotebook('Ink');
      app = AppState(repo)..notebookId = nb.id;
      app.reloadNodes();
      await app.selectPage(
          app.nodes.where((n) => n.kind == NodeKind.page).first.id);
    });
    return app;
  }

  Block stroke(String id, List<double> xs, List<double> ys) => Block(
        type: BlockType.ink,
        x: xs.first,
        y: ys.first,
        w: 300,
        h: 300,
        content: {
          'strokes': [
            {
              'id': id,
              'brush': {
                'tool': 'pen',
                'color': '#211F1B',
                'size': 3.0,
                'opacity': 1.0
              },
              'x': xs,
              'y': ys,
              'p': <double>[],
            }
          ]
        },
      );

  CommittedInkPainter painterOf(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((c) => c.painter)
      .whereType<CommittedInkPainter>()
      .first;

  testWidgets('a page of ink is baked once, and a new stroke only stamps',
      (tester) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final app = await page(tester, 'onote_tile_wiring_');

    for (var i = 0; i < 40; i++) {
      app.addBlock(stroke('s$i', [40 + i * 10.0, 60 + i * 10.0], [200, 220]));
    }
    await tester.pumpWidget(testApp(Scaffold(body: PageCanvas(state: app))));
    await tester.pump();

    final layer = painterOf(tester);
    expect(layer.strokes, hasLength(40));
    final bakes = layer.cache.debugBakes;

    expect(bakes, greaterThan(0), reason: 'the page was baked at least once');

    // One more stroke, the way a pen lift adds one.
    app.addBlock(stroke('fresh', [500, 540], [300, 320]));
    await tester.pumpWidget(testApp(Scaffold(body: PageCanvas(state: app))));
    await tester.pump();

    final after = painterOf(tester);

    expect(after.strokes, hasLength(41));
    expect(after.cache.debugBakes, bakes,
        reason: 'an appended stroke re-bakes nothing that was already there');
    expect(after.cache.debugStamps, greaterThan(0),
        reason: 'it stamps the tiles it reaches instead');

    // And a change to ink that is already there throws the tiles away, because
    // a stamp cannot un-draw a stroke.
    final before = after.cache.debugStamps;
    app.blocks.removeAt(0);
    app.markDirty();
    await tester.pumpWidget(testApp(Scaffold(body: PageCanvas(state: app))));
    await tester.pump();
    expect(painterOf(tester).cache.debugStamps, before,
        reason: 'a removal rebuilds rather than stamps');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 900));
  });
}
