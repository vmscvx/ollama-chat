import 'package:material_ui/material_ui.dart';

ThemeData appTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xff478879),
    brightness: brightness,
    surface: dark ? const Color(0xff1d201f) : const Color(0xfff8f6f1),
    surfaceContainerLow: dark
        ? const Color(0xff272c29)
        : const Color(0xfff1eee8),
    surfaceContainer: dark ? const Color(0xff2e3531) : const Color(0xffeae6df),
    surfaceContainerHigh: dark
        ? const Color(0xff39453f)
        : const Color(0xffdce7de),
    primary: dark ? const Color(0xffa4d5c4) : const Color(0xff286153),
    onPrimary: dark ? const Color(0xff17372e) : Colors.white,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    scaffoldBackgroundColor: colors.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: colors.surface,
      foregroundColor: colors.onSurface,
      centerTitle: false,
      scrolledUnderElevation: 0,
      titleSpacing: 4,
    ),
    drawerTheme: DrawerThemeData(backgroundColor: colors.surfaceContainerLow),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surfaceContainerLow,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colors.surfaceContainerLow,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
    ),
  );
}
