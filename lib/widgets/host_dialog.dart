import 'dart:io';

import 'package:flutter/material.dart';

import '../models/host.dart';
import '../theme/app_colors.dart';

sealed class HostDialogResult {
  const HostDialogResult();
}

class SaveHost extends HostDialogResult {
  final Host host;
  const SaveHost(this.host);
}

class RemoveHost extends HostDialogResult {
  const RemoveHost();
}

class HostDialog extends StatefulWidget {
  final Host? host;
  final List<Host> existing;
  final int newId;
  const HostDialog({super.key, this.host, required this.existing, required this.newId});

  @override
  State<HostDialog> createState() => _HostDialogState();
}

class _HostDialogState extends State<HostDialog> {
  late final _name = TextEditingController(text: widget.host?.hostname);
  late final _port = TextEditingController(text: '${widget.host?.port ?? Host.defaultPort}');
  late final _address = TextEditingController(text: _local ? '' : widget.host?.target);
  late bool _local = widget.host?.isLocal ?? true;
  bool _tried = false;

  @override
  void dispose() {
    _name.dispose();
    _port.dispose();
    _address.dispose();
    super.dispose();
  }

  String get _hostname => _name.text.trim().toLowerCase();

  String? get _nameError => !isValidHostname(_hostname)
      ? 'Enter a domain without https://, for example stg2.example.com.'
      : widget.existing.any((h) => h.hostname == _hostname && h.id != widget.host?.id)
      ? 'This domain is already in your list.'
      : null;

  String? get _targetError {
    if (!_local) {
      return InternetAddress.tryParse(_address.text.trim()) == null
          ? 'Enter an IP address, for example 203.0.113.10.'
          : null;
    }
    final port = int.tryParse(_port.text.trim()) ?? 0;
    return port < 1 || port > 65535 ? 'Enter a port from 1 to 65535.' : null;
  }

  void _save() {
    if (_nameError != null || _targetError != null) return setState(() => _tried = true);
    final id = widget.host?.id ?? widget.newId, active = widget.host?.active ?? true;
    Navigator.pop(
      context,
      SaveHost(
        _local
            ? Host.local(id: id, hostname: _hostname, port: int.parse(_port.text.trim()), active: active)
            : Host.remote(id: id, hostname: _hostname, target: _address.text.trim(), active: active),
      ),
    );
  }

  Widget _field(String label, TextEditingController controller, {String? error, String? hint, bool autofocus = false}) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600))),
          const SizedBox(height: 6),
          Semantics(
            label: label,
            child: TextField(
              key: ValueKey(label),
              controller: controller,
              autofocus: autofocus,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _save(),
              style: const TextStyle(fontFamily: monoFamily, fontSize: 16),
              decoration: InputDecoration(hintText: hint, errorText: _tried ? error : null),
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final isEdit = widget.host != null;
    return Dialog(
      backgroundColor: c.panel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: c.edge)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(isEdit ? 'Edit domain' : 'Add domain', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 20),
              _field('Domain', _name, error: _nameError, hint: 'stg2.example.com', autofocus: true),
              const SizedBox(height: 20),
              const Text('When it is on, send it to', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              RadioGroup<bool>(
                groupValue: _local,
                onChanged: (v) => setState(() => _local = v!),
                child: const Column(
                  children: [
                    RadioListTile(value: true, title: Text('This computer'), contentPadding: EdgeInsets.zero, dense: true),
                    RadioListTile(value: false, title: Text('Another server'), contentPadding: EdgeInsets.zero, dense: true),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (_local)
                _field('Dev server port', _port, error: _targetError, hint: '${Host.defaultPort}')
              else
                _field('Server IP address', _address, error: _targetError, hint: '203.0.113.10'),
              const SizedBox(height: 24),
              Row(
                children: [
                  if (isEdit)
                    TextButton(
                      onPressed: () => Navigator.pop(context, const RemoveHost()),
                      child: Text('Remove', style: TextStyle(color: c.problem)),
                    ),
                  const Spacer(),
                  OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const SizedBox(width: 12),
                  FilledButton(onPressed: _save, child: Text(isEdit ? 'Save changes' : 'Add and turn on')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
