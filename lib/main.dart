import 'package:flutter/material.dart';

import 'ui/home_page.dart';

void main() {
  runApp(const SfArenaApp());
}

class SfArenaApp extends StatelessWidget {
  const SfArenaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'sfarena',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: Colors.deepOrange,
      ),
      home: const HomePage(),
    );
  }
}
