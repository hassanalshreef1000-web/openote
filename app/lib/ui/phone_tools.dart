/// **What can sit in the phone's tool row, and in what order.**
///
/// The row was a fixed six: bold, italic, underline, bullets, a checklist and
/// a tag, then everything else behind one "Aa". The owner asked for a bar he
/// sets up himself, so the row is now whatever list of ids he keeps, and this
/// is the closed set those ids come from. One list, shared by the row that
/// draws them and the sheet that lets him choose, so the two cannot disagree
/// about what exists or what a tool is called.
library;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

/// Every tool that can be put in the row, in the order the sheet offers them.
/// Ids are stored in settings, so they are stable strings, never indices.
const List<String> kPhoneToolIds = <String>[
  'bold',
  'italic',
  'underline',
  'strikethrough',
  'bullet',
  'numbered',
  'checkbox',
  'tag',
  'clear',
];

/// The row the phone shipped with, and what "back to the default" restores.
const List<String> kPhoneToolsDefault = <String>[
  'bold',
  'italic',
  'underline',
  'bullet',
  'checkbox',
  'tag',
];

/// A stored list, made safe: unknown ids (an older or newer build's setting),
/// duplicates, and an empty list all have answers that cannot break the bar.
/// An empty list means "the default", because a bar with nothing in it is not
/// something anybody asked for; it is what a corrupt setting looks like.
List<String> sanitizePhoneTools(Iterable<String> ids) {
  final seen = <String>{};
  final out = <String>[];
  for (final id in ids) {
    if (!kPhoneToolIds.contains(id)) continue;
    if (!seen.add(id)) continue;
    out.add(id);
  }
  return out.isEmpty ? List<String>.of(kPhoneToolsDefault) : out;
}

/// What a tool is called, for the row's label and the sheet's row.
String phoneToolLabel(L l, String id) => switch (id) {
      'bold' => l.barBold,
      'italic' => l.barItalic,
      'underline' => l.barUnderline,
      'strikethrough' => l.barStrikethrough,
      'bullet' => l.barBulletList,
      'numbered' => l.barNumberedList,
      'checkbox' => l.barCheckbox,
      'tag' => l.barTag,
      'clear' => l.barClearFormatting,
      _ => id,
    };

/// Its icon, the same one the desktop's Home row uses for the same job.
IconData phoneToolIcon(String id) => switch (id) {
      'bold' => Icons.format_bold,
      'italic' => Icons.format_italic,
      'underline' => Icons.format_underlined,
      'strikethrough' => Icons.strikethrough_s,
      'bullet' => Icons.format_list_bulleted,
      'numbered' => Icons.format_list_numbered,
      'checkbox' => Icons.check_box_outlined,
      'tag' => Icons.label_outline,
      'clear' => Icons.cleaning_services_outlined,
      _ => Icons.circle_outlined,
    };
