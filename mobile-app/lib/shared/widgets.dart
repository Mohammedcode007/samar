import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:lottie/lottie.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../fx/engine.dart';
import '../fx/fx.dart';

/// A person. A small green dot means online; a thin ring means a story waits to be seen. A frame from the
/// store is drawn around the picture, and moves when there is room to see it.
/// A picture the team uploaded in the dashboard: a Lottie animation (.json) or a PNG, WebP or GIF.
class ArtView extends StatelessWidget {
  const ArtView(
    this.url, {
    super.key,
    this.size,
    this.moving = true,
    this.fallback,
    this.fit = BoxFit.contain,
    this.once = false,
  });
  final String url;
  final BoxFit fit;

  /// A Lottie that plays one time and stays on its last frame (a show), instead of looping.
  final bool once;

  /// Null: fills the box it is given.
  final double? size;
  final bool moving;
  final Widget? fallback;

  static bool isLottie(String url) =>
      Uri.tryParse(url)?.path.toLowerCase().endsWith('.json') ?? false;
  static bool isSvg(String url) =>
      Uri.tryParse(url)?.path.toLowerCase().endsWith('.svg') ?? false;

  @override
  Widget build(BuildContext context) {
    final empty = fallback ?? SizedBox(width: size, height: size);
    if (isLottie(url)) {
      return Lottie.network(
        url,
        width: size,
        height: size,
        fit: fit,
        animate: moving && !context.still,
        repeat: !once,
        errorBuilder: (_, __, ___) => empty,
      );
    }
    if (isSvg(url)) {
      return SvgPicture.network(
        url,
        width: size,
        height: size,
        fit: fit,
        placeholderBuilder: (_) => empty,
      );
    }
    return CachedNetworkImage(
      imageUrl: url,
      width: size,
      height: size,
      fit: fit,
      errorWidget: (_, __, ___) => empty,
    );
  }
}

class Avatar extends StatelessWidget {
  const Avatar({
    super.key,
    required this.name,
    this.url,
    this.size = 44,
    this.lit = false,
    this.story = false,
    this.frame,
    this.role,
  });

  Avatar.of(UserCard u, {super.key, this.size = 44, this.role})
    : name = u.displayName,
      url = u.avatarUrl,
      frame = u.look.item('frame'),
      story = false,
      lit = u.online ?? false;

  final Json? frame;

  /// The rank of this person in the room or group on the screen. Each rank has its own mark and color.
  final String? role;
  final String name;
  final String? url;
  final double size;
  final bool lit, story;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final letter = RegExp(r'\p{L}', unicode: true).firstMatch(name)?.group(0);
    final fallback = ColoredBox(
      color: c.mine,
      child: Center(
        child: Text(
          letter ?? '؟',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: size * .4,
            height: 1.2,
            fontWeight: FontWeight.w600,
            color: c.accentText,
          ),
        ),
      ),
    );
    final art = frame?['art'] as String? ?? '';
    final ring = art.isNotEmpty ? null : gradientOf(frame);
    final around = colorsOf(frame?['colors']);
    final style = frame?['style'] as String? ?? 'ring';
    // Wings and crowns need air around the picture, so it gives them some of its own size.
    final inner = art.isNotEmpty
        ? size * .74
        : ring == null
        ? size
        : size * (style == 'ring' || style == 'neon' ? .84 : .72);
    final dot = size * .26;
    final rank = rankColors[role];
    final mark = math.max(15.0, size * .42);
    return Semantics(
      image: true,
      label: lit ? '$name، ${context.s('online')}' : name,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            Container(
              padding: EdgeInsets.all(
                ring != null || art.isNotEmpty
                    ? (size - inner) / 2
                    : story
                    ? 3.5
                    : rank != null
                    ? 2.6
                    : 0,
              ),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: ring != null
                    ? null
                    : story
                    ? Border.all(color: c.accent, width: 1.8)
                    : rank == null
                    ? null
                    : Border.all(color: Color(0xFF000000 | rank), width: 1.8),
              ),
              child: ClipOval(
                child: url == null
                    ? fallback
                    : CachedNetworkImage(
                        imageUrl: url!,
                        fit: BoxFit.cover,
                        memCacheWidth:
                            (size * MediaQuery.devicePixelRatioOf(context))
                                .round(),
                        placeholder: (_, __) => fallback,
                        errorWidget: (_, __, ___) => fallback,
                      ),
              ),
            ),
            if (ring != null)
              OverflowBox(
                maxWidth: size * 1.1,
                maxHeight: size * 1.1,
                child: FxPaint(
                  (c, box, t) => paintFrame(
                    c,
                    style,
                    [for (final x in around) x.toARGB32() & 0xFFFFFF],
                    box.width / 2,
                    box.height / 2,
                    inner / 2,
                    t,
                    spin: frame?['spin'] == true,
                  ),
                  // Room lists show small pictures; their frames move too.
                  moving: size >= 24,
                  poster: 1,
                ),
              ),
            // A frame uploaded in the dashboard: drawn over the picture, a little bigger than it.
            if (art.isNotEmpty)
              OverflowBox(
                maxWidth: size * 1.12,
                maxHeight: size * 1.12,
                child: IgnorePointer(
                  child: ArtView(art, size: size * 1.12, moving: size >= 24),
                ),
              ),
            if (rank != null)
              PositionedDirectional(
                bottom: -mark * .2,
                start: -mark * .2,
                child: Tooltip(
                  message: context.s('role.$role'),
                  child: FxPaint(
                    (c, box, t) => paintRank(
                      c,
                      role!,
                      box.width / 2,
                      box.height / 2,
                      box.width / 2,
                      t,
                    ),
                    moving: false,
                    size: Size.square(mark),
                  ),
                ),
              ),
            if (lit)
              PositionedDirectional(
                bottom: 0,
                end: 0,
                child: Container(
                  width: dot,
                  height: dot,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: c.good,
                    border: Border.all(color: c.panel, width: 2),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A soft card that holds rows together, with hairlines between them.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.children, this.lines = true});
  final List<Widget> children;
  final bool lines;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
    child: Material(
      color: context.colors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: context.colors.line, width: .7),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, w) in children.indexed) ...[
            if (lines && i > 0) const Divider(indent: 16, endIndent: 16),
            w,
          ],
        ],
      ),
    ),
  );
}

