import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Fonts the app carries for the characters a phone may lack: styled math letters, combining marks
/// and symbols used in decorated names. Never emoji, so the phone's own colored emoji stay.
const markFonts = ['SamarMarks'];

/// Samar is a lit evening: midnight blue and champagne gold at night, ivory and navy by day.
/// Gold belongs to what is precious: the main action, coins, VIP and gifts. The rest stays quiet, so it shows.
@immutable
class SamarColors extends ThemeExtension<SamarColors> {
  const SamarColors({
    required this.canvas,
    required this.panel,
    required this.raised,
    required this.line,
    required this.ink,
    required this.dim,
    required this.accent,
    required this.onAccent,
    required this.accentText,
    required this.mine,
    required this.warm,
    required this.good,
    this.ember = false,
    this.glow = const Color(0x00000000),
    this.glass = const Color(0x14FFFFFF),
    this.other,
  });

  /// The new design ("جمرة"): warm cocoa with an orange accent, pill shapes, glass buttons and a soft
  /// glow on top of the main pages. Off: the classic midnight-and-gold look, unchanged.
  final bool ember;

  /// The warm light at the top of the main pages, and the round see-through buttons.
  final Color glow, glass;

  /// Behind other people's messages; null: the panel color.
  final Color? other;

  /// Page, card, and field backgrounds; hairlines; text and quiet text.
  final Color canvas, panel, raised, line, ink, dim;

  /// Buttons, and the same blue tuned for text. [mine] is behind my own messages.
  final Color accent, onAccent, accentText, mine;
  final Color warm, good;

