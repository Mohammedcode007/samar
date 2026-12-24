// dart run tool/setup_platforms.dart
// Run once after `flutter create`. Adds the permissions the app needs to android/ and ios/.
// Running it again changes nothing.
import 'dart:io';

void change(String path, String Function(String) edit) {
  final f = File(path);
  if (!f.existsSync()) {
    stdout.writeln('skipped   $path');
    return;
  }
  final before = f.readAsStringSync().replaceAll('\r\n', '\n');
  final after = edit(before);
  if (after != before) f.writeAsStringSync(after);
  stdout.writeln('${after == before ? 'unchanged' : 'updated  '} $path');
}

const _permissions = [
  'INTERNET',
  'ACCESS_NETWORK_STATE',
  'RECORD_AUDIO',
  'CAMERA', // video calls
  'MODIFY_AUDIO_SETTINGS',
  'BLUETOOTH_CONNECT',
  'POST_NOTIFICATIONS',
  'FOREGROUND_SERVICE',
  'FOREGROUND_SERVICE_SPECIAL_USE',
];
const _links = '''
        <intent>
            <action android:name="android.intent.action.VIEW" />
            <data android:scheme="https" />
        </intent>
''';

/// Keeps the connection open while the app is behind others. Android wants a reason written here, and Google Play
/// asks for the same reason when the app is published.
const _service = '''
        <service
            android:name=".KeepAliveService"
            android:exported="false"
            android:foregroundServiceType="specialUse">
            <property
                android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"
                android:value="Keeps the chat connection open after the person chose to stay connected" />
        </service>
''';
const _reasons = {
  'NSMicrophoneUsageDescription': 'لتسجيل الرسائل الصوتية والتحدث في الغرف. Voice messages and speaking in rooms.',
  'NSCameraUsageDescription':
      'لالتقاط صورة وإرسالها. To take and send a photo.',
  'NSPhotoLibraryUsageDescription':
      'لاختيار صور وفيديو من هاتفك. To choose photos and videos.',
};

String manifest(String s) {
  // The name under the icon on the phone.
  s = s.replaceFirst(RegExp(r'android:label="[^"]*"'), 'android:label="سمر"');
  final lines = [
    for (final p in _permissions)
      if (!s.contains('android.permission.$p"'))
        '    <uses-permission android:name="android.permission.$p" />\n',
  ].join();
  final at = s.indexOf('>', s.indexOf('<manifest')) + 1;
  if (lines.isNotEmpty) s = '${s.substring(0, at)}\n$lines${s.substring(at)}';
  if (!s.contains('KeepAliveService')) {
    s = s.replaceFirst('    </application>', '$_service    </application>');
  }
  if (s.contains('android:scheme="https"')) return s;
  return s.contains('<queries>')
      ? s.replaceFirst('<queries>\n', '<queries>\n$_links')
      : s.replaceFirst(
          '</manifest>',
          '    <queries>\n$_links    </queries>\n</manifest>',
        );
}

/// The test build may call a backend on your own network over plain http. The release build may not.
String debugManifest(String s) => s.contains('usesCleartextTraffic')
    ? s
    : s.replaceFirst(
        '</manifest>',
        '    <application android:usesCleartextTraffic="true" />\n</manifest>',
      );

String plist(String s) {
  final add = [
    for (final e in _reasons.entries)
      if (!s.contains(e.key))
        '\t<key>${e.key}</key>\n\t<string>${e.value}</string>\n',
    if (!s.contains('UIBackgroundModes')) '\t<key>UIBackgroundModes</key>\n\t<array>\n\t\t<string>audio</string>\n\t\t<string>remote-notification</string>\n\t</array>\n',
    if (!s.contains('NSAppTransportSecurity')) '\t<key>NSAppTransportSecurity</key>\n\t<dict>\n\t\t<key>NSAllowsLocalNetworking</key>\n\t\t<true/>\n\t</dict>\n',
  ].join();
  final end = s.lastIndexOf('</dict>');
  return '${s.substring(0, end)}$add${s.substring(end)}'.replaceFirstMapped(
    RegExp(r'(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)'),
    (m) => '${m[1]}سمر${m[2]}',
  );
}

/// permission_handler leaves out every iOS permission that is not listed here.
String podfile(String s) => s.contains('PERMISSION_MICROPHONE')
    ? s
    : s.replaceFirst(
        'flutter_additional_ios_build_settings(target)',
        '''flutter_additional_ios_build_settings(target)
    target.build_configurations.each do |config|
      config.build_settings['GCC_PREPROCESSOR_DEFINITIONS'] ||= ['\$(inherited)', 'PERMISSION_MICROPHONE=1']
    end''',
      );

