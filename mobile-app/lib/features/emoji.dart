import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings.dart';
import '../core/store.dart';
import '../core/theme.dart';

/// Emojis to pick from, by kind. The phone draws them, so they are always sharp and up to date.
const emojiGroups = <(IconData, String)>[
  (
    Icons.emoji_emotions_outlined,
    '😀 😃 😄 😁 😆 🥹 😅 😂 🤣 🥲 ☺️ 😊 😇 🙂 🙃 😉 😌 😍 🥰 😘 😗 😙 😚 😋 😛 😝 😜 🤪 🤨 🧐 🤓 😎 🥸 🤩 🥳 😏 😒 😞 😔 😟 😕 🙁 ☹️ 😣 😖 😫 😩 🥺 😢 😭 😤 😠 😡 🤬 🤯 😳 🥵 🥶 😱 😨 😰 😥 😓 🫣 🤗 🫡 🤔 🫢 🤭 🤫 🤥 😶 😐 😑 😬 🫠 🙄 😯 😦 😧 😮 😲 🥱 😴 🤤 😪 😵 🤐 🥴 🤢 🤮 🤧 😷 🤒 🤕 🤑 🤠 😈 👿 👻 💀 👽 🤖 🎃 😺 😸 😹 😻 😼 😽 🙀 😿 😾',
  ),
  (
    Icons.favorite_border,
    '❤️ 🧡 💛 💚 💙 💜 🖤 🤍 🤎 💔 ❤️‍🔥 ❤️‍🩹 ❣️ 💕 💞 💓 💗 💖 💘 💝 💟 💌 💋 🌹 🥀 💐 🌸 🌷 💍 💎 👑 ✨ 🌟 ⭐ 💫 🔥 🎉 🎊 🎁 🎈',
  ),
  (
    Icons.waving_hand_outlined,
    '👋 🤚 🖐️ ✋ 🖖 👌 🤌 🤏 ✌️ 🤞 🫰 🤟 🤘 🤙 👈 👉 👆 👇 ☝️ 👍 👎 ✊ 👊 🤛 🤜 👏 🙌 🫶 👐 🤲 🤝 🙏 ✍️ 💪 🦾 👀 👁️ 👅 👄 🫦 💁 🙋 🙇 🤦 🤷 💃 🕺 👯',
  ),
  (
    Icons.pets_outlined,
    '🐶 🐱 🐭 🐹 🐰 🦊 🐻 🐼 🐨 🐯 🦁 🐮 🐷 🐸 🐵 🙈 🙉 🙊 🐔 🐧 🐦 🐤 🦆 🦅 🦉 🦇 🐺 🐗 🐴 🦄 🐝 🦋 🐌 🐞 🐢 🐍 🦎 🦖 🐙 🦑 🦀 🐠 🐬 🐳 🦈 🐊 🐅 🐆 🦓 🐘 🦒 🐪 🦘 🐎 🦚 🦜 🦢 🦩 🕊️ 🐉 🌵 🌲 🌴 🍀 🌻 🌙 ☀️ ⛅ 🌈 ❄️ 🌊',
  ),
  (
    Icons.restaurant_outlined,
    '🍏 🍎 🍐 🍊 🍋 🍌 🍉 🍇 🍓 🫐 🍒 🍑 🥭 🍍 🥥 🥝 🍅 🥑 🌽 🥕 🧄 🥐 🍞 🧀 🥚 🍳 🥞 🍗 🍖 🌭 🍔 🍟 🍕 🥪 🌮 🌯 🥙 🧆 🍝 🍜 🍲 🍛 🍣 🍱 🍤 🍚 🍰 🎂 🧁 🍫 🍬 🍭 🍩 🍪 🍿 ☕ 🍵 🧃 🥤 🧋 🍹 🧉',
  ),
  (
    Icons.sports_soccer_outlined,
    '⚽ 🏀 🏈 ⚾ 🎾 🏐 🏉 🎱 🏓 🏸 🥊 🥋 ⛳ 🏆 🥇 🥈 🥉 🏅 🎖️ 🎯 🎮 🕹️ 🎲 ♟️ 🧩 🎤 🎧 🎼 🎹 🥁 🎷 🎺 🎸 🎻 🎬 🎨 🚗 🏎️ 🚓 🚑 🚒 🏍️ 🚲 ✈️ 🚀 🛸 🚁 ⛵ 🏖️ 🏕️ 🕌 🕋 🏠 🌃 🎆',
  ),
  (
    Icons.lightbulb_outline,
    '📱 💻 ⌚ 📷 🎥 📺 📻 ⏰ 💡 🔦 🕯️ 💸 💵 💰 💳 🪙 ⚙️ 🔧 🔨 🧲 🔫 💣 🔮 💊 🩺 🧸 🎀 🛍️ 📚 📖 ✏️ 📌 📎 ✂️ 🔒 🔑 🗝️ ⚡ 💯 ✅ ❌ ❓ ❗ 💤 🎵 🎶 ➕ ➖ ♥️ ♦️ ♣️ ♠️ 🆗 🆒 🆕 🔝',
  ),
  (
    Icons.flag_outlined,
    '🇪🇬 🇸🇦 🇦🇪 🇰🇼 🇶🇦 🇧🇭 🇴🇲 🇯🇴 🇵🇸 🇱🇧 🇸🇾 🇮🇶 🇾🇪 🇸🇩 🇱🇾 🇹🇳 🇩🇿 🇲🇦 🇲🇷 🇹🇷 🇺🇸 🇬🇧 🇫🇷 🇩🇪 🇮🇹 🇪🇸 🏳️ 🏴 🏁',
  ),
];

