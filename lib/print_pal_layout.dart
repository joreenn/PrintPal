import 'package:flutter/material.dart';

import 'print_pal_theme.dart';

abstract final class PrintPalLayout {
  static const gutter = 20.0;
  static const contentWidth = 720.0;
  static const formWidth = 640.0;
  static const actionWidth = 560.0;
  static const pagePadding = EdgeInsets.fromLTRB(gutter, 16, gutter, 32);
}

class PrintPalPageHeading extends StatelessWidget {
  const PrintPalPageHeading({
    super.key,
    required this.title,
    required this.detached,
    this.action,
    this.overlapContent = false,
  });

  final String title;
  final bool detached;
  final Widget? action;
  final bool overlapContent;

  @override
  Widget build(BuildContext context) {
    const radius = Radius.circular(24);
    return Padding(
      padding: detached
          ? const EdgeInsets.fromLTRB(
              PrintPalLayout.gutter,
              16,
              PrintPalLayout.gutter,
              0,
            )
          : EdgeInsets.zero,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            // Let the first order card sit over the rounded edge of the header.
            bottom: overlapContent ? -16 : 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: PrintPalGradients.oceanHeader,
                borderRadius: detached
                    ? const BorderRadius.all(radius)
                    : const BorderRadius.vertical(bottom: radius),
              ),
            ),
          ),
          Material(
            type: MaterialType.transparency,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                PrintPalLayout.gutter,
                16,
                PrintPalLayout.gutter,
                20,
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: Theme.of(
                        context,
                      ).textTheme.headlineLarge?.copyWith(color: Colors.white),
                    ),
                  ),
                  ?action,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class PrintPalPrimaryButton extends FilledButton {
  const PrintPalPrimaryButton({
    super.key,
    required super.onPressed,
    required super.child,
  }) : super(style: _gradientStyle, clipBehavior: Clip.antiAlias);

  PrintPalPrimaryButton.icon({
    super.key,
    required super.onPressed,
    required super.label,
    super.icon,
    super.iconAlignment,
  }) : super.icon(style: _gradientStyle, clipBehavior: Clip.antiAlias);

  static const _gradientStyle = ButtonStyle(backgroundBuilder: _paintGradient);

  static Widget _paintGradient(
    BuildContext _,
    Set<WidgetState> states,
    Widget? child,
  ) {
    if (states.contains(WidgetState.disabled)) return child!;
    return Ink(
      decoration: const BoxDecoration(
        gradient: PrintPalGradients.primaryAction,
      ),
      child: child,
    );
  }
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
