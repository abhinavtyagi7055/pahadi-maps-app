import 'package:flutter/material.dart';

class LegalScreen extends StatelessWidget {
  const LegalScreen({required this.title, required this.sections, super.key});

  final String title;
  final List<String> sections;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            for (final section in sections) ...[
              Text(
                section,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              const SizedBox(height: 16),
            ],
          ],
        ),
      ),
    );
  }
}
