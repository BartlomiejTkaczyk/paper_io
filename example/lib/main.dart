import 'package:flutter/material.dart';
import 'package:paper_io/paper_io.dart';

import 'scan_screen.dart';

void main() {
  runApp(const ExampleApp());
}

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key, this.paperIo});

  final PaperIo? paperIo;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'paper_io example',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff245d69)),
        fontFamily: 'Segoe UI',
      ),
      home: ScanScreen(paperIo: paperIo),
    );
  }
}
