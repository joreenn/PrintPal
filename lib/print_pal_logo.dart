import 'package:flutter/material.dart';

class PrintPalLogo extends StatelessWidget {
  const PrintPalLogo({super.key, required this.height});

  final double height;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    heightFactor: 1,
    child: Image.asset(
      'assets/printpal-wordmark.png',
      height: height,
      fit: BoxFit.contain,
      semanticLabel: 'PrintPal',
    ),
  );
}
