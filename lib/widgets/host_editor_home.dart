import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/host.dart';
import '../providers/providers.dart';
import '../services/redirect_engine.dart';
import '../theme/app_colors.dart';
import 'host_dialog.dart';
import 'host_row.dart';

class HostEditorHome extends ConsumerWidget {
  const HostEditorHome({super.key});

  Future<void> _edit(BuildContext context, WidgetRef ref, [Host? host]) async {
    final notifier = ref.read(hostsProvider.notifier);
    final result = await showDialog<HostDialogResult>(
      context: context,
      builder: (_) => HostDialog(host: host, existing: ref.read(hostsProvider) ?? const [], newId: notifier.nextId()),
    );
    switch (result) {
      case SaveHost(:final host):
        notifier.save(host);
      case RemoveHost():
        notifier.remove(host!);
      case null:
    }
  }

  Future<void> _trust(WidgetRef ref) async {
    final notice = ref.read(noticeProvider.notifier);
    try {
      await ref.read(certificatesProvider).trust(localDomains(ref.read(hostsProvider) ?? const []));
      notice.state = (text: 'Certificate trusted. Restart your browser to use it.', undo: null);
    } catch (e) {
      notice.state = (text: describeFailure(e), undo: null);
    }
    ref.invalidate(certificateTrustedProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hosts = ref.watch(hostsProvider);
    if (hosts == null) return const Scaffold(body: Center(child: Text('Reading your domains')));

    final c = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final sync = ref.watch(syncStatusProvider);
    final notice = ref.watch(noticeProvider);
    final trusted = ref.watch(certificateTrustedProvider).valueOrNull;
    final on = hosts.where((h) => h.active).length;
    final local = hosts.where((h) => h.active && h.isLocal).length;
    final (headline, subline) = _summary(hosts, sync, local, on - local);

    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 32, 32, 24),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(headline, style: text.headlineLarge),
                        const SizedBox(height: 6),
                        Text(subline, style: TextStyle(color: c.muted)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                if (hosts.isNotEmpty) ...[
                  OutlinedButton(
                    onPressed: on == 0 ? null : ref.read(hostsProvider.notifier).turnAllOff,
                    child: const Text('Turn all off'),
                  ),
                  const SizedBox(width: 16),
                  FilledButton(onPressed: () => _edit(context, ref), child: const Text('Add domain')),
                ],
              ],
            ),
          ),
          if (sync is SyncFailed)
            _Banner(
              title: 'Your changes are not applied',
              body: sync.reason,
              color: c.problem,
              action: 'Try again',
              onAction: ref.read(hostsProvider.notifier).sync,
            ),
          if (trusted == false && hosts.any((h) => h.isLocal))
            _Banner(
              title: 'Your browser does not trust the local certificate yet',
              body: 'Until it does, https addresses show a warning. It works only for the domains in this list, so a new domain needs it again.',
              color: c.edge,
              action: 'Trust certificate',
              onAction: () => _trust(ref),
            ),
          Expanded(
            child: hosts.isEmpty
                ? _FirstDomain(onAdd: () => _edit(context, ref))
                : ListView(
                    children: [
                      for (final h in hosts) HostRow(key: ValueKey(h.id), host: h, onEdit: () => _edit(context, ref, h)),
                    ],
                  ),
          ),
          Container(
            constraints: const BoxConstraints(minHeight: 64),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.rule))),
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      notice?.text ?? 'Closing this window turns everything off. Your switches come back when you open it.',
                      style: TextStyle(fontSize: 15, color: c.muted),
                    ),
                  ),
                ),
                if (notice?.undo != null)
                  OutlinedButton(onPressed: ref.read(hostsProvider.notifier).undo, child: const Text('Undo')),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static (String, String) _summary(List<Host> hosts, SyncStatus sync, int local, int remote) {
    String domains(int n, String one, String many) => '$n ${n == 1 ? 'domain $one' : 'domains $many'}';
    if (hosts.isEmpty) return ('No domains yet', 'Your hosts file has not been changed.');
    if (sync is Syncing) return ('Applying your changes', 'You may be asked for your admin password, and twice the first time.');
    if (sync is SyncFailed) return ('Something needs your attention', 'The switches below may not match your computer.');
    return (
      local == 0 ? 'No domain opens your local site' : '${domains(local, 'opens', 'open')} your local site',
      remote == 0
          ? 'The rest open the real site.'
          : '${domains(remote, 'goes', 'go')} to another server. The rest open the real site.',
    );
  }
}

class _Banner extends StatelessWidget {
  final String title, body, action;
  final Color color;
  final VoidCallback onAction;
  const _Banner({
    required this.title,
    required this.body,
    required this.color,
    required this.action,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(32, 0, 32, 24),
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
    decoration: BoxDecoration(border: Border.all(color: color, width: 2), borderRadius: BorderRadius.circular(8)),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(body),
            ],
          ),
        ),
        const SizedBox(width: 16),
        OutlinedButton(onPressed: onAction, child: Text(action)),
      ],
    ),
  );
}

class _FirstDomain extends StatelessWidget {
  final VoidCallback onAdd;
  const _FirstDomain({required this.onAdd});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      alignment: Alignment.topLeft,
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.rule))),
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 48),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Which site are you working on?', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(
              'Add its domain, for example stg2.example.com. Turn it on to open your local version at that address, '
              'and off to get the real site back.',
              style: TextStyle(color: c.muted),
            ),
            const SizedBox(height: 24),
            FilledButton(onPressed: onAdd, child: const Text('Add your first domain')),
          ],
        ),
      ),
    );
  }
}
