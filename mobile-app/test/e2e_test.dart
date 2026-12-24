import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:samar/core/e2e.dart';

// Made by backend/tests/e2e-proto.js (Node's own crypto): the phones must keep opening it.
const fromNode = {
  "v": 1,
  "s": "_IpUnLkbW4lzTk-k",
  "e": "5IT1B1irl7MlrlAMbK9nu9xYPAi6lfkyJdIqdvmjhj4",
  "n": "yEeAsqukPkJwYWQF",
  "c": "o7uk5QCHZ5BXOHyG55hIInZXwEI7tkx6zO_5TRI-pf5I2LeW9k6gqkOTClwKs3nXkNOroQ",
  "to": [
    {
      "k": "qqj_9wO1CyKX9Pbh",
      "n": "eg9_A8u-dv28ZPkv",
      "w": "IH7n1CP67_qrXjsmQe9oiH_wyKKuanE98vGoUQKnba2YUSbOO1l0CsDtG1HGaSSG",
    },
    {
      "k": "_IpUnLkbW4lzTk-k",
      "n": "qn1pGMTUoOBD9kMF",
      "w": "qIqefLgt4Oil5s0P-AkH3fEbV_DJoxXtXug83HXXjgOPAVrQzHadLvSi33fKyF5Z",
    },
  ],
};
const seeds = {
  "aSeed": "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA",
  "aPub": "B6N8vBQgk8i3VdwbEOhstCY3StFqqFPtC9_AsrhtHHw",
  "bPub": "ja_P7q6QRe6aeNeKmfzzLneB5EHrBzCWw0K44tzDthI",
};

Future<bool> fails(Future<Object?> Function() f) async {
  try {
    await f();
    return false;
  } catch (_) {
    return true;
  }
}

void main() {
  test('opens what the other side of the protocol writes', () async {
    final a = E2e.unb64(seeds['aSeed']!);
    final aPub = await E2e.publicOf(a);
    expect(aPub, seeds['aPub']);
    final key = await E2e.keyOf(
      fromNode,
      mySeed: a,
      myId: await E2e.idOf(aPub),
      senderPublic: seeds['bPub']!,
    );
    expect((await E2e.openWithKey(fromNode, key!))['text'], 'من نود');
  });

  test(
    'a message opens for its readers only, and any change breaks it',
    () async {
      final a = E2e.random(32), b = E2e.random(32), c = E2e.random(32);
      final aPub = await E2e.publicOf(a), bPub = await E2e.publicOf(b);
      final aId = await E2e.idOf(aPub), bId = await E2e.idOf(bPub);
      final made = await E2e.seal(
        {'type': 'text', 'text': 'سر'},
        mySeed: a,
        myId: aId,
        readers: [bPub, aPub],
      );
      for (final (seed, id) in [(a, aId), (b, bId)]) {
        final k = await E2e.keyOf(
          made.sealed,
          mySeed: seed,
          myId: id,
          senderPublic: aPub,
        );
        expect((await E2e.openWithKey(made.sealed, k!))['text'], 'سر');
      }
      final cId = await E2e.idOf(await E2e.publicOf(c));
      final other = await E2e.keyOf(
        made.sealed,
        mySeed: c,
        myId: cId,
        senderPublic: aPub,
      );
      expect(other == null, true);
      final changed = {...made.sealed, 's': bId};
      expect(
        await fails(() => E2e.openWithKey(changed, E2e.unb64(made.key))),
        true,
      );
    },
  );

  test(
    'files and backups go back and forth; a wrong password opens nothing',
    () async {
      final file = await E2e.lockFile(utf8.encode('صورة'));
      expect(
        utf8.decode(
          await E2e.unlockFile(file.data, key: file.key, nonce: file.nonce),
        ),
        'صورة',
      );
      final backup = await E2e.lockBackup(utf8.encode('{}'), 'كلمة سر طويلة');
      expect(
        utf8.decode(await E2e.unlockBackup(backup, 'كلمة سر طويلة')),
        '{}',
      );
      expect(await fails(() => E2e.unlockBackup(backup, 'غلط')), true);
    },
  );
}
