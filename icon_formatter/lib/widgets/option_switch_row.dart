import 'package:flutter/material.dart';

import 'n_components.dart';

/// A settings row with one switch and a plain line under it. Disabled rows
/// keep their explanation visible, so the user sees why nothing can change.
class OptionSwitchRow extends StatelessWidget {
  const OptionSwitchRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.enabled,
    required this.onChanged,
    required this.switchKey,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;
  final Key switchKey;

  @override
  Widget build(BuildContext context) {
    return NToggleTile(
      key: switchKey,
      icon: icon,
      title: title,
      subtitle: subtitle,
      value: value,
      onChanged: enabled ? onChanged : null,
    );
  }
}
