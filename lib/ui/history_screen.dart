import 'package:flutter/material.dart';

/// History ships with the first real tool (M2). Empty and honest for now.
class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('History · မှတ်တမ်း')),
      body: const SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.history, size: 56),
                SizedBox(height: 16),
                Text(
                  'No history yet.\nDictations and transcriptions will '
                  'appear here from M2, stored only on this device.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
