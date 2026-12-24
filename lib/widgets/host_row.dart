import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/host.dart';
import '../providers/providers.dart';
import '../theme/app_colors.dart';

class HostRow extends ConsumerWidget {
  final Host host;
  final VoidCallback onEdit;
  const HostRow({super.key, required this.host, required this.onEdit});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = AppColors.of(context);
    final on = host.active;
    final sync = ref.watch(syncStatusProvider);
    final server = on && host.isLocal
        ? ref.watch(devServerProvider((domain: host.hostname, port: host.port!))).valueOrNull
        : null;
    final weight = on ? FontWeight.w600 : FontWeight.w400;

    final (detail, problem) = switch (sync) {
      _ when !on => (null, false),
      SyncFailed() => ('Not applied', true),
      Syncing() => ('Applying', false),
      Synced() when !host.isLocal => ('Sent straight there, without the proxy', false),
      Synced() => switch (server) {
        null => ('Checking port ${host.port}', false),
        (answers: true, seesLocalhost: false) => ('Dev server is answering', false),
        (answers: true, seesLocalhost: true) => (
          'Dev server is answering, but it only accepts localhost. If your site needs its domain, allow it in the dev server config.',
          false,
        ),
        (answers: false, seesLocalhost: _) => ('Nothing is running on port ${host.port}. Start your dev server.', true),
      },
    };

    return Container(
      decoration: BoxDecoration(
        color: on ? c.panel : null,
        border: Border(top: BorderSide(color: c.rule)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 10),
      child: Row(
        children: [
          Semantics(
            label: 'Redirect ${host.hostname}',
            child: Switch(value: on, onChanged: (_) => ref.read(hostsProvider.notifier).toggle(host)),
          ),
          const SizedBox(width: 20),
          Expanded(
            flex: 4,
            child: Text(host.hostname, style: TextStyle(fontFamily: monoFamily, fontSize: 17, fontWeight: weight)),
          ),
          const SizedBox(width: 20),
          Expanded(
            flex: 6,
            child: Row(
              children: [
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 134),
                    child: CustomPaint(
                      size: const Size(double.infinity, 14),
                      painter: _RoutePainter(color: problem ? c.problem : (on ? c.on : c.edge), connected: on && !problem),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        !on
                            ? 'Real site'
                            : host.isLocal
                            ? 'This computer, port ${host.port}'
                            : 'Server ${host.target}',
                        style: TextStyle(fontWeight: weight, color: on ? c.ink : c.muted),
                      ),
                      if (detail != null)
                        Text(detail, style: TextStyle(fontSize: 14, color: problem ? c.problem : c.muted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          TextButton(
            onPressed: on && sync is Synced
                ? () => ref.read(openAddressProvider)('${host.isLocal ? 'https' : 'http'}://${host.hostname}')
                : null,
            child: Text('Open', semanticsLabel: 'Open ${host.hostname}'),
          ),
          const SizedBox(width: 4),
          TextButton(
            onPressed: onEdit,
            child: Text('Edit', semanticsLabel: 'Edit ${host.hostname}'),
          ),
        ],
      ),
    );
  }
}

/// Solid line and filled end: traffic goes there. Dashed and hollow: it does not.
class _RoutePainter extends CustomPainter {
  final Color color;
  final bool connected;
  const _RoutePainter({required this.color, required this.connected});

  @override
  void paint(Canvas canvas, Size size) {
    const radius = 6.0;
    final y = size.height / 2, end = size.width - radius * 2 - 10;
    final line = Paint()
      ..color = color
      ..strokeWidth = connected ? 3 : 2;
    if (connected) {
      canvas.drawLine(Offset(0, y), Offset(end, y), line);
    } else {
      for (var x = 0.0; x + 5 <= end; x += 9) {
        canvas.drawLine(Offset(x, y), Offset(x + 5, y), line);
      }
    }
    canvas.drawCircle(
      Offset(size.width - radius - 1, y),
      connected ? radius : radius - 1,
      Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = connected ? PaintingStyle.fill : PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_RoutePainter old) => old.color != color || old.connected != connected;
}
