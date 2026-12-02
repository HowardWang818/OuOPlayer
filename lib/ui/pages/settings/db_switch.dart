import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/providers.dart';
import 'section_page.dart';

/// A switch kept straight in the settings table (window and podcast options).
class DbSwitch extends ConsumerStatefulWidget {
  const DbSwitch({super.key, required this.keyName, required this.icon, required this.title, required this.subtitle, required this.onChanged, this.on = false});
  final String keyName;

  /// When nothing was chosen yet.
  final bool on;
  final IconData icon;
  final String title;
  final String subtitle;
  final Future<void> Function(bool) onChanged;

  @override
  ConsumerState<DbSwitch> createState() => DbSwitchState();
}

class DbSwitchState extends ConsumerState<DbSwitch> {
  bool _on = false;

  @override
  void initState() {
    super.initState();
    ref.read(dbProvider).allSettings().then((s) {
      if (mounted) setState(() => _on = s[widget.keyName] == null ? widget.on : s[widget.keyName] == 'true');
    });
  }

  @override
  Widget build(BuildContext context) => SettingSwitch(
        secondary: Icon(widget.icon),
        title: Text(widget.title),
        subtitle: Text(widget.subtitle),
        value: _on,
        onChanged: (v) async {
          setState(() => _on = v);
          await ref.read(dbProvider).setSetting(widget.keyName, '$v');
          await widget.onChanged(v);
        },
      );
}
