import 'package:material_ui/material_ui.dart';

ThemeData appTheme(Brightness brightness, {bool cupertino = false}) {
  final dark = brightness == Brightness.dark;
  if (cupertino) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xff007aff),
      brightness: brightness,
      primary: dark ? const Color(0xff66b0ff) : const Color(0xff0063c7),
      onPrimary: dark ? Colors.black : Colors.white,
      surface: dark ? Colors.black : Colors.white,
      surfaceContainerLow: dark
          ? const Color(0xff1c1c1e)
          : const Color(0xfff2f2f7),
      surfaceContainerHigh: dark
          ? const Color(0xff252830)
          : const Color(0xffe9f1fb),
    );
    return ThemeData(
      brightness: brightness,
      colorScheme: colors,
      dividerColor: dark ? const Color(0xff38383a) : const Color(0xffe5e5ea),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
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
