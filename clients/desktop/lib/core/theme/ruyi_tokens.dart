import 'package:material_ui/material_ui.dart';

/// Typography tokens for the Ruyi workbench.
///
/// Default colors match the light palette's `textPrimary`; use
/// [RuyiTokens] from `Theme.of(context)` for palette-bound text styles.
class RuyiTextStyles {
  const RuyiTextStyles._();

  static const List<String> sansFallback = <String>[
    'SF Pro Text',
    'PingFang SC',
    'Helvetica Neue',
    'sans-serif',
  ];

  static const String monoFamily = 'Menlo';

  static const List<String> monoFallback = <String>[
    'SF Mono',
    'SFMono-Regular',
    'Menlo',
    'Monaco',
    'monospace',
  ];

  static TextStyle get display => const TextStyle(
        fontSize: 20,
        height: 28 / 20,
        letterSpacing: -0.35,
        fontWeight: FontWeight.w600,
        fontFamilyFallback: sansFallback,
      );

  static TextStyle get title => const TextStyle(
        fontSize: 14,
        height: 20 / 14,
        letterSpacing: -0.1,
        fontWeight: FontWeight.w600,
        fontFamilyFallback: sansFallback,
      );

  static TextStyle get section => const TextStyle(
        fontSize: 16,
        height: 24 / 16,
        letterSpacing: -0.2,
        fontWeight: FontWeight.w600,
        fontFamilyFallback: sansFallback,
      );

  static TextStyle get body => const TextStyle(
        fontSize: 13.5,
        height: 22 / 13.5,
        fontWeight: FontWeight.w400,
        fontFamilyFallback: sansFallback,
      );

  static TextStyle get bodySmall => const TextStyle(
        fontSize: 12.5,
        height: 19 / 12.5,
        fontWeight: FontWeight.w400,
        fontFamilyFallback: sansFallback,
      );

  static TextStyle get caption => const TextStyle(
        fontSize: 11.5,
        height: 16 / 11.5,
        fontWeight: FontWeight.w400,
        fontFamilyFallback: sansFallback,
      );

  static TextStyle get micro => const TextStyle(
        fontSize: 10.5,
        height: 14 / 10.5,
        fontWeight: FontWeight.w500,
        fontFamilyFallback: sansFallback,
      );

  static TextStyle get label => const TextStyle(
        fontSize: 12,
        height: 18 / 12,
        fontWeight: FontWeight.w400,
        fontFamilyFallback: sansFallback,
      );

  static TextStyle get sectionHeader => const TextStyle(
        fontSize: 12,
        height: 16 / 12,
        fontWeight: FontWeight.w600,
        fontFamilyFallback: sansFallback,
      );

  static TextStyle get mono => const TextStyle(
        fontSize: 12,
        height: 19 / 12,
        fontWeight: FontWeight.w400,
        fontFamily: monoFamily,
        fontFamilyFallback: monoFallback,
      );
}

/// 4pt spacing scale.
class RuyiSpace {
  const RuyiSpace._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
}

/// Layout widths for the workbench reading column and composer.
class RuyiLayout {
  const RuyiLayout._();

  static const double timelineMaxWidth = 760;
  static const double proseMaxWidth = 640;
  static const double userBubbleMaxWidth = 560;
  static const double composerMaxWidth = 760;
}

/// Corner radius tokens.
class RuyiRadius {
  const RuyiRadius._();

  static const double xs = 4;
  static const double sm = 6;
  static const double md = 8;
  static const double lg = 12;
  static const double xl = 16;
  static const double pill = 999;

  static BorderRadius get radiusXs => BorderRadius.circular(xs);
  static BorderRadius get radiusSm => BorderRadius.circular(sm);
  static BorderRadius get radiusMd => BorderRadius.circular(md);
  static BorderRadius get radiusLg => BorderRadius.circular(lg);
  static BorderRadius get radiusXl => BorderRadius.circular(xl);
  static BorderRadius get radiusPill => BorderRadius.circular(pill);
}

/// Motion durations; all non-essential animations respect reduce-motion.
class RuyiMotion {
  const RuyiMotion._();

  static const Duration instant = Duration(milliseconds: 90);
  static const Duration micro = Duration(milliseconds: 140);
  static const Duration panel = Duration(milliseconds: 180);
  static const Duration modal = Duration(milliseconds: 200);
  static const Duration ambient = Duration(milliseconds: 1000);

  static const Curve curve = Curves.easeOutCubic;

  static Duration effective(
    BuildContext context,
    Duration duration, {
    bool reduceMotion = false,
  }) {
    if (reduceMotion ||
        MediaQuery.maybeDisableAnimationsOf(context) == true ||
        (MediaQuery.maybeOf(context)?.disableAnimations ?? false)) {
      return Duration.zero;
    }
    return duration;
  }
}

/// Palette-bound typography, elevation and motion settings exposed as a
/// [ThemeExtension] alongside [RuyiPalette].
@immutable
class RuyiTokens extends ThemeExtension<RuyiTokens> {
  const RuyiTokens({
    required this.display,
    required this.title,
    required this.body,
    required this.bodySmall,
    required this.caption,
    required this.sectionHeader,
    required this.mono,
    required this.textDisabled,
    required this.overlayColor,
    required this.elevationLow,
    required this.elevationMid,
    required this.elevationHigh,
    this.reduceMotion = false,
  });

