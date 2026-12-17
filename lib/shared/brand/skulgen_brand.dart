import 'package:flutter/material.dart';

/// The Skulgen master brand, from the brand guidelines.
///
/// Skulgen's own brand leads wherever no school is in view yet: the welcome
/// (sign-in) page, registration, invitations and the Skulgen account home.
/// Inside a school's workspace the school's own colours and logo lead, and
/// Skulgen appears only as a quiet "Powered by Skulgen" mark.
abstract final class SkulgenColors {
  static const ink = Color(0xFF050913);
  static const navy = Color(0xFF091428);
  static const cobalt = Color(0xFF2140AC);
  static const blue = Color(0xFF1468F5);
  static const cyan = Color(0xFF16CCE8);
  static const emerald = Color(0xFF0BB88B);
  static const mint = Color(0xFF68E6A5);
  static const white = Color(0xFFF7FBFF);

  /// The brand gradient: cobalt > blue > cyan > emerald.
  static const gradient = LinearGradient(colors: [cobalt, blue, cyan, emerald]);
}

const skulgenName = 'Skulgen';
const skulgenTagline = 'Your school, connected.';
const skulgenEmblemAsset = 'assets/brand/skulgen_emblem.png';

/// The colours of Skulgen's own screens (those shown before a school is open).
ColorScheme skulgenColorScheme() {
  final base = ColorScheme.fromSeed(seedColor: SkulgenColors.cobalt);
  return base.copyWith(
    primary: SkulgenColors.cobalt,
    onPrimary: SkulgenColors.white,
    secondary: SkulgenColors.emerald,
    onSecondary: SkulgenColors.ink,
    tertiary: SkulgenColors.cyan,
    onTertiary: SkulgenColors.ink,
  );
}

/// The Skulgen emblem (cap over the ribbon "S"). With [tile] it sits on the
/// brand's black rounded tile, as on the app icon; without, it is drawn bare
/// for use on an already dark surface. Never stretched: always square.
class SkulgenEmblem extends StatelessWidget {
  const SkulgenEmblem({super.key, this.size = 56, this.tile = true});

  final double size;
  final bool tile;

  @override
  Widget build(BuildContext context) {
    final image = Image.asset(
      skulgenEmblemAsset,
      width: tile ? size * 0.76 : size,
      height: tile ? size * 0.76 : size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      semanticLabel: '$skulgenName logo',
      errorBuilder: (_, _, _) => Icon(
        Icons.school_rounded,
        size: size * 0.56,
        color: SkulgenColors.cyan,
      ),
    );
    if (!tile) return SizedBox.square(dimension: size, child: Center(child: image));
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(size * 0.24),
        border: Border.all(color: SkulgenColors.blue.withValues(alpha: 0.28)),
      ),
      child: image,
    );
  }
}

/// "Skulgen" set in heavy type over the gradient rule, with the tagline.
class SkulgenWordmark extends StatelessWidget {
  const SkulgenWordmark({
    super.key,
    this.fontSize = 28,
    this.onDark = true,
    this.showTagline = true,
    this.centered = false,
  });

  final double fontSize;
  final bool onDark;
  final bool showTagline;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final foreground = onDark ? SkulgenColors.white : SkulgenColors.navy;
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          Text(
            skulgenName,
            style: TextStyle(
              fontSize: fontSize,
              height: 1.05,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              color: foreground,
            ),
          ),
          SizedBox(height: fontSize * 0.14),
          Container(
            height: 2,
            constraints: BoxConstraints(minWidth: fontSize * 3),
            decoration: const BoxDecoration(gradient: SkulgenColors.gradient),
          ),
          if (showTagline) ...[
            SizedBox(height: fontSize * 0.22),
            Text(
              skulgenTagline.toUpperCase(),
              style: TextStyle(
                fontSize: (fontSize * 0.36).clamp(9, 13).toDouble(),
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
                color: foreground.withValues(alpha: 0.72),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Emblem and wordmark side by side: the standard horizontal lockup.
class SkulgenLockup extends StatelessWidget {
  const SkulgenLockup({super.key, this.emblemSize = 52, this.onDark = true});

  final double emblemSize;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SkulgenEmblem(size: emblemSize),
        SizedBox(width: emblemSize * 0.26),
        Flexible(child: SkulgenWordmark(fontSize: emblemSize * 0.52, onDark: onDark)),
      ],
    );
  }
}

/// The brand's dark backdrop: ink to navy, with a cobalt glow at the top left
/// and an emerald glow at the bottom right.
class SkulgenBackdrop extends StatelessWidget {
  const SkulgenBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [SkulgenColors.navy, SkulgenColors.ink],
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(-1.1, -1.1),
            radius: 1.1,
            colors: [SkulgenColors.cobalt.withValues(alpha: 0.55), SkulgenColors.cobalt.withValues(alpha: 0)],
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(1.2, 1.1),
              radius: 0.9,
              colors: [SkulgenColors.emerald.withValues(alpha: 0.34), SkulgenColors.emerald.withValues(alpha: 0)],
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// The quiet Skulgen mark shown inside a school's own workspace, where the
/// school's brand leads. Colours follow the surrounding (school) theme.
class PoweredBySkulgen extends StatelessWidget {
  const PoweredBySkulgen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SkulgenEmblem(size: 26),
        const SizedBox(width: 10),
        Flexible(
          child: Text.rich(
            TextSpan(
              text: 'Powered by ',
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
              children: [
                TextSpan(
                  text: skulgenName,
                  style: TextStyle(fontWeight: FontWeight.w800, color: theme.colorScheme.onSurface),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
