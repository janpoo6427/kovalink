import 'package:flutter/material.dart';

/// A state label, not an instruction. Callers decide whether it is needed.
class CommaConnectionNote extends StatelessWidget {
  const CommaConnectionNote({super.key});

  static const message = '콤마가 연결되어 있지 않습니다.';

  @override
  Widget build(BuildContext context) => Text(
    message,
    style: TextStyle(
      fontSize: 12,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}
