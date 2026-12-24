// **Ink that leaves one device and comes back must come back whole.**
//
// His setup: write on the tablet, Syncthing carries the notebook folder to the
// PC, write more there, carry it back. So the same notebook is saved by two
// devices in turn, and the ink has to survive every one of those round trips:
// the points, their pressure, the stroke's size, its colour and its tool.
//
// This is a test of the format and the blob round trip rather than of the sync
// transport, which is what `ink_missing_blob_test` and the folder-bridge tests
// cover. What it pins is the thing he would notice: a stroke that comes back
// thinner, or with its pressure flattened, or gone.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/ink/ink_storage.dart';
import 'package:openote/model/models.dart';

void main() {
  late Map<String, Uint8List> blobs;

  setUp(() => blobs = {});

  /// A blob store, the way a notebook's `blobs/` folder behaves: content
  /// addressed, so the same bytes asked for twice are the same entry.
  String put(Uint8List bytes) {
    final hash = 'sha256:${bytes.length}:'
        '${bytes.fold<int>(7, (a, v) => (a * 31 + v) & 0xffffff)}';
    blobs[hash] = bytes;
    return hash;
  }

  Uint8List? get(String hash) => blobs[hash];

  /// What one device does: read the page's ink into the shape the canvas
  /// edits, then write it back out.
  Map<String, dynamic> read(Map<String, dynamic> persisted) =>
      InkStorage.toWorking(persisted, get);

  Map<String, dynamic> write(Map<String, dynamic> working) =>
      InkStorage.toPersisted(working, put);

  Stroke strokeOf(Map<String, dynamic> content, int i) =>
      Stroke.fromJson((InkStorage.strokesOf(content)[i] as Map).cast<String, dynamic>());

  /// The stroke as it is first put down on the tablet.
  Stroke handwritten({double size = 4.5, int points = 24}) {
    final x = <double>[], y = <double>[], p = <double>[], t = <int>[];
    for (var i = 0; i < points; i++) {
      x.add(40 + i * 3.5);
      y.add(120 + (i.isEven ? 6 : -6));
      p.add(0.25 + (i % 5) * 0.15); // real pressure, not a constant
      t.add(i * 8);
    }
    return Stroke(
      tool: 'pen',
      colorHex: '#2E5A88',
      size: size,
      opacity: 1.0,
      x: x,
      y: y,
      p: p,
      t: t,
      strokeStart: 1700000000000,
    );
  }

  Map<String, dynamic> pageWith(List<Stroke> strokes) => {
        'strokes': [for (final s in strokes) s.toJson()],
      };

  /// Every channel, compared. A round trip that keeps the points and loses the
  /// pressure is exactly the failure this is for.
  void expectSame(Stroke a, Stroke b, {String because = ''}) {
    expect(b.tool, a.tool, reason: 'tool $because');
    expect(b.colorHex, a.colorHex, reason: 'colour $because');
    expect(b.size, a.size, reason: 'size $because');
    expect(b.opacity, a.opacity, reason: 'opacity $because');
    // The codec quantises coordinates and pressure, so these are compared to
    // the resolution the format keeps rather than bit for bit: a tenth of a
    // page pixel and a hundredth of full pressure are below anything a pen
    // reports or a person can see.
    expect(b.x.length, a.x.length, reason: 'point count $because');
    for (var i = 0; i < a.x.length; i++) {
      expect(b.x[i], closeTo(a.x[i], 0.1), reason: 'x[$i] $because');
      expect(b.y[i], closeTo(a.y[i], 0.1), reason: 'y[$i] $because');
    }
    if (a.p.isNotEmpty) {
      expect(b.p.length, a.p.length, reason: 'pressure count $because');
      for (var i = 0; i < a.p.length; i++) {
        expect(b.p[i], closeTo(a.p[i], 0.01), reason: 'p[$i] $because');
      }
    }
    if (a.t.isNotEmpty) {
      expect(b.t.length, a.t.length, reason: 'timing count $because');
      for (var i = 0; i < a.t.length; i++) {
        expect(b.t[i], closeTo(a.t[i], 1), reason: 't[$i] $because');
      }
    }
  }

  test('a stroke written on one device reads back identical on the other', () {
    final first = handwritten();
    final onTablet = pageWith([first]);

    // Tablet saves; the PC reads the same page.
    final onPc = read(write(onTablet));
    expect(InkStorage.strokesOf(onPc).length, 1);
    expectSame(first, strokeOf(onPc, 0), because: 'after the first round trip');
  });

  test('and back again, with more written on the PC in between', () {
    final first = handwritten();
    final second = handwritten(size: 2.0).slice(0, 12);

    // Tablet → PC.
    var page = read(write(pageWith([first])));
    expectSame(first, strokeOf(page, 0), because: 'on the PC');

    // The PC adds a stroke of its own and saves.
    page = pageWith([strokeOf(page, 0), second]);
    final savedOnPc = write(page);

    // Back on the tablet: both strokes, both intact.
    final backOnTablet = read(savedOnPc);
    expect(InkStorage.strokesOf(backOnTablet).length, 2);
    expectSame(first, strokeOf(backOnTablet, 0), because: 'the tablet\'s own');
    expectSame(second, strokeOf(backOnTablet, 1), because: 'the PC\'s');

    // And once more, because a second trip is where a lossy encode would show
    // up: the first trip re-encodes the tablet's stroke, the second re-encodes
    // a stroke that has already been through one.
    final again = read(write(backOnTablet));
    expectSame(first, strokeOf(again, 0), because: 'after two round trips');
    expectSame(second, strokeOf(again, 1), because: 'after two round trips');
  });

  test('a page whose file changed underneath keeps the strokes already there',
      () {
    // The tablet saved a page with one stroke. The PC then saved a page with
    // that stroke and another one, and the folder brought the PC's file back.
    final first = handwritten();
    final second = handwritten(size: 3.0).slice(0, 10);

    final tabletSaved = write(pageWith([first]));
    final pcSaved = write(pageWith([first, second]));

    // The tablet reads what the folder brought, not what it had in memory.
    final arrived = read(pcSaved);
    expect(InkStorage.strokesOf(arrived).length, 2);
    expectSame(first, strokeOf(arrived, 0), because: 'the stroke it already had');
    expectSame(second, strokeOf(arrived, 1), because: 'the one that arrived');

    // And the tablet's own older save is still readable on its own.
    final older = read(tabletSaved);
    expect(InkStorage.strokesOf(older).length, 1);
    expectSame(first, strokeOf(older, 0), because: 'from the older file');
  });
}
