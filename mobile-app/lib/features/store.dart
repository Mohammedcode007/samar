import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../fx/fx.dart';
import '../shared/paged.dart';
import '../shared/widgets.dart';
import '../shared/fancy_bubble.dart';
import 'spaces_screens.dart';
import 'bubble.dart';
import 'gifts.dart';
import 'luxury.dart';

final storeHomeProvider = FutureProvider.autoDispose<Json>((ref) async {
  ref.watch(myIdProvider);
  return asJson(await cachedGet(ref, '/store/home'));
});

/// How an item will look, drawn from its store data. A kind this version does not know shows its picture.
class ProductPreview extends StatelessWidget {
  const ProductPreview(
    this.product, {
    super.key,
    this.size = 74,
    this.moving = false,
  });
  final Json product;
  final double size;

  /// Only the open product moves; a page full of moving pictures tires the eye and the battery.
  final bool moving;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final art = product['artUrl'] as String? ?? '';
    final render = {
      ...asJson(product['render'] ?? const {}),
      // An uploaded frame, entrance or name charm shows itself.
      if (art.isNotEmpty) 'art': art,
    };
    final kind = product['kind'] as String;
    final image = product['imageUrl'] as String? ?? '';
    final gradient = gradientOf(render);
    final emoji = render['value'] as String?;
    const me = 'سمر';
    final effect = render['effect'] as String?;
    Widget sign(IconData icon) =>
        Icon(icon, size: size * .42, color: const Color(0xFFF8DE9A));
    final Widget child = image.isNotEmpty
        ? Image.network(image, fit: BoxFit.cover)
        : switch (kind) {
            'frame' => Avatar(name: me, size: size * .68, frame: render),
            'name_pet' => PetMark(render, size: size * .55),
            'rank_badge' when art.isNotEmpty => ArtView(
              art,
              size: size * .95,
              moving: moving,
            ),
            'entrance' when art.isNotEmpty => ArtView(
              art,
              size: size * 1.1,
              moving: moving,
            ),
            'visit_effect' || 'profile_effect' when art.isNotEmpty => ArtView(
              art,
              size: size * .8,
              moving: moving,
            ),
            'name_color' || 'name_animation' => NameText(
              'Samar',
              style: context.text.titleLarge,
              look: Look(
                json: {
                  'items': {'name_color': render},
                },
              ),
            ),
            'name_style' => Text(
              styleName('Samar', render['style'] as String?),
              style: context.text.titleLarge,
            ),
            'message_color' => DecoratedBox(
              decoration: BoxDecoration(
                color: c.panel,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 7,
                ),
                child: Text(
                  'أهلًا بيك',
                  style: context.text.titleMedium?.copyWith(
                    color: readable(
                      colorsOf([render['color']]).firstOrNull ?? c.ink,
                      c.panel,
                    ),
                  ),
                ),
              ),
            ),
            'entry_message' => sign(Icons.campaign_outlined),
            'gif_avatar' => sign(Icons.gif_box_outlined),
            'badge' when '${product['emblem'] ?? ''}'.isNotEmpty => Jewel(
              product,
              size: size * .8,
              moving: moving,
            ),
            'badge' when product['icon'] != null => Text(
              product['icon'] as String,
              style: TextStyle(fontSize: size * .45),
            ),
            'bubble' when FancyBubble.fits(render) => FancyBubble(
              render: render,
              mine: true,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Text('أهلًا 👋', style: TextStyle(color: Colors.white)),
              ),
            ),
            'bubble' => Stack(
              clipBehavior: Clip.none,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: gradient,
                    borderRadius: BorderRadius.circular(16),
                    border: colorsOf([render['border']]).firstOrNull == null
                        ? null
                        : Border.all(
                            color: colorsOf([render['border']]).first,
                            width: 1.4,
                          ),
                  ),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Text('أهلًا', style: TextStyle(color: Colors.white)),
                  ),
                ),
                if (art.isNotEmpty)
                  PositionedDirectional(
                    top: -14,
                    end: -10,
                    child: ArtView(art, size: 26, moving: moving),
                  ),
              ],
            ),
            'room_frame' => RoomFrame(
              render,
              child: SizedBox(
                width: size * 1.3,
                height: size * .5,
                child: Center(
                  child: Text(
                    context.s.arabic ? 'غرفتي' : 'My room',
                    style: context.text.labelLarge,
                  ),
                ),
              ),
            ),
            'room_name' => RoomName(
              Space('room', {
                'name': context.s.arabic ? 'غرفتي' : 'My room',
                'nameLook': render,
              }),
              style: context.text.titleLarge,
            ),
            _ when emoji != null => Text(
              emoji,
              style: TextStyle(fontSize: size * .45),
            ),
            _ when gradient != null => SizedBox.expand(
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: gradient),
              ),
            ),
            'sticker_pack' => Icon(
              Icons.emoji_emotions_outlined,
              size: size * .45,
              color: c.accentText,
            ),
            'badge' => Icon(
              Icons.military_tech_outlined,
              size: size * .45,
              color: c.accentText,
            ),
            'publisher' => Icon(
              Icons.newspaper,
              size: size * .45,
              color: c.accentText,
            ),
            _ => Icon(
              Icons.auto_awesome,
              size: size * .45,
              color: c.accentText,
            ),
          };
    // Light effects need the night behind them, in both themes.
    final night =
        effect != null ||
        const ['entry_message', 'gif_avatar', 'frame', 'badge'].contains(kind);
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: night
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF28325A), Color(0xFF10162A)],
                )
              : LinearGradient(colors: [c.raised, c.raised]),
        ),
        child: SizedBox(
          height: size,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (effect != null) FxLoop(effect, moving: moving),
              if (kind != 'profile_effect') Center(child: child),
            ],
          ),
        ),
      ),
    );
  }
}

