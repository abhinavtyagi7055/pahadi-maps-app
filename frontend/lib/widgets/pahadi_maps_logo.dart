import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class PahadiMapsLogo extends StatelessWidget {
  const PahadiMapsLogo({
    this.height = 96,
    this.showName = true,
    super.key,
  });

  final double height;
  final bool showName;

  @override
  Widget build(BuildContext context) {
    final textStyle = Theme.of(context).textTheme.headlineMedium?.copyWith(
      fontWeight: FontWeight.w800,
      color: AppTheme.greenDark,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset(
          'assets/logo.png',
          height: height,
          fit: BoxFit.contain,
          semanticLabel: 'Pahadi Maps logo',
        ),
        if (showName) ...[
          const SizedBox(height: 8),
          Text(
            'Pahadi Maps',
            textAlign: TextAlign.center,
            style: textStyle,
          ),
        ],
      ],
    );
  }
}