/// The app's sign: a small moon in a rounded square.
class Logo extends StatelessWidget {
  const Logo({super.key, this.size = 56});
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.s('app'),
    child: Shine(
      every: 4200,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: SamarColors.gold,
          borderRadius: BorderRadius.circular(size * .3),
        ),
        child: Icon(
          Icons.nightlight_round,
          size: size * .5,
          color: const Color(0xFF241B08),
        ),
      ),
    ),
  );
}

/// Reads colors such as ["#F5AD4B", "#E0445C"] from store data.
List<Color> colorsOf(Object? list) => [
  for (final c in list is List ? list : const [])
    if (c is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(c))
      Color(int.parse('FF${c.substring(1)}', radix: 16)),
];

/// The same color, moved toward black or white until it can be read on [ground].
Color readable(Color color, Color ground) {
  final back = ground.computeLuminance();
  final end = back > .4 ? Colors.black : Colors.white;
  for (var i = 0; i <= 10; i++) {
    final now = Color.lerp(color, end, i / 10)!;
    final (a, b) = (now.computeLuminance() + .05, back + .05);
    if ((a > b ? a / b : b / a) >= 4) return now;
  }
  return end;
}

LinearGradient? gradientOf(Json? render) {
  final colors = colorsOf(render?['colors']);
  if (colors.isEmpty) return null;
  return LinearGradient(
    begin: AlignmentDirectional.topStart,
    end: AlignmentDirectional.bottomEnd,
    colors: colors.length == 1 ? [colors.first, colors.first] : colors,
  );
}

class NameText extends StatelessWidget {
  const NameText(
    this.name, {
    super.key,
    this.verified = false,
    this.style,
    this.center = false,
    this.look,
    this.bot = false,
  });
  NameText.of(UserCard u, {super.key, this.style, this.center = false})
    : name = u.look.styledName ?? u.displayName,
      verified = u.verified,
      look = u.look,
      bot = u.bot;

  final String name;
  final bool verified, center, bot;
  final TextStyle? style;
  final Look? look;

  @override
  Widget build(BuildContext context) {
    final gradient = gradientOf(look?.item('name_color'));
    final mark = look?.mark;
    Widget text = Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: center ? TextAlign.center : null,
      style: (style ?? context.text.titleMedium)?.copyWith(
        color: gradient == null ? null : Colors.white,
      ),
    );
    if (gradient != null) {
      final direction = Directionality.of(context);
      text = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (box) =>
            gradient.createShader(box, textDirection: direction),
        child: text,
      );
    }
    if (look?.item('name_animation') != null) text = Shine(child: text);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: text),
        if (bot) const Text(' 🤖', style: TextStyle(fontSize: 12)),
        if (verified) ...[
          const SizedBox(width: 4),
          Icon(Icons.verified, size: 14, color: context.colors.accentText),
        ],
        // Only one thing stands beside a name: the one its owner chose.
        if (mark != null) NameMark(mark),
      ],
    );
  }
}

