import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '/components/dawa_design_system.dart';

/// The app's light theme. Shared by main.dart and the UI-audit captures.
ThemeData clinicianTheme() => ThemeData(
      brightness: Brightness.light,
      colorScheme: const ColorScheme.light(
        primary: DawaTokens.brandPrimary,
        secondary: DawaTokens.brandPrimaryLight,
        surface: DawaTokens.surface,
        error: DawaTokens.statusDanger,
        onPrimary: DawaTokens.textInverse,
        onSecondary: DawaTokens.textInverse,
        onSurface: DawaTokens.textPrimary,
        onError: DawaTokens.textInverse,
      ),
      scaffoldBackgroundColor: DawaTokens.surfaceSecondary,
      visualDensity: VisualDensity.standard,
      textTheme: GoogleFonts.dmSansTextTheme(
        ThemeData.light().textTheme,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: DawaTokens.surface,
        foregroundColor: DawaTokens.brandPrimary,
        elevation: 0.0,
        iconTheme: IconThemeData(color: DawaTokens.brandPrimary),
        actionsIconTheme: IconThemeData(color: DawaTokens.brandPrimary),
        systemOverlayStyle: SystemUiOverlayStyle.dark,
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: DawaTokens.surface,
        selectedItemColor: DawaTokens.brandPrimary,
        unselectedItemColor: DawaTokens.textSecondary,
        selectedLabelStyle: TextStyle(
          fontSize: 12.0,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelStyle: TextStyle(
          fontSize: 12.0,
          fontWeight: FontWeight.w500,
        ),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: DawaTokens.brandPrimary,
        foregroundColor: DawaTokens.textInverse,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: DawaTokens.surface,
        elevation: 12.0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DawaTokens.radiusXl),
        ),
        alignment: Alignment.center,
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: DawaTokens.brandPrimary,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return DawaTokens.textInverse;
          }
          return DawaTokens.surface;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return DawaTokens.brandPrimary;
          }
          return DawaTokens.borderStrong;
        }),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: DawaTokens.surface,
        headerBackgroundColor: DawaTokens.brandPrimary,
        headerForegroundColor: DawaTokens.textInverse,
        todayForegroundColor: WidgetStateProperty.all(DawaTokens.brandPrimary),
        todayBorder: const BorderSide(color: DawaTokens.brandPrimary),
        dayForegroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return DawaTokens.textInverse;
          }
          return DawaTokens.textPrimary;
        }),
        dayBackgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return DawaTokens.brandPrimary;
          }
          return null;
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: DawaTokens.surfaceSecondary,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16.0, vertical: 14.0),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DawaTokens.radiusMd),
          borderSide: const BorderSide(color: DawaTokens.border, width: 1.5),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DawaTokens.radiusMd),
          borderSide: const BorderSide(color: DawaTokens.border, width: 1.5),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DawaTokens.radiusMd),
          borderSide:
              const BorderSide(color: DawaTokens.brandPrimary, width: 1.5),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0.0,
          minimumSize: const Size(48.0, 48.0),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(DawaTokens.radiusMd),
          ),
          backgroundColor: DawaTokens.brandPrimary,
          foregroundColor: DawaTokens.textInverse,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48.0, 48.0),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(DawaTokens.radiusMd),
          ),
          foregroundColor: DawaTokens.brandPrimary,
          side: const BorderSide(
            color: DawaTokens.brandPrimary,
            width: 1.5,
          ),
        ),
      ),
      useMaterial3: false,
    );