const _alphabets = {
  'bold': 0x1d400,
  'bold_italic': 0x1d468,
  'script': 0x1d4d0,
  'fraktur': 0x1d56c,
  'sans': 0x1d5d4,
  'mono': 0x1d670,
};

/// Preview only; the server makes the real one.
String styleName(String text, String? style) {
  final base = _alphabets[style];
  if (base == null) return text;
  return String.fromCharCodes([
    for (final c in text.runes)
      if (c >= 65 && c <= 90)
        base + c - 65
      else if (c >= 97 && c <= 122)
        base + c - 97 + 26
      else
        c,
  ]);
}

class ProductCard extends StatelessWidget {
  const ProductCard(this.product, {super.key, this.width, this.onChanged});
  final Json product;
  final double? width;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final owned = product['owned'] == true;
    return SizedBox(
      width: width,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () async {
          await showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (_) => ProductSheet(product['id'] as String),
          );
          onChanged?.call();
        },
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(17),
                  border: Border.all(
                    color: rarityColor(product['rarity'] as String?)
                        .withAlpha(product['rarity'] == 'common' ? 60 : 190),
                  ),
                ),
                child: ProductPreview(product),
              ),
              const SizedBox(height: 6),
              Text(
                localName(product, s.arabic),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.labelMedium,
              ),
              Row(
                children: [
                  if (owned)
                    Text(
                      s('owned'),
                      style: context.text.labelSmall?.copyWith(
                        color: context.colors.good,
                      ),
                    )
                  else ...[
                    Flexible(child: CoinText(product['finalPrice'] as int)),
                    if (product['onSale'] == true)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: 6),
                        child: Text(
                          context.number(product['price'] as int),
                          style: context.text.bodySmall?.copyWith(
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ProductSheet extends ConsumerStatefulWidget {
  const ProductSheet(this.id, {super.key});
  final String id;
  @override
  ConsumerState<ProductSheet> createState() => _ProductSheetState();
}

class _ProductSheetState extends ConsumerState<ProductSheet> {
  Json? _p;
  Object? _error;
  String? _message;
  String _key = newClientId();
  Api get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = asJson(await _api.get('/store/products/${widget.id}'));
      if (mounted) setState(() => _p = p);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _buy() async {
    final s = context.s;
    final p = _p!;
    if (!await confirm(
      context,
      s('buy'),
      s('confirmBuy', {
        'name': localName(p, s.arabic),
        'price': context.number(p['finalPrice'] as int),
      }),
      action: s('buy'),
    )) {
      return;
    }
    try {
      await _api.post('/store/products/${widget.id}/purchase', {
        'idempotencyKey': _key,
      });
      _key = newClientId();
      ref.invalidate(walletProvider);
      ref.invalidate(storeHomeProvider);
      await _load();
      if (mounted) {
        setState(() => _message = s('bought'));
        playFx(context, 'confetti', seconds: 3);
      }
    } catch (e) {
      if (mounted) setState(() => _message = errorText(context, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final p = _p;
    final balance =
        ref.watch(walletProvider).valueOrNull?['balance'] as int? ?? 0;
    if (p == null) {
      return SizedBox(
        height: 260,
        child: _error == null
            ? loader
            : EmptyState(errorText(context, _error!)),
      );
    }
    final price = p['finalPrice'] as int;
    final owned = p['owned'] == true && p['ownership'] == 'permanent';
    final about = localName(p, s.arabic, 'description');
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ProductPreview(p, size: 150, moving: true),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    localName(p, s.arabic),
                    style: context.text.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: s('wishlist'),
                  icon: Icon(
                    p['wished'] == true
                        ? Icons.favorite
                        : Icons.favorite_border,
                  ),
                  onPressed: () => attempt(context, () async {
                    final path = '/store/wishlist/${widget.id}';
                    p['wished'] == true
                        ? await _api.delete(path)
                        : await _api.put(path);
                    await _load();
                  }),
                ),
              ],
            ),
            Text(
              [
                s('rarity.${p['rarity']}'),
                s('ownership.${p['ownership']}', {
                  'n': context.number(p['durationDays'] as int? ?? 0),
                }),
                if (p['vipOnly'] == true) s('vipOnly'),
                if (p['stock'] != null)
                  s('left', {'n': context.number(p['stock'] as int)}),
              ].join('، '),
              style: context.text.bodySmall?.copyWith(
                color: rarityColor(p['rarity'] as String?),
              ),
            ),
            if (about.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(about),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                CoinText(price, style: context.text.titleLarge),
                const Spacer(),
                Text('${s('balance')}  ', style: context.text.bodySmall),
                CoinText(balance, style: context.text.bodySmall),
              ],
            ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_message!, textAlign: TextAlign.center),
              ),
            const SizedBox(height: 12),
            if (asJson(p['render'] ?? const {})['effect'] != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton(
                  onPressed: () =>
                      playFx(context, asJson(p['render'])['effect'] as String),
                  child: Text(s('tryIt')),
                ),
              ),
            if (owned)
              OutlinedButton(
                onPressed: () {
                  Navigator.pop(context);
                  context.push('/inventory');
                },
                child: Text(s('openInventory')),
              )
            else if (price > balance)
              FilledButton(
                onPressed: () {
                  Navigator.pop(context);
                  context.push('/wallet');
                },
                child: Text(s('needCoins')),
              )
            else
              BusyButton(label: s('buy'), onPressed: _buy),
          ],
        ),
      ),
    );
  }
}