/// The one sign beside a name: a pet, a badge, a status, the family or VIP.
class NameMark extends StatelessWidget {
  const NameMark(this.mark, {super.key, this.size = 13});
  final Json mark;
  final double size;
  @override
  Widget build(BuildContext context) => switch (mark['type']) {
    'pet' => Padding(
      padding: const EdgeInsetsDirectional.only(start: 4),
      child: PetMark(mark, size: size + 5),
    ),
    'badge' when mark['badge'] is Map => BadgeChip(
      asJson(mark['badge']),
      size: size,
    ),
    'status' => Text(
      ' ${mark['value']}',
      textScaler: TextScaler.noScaling,
      style: TextStyle(fontSize: size, height: 1.2),
    ),
    'family' when mark['family'] is Map => FamilyTag(asJson(mark['family'])),
    'vip' => Padding(
      padding: const EdgeInsetsDirectional.only(start: 4),
      child: Icon(
        Icons.workspace_premium,
        size: size + 1,
        color: context.colors.warm,
        semanticLabel: 'VIP',
      ),
    ),
    _ => const SizedBox.shrink(),
  };
}

/// A name charm: an animal, a bird, a heart or anything the team uploads, beside a name. The drawn ones
/// breathe, hop, beat their wings or sway, with a soft light of their own color behind them.
class PetMark extends StatefulWidget {
  const PetMark(this.render, {super.key, this.size = 18, this.moving = true});
  final Json render;
  final double size;
  final bool moving;
  @override
  State<PetMark> createState() => _PetMarkState();
}

class _PetMarkState extends State<PetMark> with SingleTickerProviderStateMixin {
  late final _t = AnimationController(
    vsync: this,
    duration: Duration(
      milliseconds: switch (widget.render['motion']) {
        'flap' => 900,
        'run' => 700,
        'hop' => 1100,
        _ => 2200,
      },
    ),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.moving && !context.still) {
      if (!_t.isAnimating) _t.repeat();
    } else {
      _t.stop();
    }
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final glow = colorsOf([widget.render['glow']]).firstOrNull;
    final s = widget.size;
    // Uploaded in the dashboard: it moves by itself, so it is shown as it is.
    final art = widget.render['art'] as String? ?? '';
    if (art.isNotEmpty) {
      return ArtView(art, size: s * 1.15, moving: widget.moving);
    }
    final pet = Text(
      widget.render['value'] as String? ?? '🐾',
      textScaler: TextScaler.noScaling,
      style: TextStyle(fontSize: s * .82, height: 1.15),
    );
    return SizedBox.square(
      dimension: s * 1.15,
      child: AnimatedBuilder(
        animation: _t,
        child: pet,
        builder: (context, child) {
          final v = _t.value, wave = math.sin(v * math.pi * 2);
          final (dx, dy, angle, sx, sy) = switch (widget.render['motion']) {
            'hop' => (
              0.0,
              -s * .22 * math.sin(v * math.pi).abs(),
              0.0,
              1.0,
              1.0,
            ),
            'run' => (
              s * .04 * wave,
              -s * .08 * math.sin(v * math.pi * 2).abs(),
              -.06 + .06 * wave,
              1.0,
              1.0,
            ),
            'flap' => (
              0.0,
              -s * .1 * wave,
              .05 * wave,
              1.0,
              .9 + .1 * wave.abs(),
            ),
            'sway' => (s * .06 * wave, 0.0, .12 * wave, 1.0, 1.0),
            'float' => (0.0, -s * .12 * wave, .04 * wave, 1.0, 1.0),
            _ => (0.0, 0.0, 0.0, 1.0, 1.0 + .05 * wave), // breathing
          };
          return Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              if (glow != null)
                Container(
                  width: s * .9,
                  height: s * .9,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: glow.withAlpha((70 + 50 * wave.abs()).round()),
                        blurRadius: s * .45,
                      ),
                    ],
                  ),
                ),
              Transform.translate(
                offset: Offset(dx, dy),
                child: Transform.rotate(
                  angle: angle,
                  child: Transform.scale(scaleX: sx, scaleY: sy, child: child),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The short sign of a family next to a name, in its colors.
class FamilyTag extends StatelessWidget {
  const FamilyTag(this.family, {super.key});
  final Json family;
  @override
  Widget build(BuildContext context) {
    final colors = colorsOf(family['colors']);
    final jewel = colors.length > 1 ? colors[1] : const Color(0xFF33457F);
    return Container(
      margin: const EdgeInsetsDirectional.only(start: 4),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: jewel,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.firstOrNull ?? jewel, width: 1),
      ),
      child: Text(
        family['tag'] as String,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontSize: 9.5,
          height: 1.3,
          fontWeight: FontWeight.w700,
          color: readable(Colors.white, jewel),
        ),
      ),
    );
  }
}

