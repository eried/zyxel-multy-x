import 'package:flutter/material.dart';

import 'router_history.dart';

/// A prominent, tappable header card for the Site screen that shows
/// WHICH router you are currently looking at and lets you switch,
/// rename, add, or remove routers from one surface. Replaces the tiny
/// `Icons.router` IconButton + slide-out drawer + separate manage
/// screen with one combined switcher-and-manager so routers stop
/// feeling like a hidden Settings concern.
///
/// Rendered as the first item in the Site ListView; opens
/// [SiteSwitcherSheet] on tap.
class SiteSwitcherHeader extends StatelessWidget {
  const SiteSwitcherHeader({
    super.key,
    required this.currentJid,
    required this.statusLine,
    required this.onSwitch,
    required this.onAddRouter,
  });

  /// JID of the router this HomeShell is currently connected to.
  final String currentJid;

  /// A short status subtitle to show under the nickname: model name,
  /// uptime, connection quality - whatever the Site screen already
  /// knows. Kept as a plain string so this widget stays decoupled
  /// from zapi model shapes.
  final String statusLine;

  final ValueChanged<String> onSwitch;
  final VoidCallback onAddRouter;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<List<RouterHistoryEntry>>(
      valueListenable: RouterHistoryStore.entries,
      builder: (ctx, all, _) {
        final current = all.firstWhere(
          (e) => e.jid == currentJid,
          orElse: () => RouterHistoryEntry(jid: currentJid),
        );
        final others = all.where((e) => e.jid != currentJid).length;
        final hasOthers = others > 0;
        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          clipBehavior: Clip.antiAlias,
          color: cs.primaryContainer.withValues(alpha: 0.4),
          child: InkWell(
            onTap: () => _openSheet(context),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.18),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.router_outlined,
                        color: cs.primary, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          current.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          statusLine,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hasOthers)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: cs.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text('+$others',
                            style: TextStyle(
                                color: cs.primary,
                                fontWeight: FontWeight.w600,
                                fontSize: 12)),
                      ),
                    ),
                  Icon(Icons.expand_more, color: cs.onSurfaceVariant),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _openSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetCtx) => SiteSwitcherSheet(
        currentJid: currentJid,
        onSwitch: (jid) {
          Navigator.of(sheetCtx).pop();
          onSwitch(jid);
        },
        onAddRouter: () {
          Navigator.of(sheetCtx).pop();
          onAddRouter();
        },
      ),
    );
  }
}

/// The combined picker + manager. Shows every router the install has
/// seen with live rename/remove in place, plus an "Add router" entry
/// at the bottom. The current router is highlighted with a check so
/// the user never wonders which one they are looking at.
class SiteSwitcherSheet extends StatelessWidget {
  const SiteSwitcherSheet({
    super.key,
    required this.currentJid,
    required this.onSwitch,
    required this.onAddRouter,
  });

  final String currentJid;
  final ValueChanged<String> onSwitch;
  final VoidCallback onAddRouter;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: ValueListenableBuilder<List<RouterHistoryEntry>>(
        valueListenable: RouterHistoryStore.entries,
        builder: (ctx, entries, _) {
          final sorted = [...entries]
            ..sort((a, b) {
              if (a.jid == currentJid) return -1;
              if (b.jid == currentJid) return 1;
              return b.lastUsed.compareTo(a.lastUsed);
            });
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Text('Routers',
                    style: Theme.of(context).textTheme.titleLarge),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  itemCount: sorted.length,
                  itemBuilder: (_, i) => _RouterTile(
                    entry: sorted[i],
                    isCurrent: sorted[i].jid == currentJid,
                    onTap: () => onSwitch(sorted[i].jid),
                    onRename: () => _rename(ctx, sorted[i]),
                    onRemove: () => _confirmRemove(ctx, sorted[i]),
                  ),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(Icons.add, color: cs.primary),
                title: Text('Add router',
                    style: TextStyle(
                        color: cs.primary, fontWeight: FontWeight.w600)),
                onTap: onAddRouter,
              ),
              const SizedBox(height: 8),
            ],
          );
        },
      ),
    );
  }

  Future<void> _rename(BuildContext ctx, RouterHistoryEntry e) async {
    final controller =
        TextEditingController(text: e.label ?? e.displayName);
    final result = await showDialog<String>(
      context: ctx,
      builder: (d) => AlertDialog(
        title: const Text('Rename router'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nickname',
            hintText: 'e.g. Living room',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(d).pop(),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.of(d).pop(controller.text.trim()),
              child: const Text('Save')),
        ],
      ),
    );
    if (result != null) {
      await RouterHistoryStore.rename(e.jid, result.isEmpty ? null : result);
    }
  }

  Future<void> _confirmRemove(
      BuildContext ctx, RouterHistoryEntry e) async {
    if (e.jid == currentJid) {
      ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
        content: Text(
            'Switch to another router before removing this one.'),
        duration: Duration(seconds: 3),
      ));
      return;
    }
    final ok = await showDialog<bool>(
      context: ctx,
      builder: (d) => AlertDialog(
        title: const Text('Remove router'),
        content: Text(
            '"${e.displayName}" will be removed from this list. The router '
            'itself is not changed; you can add it back by pairing it again.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(d).pop(false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.of(d).pop(true),
              child: const Text('Remove')),
        ],
      ),
    );
    if (ok == true) {
      await RouterHistoryStore.remove(e.jid);
    }
  }
}

class _RouterTile extends StatelessWidget {
  const _RouterTile({
    required this.entry,
    required this.isCurrent,
    required this.onTap,
    required this.onRename,
    required this.onRemove,
  });

  final RouterHistoryEntry entry;
  final bool isCurrent;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      leading: CircleAvatar(
        backgroundColor:
            isCurrent ? cs.primary : cs.primary.withValues(alpha: 0.18),
        foregroundColor: isCurrent ? cs.onPrimary : cs.primary,
        child: Icon(isCurrent ? Icons.check : Icons.router_outlined),
      ),
      title: Text(entry.displayName,
          style: TextStyle(
              fontWeight:
                  isCurrent ? FontWeight.w700 : FontWeight.w500)),
      subtitle: Text(
        entry.jid,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
            color: cs.onSurfaceVariant, fontSize: 12),
      ),
      trailing: PopupMenuButton<String>(
        icon: Icon(Icons.more_vert, color: cs.onSurfaceVariant),
        onSelected: (v) {
          if (v == 'rename') onRename();
          if (v == 'remove') onRemove();
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'rename', child: Text('Rename')),
          PopupMenuItem(value: 'remove', child: Text('Remove')),
        ],
      ),
      onTap: isCurrent ? null : onTap,
    );
  }
}