/// The emojis I sent lately come first, up to 24, kept on this phone.
class RecentEmojis extends Notifier<List<String>> {
  @override
  List<String> build() => [
    for (final e
        in ref.read(storeProvider).read<List<dynamic>>('recentEmojis') ??
            const [])
      '$e',
  ];

  void use(String emoji) {
    final next = [emoji, ...state.where((e) => e != emoji)].take(24).toList();
    ref.read(storeProvider).write('recentEmojis', next);
    state = next;
  }
}

final recentEmojisProvider = NotifierProvider<RecentEmojis, List<String>>(
  RecentEmojis.new,
);

/// A panel of emojis in tabs, in place of the keyboard. A tap writes one where the cursor stands.
class EmojiPanel extends ConsumerStatefulWidget {
  const EmojiPanel({super.key, required this.onPick, this.height = 280});
  final ValueChanged<String> onPick;
  final double height;
  @override
  ConsumerState<EmojiPanel> createState() => _EmojiPanelState();
}

class _EmojiPanelState extends ConsumerState<EmojiPanel> {
  late int _tab = ref.read(recentEmojisProvider).isEmpty ? 1 : 0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final recent = ref.watch(recentEmojisProvider);
    final lists = [recent, for (final (_, all) in emojiGroups) all.split(' ')];
    final icons = [Icons.history, for (final (icon, _) in emojiGroups) icon];
    final shown = lists[_tab];
    return SizedBox(
      height: widget.height,
      child: Column(
        children: [
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              children: [
                for (final (i, icon) in icons.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: IconButton(
                      isSelected: i == _tab,
                      icon: Icon(icon, size: 21),
                      color: i == _tab ? c.accentText : c.dim,
                      style: IconButton.styleFrom(
                        backgroundColor: i == _tab ? c.mine : null,
                      ),
                      onPressed: () => setState(() => _tab = i),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: shown.isEmpty
                ? Center(
                    child: Text(
                      context.s('noRecentEmojis'),
                      style: context.text.bodySmall,
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(6),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 46,
                        ),
                    itemCount: shown.length,
                    itemBuilder: (_, i) => InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        ref.read(recentEmojisProvider.notifier).use(shown[i]);
                        widget.onPick(shown[i]);
                      },
                      child: Center(
                        child: Text(
                          shown[i],
                          textScaler: TextScaler.noScaling,
                          style: const TextStyle(fontSize: 27, height: 1.2),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

final _pictograph = RegExp(
  r'^(?:\p{Extended_Pictographic}|\p{Regional_Indicator})',
  unicode: true,
);

/// How many emojis a message is made of, when it is nothing else: 1 to 3. Otherwise 0.
int emojiOnly(String text) {
  final t = text.trim();
  if (t.isEmpty) return 0;
  final parts = t.characters.where((g) => g.trim().isNotEmpty).toList();
  if (parts.length > 3) return 0;
  return parts.every(_pictograph.hasMatch) ? parts.length : 0;
}

/// A message that is only emojis, written big. One emoji alone comes alive: a heart beats, a face laughs
/// and turns its head, anything else jumps; two or three stand still.
class BigEmoji extends StatefulWidget {
  const BigEmoji(this.text, {super.key, this.moving = true});
  final String text;
  final bool moving;
  @override
  State<BigEmoji> createState() => _BigEmojiState();
}

class _BigEmojiState extends State<BigEmoji>
    with SingleTickerProviderStateMixin {
  late final _t = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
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

  static const _hearts = '❤️🧡💛💚💙💜🖤🤍🤎💖💗💓💞💕💘💝❤️‍🔥♥️';

  @override
  Widget build(BuildContext context) {
    final one = widget.moving;
    final text = Text(
      widget.text.trim(),
      textScaler: TextScaler.noScaling,
      style: TextStyle(fontSize: one ? 64 : 46, height: 1.15),
    );
    if (!one) return text;
    final heart = _hearts.contains(widget.text.trim());
    final face = RegExp(
      r'[\u{1F600}-\u{1F64F}\u{1F910}-\u{1F92F}\u{1F970}-\u{1F97A}]',
      unicode: true,
    ).hasMatch(widget.text);
    return AnimatedBuilder(
      animation: _t,
      child: text,
      builder: (context, child) {
        final v = _t.value;
        final wave = math.sin(v * math.pi * 2);
        if (heart) {
          // Two beats, then rest.
          final beat = v < .15
              ? math.sin(v / .15 * math.pi)
              : v < .32
              ? .7 * math.sin((v - .17) / .15 * math.pi).clamp(0, 1)
              : 0.0;
          return Transform.scale(scale: 1 + .18 * beat, child: child);
        }
        if (face) {
          return Transform.rotate(
            angle: .16 * wave,
            child: Transform.scale(
              scale: 1 + .06 * math.sin(v * math.pi * 4).abs(),
              child: child,
            ),
          );
        }
        final hop = math.sin(v * math.pi).abs();
        return Transform.translate(offset: Offset(0, -14 * hop), child: child);
      },
    );
  }
}
