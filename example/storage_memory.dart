// ignore_for_file: avoid_print

// A runnable, offline tour of the document store.
//
//   dart run example/storage_memory.dart
//
// The memory backend uses the same API as SQLite and encrypted IndexedDB.
import 'package:raw_lib/storage.dart';

class Note {
  const Note({required this.slug, required this.title, required this.pinned});

  final String slug;
  final String title;
  final bool pinned;

  Map<String, dynamic> toJson() =>
      <String, dynamic>{'slug': slug, 'title': title, 'pinned': pinned};

  static Note fromJson(Object? json) {
    final map = json! as Map<String, dynamic>;
    return Note(
      slug: map['slug'] as String,
      title: map['title'] as String,
      pinned: map['pinned'] as bool,
    );
  }
}

Future<void> main() async {
  final store = await MemoryDocumentStore.open(
    options: RawStorageOptions(
      version: 2,
      migrations: <RawMigration>[
        RawMigration(2, (tx) async {
          final seeded = tx.collection<Map<String, dynamic>>('notes');
          await seeded.put('welcome', <String, dynamic>{
            'slug': 'welcome',
            'title': 'Welcome',
            'pinned': true,
          });
        }),
      ],
    ),
  );

  final notes = store.collection<Note>(
    'notes',
    codec: RawCodec<Note>(
      encode: (note) => note.toJson(),
      decode: Note.fromJson,
    ),
    indexes: <RawIndex>[
      RawIndex(<String>['slug'], unique: true)
    ],
  );

  await notes.put(
    'first',
    const Note(slug: 'first', title: 'First note', pinned: false),
  );

  final pinned = await notes.query(
    RawQuery(
      where: RawWhere.eq('pinned', true),
      orderBy: <RawOrder>[RawOrder.asc('title')],
    ),
  );
  print('pinned: ${pinned.map((note) => note.value.title).join(', ')}');

  await store.transaction((tx) async {
    final scoped = tx.collection<Note>('notes');
    await scoped.put(
      'second',
      const Note(slug: 'second', title: 'Second note', pinned: false),
    );
  });

  final subscription = notes.watch().listen((documents) {
    print('notes now: ${documents.length}');
  });

  await notes.put(
    'third',
    const Note(slug: 'third', title: 'Third note', pinned: true),
  );
  await Future<void>.delayed(const Duration(milliseconds: 20));

  await subscription.cancel();
  print('total: ${await notes.count()}');
  await store.close();
}