  factory RuyiTokens.forColors({
    required Color textPrimary,
    required Color textSecondary,
    required Color textMuted,
    required Color overlayColor,
    Color? textDisabled,
    bool reduceMotion = false,
  }) {
    final disabled = textDisabled ?? textMuted.withValues(alpha: 0.6);
    return RuyiTokens(
      display: RuyiTextStyles.display.copyWith(color: textPrimary),
      title: RuyiTextStyles.title.copyWith(color: textPrimary),
      body: RuyiTextStyles.body.copyWith(color: textPrimary),
      bodySmall: RuyiTextStyles.bodySmall.copyWith(color: textSecondary),
      caption: RuyiTextStyles.caption.copyWith(color: textMuted),
      sectionHeader: RuyiTextStyles.sectionHeader.copyWith(color: textSecondary),
      mono: RuyiTextStyles.mono.copyWith(color: textPrimary),
      textDisabled: disabled,
      overlayColor: overlayColor,
      elevationLow: <BoxShadow>[
        BoxShadow(
          color: overlayColor.withValues(alpha: 0.045),
          blurRadius: 3,
          offset: const Offset(0, 1),
        ),
        BoxShadow(
          color: overlayColor.withValues(alpha: 0.025),
          blurRadius: 1,
          offset: const Offset(0, 0),
        ),
      ],
      elevationMid: <BoxShadow>[
        BoxShadow(
          color: overlayColor.withValues(alpha: 0.08),
          blurRadius: 16,
          offset: const Offset(0, 4),
        ),
        BoxShadow(
          color: overlayColor.withValues(alpha: 0.03),
          blurRadius: 3,
          offset: const Offset(0, 1),
        ),
      ],
      elevationHigh: <BoxShadow>[
        BoxShadow(
          color: overlayColor.withValues(alpha: 0.14),
          blurRadius: 32,
          offset: const Offset(0, 12),
        ),
        BoxShadow(
          color: overlayColor.withValues(alpha: 0.05),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
      ],
      reduceMotion: reduceMotion,
    );
  }

  final TextStyle display;
  final TextStyle title;
  final TextStyle body;
  final TextStyle bodySmall;
  final TextStyle caption;
  final TextStyle sectionHeader;
  final TextStyle mono;
  final Color textDisabled;
  final Color overlayColor;
  final List<BoxShadow> elevationLow;
  final List<BoxShadow> elevationMid;
  final List<BoxShadow> elevationHigh;
  final bool reduceMotion;

  Duration duration(Duration d) => reduceMotion ? Duration.zero : d;

  @override
  RuyiTokens copyWith({
    TextStyle? display,
    TextStyle? title,
    TextStyle? body,
    TextStyle? bodySmall,
    TextStyle? caption,
    TextStyle? sectionHeader,
    TextStyle? mono,
    Color? textDisabled,
    Color? overlayColor,
    List<BoxShadow>? elevationLow,
    List<BoxShadow>? elevationMid,
    List<BoxShadow>? elevationHigh,
    bool? reduceMotion,
  }) {
    return RuyiTokens(
      display: display ?? this.display,
      title: title ?? this.title,
      body: body ?? this.body,
      bodySmall: bodySmall ?? this.bodySmall,
      caption: caption ?? this.caption,
      sectionHeader: sectionHeader ?? this.sectionHeader,
      mono: mono ?? this.mono,
      textDisabled: textDisabled ?? this.textDisabled,
      overlayColor: overlayColor ?? this.overlayColor,
      elevationLow: elevationLow ?? this.elevationLow,
      elevationMid: elevationMid ?? this.elevationMid,
      elevationHigh: elevationHigh ?? this.elevationHigh,
      reduceMotion: reduceMotion ?? this.reduceMotion,
    );
  }

  @override
  RuyiTokens lerp(covariant RuyiTokens? other, double t) {
    if (other is! RuyiTokens) return this;
    List<BoxShadow> lerpShadows(List<BoxShadow> a, List<BoxShadow> b) {
      final count = a.length < b.length ? a.length : b.length;
      return <BoxShadow>[
        for (var i = 0; i < count; i++) BoxShadow.lerp(a[i], b[i], t)!,
      ];
    }

    return RuyiTokens(
      display: TextStyle.lerp(display, other.display, t)!,
      title: TextStyle.lerp(title, other.title, t)!,
      body: TextStyle.lerp(body, other.body, t)!,
      bodySmall: TextStyle.lerp(bodySmall, other.bodySmall, t)!,
      caption: TextStyle.lerp(caption, other.caption, t)!,
      sectionHeader: TextStyle.lerp(sectionHeader, other.sectionHeader, t)!,
      mono: TextStyle.lerp(mono, other.mono, t)!,
      textDisabled: Color.lerp(textDisabled, other.textDisabled, t)!,
      overlayColor: Color.lerp(overlayColor, other.overlayColor, t)!,
      elevationLow: lerpShadows(elevationLow, other.elevationLow),
      elevationMid: lerpShadows(elevationMid, other.elevationMid),
      elevationHigh: lerpShadows(elevationHigh, other.elevationHigh),
      reduceMotion: t < 0.5 ? reduceMotion : other.reduceMotion,
    );
  }
}
