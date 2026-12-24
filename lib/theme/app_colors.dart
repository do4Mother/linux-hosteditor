import 'package:flutter/material.dart';

/// Teal means "on" and marks the main button. Nothing else uses it.
class AppColors extends ThemeExtension<AppColors> {
  final Color ground, panel, ink, muted, edge, rule, on, onText, problem;
  const AppColors._({
    required this.ground,
    required this.panel,
    required this.ink,
    required this.muted,
    required this.edge,
    required this.rule,
    required this.on,
    required this.onText,
    required this.problem,
  });

  static const dark = AppColors._(
    ground: Color(0xFF17191A),
    panel: Color(0xFF232728),
    ink: Color(0xFFEEF1F0),
    muted: Color(0xFFADB5B3),
    edge: Color(0xFF7B8583),
    rule: Color(0xFF343A3A),
    on: Color(0xFF58D0C4),
    onText: Color(0xFF06211E),
    problem: Color(0xFFFFB3A6),
  );
  static const light = AppColors._(
    ground: Color(0xFFF6F8F7),
    panel: Color(0xFFFFFFFF),
    ink: Color(0xFF17191A),
    muted: Color(0xFF505A58),
    edge: Color(0xFF76807E),
    rule: Color(0xFFD5DBD9),
    on: Color(0xFF00695F),
    onText: Color(0xFFFFFFFF),
    problem: Color(0xFFA32A16),
  );

  static AppColors of(BuildContext context) => Theme.of(context).extension<AppColors>()!;

  @override
  AppColors copyWith() => this;
  @override
  AppColors lerp(AppColors? other, double t) => t < 0.5 ? this : other ?? this;
}

const monoFamily = 'Atkinson Hyperlegible Mono';

ThemeData appTheme(Brightness brightness) {
  final c = brightness == Brightness.dark ? AppColors.dark : AppColors.light;
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
  const label = TextStyle(fontFamily: 'Atkinson Hyperlegible Next', fontSize: 16, fontWeight: FontWeight.w600);

  // Keyboard focus is a 3 px outline, visible on every surface of the app.
  WidgetStateProperty<BorderSide?> side(Color? resting) => WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.focused)
        ? BorderSide(color: c.ink, width: 3)
        : resting == null
        ? null
        : BorderSide(color: states.contains(WidgetState.hovered) ? c.ink : resting),
  );
  ButtonStyle button({Color? fill, Color? text, Color? outline}) => ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
    shape: WidgetStatePropertyAll(shape),
    textStyle: const WidgetStatePropertyAll(label),
    elevation: const WidgetStatePropertyAll(0),
    side: side(outline),
    mouseCursor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled) ? SystemMouseCursors.forbidden : SystemMouseCursors.click,
    ),
    backgroundColor: fill == null ? null : WidgetStatePropertyAll(fill),
    foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? c.muted : text ?? c.ink),
    overlayColor: WidgetStatePropertyAll((text ?? c.ink).withValues(alpha: 0.12)),
  );
  OutlineInputBorder field(Color color, [double width = 1]) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: color, width: width));

  return ThemeData(
    brightness: brightness,
    fontFamily: 'Atkinson Hyperlegible Next',
    scaffoldBackgroundColor: c.ground,
    extensions: [c],
    colorScheme: ColorScheme.fromSeed(seedColor: c.on, brightness: brightness).copyWith(
      primary: c.on,
      onPrimary: c.onText,
      surface: c.ground,
      onSurface: c.ink,
      onSurfaceVariant: c.muted,
      outline: c.edge,
      error: c.problem,
    ),
    textTheme: TextTheme(
      headlineLarge: TextStyle(fontSize: 32, height: 1.15, fontWeight: FontWeight.w700, color: c.ink),
      headlineSmall: TextStyle(fontSize: 24, height: 1.2, fontWeight: FontWeight.w700, color: c.ink),
      bodyLarge: TextStyle(fontSize: 16, height: 1.4, color: c.ink),
      bodyMedium: TextStyle(fontSize: 16, height: 1.4, color: c.ink),
      bodySmall: TextStyle(fontSize: 14, height: 1.4, color: c.muted),
    ),
    filledButtonTheme: FilledButtonThemeData(style: button(fill: c.on, text: c.onText)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: button(outline: c.edge)),
    textButtonTheme: TextButtonThemeData(style: button()),
    switchTheme: SwitchThemeData(
      mouseCursor: const WidgetStatePropertyAll(SystemMouseCursors.click),
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.onText : c.edge),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.on : Colors.transparent),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.focused)
            ? c.ink
            : s.contains(WidgetState.selected)
            ? c.on
            : c.edge,
      ),
      trackOutlineWidth: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? 3 : 2),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.ground,
      hintStyle: TextStyle(fontFamily: monoFamily, color: c.muted),
      errorStyle: TextStyle(fontSize: 15, color: c.problem),
      errorMaxLines: 3,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      enabledBorder: field(c.edge),
      focusedBorder: field(c.on, 3),
      errorBorder: field(c.problem),
      focusedErrorBorder: field(c.problem, 3),
    ),
  );
}
