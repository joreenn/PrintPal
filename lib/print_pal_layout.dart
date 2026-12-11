import 'package:flutter/material.dart';

abstract final class PrintPalLayout {
  static const gutter = 20.0;
  static const contentWidth = 720.0;
  static const formWidth = 640.0;
  static const actionWidth = 560.0;
  static const pagePadding = EdgeInsets.fromLTRB(gutter, 16, gutter, 32);
}

class PrintPalSection extends StatelessWidget {
  const PrintPalSection({
    super.key,
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleLarge),
          ),
          ...children,
        ],
      ),
    ),
  );
}

class PrintPalActionBar extends StatelessWidget {
  const PrintPalActionBar({
    super.key,
    required this.child,
    this.includeBottomInset = true,
  });

  final Widget child;
  final bool includeBottomInset;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        bottom: includeBottomInset,
        minimum: const EdgeInsets.fromLTRB(
          PrintPalLayout.gutter,
          12,
          PrintPalLayout.gutter,
          12,
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: PrintPalLayout.actionWidth,
            ),
            child: SizedBox(width: double.infinity, child: child),
          ),
        ),
      ),
    );
  }
}
