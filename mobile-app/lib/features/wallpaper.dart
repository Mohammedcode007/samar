import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../core/settings.dart';
import '../core/store.dart';
import '../shared/widgets.dart';

/// My own background for a chat: a photo from the phone or a ready color. It stays on this phone and
/// nobody else sees it. `*` is the background of every chat that has none of its own.
class Wallpapers extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() {
    final saved = ref
        .read(storeProvider)
        .read<Map<String, dynamic>>('wallpapers');
    return {for (final e in (saved ?? const {}).entries) e.key: '${e.value}'};
  }

  void set(String chatId, String? value) {
    final next = {...state};
    if (value == null) {
      next.remove(chatId);
    } else {
      next[chatId] = value;
    }
    ref.read(storeProvider).write('wallpapers', next);
    state = next;
  }

  String? of(String chatId) => state[chatId] ?? state['*'];
}

final wallpapersProvider = NotifierProvider<Wallpapers, Map<String, String>>(
  Wallpapers.new,
);

/// Ready backgrounds: two colors each.
const wallColors = <String, (Color, Color)>{
  'night': (Color(0xFF1B1035), Color(0xFF3A1C5C)),
  'rose': (Color(0xFFFFD1E0), Color(0xFFFFF0F5)),
  'sea': (Color(0xFF0F3B5F), Color(0xFF1F7A8C)),
  'mint': (Color(0xFFD4F5E9), Color(0xFFF2FFF9)),
  'sunset': (Color(0xFFFF9A62), Color(0xFFB0247A)),
  'sand': (Color(0xFFF6E7C8), Color(0xFFFFF8EA)),
  'forest': (Color(0xFF173B2B), Color(0xFF2E6B4F)),
  'violet': (Color(0xFF6A3DE8), Color(0xFFE0399B)),
};

/// The decoration of a chat with my background, or null to keep the chat's own look.
BoxDecoration? wallDecoration(String? value) {
  if (value == null) return null;
  if (value.startsWith('file:')) {
    final file = File(value.substring(5));
    if (!file.existsSync()) return null;
    return BoxDecoration(
      image: DecorationImage(
        image: FileImage(file),
        fit: BoxFit.cover,
        colorFilter: ColorFilter.mode(
          Colors.black.withValues(alpha: .18),
          BlendMode.darken,
        ),
      ),
    );
  }
  final pair = wallColors[value.replaceFirst('color:', '')];
  if (pair == null) return null;
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [pair.$1, pair.$2],
    ),
  );
}

/// The sheet: a photo, a ready color, for this chat or for all, or back to the default.
Future<void> pickWallpaper(
  BuildContext context,
  WidgetRef ref,
  String chatId,
) => showModalBottomSheet<void>(
  context: context,
  builder: (sheet) {
    final s = sheet.s;
    final walls = ref.read(wallpapersProvider.notifier);
    Future<void> photo(bool all) async {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1440,
        maxHeight: 2560,
        imageQuality: 85,
      );
      if (file == null) return;
      final dir = await getApplicationDocumentsDirectory();
      final key = all ? 'all' : chatId;
      final copy = await File(file.path).copy(
        '${dir.path}/wall_${key}_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      walls.set(all ? '*' : chatId, 'file:${copy.path}');
      if (sheet.mounted) Navigator.pop(sheet);
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(s('wall.title'), style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(s('wall.private'), style: Theme.of(sheet).textTheme.bodySmall),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final e in wallColors.entries)
                  GestureDetector(
                    onTap: () {
                      walls.set(chatId, 'color:${e.key}');
                      Navigator.pop(sheet);
                    },
                    child: Container(
                      width: 54,
                      height: 80,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white24),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [e.value.$1, e.value.$2],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(s('wall.photo')),
              onTap: () => attempt(sheet, () => photo(false)),
            ),
            ListTile(
              leading: const Icon(Icons.collections_outlined),
              title: Text(s('wall.photoAll')),
              onTap: () => attempt(sheet, () => photo(true)),
            ),
            ListTile(
              leading: const Icon(Icons.restart_alt),
              title: Text(s('wall.reset')),
              onTap: () {
                walls.set(chatId, null);
                Navigator.pop(sheet);
              },
            ),
          ],
        ),
      ),
    );
  },
);
