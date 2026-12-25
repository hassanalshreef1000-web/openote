/// **The numbers, on the screen, when somebody asks for them.**
///
/// A report of "it lags" is not something to fix from a guess, and shipping an
/// instrumented installer every time is a week per answer. So the measuring
/// that was built for one instrumented build (`core/perf_probe.dart`) can be
/// switched on from Settings ▸ Appearance instead: the frame's own build and
/// raster times from the engine, plus the ink layers and the page background,
/// rolled up twice a second and shown here. Nothing is written to a file while
/// it is on, so there is no log to find; the person reads it off the screen or
/// photographs it.
///
/// Off, this widget does not exist and the probe does nothing: one bool check
/// per timed section.
library;

import 'package:flutter/foundation.dart' show ValueListenable, visibleForTesting;
import 'package:flutter/material.dart';

import '../core/perf_probe.dart';

class PerfOverlay extends StatelessWidget {
  const PerfOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    // Never in the way: it sits over the page and takes no pointers, and it
    // says nothing until there is something measured.
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topRight,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: ValueListenableBuilder<String?>(
              valueListenable: PerfProbe.readout,
              builder: (context, text, _) {
                if (text == null || text.isEmpty) {
                  return const SizedBox.shrink();
                }
                // The theme's own inverse pair, which is the one combination
                // guaranteed to be readable over the page in either theme: a
                // diagnostics panel does not get to invent colours the style
                // guide has not agreed to (and the theme ratchet counts them).
                final scheme = Theme.of(context).colorScheme;
                return Container(
                  constraints: const BoxConstraints(maxWidth: 320),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: scheme.inverseSurface.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    text,
                    style: TextStyle(
                      color: scheme.onInverseSurface,
                      fontSize: 11,
                      height: 1.35,
                      fontFamily: 'monospace',
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// A readout for a test: the same text the overlay shows.
@visibleForTesting
ValueListenable<String?> get debugPerfReadout => PerfProbe.readout;