/// A badge that the app draws as a moving jewel. It moves only where it is big enough to be looked at.
class Jewel extends StatelessWidget {
  const Jewel(this.badge, {super.key, this.size = 60, this.moving});
  final Json badge;
  final double size;
  final bool? moving;
  @override
  Widget build(BuildContext context) {
    final colors = [
      for (final c in colorsOf(badge['colors'])) c.toARGB32() & 0xFFFFFF,
    ];
    return FxPaint(
      (c, box, t) => paintBadge(
        c,
        badge['emblem'] as String,
        colors,
        box.width / 2,
        box.height / 2,
        box.width * (size > 30 ? .43 : .48),
        t,
      ),
      moving: moving ?? size >= 30,
      poster: 1.1,
      size: Size.square(size),
    );
  }
}

class BadgeChip extends StatelessWidget {
  const BadgeChip(this.badge, {super.key, this.size = 13});
  final Json badge;
  final double size;

  @override
  Widget build(BuildContext context) {
    final url = badge['imageUrl'] as String?;
    final animation = badge['animationUrl'] as String? ?? '';
    final emblem = badge['emblem'] as String? ?? '';
    final label = localName(badge, context.s.arabic);
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 4),
      child: Tooltip(
        message: label,
        child: animation.isNotEmpty
            ? Semantics(
                label: label,
                child: ArtView(animation, size: size + 5),
              )
            : emblem.isNotEmpty
            ? Semantics(
                label: label,
                child: Jewel(badge, size: size + 5),
              )
            : url != null && url.isNotEmpty
            ? CachedNetworkImage(
                imageUrl: url,
                width: size + 3,
                height: size + 3,
              )
            : Text(
                badge['icon'] as String? ?? '',
                semanticsLabel: label,
                style: TextStyle(fontSize: size),
              ),
      ),
    );
  }
}

class PersonTile extends StatelessWidget {
  const PersonTile(
    this.user, {
    super.key,
    this.role,
    this.subtitle,
    this.trailing,
    this.onTap,
  });
  final UserCard user;
  final String? subtitle, role;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
    leading: Avatar.of(user, size: 42, role: role),
    title: NameText.of(user),
    subtitle: Text(
      subtitle ?? '@${user.username}',
      textDirection: subtitle == null ? TextDirection.ltr : null,
      textAlign: subtitle == null && context.s.arabic
          ? TextAlign.right
          : TextAlign.start,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: trailing,
    onTap: onTap,
  );
}

class Section extends StatelessWidget {
  const Section(this.title, {super.key, this.action});
  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(18, 14, 10, 4),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: context.text.titleMedium?.copyWith(
                color: context.colors.dim,
              ),
            ),
          ),
        ),
        if (action != null) action!,
      ],
    ),
  );
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.message, {super.key, this.action, this.onAction});
  final String message;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: context.text.bodyMedium?.copyWith(color: context.colors.dim),
          ),
          if (action != null) ...[
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onAction, child: Text(action!)),
          ],
        ],
      ),
    ),
  );
}

class ErrorState extends StatelessWidget {
  const ErrorState(this.error, {super.key, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => EmptyState(
    errorText(context, error),
    action: context.s('retry'),
    onAction: onRetry,
  );
}

const loader = Center(
  child: Padding(
    padding: EdgeInsets.all(24),
    child: SizedBox.square(
      dimension: 24,
      child: CircularProgressIndicator(strokeWidth: 2.4),
    ),
  ),
);

String errorText(BuildContext context, Object e) => e is ApiException
    ? e.message
    : context.s.arabic
    ? 'حدث خطأ. حاول مرة أخرى.'
    : 'Something went wrong. Try again.';

void toast(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));

/// Runs a server action and shows its error. Returns whether it worked.
Future<bool> attempt(
  BuildContext context,
  Future<void> Function() action, {
  String? done,
}) async {
  try {
    await action();
    if (done != null && context.mounted) toast(context, done);
    return true;
  } catch (e) {
    if (context.mounted) toast(context, errorText(context, e));
    return false;
  }
}

/// A button that shows progress and cannot be pressed twice.
class BusyButton extends StatefulWidget {
  const BusyButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.primary = true,
    this.compact = false,
  });
  final String label;
  final Future<void> Function()? onPressed;
  final bool primary, compact;

  @override
  State<BusyButton> createState() => _BusyButtonState();
}

