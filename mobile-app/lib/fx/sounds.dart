import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/store.dart';

/// Gift sounds: on unless the person turned them off. Kept on this phone only.
class GiftSounds extends Notifier<bool> {
  @override
  bool build() => ref.read(storeProvider).read<bool>('giftSounds') ?? true;

  void set(bool on) {
    ref.read(storeProvider).write('giftSounds', on);
    state = on;
    if (!on) GiftAudio.stop();
  }
}

final giftSoundsProvider = NotifierProvider<GiftSounds, bool>(GiftSounds.new);

/// Every sound name the app has a file for, in assets/sounds/<name>.m4a.
const giftSoundNames = {
  'quack', 'boing', 'meow', 'bark', 'giggle', 'squeak', 'chime', 'laugh', //
  'ribbit', 'baa', 'cluck', 'gallop', 'hoot', 'roar', 'growl', 'whoosh', //
  'howl', 'splash', 'snap', 'screech', 'trumpet', 'engine', 'horn', //
  'siren', 'bell', 'choo', 'jet', 'heli', 'rocket', //
};

/// The sounds for messages and other notices. Names match TONES on the server.
const messageTones = ['pop', 'bubble', 'ding', 'chirp', 'drop'];
const noticeTones = ['chime', 'bell', 'harp', 'rise', 'soft'];

/// The Android channel that carries a sound: the server names the same one in each push.
String toneChannel(String? tone) => 'samar_${tone ?? 'default'}';

/// Short sounds inside the app when something arrives, on their own player so they never cut a gift.
abstract final class ToneAudio {
  static AudioPlayer? _player;
  static DateTime _last = DateTime(0);

  static Future<void> play(String? tone) async {
    if (tone == null ||
        !(messageTones.contains(tone) || noticeTones.contains(tone)))
      return;
    // Many messages at once make one sound, not a burst.
    final now = DateTime.now();
    if (now.difference(_last) < const Duration(milliseconds: 1200)) return;
    _last = now;
    try {
      final player = _player ??= AudioPlayer(playerId: 'tones')
        ..setAudioContext(
          AudioContext(
            android: const AudioContextAndroid(
              audioFocus: AndroidAudioFocus.none,
              contentType: AndroidContentType.sonification,
              usageType: AndroidUsageType.notification,
            ),
            iOS: AudioContextIOS(
              category: AVAudioSessionCategory.playAndRecord,
              options: const {
                AVAudioSessionOptions.mixWithOthers,
                AVAudioSessionOptions.defaultToSpeaker,
                AVAudioSessionOptions.allowBluetooth,
              },
            ),
          ),
        ).ignore();
      await player.stop();
      await player.play(AssetSource('sounds/tones/$tone.m4a'), volume: .8);
    } catch (e) {
      debugPrint('tone $tone: $e');
    }
  }
}

/// One short sound at a time. It mixes with the room's voices and never takes the speaker from them.
abstract final class GiftAudio {
  static AudioPlayer? _player;

  static AudioPlayer _ready() {
    final player = _player;
    if (player != null) return player;
    final made = AudioPlayer(playerId: 'gifts');
    made
        .setAudioContext(
          AudioContext(
            android: const AudioContextAndroid(
              audioFocus: AndroidAudioFocus.none,
              contentType: AndroidContentType.sonification,
              usageType: AndroidUsageType.media,
            ),
            // The same kind of session as the voice rooms, so a gift never cuts a call.
            iOS: AudioContextIOS(
              category: AVAudioSessionCategory.playAndRecord,
              options: const {
                AVAudioSessionOptions.mixWithOthers,
                AVAudioSessionOptions.defaultToSpeaker,
                AVAudioSessionOptions.allowBluetooth,
              },
            ),
          ),
        )
        .ignore();
    return _player = made;
  }

  static Future<void> play(String name) async {
    if (!giftSoundNames.contains(name)) return;
    try {
      final player = _ready();
      await player.stop();
      await player.play(AssetSource('sounds/$name.m4a'), volume: .85);
    } catch (e) {
      debugPrint(
        'gift sound $name: $e',
      ); // a sound is never worth an error on screen
    }
  }

  /// A sound uploaded for one gift in the dashboard.
  static Future<void> playUrl(String url) async {
    if (!url.startsWith('https://')) return;
    try {
      final player = _ready();
      await player.stop();
      await player.play(UrlSource(url), volume: .9);
    } catch (e) {
      debugPrint('gift sound $url: $e');
    }
  }

  /// A gift's own uploaded sound if it has one, else its ready-made one.
  static void forGift(String sound, String? url) {
    if ((url ?? '').isNotEmpty) {
      playUrl(url!);
    } else if (sound.isNotEmpty) {
      play(sound);
    }
  }

  static void stop() => _player?.stop().ignore();
}

/// Sounds of the games (the arena first): on unless the person turned them off. Kept on this phone.
class GameSounds extends Notifier<bool> {
  @override
  bool build() =>
      ArenaAudio.on = ref.read(storeProvider).read<bool>('gameSounds') ?? true;

  void set(bool on) {
    ref.read(storeProvider).write('gameSounds', on);
    state = ArenaAudio.on = on;
  }
}

final gameSoundsProvider = NotifierProvider<GameSounds, bool>(GameSounds.new);

/// The arena's own sounds, in assets/sounds/arena/<name>.m4a, made for Samar (tools/make_arena_sounds.py).
/// Three players take turns, so a hit and a cheer can sound together. Mixed with the room's voices.
abstract final class ArenaAudio {
  static const names = {
    'pick', 'play', 'hit', 'pierce', 'shield', 'heal', 'poison', 'freeze', //
    'reflect', 'storm', 'steal', 'focus', 'phoenix', 'drain', 'fall', //
    'victory', 'defeat', 'turn', 'start', 'shake', 'open', 'legendary', //
  };
  static final List<AudioPlayer> _players = [];
  static int _next = 0;
  static bool on = true;

  static AudioPlayer _ready() {
    if (_players.length < 3) {
      final made = AudioPlayer(playerId: 'arena${_players.length}');
      made
          .setAudioContext(
            AudioContext(
              android: const AudioContextAndroid(
                audioFocus: AndroidAudioFocus.none,
                contentType: AndroidContentType.sonification,
                usageType: AndroidUsageType.game,
              ),
              iOS: AudioContextIOS(
                category: AVAudioSessionCategory.playAndRecord,
                options: const {
                  AVAudioSessionOptions.mixWithOthers,
                  AVAudioSessionOptions.defaultToSpeaker,
                  AVAudioSessionOptions.allowBluetooth,
                },
              ),
            ),
          )
          .ignore();
      _players.add(made);
      return made;
    }
    return _players[_next++ % _players.length];
  }

  static Future<void> play(String name, {double volume = .9}) async {
    if (!on || !names.contains(name)) return;
    try {
      final player = _ready();
      await player.stop();
      await player.play(AssetSource('sounds/arena/$name.m4a'), volume: volume);
    } catch (e) {
      debugPrint('arena sound $name: $e');
    }
  }
}
