// ignore_for_file: avoid_print

// Compile-only web storage example.
//
//   dart compile js example/storage_web.dart -o /tmp/storage_web.js
//
// In a real app the key comes from flutter_secure_storage and is reused
// between sessions. Generating one here would make the store ephemeral.
import 'package:raw_lib/storage_web.dart';

Future<void> main() async {
  final key = RawStorageKey.generate();
  final store = await RawWebDocumentStore.open('raw_lib_example', key: key);

  final notes = store.collection<Map<String, dynamic>>(
    'notes',
    codec: rawJsonCodec,
  );

  await notes.put('welcome', <String, dynamic>{
    'title': 'Encrypted on the web',
    'pinned': true,
  });

  final pinned = await notes.query(
    RawQuery(where: RawWhere.eq('pinned', true)),
  );
  print('pinned notes: ${pinned.length}');

  await store.close();
}
