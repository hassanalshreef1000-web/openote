/// Where the perf probe's lines go on a desktop: a file beside the notebook
/// folder, so one file is what a person has to send back.
library;

import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Create the log (with a short header) and return its path, or null when the
/// folder cannot be reached.
Future<String?> openPerfLog() async {
  try {
    final dir = await getApplicationSupportDirectory();
    final f = File('${dir.path}${Platform.pathSeparator}perf.log');
    await f.writeAsString(
        '# openote perf probe\n'
        '# one line per two seconds: count, average and max per section, ms\n',
        mode: FileMode.append,
        flush: true);
    return f.path;
  } catch (_) {
    return null;
  }
}

/// Append one block of lines to the log. Silent on failure: a log nobody can
/// write is not worth a dialog.
Future<void> appendPerfLog(String path, String text) async {
  try {
    await File(path).writeAsString(text, mode: FileMode.append, flush: true);
  } catch (_) {}
}
