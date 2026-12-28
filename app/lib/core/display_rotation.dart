import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// **Which way the display is turned, as the platform reports it.**
///
/// The pen stretch on the Android side needs it, and so does the readout: the
/// correction is landscape-only, and which way the screen is turned is a fact
/// about the device in the hand rather than about the layout. `MediaQuery` says
/// landscape; it does not say which way.
///
/// So the answer comes from the platform, in the same way the app already asks
/// about pen buttons and window modes: a small channel, answered by
/// `Display.getRotation()` on Android. Every other platform, and any build whose
/// native side does not answer, reports 0 - no rotation - which is the identity
/// and leaves the canvas exactly as it is today.
abstract final class DisplayRotation {
  static const MethodChannel channel = MethodChannel('openote/display');

  /// Android's rotation constants: 0 natural, 1 and 3 the two landscape
  /// orientations, 2 upside down.
  static final ValueNotifier<int> value = ValueNotifier<int>(0);

  /// Ask the platform, and keep the answer. Called when the canvas starts and
  /// whenever the view's metrics change - which is what a rotation is.
  static Future<void> refresh() async {
    try {
      final r = await channel.invokeMethod<int>('rotation');
      if (r == null) return;
      final turn = r & 3;
      if (value.value != turn) value.value = turn;
    } catch (_) {
      // No channel on this platform: no rotation to report, and nothing to fix.
      if (value.value != 0) value.value = 0;
    }
  }

  /// Visible for tests: the value a fake platform would answer with.
  @visibleForTesting
  static void setForTest(int rotation) => value.value = rotation & 3;
}

/// **What a pen device says about its own axes.**
///
/// An absolute digitizer reports a range per axis, and which rectangle Android
/// lays that range over is the thing that decides whether the canvas needs a
/// scale as well as a turn. `xMax - xMin` against `yMax - yMin` is the device's
/// own aspect; compared with the panel's, it says whether the rectangle the
/// system used is the panel's natural one (turn only) or something else (turn
/// and scale).
///
/// Read, never written, and it names no account and no content - only the device
/// and its numbers.
class PenDeviceInfo {
  const PenDeviceInfo({
    required this.name,
    required this.external,
    required this.vendor,
    required this.product,
    required this.sources,
    this.xMin,
    this.xMax,
    this.xRes,
    this.yMin,
    this.yMax,
    this.yRes,
  });

  final String name;
  final bool external;
  final int vendor;
  final int product;
  final int sources;
  final double? xMin, xMax, xRes, yMin, yMax, yRes;

  /// The device's own extent per axis, null when it reported none.
  double? get xSpan => (xMin != null && xMax != null) ? xMax! - xMin! : null;
  double? get ySpan => (yMin != null && yMax != null) ? yMax! - yMin! : null;

  /// One line for the pen test report: everything needed to work out the
  /// mapping, in the form somebody can paste into a bug report.
  String get line {
    String n(double? v) => v == null ? '?' : (v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(3));
    return 'device: $name (external=$external, vendor=$vendor, product=$product, '
        'sources=0x${sources.toRadixString(16)}, '
        'x=${n(xMin)}..${n(xMax)} res ${n(xRes)}, '
        'y=${n(yMin)}..${n(yMax)} res ${n(yRes)})';
  }

  static PenDeviceInfo fromMap(Map<Object?, Object?> m) => PenDeviceInfo(
        name: (m['name'] as String?) ?? 'unknown',
        external: (m['external'] as bool?) ?? false,
        vendor: (m['vendor'] as int?) ?? 0,
        product: (m['product'] as int?) ?? 0,
        sources: (m['sources'] as int?) ?? 0,
        xMin: (m['xMin'] as num?)?.toDouble(),
        xMax: (m['xMax'] as num?)?.toDouble(),
        xRes: (m['xRes'] as num?)?.toDouble(),
        yMin: (m['yMin'] as num?)?.toDouble(),
        yMax: (m['yMax'] as num?)?.toDouble(),
        yRes: (m['yRes'] as num?)?.toDouble(),
      );
}

/// The pen devices the platform knows about.
///
/// Empty on every platform without the channel, and on a device with no pen.
Future<List<PenDeviceInfo>> readPenDevices() async {
  try {
    final raw =
        await DisplayRotation.channel.invokeMethod<List<Object?>>('penDevices');
    if (raw == null) return const [];
    return [
      for (final e in raw)
        if (e is Map) PenDeviceInfo.fromMap(e.cast<Object?, Object?>()),
    ];
  } catch (_) {
    return const [];
  }
}

/// **What the native side is doing to the pen's x, in numbers.**
///
/// The stretch itself happens before the framework sees the event, so nothing on
/// this side computes it and nothing on this side may work out a second opinion:
/// the ink, the hover ring and every gesture all read the one point that comes
/// out of it. This is the readout for the pen test, and the switch behind
/// Settings > Pen and touch.
///
/// `reach` is how much of the window's width the pen can actually reach, as a
/// fraction of it; `stretch` is what the coordinates are multiplied by to make
/// that fraction the whole width. A reach of 1 means nothing is being stretched.
class PenReach {
  const PenReach({
    required this.enabled,
    required this.rotation,
    required this.windowWidth,
    required this.windowHeight,
    required this.naturalWidth,
    required this.penSpanX,
    required this.reach,
    required this.stretch,
  });

  /// Whether the stretch is on at all.
  final bool enabled;

  /// Android's rotation constants: 0 natural, 1 and 3 the two landscapes.
  final int rotation;

  final double windowWidth;
  final double windowHeight;

  /// The display's short side, which is the width the platform lays an
  /// unassociated digitizer over. Null when the display could not be read, and
  /// then the native side uses its measured fallback.
  final double? naturalWidth;

  /// The x range the pen device itself reports, in its own units. Tens of
  /// thousands means device units, which say nothing about pixels; a number near
  /// the window's width means the device works in the display's pixels.
  final double? penSpanX;

  final double reach;
  final double stretch;

  static PenReach? fromMap(Object? m) {
    if (m is! Map) return null;
    final map = m.cast<Object?, Object?>();
    return PenReach(
      enabled: (map['enabled'] as bool?) ?? false,
      rotation: (map['rotation'] as int?) ?? 0,
      windowWidth: (map['windowWidth'] as num?)?.toDouble() ?? 0,
      windowHeight: (map['windowHeight'] as num?)?.toDouble() ?? 0,
      naturalWidth: (map['naturalWidth'] as num?)?.toDouble(),
      penSpanX: (map['penSpanX'] as num?)?.toDouble(),
      reach: (map['reach'] as num?)?.toDouble() ?? 1,
      stretch: (map['stretch'] as num?)?.toDouble() ?? 1,
    );
  }
}

/// Ask what the stretch is doing. Null on every platform that does not answer.
Future<PenReach?> readPenReach() async {
  try {
    final raw = await DisplayRotation.channel.invokeMethod<Object?>('penReach');
    return PenReach.fromMap(raw);
  } catch (_) {
    return null;
  }
}

/// Turn the stretch on or off for this session.
///
/// The setting is kept on this side (Settings > Pen and touch) and pushed here,
/// because the transform lives in the native side and has to be off before the
/// next stroke rather than a frame later.
Future<void> setPenStretchNative(bool enabled) async {
  try {
    await DisplayRotation.channel
        .invokeMethod<bool>('setPenStretch', {'enabled': enabled});
  } catch (_) {
    // No channel on this platform: no transform to switch, nothing to report.
  }
}