class StoreScreen extends ConsumerWidget {
  const StoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final home = ref.watch(storeHomeProvider);
    final balance =
        ref.watch(walletProvider).valueOrNull?['balance'] as int? ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: Text(s('store')),
        actions: [
          InkWell(
            onTap: () => context.push('/wallet'),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: CoinText(balance),
            ),
          ),
          IconButton(
            tooltip: s('search'),
            icon: const Icon(Icons.search),
            onPressed: () => context.push('/store/products'),
          ),
        ],
      ),
      body: home.when(
        skipLoadingOnRefresh: true,
        loading: () => loader,
        error: (e, _) =>
            ErrorState(e, onRetry: () => ref.invalidate(storeHomeProvider)),
        data: (data) => RefreshIndicator(
          onRefresh: () => ref.refresh(storeHomeProvider.future),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
                child: Precious(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s('storeTitle'),
                              style: context.text.titleLarge?.copyWith(
                                color: Precious.light,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              s('storeBody'),
                              style: context.text.bodySmall?.copyWith(
                                color: Precious.light.withAlpha(190),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                FilledButton(
                                  onPressed: () => context.push('/vip'),
                                  child: Text(s('becomeVip')),
                                ),
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Precious.light,
                                  ),
                                  onPressed: () => context.push('/leaderboard'),
                                  child: Text(s('leaderboard')),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(
                        width: 84,
                        height: 96,
                        child: FxLoop('crown'),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                height: 46,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    for (final (icon, label, route) in const [
                      (Icons.monetization_on_outlined, 'coins', '/wallet'),
                      (Icons.workspace_premium_outlined, 'vip', '/vip'),
                      (Icons.inventory_2_outlined, 'inventory', '/inventory'),
                      (
                        Icons.campaign_outlined,
                        'entryMessage',
                        '/entry-message',
                      ),
                      (Icons.favorite_border, 'wishlist', '/store/wishlist'),
                      (Icons.receipt_long, 'purchases', '/purchases'),
                    ])
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: ActionChip(
                          avatar: Icon(icon, size: 18),
                          label: Text(s(label)),
                          onPressed: () => context.push(route),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final c in mapList(data['categories'], (j) => j))
                      ActionChip(
                        label: Text('${c['icon']} ${localName(c, s.arabic)}'),
                        onPressed: () => context.push(
                          '/store/products?category=${c['key']}',
                        ),
                      ),
                  ],
                ),
              ),
              for (final section in mapList(data['sections'], (j) => j)) ...[
                Section(s('store.${section['key']}')),
                SizedBox(
                  height:
                      140 *
                      MediaQuery.textScalerOf(context)
                          .scale(1.0)
                          .clamp(1.0, 1.3)
                          .toDouble(),
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    children: [
                      for (final (i, p) in mapList(
                        section['items'],
                        (j) => j,
                      ).indexed)
                        Appear(index: i, child: ProductCard(p, width: 108)),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key, this.category, this.wishlist = false});
  final String? category;
  final bool wishlist;
  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  String _q = '';
  String? _rarity;
  int _version = 0;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Scaffold(
      appBar: AppBar(
        title: widget.wishlist
            ? Text(s('wishlist'))
            : TextField(
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(hintText: s('searchStore')),
                onSubmitted: (v) => setState(() => _q = v.trim()),
              ),
        actions: [
          IconButton(
            tooltip: s('filter'),
            icon: Icon(_rarity == null ? Icons.filter_list : Icons.filter_alt),
            onPressed: () async {
              final pick = await choose<String>(context, [
                (value: '', label: s('all'), icon: null),
                for (final r in const [
                  'common',
                  'uncommon',
                  'rare',
                  'epic',
                  'legendary',
                  'mythic',
                ])
                  (value: r, label: s('rarity.$r'), icon: null),
              ], selected: _rarity ?? '');
              if (pick != null) {
                setState(() => _rarity = pick.isEmpty ? null : pick);
              }
            },
          ),
        ],
      ),
      body: PagedList<Json>(
        key: ValueKey(_version),
        path: '/store/products',
        query: {
          if (_q.isNotEmpty) 'q': _q,
          if (widget.category != null) 'category': widget.category,
          if (_rarity != null) 'rarity': _rarity,
          if (widget.wishlist) 'wishlist': 'true',
        },
        columns: 3,
        parse: (j) => j,
        empty: s(widget.wishlist ? 'noWishes' : 'noResults'),
        builder: (context, p, _) => Padding(
          padding: const EdgeInsets.all(2),
          child: ProductCard(p, onChanged: () => setState(() => _version++)),
        ),
      ),
    );
  }
}

class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key, this.chatId});

  /// When set, items are worn in this conversation only.
  final String? chatId;
  @override
  ConsumerState<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends ConsumerState<InventoryScreen> {
  static const _chatKinds = ['chat_theme', 'wallpaper', 'bubble'];
  static const _notWorn = [
    'badge',
    'sticker_pack',
    'reaction_pack',
    'publisher',
  ];
  int _version = 0;

  String get _scope =>
      widget.chatId == null ? 'global' : 'chat:${widget.chatId}';

  Future<void> _toggle(Json item, bool on) async {
    final s = context.s;
    final api = ref.read(apiProvider);
    final path = '/store/inventory/${item['id']}/equip';
    final product = asJson(item['product']);
    final kind = product['kind'] as String;
    if (kind.startsWith('room_') && !on) return _room(item, kind);
    if (kind == 'entry_message' || kind == 'gif_avatar') {
      await context.push(
        kind == 'gif_avatar' ? '/edit-profile' : '/entry-message',
      );
      return;
    }
    await attempt(context, () async {
      if (on) {
        await api.call(
          'DELETE',
          path,
          query: {if (widget.chatId != null) 'conversationId': widget.chatId},
        );
        if (mounted) toast(context, s('stoppedUsing'));
      } else if (kind == 'name_style') {
        final text = await askText(context, s('englishName'), maxLength: 30);
        if (text == null) return;
        try {
          await api.put(path, {'text': text});
        } on ApiException catch (e) {
          // The server shows the result first; nothing changes before the person agrees.
          if (e.code != 'CONFIRM_REQUIRED' || !mounted) rethrow;
          final yes = await confirm(
            context,
            '${e.details?['preview']}',
            s('nameStyleBody'),
            action: s('wear'),
          );
          if (!yes) return;
          await api.put(path, {'text': text, 'confirm': true});
        }
      } else {
        await api.put(path, {
          if (widget.chatId != null) 'conversationId': widget.chatId,
        });
      }
      refreshMyLook(ref);
      if (mounted) setState(() => _version++);
    });
  }

  Future<void> _room(Json item, String kind) async {
    final page = asJson(await ref.read(apiProvider).get('/rooms/mine'));
    final mine = mapList(
      page['items'],
      (j) => Space('room', j),
    ).where((r) => r.can('editInfo')).toList();
    if (!mounted) return;
    if (mine.isEmpty) return toast(context, context.s('noOwnRoom'));
    final id = await choose<String>(context, [
      for (final r in mine) (value: r.id, label: r.name, icon: null),
    ], title: context.s('chooseRoom'));
    if (id != null && mounted) {
      await attempt(
        context,
        () => ref.read(apiProvider).put('/rooms/$id/theme', {
          'slot': kind.substring('room_'.length),
          'itemId': item['id'],
        }),
        done: context.s('saved'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Scaffold(
      appBar: AppBar(
        title: Text(s(widget.chatId == null ? 'inventory' : 'chatLook')),
      ),
      body: PagedList<Json>(
        key: ValueKey(_version),
        path: '/store/inventory',
        query: const {'limit': 50},
        parse: (j) => j,
        empty: s('noItems'),
        emptyAction: s('store'),
        onEmptyAction: () => context.go('/store'),
        builder: (context, item, _) {
          final p = asJson(item['product']);
          final kind = p['kind'] as String;
          if (widget.chatId != null && !_chatKinds.contains(kind)) {
            return const SizedBox.shrink();
          }
          final worn = item['equipped'] as List;
          // In my items, "in use" means anywhere: everywhere, in one chat, or in a room.
          final on = widget.chatId == null
              ? worn.isNotEmpty
              : worn.contains(_scope);
          final ends = item['expiresAt'] as String?;
          return ListTile(
            leading: SizedBox(width: 64, child: ProductPreview(p, size: 52)),
            title: Text(localName(p, s.arabic)),
            subtitle: Text(
              ends == null
                  ? p['ownership'] == 'consumable'
                        ? '×${context.number(item['quantity'] as int)}'
                        : s('ownership.permanent')
                  : s('endsOn', {
                      'time': context.day(DateTime.parse(ends).toLocal()),
                    }),
            ),
            trailing: _notWorn.contains(kind)
                ? null
                : BusyButton(
                    compact: true,
                    primary: !on,
                    label: s(
                      const ['entry_message', 'gif_avatar'].contains(kind)
                          ? 'useIt'
                          : on
                          ? 'takeOff'
                          : 'wear',
                    ),
                    onPressed: () => _toggle(item, on),
                  ),
          );
        },
      ),
    );
  }
}

/// Real money. The phone only starts the purchase and hands the receipt to the server; coins appear
/// when the server has checked it with Google or Apple.
class Billing {
  Billing(this._api, this._onDone) {
    _sub = InAppPurchase.instance.purchaseStream.listen(
      _handle,
      onError: (Object _) {},
    );
  }
  final Api _api;
  final void Function(Object? error) _onDone;
  late final StreamSubscription<List<PurchaseDetails>> _sub;

  Future<void> _handle(List<PurchaseDetails> list) async {
    for (final p in list) {
      if (p.status == PurchaseStatus.error)
        _onDone(p.error?.message ?? 'error');
      if (p.status == PurchaseStatus.purchased ||
          p.status == PurchaseStatus.restored) {
        try {
          final proof = p.verificationData.serverVerificationData;
          if (Platform.isIOS) {
            await _api.post('/payments/apple/verify', {
              'signedTransaction': proof,
            });
          } else {
            await _api.post('/payments/google/verify', {
              'sku': p.productID,
              'purchaseToken': proof,
              'subscription': p.productID.startsWith('sub_'),
            });
          }
          _onDone(null);
        } catch (e) {
          _onDone(e);
          // Not completed: the store offers this purchase again the next time the app opens.
          continue;
        }
      }
      if (p.pendingCompletePurchase) {
        await InAppPurchase.instance.completePurchase(p);
      }
    }
  }

  Future<void> buy(String sku, String account) async {
    final store = InAppPurchase.instance;
    final found = await store.isAvailable()
        ? await store.queryProductDetails({sku})
        : null;
    final product = found?.productDetails.firstOrNull;
    if (product == null) {
      throw ApiException(
        'STORE',
        _api.lang == 'ar'
            ? 'هذه الباقة غير متاحة في متجر هاتفك بعد.'
            : 'This package is not available in your phone store yet.',
        status: 400,
      );
    }
    final param = PurchaseParam(
      productDetails: product,
      applicationUserName: account,
    );
    // The server consumes it after adding the coins, so a lost answer cannot lose a purchase.
    await store.buyConsumable(
      purchaseParam: param,
      autoConsume: Platform.isIOS,
    );
  }

  void dispose() => _sub.cancel();
}

class WalletScreen extends ConsumerStatefulWidget {
  const WalletScreen({super.key});
  @override
  ConsumerState<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends ConsumerState<WalletScreen> {
  late final Billing _billing = Billing(ref.read(apiProvider), (error) {
    if (!mounted) return;
    ref.invalidate(walletProvider);
    toast(
      context,
      error == null
          ? context.s('coinsAdded')
          : error is String
          ? error
          : errorText(context, error),
    );
  });
  late final Future<dynamic> _packages = ref
      .read(apiProvider)
      .get('/payments/packages');

  @override
  void initState() {
    super.initState();
    _billing; // starts listening now, for purchases left from the last time
  }

  @override
  void dispose() {
    _billing.dispose();
    super.dispose();
  }

  Future<void> _buy(Json pack, Json info) async {
    final methods = asJson(info['methods']);
    final phone = Platform.isIOS ? methods['apple'] : methods['google'];
    final sku =
        pack[Platform.isIOS ? 'skuApple' : 'skuGoogle'] as String? ?? '';
    if (phone == true && sku.isNotEmpty) {
      await _billing.buy(sku, info['accountToken'] as String);
      return;
    }
    if (methods['web'] == true) {
      final order = asJson(
        await ref.read(apiProvider).post('/payments/web/orders', {
          'packageId': pack['id'],
        }),
      );
      if (mounted) await openLink(context, order['checkoutUrl'] as String);
      return;
    }
    throw ApiException('STORE', context.s('paymentsOff'), status: 400);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final wallet = ref.watch(walletProvider).valueOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(s('wallet'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Precious(
              padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 16),
              child: Column(
                children: [
                  CoinText(
                    wallet?['balance'] as int? ?? 0,
                    style: context.text.displayLarge?.copyWith(
                      color: Precious.light,
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (wallet != null)
                    Text(
                      s('walletSplit', {
                        'a': context.number(wallet['purchased'] as int? ?? 0),
                        'b': context.number(wallet['promo'] as int? ?? 0),
                      }),
                      textAlign: TextAlign.center,
                      style: context.text.bodySmall?.copyWith(
                        color: Precious.light.withAlpha(180),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const DailyGift(),
          if (wallet?['frozen'] == true)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                s('walletFrozen'),
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Section(s('buyCoins')),
          FutureBuilder<dynamic>(
            future: _packages,
            builder: (context, snap) {
              if (snap.hasError) {
                return EmptyState(errorText(context, snap.error!));
              }
              if (!snap.hasData) return loader;
              final info = asJson(snap.data);
              return Column(
                children: [
                  for (final p in mapList(info['items'], (j) => j))
                    ListTile(
                      leading: Icon(
                        Icons.monetization_on,
                        color: context.colors.warm,
                      ),
                      title: Text(
                        s('coinsN', {'n': context.number(p['coins'] as int)}),
                      ),
                      subtitle: (p['bonus'] as int) > 0
                          ? Text(
                              s('bonus', {
                                'n': context.number(p['bonus'] as int),
                              }),
                            )
                          : null,
                      trailing: BusyButton(
                        compact: true,
                        label:
                            '${context.number((p['priceMinor'] as int) ~/ 100)} ${p['currency']}',
                        onPressed: () => _buy(p, info),
                      ),
                    ),
                ],
              );
            },
          ),
          Section(s('transactions')),
          SizedBox(
            height: 420,
            child: PagedList<Json>(
              path: '/wallet/transactions',
              parse: (j) => j,
              empty: s('noTransactions'),
              builder: (context, t, _) {
                final amount = t['amount'] as int;
                return ListTile(
                  title: Text(s('ledger.${t['type']}')),
                  subtitle: Text(
                    context.when(
                      DateTime.parse(t['createdAt'] as String).toLocal(),
                    ),
                  ),
                  trailing: Text(
                    '${amount > 0 ? '+' : ''}${context.number(amount)}',
                    textDirection: TextDirection.ltr,
                    style: context.text.titleMedium?.copyWith(
                      color: amount > 0 ? context.colors.good : null,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class PurchasesScreen extends StatelessWidget {
  const PurchasesScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.s('purchases'))),
    body: PagedList<Json>(
      path: '/store/purchases',
      parse: (j) => j,
      empty: context.s('noTransactions'),
      builder: (context, p, _) => ListTile(
        title: Text(localName(p, context.s.arabic)),
        subtitle: Text(
          context.when(DateTime.parse(p['createdAt'] as String).toLocal()),
        ),
        trailing: CoinText(p['price'] as int),
      ),
    ),
  );
}

class VipScreen extends ConsumerStatefulWidget {
  const VipScreen({super.key});
  @override
  ConsumerState<VipScreen> createState() => _VipScreenState();
}

class _VipScreenState extends ConsumerState<VipScreen> {
  late Future<dynamic> _data = _load();
  final _keys = <String, String>{};
  Future<dynamic> _load() => ref.read(apiProvider).get('/subscription');
  void _again() {
    ref.invalidate(walletProvider);
    refreshMyLook(ref);
    setState(() => _data = _load());
  }

  Future<void> _subscribe(Json plan) async {
    final s = context.s;
    final id = plan['id'] as String;
    final renew = await choose<bool>(context, [
      (value: true, label: s('autoRenew'), icon: Icons.autorenew),
      (value: false, label: s('oncePeriod'), icon: Icons.looks_one_outlined),
    ], title: localName(plan, s.arabic));
    if (renew == null) return;
    await ref.read(apiProvider).post('/subscription', {
      'planId': id,
      'autoRenew': renew,
      'idempotencyKey': _keys[id] ??= newClientId(),
    });
    _keys.remove(id);
    if (mounted) _again();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Scaffold(
      appBar: AppBar(title: Text(s('vip'))),
      body: FutureBuilder<dynamic>(
        future: _data,
        builder: (context, snap) {
          if (snap.hasError) return ErrorState(snap.error!, onRetry: _again);
          if (!snap.hasData) return loader;
          final data = asJson(snap.data);
          final now = data['current'] == null ? null : asJson(data['current']);
          final active = now != null && now['status'] != 'expired';
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (active)
                Precious(
                  padding: EdgeInsets.zero,
                  metal: true,
                  child: ListTile(
                    textColor: Precious.ink,
                    iconColor: Precious.ink,
                    leading: const Icon(Icons.workspace_premium, size: 30),
                    title: Text(localName(now, s.arabic)),
                    subtitle: Text(
                      s(now['status'] == 'grace' ? 'graceUntil' : 'endsOn', {
                        'time': context.day(
                          DateTime.parse(
                            (now['status'] == 'grace'
                                    ? now['graceUntil']
                                    : now['expiresAt'])
                                as String,
                          ).toLocal(),
                        ),
                      }),
                    ),
                    trailing:
                        now['autoRenew'] == true && now['source'] == 'coins'
                        ? BusyButton(
                            compact: true,
                            primary: false,
                            label: s('stopRenew'),
                            onPressed: () async {
                              await ref
                                  .read(apiProvider)
                                  .post('/subscription/cancel');
                              _again();
                            },
                          )
                        : null,
                  ),
                ),
              if (active)
                Panel(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.campaign_outlined),
                      title: Text(s('entryMessage')),
                      subtitle: Text(s('entryMessageBody')),
                      onTap: () => context.push('/entry-message'),
                    ),
                  ],
                ),
              for (final (i, p) in mapList(data['plans'], (j) => j).indexed)
                Appear(
                  index: i,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Precious(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  localName(p, s.arabic),
                                  style: context.text.titleLarge?.copyWith(
                                    color: Precious.light,
                                  ),
                                ),
                              ),
                              CoinText(
                                p['price'] as int,
                                style: context.text.labelLarge?.copyWith(
                                  color: Precious.light,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            s('perDays', {
                              'n': context.number(p['days'] as int),
                            }),
                            style: context.text.bodySmall?.copyWith(
                              color: Precious.light.withAlpha(180),
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final line in [
                            s('benefitEntry'),
                            ...asJson(p['benefits'])[s.arabic
                                    ? 'textAr'
                                    : 'textEn']
                                as List,
                          ])
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                children: [
                                  const Icon(Icons.auto_awesome, size: 15),
                                  const SizedBox(width: 8),
                                  Expanded(child: Text('$line')),
                                ],
                              ),
                            ),
                          const SizedBox(height: 12),
                          BusyButton(
                            label: s(
                              active && now['planId'] == p['id']
                                  ? 'extend'
                                  : 'subscribe',
                            ),
                            onPressed: () => _subscribe(p),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
