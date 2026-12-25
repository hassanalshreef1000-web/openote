// **Where the bar sits is the user's choice.**
//
// The owner draws on a Windows tablet and asked for the tools down the side so
// the page keeps its height. It is a preference, never a default somebody picks
// for him, so these tests pin three things: the band is what you get until you
// choose otherwise, the side dock really is a column beside the page rather
// than a band drawn differently, and the phone keeps the bar at the bottom
// whatever the setting says (there is no room beside the page there).
//
// Checked through the real shell at a real window size, because the placement
// is decided in `app_shell` and the layout in `command_bar` — either one alone
// can look right while the pair is wrong.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/l10n/l10n.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/ui/app_shell.dart';
import 'package:openote/ui/command_bar.dart';

import 'support/app.dart';
import 'support/sqlite.dart';

/// The shell never goes idle, so settling is a fixed number of frames.
Future<void> settle(WidgetTester t, {int frames = 8}) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());

  late AppState app;
  late Repository repo;

  Future<void> shell(WidgetTester t, Size size) async {
    late Directory tmp;
    AppState.syncLogEnabled = false;
    addTearDown(() => AppState.syncLogEnabled = true);
    await t.runAsync(() async {
      tmp = Directory.systemTemp.createTempSync('onote_bardock_');
      repo = await Repository.openAt(tmp);
      final nb = await repo.createNotebook('D');
      app = AppState(repo)
        ..notebookId = nb.id
        ..spellCheckEnabled = false
        ..onboardingSeen = true;
      app.reloadNodes();
      final page = app.nodes.firstWhere((n) => n.kind == NodeKind.page);
      app.reloadNodes();
      await app.selectPage(page.id);
    });
    addTearDown(() {
      app.cancelPendingSave();
      repo.dispose();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(testApp(AppShell(app: app)));
    await settle(t, frames: 20);
  }

  /// Choose a position the way the app does, and let the shell redraw.
  Future<void> dock(WidgetTester t, BarDock d) async {
    app.setBarDock(d);
    await settle(t, frames: 8);
  }

  testWidgets('the band above the page is what you get until you choose',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await shell(t, const Size(1400, 900));

    expect(app.barDock, BarDock.asIsNow);
    final bar = t.getRect(find.byType(CommandBar));
    // A band: the whole width of the page column, a short height.
    expect(bar.width, greaterThan(800));
    expect(bar.height, lessThan(120));
    // Above the page rather than beside it: nothing of the column is to the
    // left of the bar's own left edge but the navigator.
    expect(bar.left, lessThan(400));
  });

  testWidgets('a side dock is a column, and the page keeps its height',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await shell(t, const Size(1400, 900));
    final band = t.getRect(find.byType(CommandBar));

    await dock(t, BarDock.left);
    final left = t.getRect(find.byType(CommandBar));
    // 56 wide, and as tall as the column it sits in — the height the band used
    // to take, given back to the page.
    expect(left.width, closeTo(56, 1));
    expect(left.height, greaterThan(band.height * 3));

    await dock(t, BarDock.right);
    final right = t.getRect(find.byType(CommandBar));
    expect(right.width, closeTo(56, 1));
    // The two edges are told apart by which side of the window the bar is on.
    expect(left.center.dx, lessThan(700));
    expect(right.center.dx, greaterThan(700));
  });

  testWidgets('the side bar names its buttons in bubbles, and drops the tab '
      'names the band had room for', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await shell(t, const Size(1400, 900));
    final l = L.of(t.element(find.byType(CommandBar)));
    final bar = find.byType(CommandBar);

    // What the bar actually says, and what it says on hover, collected rather
    // than counted: a failure then reports the words instead of "expected one,
    // found two", which is what cost a CI round trip the first time.
    List<String> words() => t
        .widgetList<Text>(find.descendant(of: bar, matching: find.byType(Text)))
        .map((w) => w.data ?? '')
        .where((w) => w.isNotEmpty)
        .toList();
    List<String> bubbles() => t
        .widgetList<Tooltip>(
            find.descendant(of: bar, matching: find.byType(Tooltip)))
        .map((w) => w.message ?? '')
        .toList();

    // The band has the room to name its four tabs.
    expect(words(), contains(l.barTabHome), reason: 'the band names its tabs');

    await dock(t, BarDock.left);
    // The column has no room for a name under an icon, so it names nothing...
    expect(words(), isEmpty,
        reason: 'the column names nothing: every word is in a bubble');
    // ...and every control says what it is when you stop on it, including
    // the ones that cannot act until the caret is in a text box: they are
    // greyed, not gone, so docking the bar does not lose bold or the lists.
    expect(bubbles(), contains(l.barBold),
        reason: 'a control in the column says what it is in a bubble');
    expect(bubbles(), contains(l.barBulletList),
        reason: 'a disabled control is greyed, not dropped');
    // And the way to change the position is on the bar itself.
    expect(bubbles(), contains(l.barDockMenu),
        reason: 'the position button is on the bar');
  });

  testWidgets('the choice is remembered', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await shell(t, const Size(1400, 900));
    await dock(t, BarDock.right);
    expect(repo.getSetting('barDock'), 'right');
  });

  testWidgets('the bar can be put away, and its handle brings it back',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await shell(t, const Size(1400, 900));
    expect(find.byType(CommandBar), findsOneWidget);

    app.setBarHidden(true);
    await settle(t, frames: 8);
    // Gone, and the page has the row back.
    expect(find.byType(CommandBar), findsNothing);
    final handle = find.byKey(const ValueKey('bar-handle'));
    expect(handle, findsOneWidget);
    // The handle is the edge itself: the full width of the window, a few
    // pixels deep, so it is impossible to miss.
    final rect = t.getRect(handle);
    expect(rect.width, greaterThan(800));
    expect(rect.height, closeTo(8, 1));

    // A click anywhere along it puts the bar back, where it was.
    await t.tap(handle);
    await settle(t, frames: 8);
    expect(find.byType(CommandBar), findsOneWidget);
    expect(app.barHidden, isFalse);
    expect(repo.getSetting('barHidden'), isFalse);
  });

  testWidgets('a docked bar that is hidden leaves a handle on its own edge',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await shell(t, const Size(1400, 900));
    app.setBarDock(BarDock.left);
    app.setBarHidden(true);
    await settle(t, frames: 8);
    final rect = t.getRect(find.byKey(const ValueKey('bar-handle')));
    expect(rect.width, closeTo(8, 1));
    expect(rect.height, greaterThan(300), reason: 'a column, not a band');
  });

  testWidgets('a phone-sized window keeps the bar at the bottom either way',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await shell(t, const Size(420, 900));
    app.setBarDock(BarDock.left);
    await settle(t, frames: 8);
    final bar = t.getRect(find.byType(CommandBar));
    // At the foot of the screen, full width: the phone shell is untouched.
    expect(bar.width, closeTo(420, 1));
    expect(bar.top, greaterThan(600));
  });
}