/// Writes the Android half of `lib/core/background.dart` beside MainActivity, in the app's own package.
/// A MainActivity with other code in it is left alone.
void background(String app) {
  final source = Directory('$app/src/main');
  if (!source.existsSync()) return;
  final main = source
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('MainActivity.kt'))
      .firstOrNull;
  if (main == null) return stdout.writeln('skipped   MainActivity.kt');
  final before = main.readAsStringSync();
  final package = RegExp(
    r'^package\s+(\S+)',
    multiLine: true,
  ).firstMatch(before)?[1];
  final ours =
      before.contains('samar/background') ||
      RegExp(r'class MainActivity\s*:\s*FlutterActivity\(\)\s*(\{\s*\})?\s*$')
          .hasMatch(before);
  if (package == null || !ours) {
    return stdout.writeln('skipped   ${main.path} (it has code of its own)');
  }
  final folder = main.parent.path;
  for (final name in ['MainActivity', 'KeepAliveService']) {
    final text = File('tool/android/$name.kt')
        .readAsStringSync()
        .replaceAll('\r\n', '\n')
        .replaceFirst('package samar', 'package $package');
    final to = File('$folder/$name.kt');
    final same = to.existsSync() && to.readAsStringSync() == text;
    if (!same) to.writeAsStringSync(text);
    stdout.writeln('${same ? 'unchanged' : 'updated  '} ${to.path}');
  }
}

/// Copies the notification tones into the Android app, and keeps them in a release build:
/// they are found by name at run time, so the build would otherwise drop them as unused.
void tones(String app) {
  final source = Directory('tool/android/raw');
  final res = Directory('$app/src/main/res');
  if (!source.existsSync() || !res.existsSync()) return;
  final raw = Directory('${res.path}/raw')..createSync();
  for (final f in source.listSync().whereType<File>()) {
    final to = File('${raw.path}/${f.uri.pathSegments.last}');
    final same = to.existsSync() && to.lengthSync() == f.lengthSync();
    if (!same) f.copySync(to.path);
  }
  File('${raw.path}/keep_tones.xml').writeAsStringSync(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<resources xmlns:tools="http://schemas.android.com/tools" tools:keep="@raw/tone_*" />\n',
  );
  stdout.writeln('updated   ${raw.path} (tones)');
}

/// Samar's own icon, drawn once from assets/icon and kept in tool/android/res, so a new android folder never
/// shows the Flutter icon, and no other tool has to run.
void icons(String app) {
  final source = Directory('tool/android/res');
  final res = Directory('$app/src/main/res');
  if (!source.existsSync() || !res.existsSync()) return;
  for (final f in source.listSync(recursive: true).whereType<File>()) {
    final part = f.path.substring(source.path.length + 1).replaceAll('\\', '/');
    final to = File('${res.path}/$part')..parent.createSync(recursive: true);
    f.copySync(to.path);
  }
  stdout.writeln('updated   ${res.path} (icon)');
}

/// With android/key.properties the release build is signed with your own key, so every new version installs
/// over the old one. Without it the test key is used, as before.
const _signing = '''

// Added by tool/setup_platforms.dart: your own key, when android/key.properties exists.
val samarKey = rootProject.file("key.properties")
if (samarKey.exists()) {
    // Read by hand: inside this file the name "java" means the project's java settings, not the package.
    val samarProps = samarKey.readLines()
        .map { it.trim() }
        .filter { it.contains("=") && !it.startsWith("#") }
        .associate { it.substringBefore("=").trim() to it.substringAfter("=").trim() }
    android {
        signingConfigs {
            create("samar") {
                storeFile = rootProject.file(samarProps.getValue("storeFile"))
                storePassword = samarProps.getValue("storePassword")
                keyAlias = samarProps.getValue("keyAlias")
                keyPassword = samarProps.getValue("keyPassword")
            }
        }
        buildTypes.getByName("release").signingConfig = signingConfigs.getByName("samar")
    }
}
''';

void main() {
  const app = 'android/app';
  background(app);
  tones(app);
  icons(app);
  change('$app/src/main/AndroidManifest.xml', manifest);
  change('$app/src/debug/AndroidManifest.xml', debugManifest);
  change(
    '$app/build.gradle.kts',
    (s) => s.replaceFirst(
      'minSdk = flutter.minSdkVersion',
      'minSdk = maxOf(24, flutter.minSdkVersion)',
    ),
  );
  // The translation plugins (Google ML Kit) are built against Android 36.
  change(
    '$app/build.gradle.kts',
    (s) => s.replaceFirst(
      'compileSdk = flutter.compileSdkVersion',
      'compileSdk = maxOf(36, flutter.compileSdkVersion)',
    ),
  );
  change('$app/build.gradle.kts', (s) {
    // A block written by an older version of this tool is replaced by the current one.
    const mark = '// Added by tool/setup_platforms.dart';
    final at = s.indexOf(mark);
    final base = at < 0 ? s : s.substring(0, at);
    return '${base.trimRight()}\n$_signing';
  });
  change(
    '$app/build.gradle',
    (s) => s.replaceFirst(
      RegExp(r'minSdk(Version)?\s*=?\s*flutter\.minSdkVersion'),
      'minSdk = Math.max(24, flutter.minSdkVersion)',
    ),
  );
  change('ios/Runner/Info.plist', plist);
  change('ios/Podfile', podfile);
  final sample = File('test/widget_test.dart');
  if (sample.existsSync()) sample.deleteSync(); // belongs to the sample app
}