class _BusyButtonState extends State<BusyButton> {
  bool _busy = false;

  Future<void> _run() async {
    setState(() => _busy = true);
    await attempt(context, widget.onPressed!);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final child = _busy
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Text(widget.label);
    final onPressed = _busy || widget.onPressed == null ? null : _run;
    final size = widget.compact ? const Size(44, 34) : const Size(60, 42);
    final padding = EdgeInsets.symmetric(horizontal: widget.compact ? 12 : 18);
    final text = widget.compact ? context.text.labelMedium : null;
    return widget.primary
        ? FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: size,
              padding: padding,
              textStyle: text,
            ),
            onPressed: onPressed,
            child: child,
          )
        : OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: size,
              padding: padding,
              textStyle: text,
            ),
            onPressed: onPressed,
            child: child,
          );
  }
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String body, {
  String? action,
}) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.s('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(action ?? title),
        ),
      ],
    ),
  );
  return yes ?? false;
}

/// A bottom sheet of choices. Returns the chosen value.
Future<T?> choose<T>(
  BuildContext context,
  List<({T value, String label, IconData? icon})> options, {
  String? title,
  T? selected,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(title, style: context.text.titleLarge),
            ),
          for (final o in options)
            ListTile(
              leading: o.icon == null ? null : Icon(o.icon),
              title: Text(o.label),
              trailing: selected != null && selected == o.value
                  ? Icon(Icons.check, color: context.colors.accentText)
                  : null,
              onTap: () => Navigator.pop(context, o.value),
            ),
        ],
      ),
    ),
  ),
);

/// Asks for a line or a paragraph. null when cancelled or empty.
Future<String?> askText(
  BuildContext context,
  String title, {
  String initial = '',
  String? hint,
  int maxLength = 300,
  int maxLines = 1,
}) async {
  final controller = TextEditingController(text: initial);
  final value = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        maxLength: maxLength,
        maxLines: maxLines,
        decoration: InputDecoration(hintText: hint),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.s('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          child: Text(context.s('done')),
        ),
      ],
    ),
  );
  return value == null || value.isEmpty ? null : value;
}

/// A ground of metal or night for what deserves it: VIP, the balance, the winners.
class Precious extends StatelessWidget {
  const Precious({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.metal = false,
    this.radius = 22,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;

  /// Gold with dark writing; otherwise night blue with a gold edge.
  final bool metal;
  final double radius;

  static const ink = Color(0xFF241B08), light = Color(0xFFF8E9C4);
  static final _night = samarTheme(Brightness.dark);

  @override
  Widget build(BuildContext context) {
    final color = metal ? ink : light;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: metal
            ? SamarColors.gold
            : const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF26304F), Color(0xFF141A2B)],
              ),
        border: Border.all(
          color: metal ? const Color(0xFFFFF0C9) : const Color(0xFF8A6A32),
          width: .8,
        ),
      ),
      child: FxPaint(
        (c, box, t) {
          if (!metal) {
            paintFx(c, 'sparkle', box.width, box.height, t, power: .55);
          }
        },
        moving: !metal,
        size: Size.zero,
        child: Padding(
          padding: padding,
          // Night stays night in the day theme too, so its buttons and lines keep their contrast.
          child: Theme(
            data: metal ? Theme.of(context) : _night,
            child: Material(
              color: Colors.transparent,
              child: DefaultTextStyle.merge(
                style: TextStyle(color: color),
                child: IconTheme.merge(
                  data: IconThemeData(color: color),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Coins are always shown the same way.
class CoinText extends StatelessWidget {
  const CoinText(this.amount, {super.key, this.style});
  final int amount;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.monetization_on, size: 15, color: context.colors.warm),
      const SizedBox(width: 4),
      Text(
        context.number(amount),
        style: style ?? context.text.labelLarge,
        semanticsLabel: '${context.number(amount)} ${context.s('coins')}',
      ),
    ],
  );
}
