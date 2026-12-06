import 'package:flutter/material.dart';

class AppTheme {
  const AppTheme._();

  static const green = Color(0xFFD9F2BB);
  static const greenDark = Color(0xFF23452C);
  static const amber = Color(0xFFFFB300);
  static const red = Color(0xFFC62828);

  static ThemeData get light => ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: greenDark,
          primary: greenDark,
          secondary: amber,
          surface: const Color(0xFFF8FAF5),
        ),
        scaffoldBackgroundColor: green,
        appBarTheme: const AppBarTheme(
          backgroundColor: green,
          foregroundColor: Color(0xFF101810),
          centerTitle: false,
          elevation: 0,
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 1,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(0, 52),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      );
}
