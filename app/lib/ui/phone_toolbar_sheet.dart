/// **The phone's tool row, set up by the person using it.**
///
/// The row used to be six fixed buttons. This is where it becomes his: the
/// tools he keeps, dragged into the order he wants them, and the ones he does
/// not keep a tap away rather than gone. "Aa" is not in the list and cannot be:
/// it is the door to everything that is not one tap wide.
///
/// Reordering is a drag handle and removal is the bin on the row, because on a
/// phone a long-press-then-drag on a row that also scrolls is a fight. The
/// change lands immediately (the row is behind the sheet, and it updates under
/// it), which is the honest way to choose a toolbar: you see it while you
/// choose it.
library;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart' show OnoteSurfacesContextX;
import 'phone_tools.dart';

Future<void> showPhoneToolbarSheet(BuildContext context, AppState app) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => SafeArea(
      child: ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final l = L.of(context);
          final s = context.surfaces;
          final chosen = app.phoneTools;
          final rest = [
            for (final id in kPhoneToolIds)
              if (!chosen.contains(id)) id
          ];
          return ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(children: [
                  Expanded(
                    child: Text(l.phoneToolbar,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                  TextButton(
                    onPressed: () =>
                        app.setPhoneTools(List<String>.of(kPhoneToolsDefault)),
                    child: Text(l.phoneToolbarReset),
                  ),
                ]),
              ),
              Flexible(
                child: ReorderableListView(
                  shrinkWrap: true,
                  buildDefaultDragHandles: false,
                  onReorder: (from, to) {
                    final list = List<String>.of(chosen);
                    if (to > from) to -= 1;
                    list.insert(to, list.removeAt(from));
                    app.setPhoneTools(list);
                  },
                  children: [
                    for (var i = 0; i < chosen.length; i++)
                      ListTile(
                        key: ValueKey('phone-tool-${chosen[i]}'),
                        leading: Icon(phoneToolIcon(chosen[i]),
                            size: 22, color: s.textSecondary),
                        title: Text(phoneToolLabel(l, chosen[i])),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                            tooltip: l.phoneToolbarRemove,
                            icon: const Icon(Icons.remove_circle_outline,
                                size: 20),
                            onPressed: () {
                              final list = List<String>.of(chosen)
                                ..remove(chosen[i]);
                              // Removing the last one is not a way to have no
                              // bar: the setting falls back to the default set.
                              app.setPhoneTools(list);
                            },
                          ),
                          ReorderableDragStartListener(
                            index: i,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 4, right: 8),
                              child: Icon(Icons.drag_handle,
                                  size: 22, color: s.textSecondary),
                            ),
                          ),
                        ]),
                      ),
                  ],
                ),
              ),
              if (rest.isNotEmpty) ...[
                const Divider(height: 16),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(l.phoneToolbarAdd,
                        style: TextStyle(fontSize: 12, color: s.textSecondary)),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final id in rest)
                      ActionChip(
                        avatar: Icon(phoneToolIcon(id), size: 18),
                        label: Text(phoneToolLabel(l, id)),
                        onPressed: () =>
                            app.setPhoneTools([...chosen, id]),
                      ),
                  ]),
                ),
              ],
              const SizedBox(height: 4),
            ]),
          );
        },
      ),
    ),
  );
}