  /// Metal, for the main button, VIP and winners.
  static const gold = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFF8E3AE), Color(0xFFDDB365), Color(0xFFB98532)],
  );
  static const navy = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF45578F), Color(0xFF2B3A67), Color(0xFF1C2749)],
  );

  static const night = SamarColors(
    canvas: Color(0xFF0C101C),
    panel: Color(0xFF151B2C),
    raised: Color(0xFF1F2740),
    line: Color(0xFF29324D),
    ink: Color(0xFFF1EEE6),
    dim: Color(0xFFA3A9BD),
    accent: Color(0xFFE5C88A),
    onAccent: Color(0xFF241B08),
    accentText: Color(0xFFEBD3A0),
    mine: Color(0xFF2A3558),
    warm: Color(0xFFE9B949),
    good: Color(0xFF7CCBA2),
  );

  static const day = SamarColors(
    canvas: Color(0xFFFFFFFF), // the whole app on white
    panel: Color(0xFFFFFFFF),
    raised: Color(0xFFF3F4F7),
    line: Color(0xFFE6E7EC),
    ink: Color(0xFF1B1E2B),
    dim: Color(0xFF646779),
    accent: Color(0xFF2B3A67),
    onAccent: Color(0xFFFFFFFF),
    accentText: Color(0xFF2B3A67),
    mine: Color(0xFFDCE3F6),
    warm: Color(0xFF9A6B1B),
    good: Color(0xFF2A7A57),
    // The app is on white: other people's messages sit on a soft grey, so they show as bubbles.
    other: Color(0xFFEEF0F4),
  );

  static const emberNight = SamarColors(
    canvas: Color(0xFF110B0A),
    panel: Color(0xFF221815),
    raised: Color(0xFF30231F),
    line: Color(0xFF3B2C27),
    ink: Color(0xFFF7EFEA),
    dim: Color(0xFFB7A39A),
    accent: Color(0xFFFF8A4C),
    onAccent: Color(0xFFFFFFFF),
    accentText: Color(0xFFFFA071),
    mine: Color(0xFF050404),
    warm: Color(0xFFFF8A4C),
    good: Color(0xFF6EE08C),
    ember: true,
    glow: Color(0xFF7A5247),
    glass: Color(0x1FFFFFFF),
    other: Color(0xFF2E221F),
  );

  static const emberDay = SamarColors(
    canvas: Color(0xFFF6EEEA),
    panel: Color(0xFFFFFFFF),
    raised: Color(0xFFEFE2DC),
    line: Color(0xFFE5D4CC),
    ink: Color(0xFF231714),
    dim: Color(0xFF7B655C),
    accent: Color(0xFFE1663A),
    onAccent: Color(0xFFFFFFFF),
    accentText: Color(0xFFC2532A),
    mine: Color(0xFFF7D9CB),
    warm: Color(0xFFD9602F),
    good: Color(0xFF23934F),
    ember: true,
    glow: Color(0xFFE9BDAA),
    glass: Color(0x0F231714),
    other: Color(0xFFFFFFFF),
  );

  /// The orange of the new design's main button.
  static const flame = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFFA36B), Color(0xFFFF7B3D), Color(0xFFE85A2C)],
  );

  @override
  SamarColors copyWith() => this;

  @override
  SamarColors lerp(SamarColors? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

extension SamarContext on BuildContext {
  SamarColors get colors => Theme.of(this).extension<SamarColors>()!;
  TextTheme get text => Theme.of(this).textTheme;
  bool get still => MediaQuery.of(this).disableAnimations;
}

ThemeData samarTheme(Brightness brightness, {bool ember = false}) {
  final dark = brightness == Brightness.dark;
  final c = ember
      ? (dark ? SamarColors.emberNight : SamarColors.emberDay)
      : (dark ? SamarColors.night : SamarColors.day);
  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.accent,
    onPrimary: c.onAccent,
    secondary: c.accentText,
    onSecondary: dark ? c.onAccent : Colors.white,
    secondaryContainer: c.mine,
    onSecondaryContainer: c.ink,
    primaryContainer: c.mine,
    onPrimaryContainer: c.ink,
    error: dark ? const Color(0xFFF0A29B) : const Color(0xFFB3413A),
    onError: dark ? const Color(0xFF3A0B07) : Colors.white,
    surface: c.panel,
    onSurface: c.ink,
    onSurfaceVariant: c.dim,
    surfaceTint: Colors.transparent,
    outline: c.line,
    outlineVariant: c.line,
    surfaceContainerHighest: c.raised,
    surfaceContainerHigh: c.panel,
  );
  TextStyle text(
    double size, [
    FontWeight w = FontWeight.w400,
    double h = 1.45,
  ]) => TextStyle(fontSize: size, fontWeight: w, height: h, color: c.ink);
  const bold = FontWeight.w600, medium = FontWeight.w500;
  RoundedRectangleBorder round(double r) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));
  // The new design is all pills and soft cards; the classic one keeps its corners.
  final OutlinedBorder button = ember ? const StadiumBorder() : round(12);
  final double field = ember ? 26 : 12, card = ember ? 22 : 20;
  const turn = FadeForwardsPageTransitionsBuilder();
  return ThemeData(
    // The phone's own font stays first. Decorated names use letters and marks that some phones cannot draw
    // (a 𝐯͢ shows as an empty box): the app carries its own font for exactly those, so every phone shows them.
    fontFamilyFallback: markFonts,
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        TargetPlatform.android: turn,
        TargetPlatform.iOS: const CupertinoPageTransitionsBuilder(),
      },
    ),
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.canvas,
    extensions: [c],
    iconTheme: IconThemeData(color: c.ink, size: 21),
    textTheme: TextTheme(
      displayLarge: text(30, bold, 1.25),
      headlineMedium: text(19, bold, 1.3),
      titleLarge: text(16.5, bold, 1.35),
      titleMedium: text(14, bold),
      bodyLarge: text(14.5),
      bodyMedium: text(13.5),
      bodySmall: text(12).copyWith(color: c.dim),
      labelLarge: text(13.5, bold),
      labelMedium: text(12.5, medium),
      labelSmall: text(11, medium),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: ember ? Colors.transparent : c.canvas,
      foregroundColor: c.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 52,
      titleTextStyle: text(17, bold, 1.3),
      iconTheme: IconThemeData(color: c.ink, size: 21),
      actionsIconTheme: IconThemeData(color: c.ink, size: 21),
      centerTitle: false,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 62,
      elevation: 0,
      backgroundColor: c.panel,
      indicatorColor: c.mine,
      indicatorShape: round(12),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          size: 21,
          color: s.contains(WidgetState.selected) ? c.accentText : c.dim,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? text(10.5, bold, 1.2).copyWith(color: c.accentText)
            : text(10.5, medium, 1.2).copyWith(color: c.dim),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: c.accentText,
      unselectedLabelColor: c.dim,
      labelStyle: text(13, bold),
      unselectedLabelStyle: text(13, medium),
      indicatorColor: c.accent,
      dividerColor: c.line,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        // The metal is painted under the label; a disabled button keeps the plain color.
        backgroundBuilder: (_, states, child) =>
            states.contains(WidgetState.disabled)
            ? child!
            : DecoratedBox(
                decoration: BoxDecoration(
                  gradient: ember
                      ? SamarColors.flame
                      : dark
                      ? SamarColors.gold
                      : SamarColors.navy,
                ),
                child: child,
              ),
        minimumSize: const Size(60, 42),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: button,
        textStyle: text(14, bold),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(60, 42),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        foregroundColor: c.ink,
        side: BorderSide(color: c.line),
        shape: button,
        textStyle: text(14, bold),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: c.accentText,
        textStyle: text(13, bold),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: c.accent,
      foregroundColor: c.onAccent,
      elevation: 2,
      highlightElevation: 2,
      shape: ember ? const CircleBorder() : round(16),
      sizeConstraints: ember
          ? const BoxConstraints.tightFor(width: 58, height: 58)
          : const BoxConstraints.tightFor(width: 50, height: 50),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: ember ? c.glass : c.panel,
      selectedColor: ember ? c.raised : c.mine,
      side: ember ? BorderSide.none : BorderSide(color: c.line),
      shape: ember ? const StadiumBorder() : round(10),
      showCheckmark: false,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      labelStyle: text(12.5, medium, 1.2),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: ember ? c.glass : c.raised,
      hintStyle: text(13.5).copyWith(color: c.dim),
      labelStyle: text(13.5).copyWith(color: c.dim),
      helperStyle: text(11.5).copyWith(color: c.dim),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(field),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(field),
        borderSide: BorderSide(color: c.accent, width: 1.4),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: c.dim,
      horizontalTitleGap: 12,
      minVerticalPadding: 6,
      visualDensity: VisualDensity.compact,
      titleTextStyle: text(14, medium),
      subtitleTextStyle: text(12).copyWith(color: c.dim),
      leadingAndTrailingTextStyle: text(12.5).copyWith(color: c.dim),
    ),
    badgeTheme: BadgeThemeData(
      backgroundColor: ember ? const Color(0xFFF0302B) : c.accent,
      textColor: ember ? Colors.white : c.onAccent,
      textStyle: text(10, bold, 1.2),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.panel,
      shape: round(ember ? 28 : card),
      titleTextStyle: text(16.5, bold),
      contentTextStyle: text(13.5),
    ),
    dividerTheme: DividerThemeData(
      color: ember ? c.line.withValues(alpha: .55) : c.line,
      space: 1,
      thickness: ember ? .6 : 1,
    ),
    cardTheme: CardThemeData(color: c.panel, elevation: 0, shape: round(card)),
    iconButtonTheme: ember
        ? IconButtonThemeData(
            style: IconButton.styleFrom(foregroundColor: c.ink),
          )
        : null,
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.panel,
      showDragHandle: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(ember ? 30 : 22),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.ink,
      contentTextStyle: text(13).copyWith(color: c.canvas),
      shape: button,
    ),
  );
}

/// The new design's round see-through button, as on the chats page: search, camera, menu, calls.
class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 42,
    this.badge = false,
  });
  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final bool badge;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final button = Material(
      color: c.glass,
      shape: CircleBorder(
        side: BorderSide(color: c.ink.withValues(alpha: .10)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox.square(
          dimension: size,
          child: Icon(icon, size: size * .48, color: c.ink),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Tooltip(
        message: tooltip ?? '',
        child: badge ? Badge(smallSize: 9, child: button) : button,
      ),
    );
  }
}

/// The warm glow on top of the new design's main pages, fading into the dark.
class EmberBackdrop extends StatelessWidget {
  const EmberBackdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (!c.ember) return child;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, .42, 1],
          colors: [c.glow, Color.lerp(c.glow, c.canvas, .78)!, c.canvas],
        ),
      ),
      child: child,
    );
  }
}
