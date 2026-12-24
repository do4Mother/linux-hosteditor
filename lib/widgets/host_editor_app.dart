import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'host_editor_home.dart';

class HostEditorApp extends StatelessWidget {
  final Widget home;
  const HostEditorApp({super.key, this.home = const HostEditorHome()});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Hosteditor',
    debugShowCheckedModeBanner: false,
    theme: appTheme(Brightness.light),
    darkTheme: appTheme(Brightness.dark),
    home: home,
  );
}

/// Two copies would undo each other's rules, so the second one only says so.
class AlreadyOpen extends StatelessWidget {
  const AlreadyOpen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Hosteditor is already open', style: Theme.of(context).textTheme.headlineLarge),
          const SizedBox(height: 8),
          const Text('Close this window and use the other one.'),
        ],
      ),
    ),
  );
}
