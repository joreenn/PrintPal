import 'package:flutter/material.dart';

class PrintPalLogo extends StatelessWidget {
  const PrintPalLogo({super.key, required this.height, this.onDark = false});

  final double height;
  final bool onDark;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    heightFactor: 1,
    child: Image.asset(
      'assets/printpal-wordmark.png',
      height: height,
      fit: BoxFit.contain,
      color: onDark ? Colors.white : null,
      colorBlendMode: BlendMode.srcIn,
      semanticLabel: 'PrintPal',
    ),
  );
}
