import 'package:flutter/material.dart';
import 'core/theme.dart';
import 'ui/screens/home_screen.dart';

void main() {
  runApp(const MeghP2PApp());
}

class MeghP2PApp extends StatelessWidget {
  const MeghP2PApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MeghP2P',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: const HomeScreen(),
    );
  }
}
