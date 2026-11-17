import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import '../../data/db/app_database.dart';
import '../../core/utils/id_utils.dart';
import '../../data/indexer/library_source_store.dart';
import 'media_record_contract.dart';
import 'catalog_identity_store.dart';
import '../../data/sync/sync_state_store.dart';
import '../services/sync_intent.dart';

enum LibraryKind {
  mixed('Mixed'),
  movies('Movies'),
  television('TV Shows'),
  music('Music'),
  musicVideos('Music Videos'),
  homeVideos('Home Videos'),
  photos('Photos'),
  audiobooks('Audiobooks'),
  podcasts('Podcasts'),
  books('Books'),
  comics('Comics & Manga'),
  documents('Documents'),
  courses('Courses');

  const LibraryKind(this.label);
  final String label;
}

class LibrarySource {
  LibrarySource(Map<String, dynamic> row)
    : id = row['id'] as String,
      libraryId = row['library_id'] as String,
      root = row['root_path'] as String,
      namespace = row['namespace'] as String,
      unavailable = row['unavailable'] == 1;
  final String id, libraryId, root, namespace;
  final bool unavailable;
}

class MediaRecord {
  MediaRecord(Map<String, dynamic> row)
    : id = row['id'] as String,
      kind = row['kind'] as String,
      libraryId = row['library_id'] as String,
      itemId = row['item_id'] as String?,
      data = Map<String, dynamic>.from(
        jsonDecode(row['payload'] as String) as Map,
      ),
      updatedAt = row['updated_at'] as int,
      deleted = row['deleted'] == 1;
  final String id, kind, libraryId;
  final String? itemId;
  final Map<String, dynamic> data;
  final int updatedAt;
  final bool deleted;
}

/// Local/manual catalog works offline. File history always belongs to Items.
class MediaCatalogRepository {
  MediaCatalogRepository(this.db);
  final AppDatabase db;
  Future<List<MediaRecord>> records(
    String libraryId, {
    String? kind,
    String after = '',
    int limit = 100,
  }) async =>
      (await db
              .customSelect(
                'SELECT * FROM media_records WHERE library_id = ? AND deleted = 0${kind == null ? '' : ' AND kind = ?'}  AND id > ? ORDER BY id LIMIT ?',
                variables: [
                  Variable(libraryId),
                  if (kind != null) Variable(kind),
                  Variable(after),
                  Variable(limit.clamp(1, 200)),
                ],
              )
              .get())
          .map((r) => MediaRecord(r.data))
          .toList();
  Future<MediaRecord?> record(String id) async {
    final row = await db
        .customSelect(
          'SELECT * FROM media_records WHERE id = ? AND deleted = 0',
          variables: [Variable(id)],
        )
        .getSingleOrNull();
    if (row == null) return null;
    if (row.data['kind'] == 'reader' && row.data['item_id'] is String) {
      final decorated = await SyncStateStore(db).decorateFields(row.data);
      final field = (decorated['fieldState'] as Map?)?['fields']?['locator'];
      final ctx = await SyncStateStore(
        db,
      ).context('reading', row.data['item_id'] as String);
      if (field == null
          ? SyncIntent.fenced(ctx)
          : field['removed'] == true ||
                field['progress'] == null && SyncIntent.fenced(ctx) ||
                field['progress'] != null &&
                    !SyncIntent.samePositionContext(
                      ctx,
                      Map<String, dynamic>.from(field['progress'] as Map),
                    )) {
        final payload = Map<String, dynamic>.from(
          jsonDecode(row.data['payload'] as String) as Map,
        )..remove('locator');
        return MediaRecord({...row.data, 'payload': jsonEncode(payload)});
      }
    }
    return MediaRecord(row.data);
  }

  Future<LibraryKind> libraryKind(String libraryId) async {
    final data = (await record('library:$libraryId'))?.data;
    return LibraryKind.values.firstWhere(
      (k) => k.name == data?['type'],
      orElse: () => LibraryKind.mixed,
    );
  }

  Future<void> save(
    String id,
    String kind,
    String libraryId,
    Map<String, dynamic> data, {
    String? itemId,
    bool deleted = false,
    Set<String>? changedFields,
  }) async {
    MediaRecordContract.validate(
      id: id,
      kind: kind,
      libraryId: libraryId,
      itemId: itemId,
      data: data,
    );
    await db.transaction(() async {
      if (await db.getLibraryById(libraryId) == null) {
        throw const FormatException('Library no longer exists');
      }
      if (itemId != null &&
          (await db.getItemById(itemId))?.libraryId != libraryId) {
        throw const FormatException('Item is outside this library');
      }
      final existing = await db
          .customSelect(
            'SELECT updated_at FROM media_records WHERE id = ?',
            variables: [Variable(id)],
          )
          .getSingleOrNull();
      final previous = existing?.data['updated_at'] as int? ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      await db.importMediaRows(
        {
          'mediaRecords': [
            {
              'id': id,
              'kind': kind,
              'library_id': libraryId,
              'item_id': itemId,
              'payload': jsonEncode(data),
              'updated_at': now > previous ? now : previous + 1,
              'device_id': await db.getDeviceId(),
              'deleted': deleted ? 1 : 0,
            },
          ],
        },
        localWrite: true,
        changedFields: changedFields,
      );
      if (itemId != null && {'metadata', 'organization'}.contains(kind))
        await CatalogIdentityStore(db).reindex((await db.getItemById(itemId))!);
    });
  }

  Future<void> setLibraryKind(String libraryId, LibraryKind kind) async {
    final changed = await db.transaction(() async {
      final old = (await record('library:$libraryId'))?.data ?? {};
      if (old['type'] == kind.name) return false;
      await save(
        'library:$libraryId',
        'library',
        libraryId,
        {...old, 'type': kind.name},
        changedFields: {'type'},
      );
      await db.customStatement(
        """UPDATE library_processing_jobs SET state='queued',attempts=0,retry_at=0,
        error_code=NULL,lease=NULL,updated_at=?
        WHERE library_id=? AND kind IN ('organize','identify')""",
        [DateTime.now().millisecondsSinceEpoch, libraryId],
      );
      db.notifyUpdates({TableUpdate.onTable(db.appSettings)});
      return true;
    });
    if (!changed) return;
    var cursor = '';
    while (true) {
      final rows = await db
          .customSelect(
            'SELECT id FROM items WHERE library_id=? AND id>? ORDER BY id LIMIT 200',
            variables: [Variable(libraryId), Variable(cursor)],
          )
          .get();
      if (rows.isEmpty) break;
      await db.transaction(() async {
        for (final row in rows) {
          final item = await db.getItemById(row.data['id'] as String);
          if (item != null) await CatalogIdentityStore(db).reindex(item);
        }
      });
      cursor = rows.last.data['id'] as String;
    }
  }

  Future<List<LibrarySource>> sources(String libraryId) async {
    final library = await db.getLibraryById(libraryId);
    if (library != null &&
        !library.rootFolderPath.startsWith('remote:') &&
        !library.rootFolderPath.startsWith('import:')) {
      await db.customStatement(
        'INSERT OR IGNORE INTO library_sources(id,library_id,root_path,namespace,updated_at) VALUES(?,?,?,?,?)',
        [
          'legacy:$libraryId',
          libraryId,
          library.rootFolderPath,
          '',
          DateTime.now().millisecondsSinceEpoch,
        ],
      );
    }
    return (await db
            .customSelect(
              'SELECT * FROM library_sources WHERE library_id = ? ORDER BY namespace',
              variables: [Variable(libraryId)],
            )
            .get())
        .map((r) => LibrarySource(r.data))
        .toList();
  }

  Future<LibrarySource> addSource(String libraryId, String root) async {
    final normalized = p.normalize(p.absolute(root));
    for (final source in await sources(libraryId)) {
      if (p.equals(source.root, normalized) ||
          p.isWithin(source.root, normalized) ||
          p.isWithin(normalized, source.root)) {
        throw const FormatException(
          'This folder overlaps an existing source. Select a separate folder to avoid duplicate files.',
        );
      }
    }
    final id = const Uuid().v4();
    await db.customStatement(
      'INSERT INTO library_sources(id,library_id,root_path,namespace,updated_at) VALUES(?,?,?,?,?)',
      [
        id,
        libraryId,
        normalized,
        '@sources/$id',
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
    return (await sources(libraryId)).firstWhere((s) => s.id == id);
  }

  Future<void> relinkSource(LibrarySource source, String root) async {
    final normalized = p.normalize(p.absolute(root));
    await db.transaction(() async {
      final registered = await sources(source.libraryId);
      if (!registered.any(
        (other) => other.id == source.id && p.equals(other.root, source.root),
      )) {
        throw const FormatException('The source changed. Reopen settings.');
      }
      if (p.equals(source.root, normalized)) return;
      for (final other in registered) {
        if (other.id != source.id &&
            (p.equals(other.root, normalized) ||
                p.isWithin(other.root, normalized) ||
                p.isWithin(normalized, other.root))) {
          throw const FormatException('Source folders must not overlap');
        }
      }
      final store = LibrarySourceStore(db);
      await store.invalidateScans(source.id);
      await store.backfill(libraryId: source.libraryId);
      var cursor = '';
      while (true) {
        final assets = await db
            .customSelect(
              '''SELECT item_id,relative_path FROM item_assets
          WHERE source_id=? AND item_id>? ORDER BY item_id LIMIT 200''',
              variables: [Variable(source.id), Variable(cursor)],
            )
            .get();
        if (assets.isEmpty) break;
        for (final asset in assets) {
          final path = p.normalize(
            p.join(normalized, asset.read<String>('relative_path')),
          );
          if (!p.isWithin(normalized, path)) {
            throw const FormatException('Asset is outside the relinked source');
          }
          await db.customStatement(
            'UPDATE items SET file_path=?, unavailable=1 WHERE id=? AND library_id=?',
            [path, asset.read<String>('item_id'), source.libraryId],
          );
        }
        cursor = assets.last.read<String>('item_id');
      }
      await db.customStatement(
        'UPDATE library_sources SET root_path = ?, unavailable = 1, updated_at = ? WHERE id = ?',
        [normalized, DateTime.now().millisecondsSinceEpoch, source.id],
      );
      if (source.namespace.isEmpty)
        await db.customStatement(
          'UPDATE libraries SET root_folder_path = ? WHERE id = ?',
          [normalized, source.libraryId],
        );
      db.notifyUpdates({
        TableUpdate.onTable(db.items),
        TableUpdate.onTable(db.libraries),
      });
    });
  }

  Future<void> setSourceAvailability(
    LibrarySource source,
    bool unavailable,
  ) => db.customStatement(
    'UPDATE library_sources SET unavailable = ?, updated_at = ? WHERE id = ? AND root_path = ?',
    [
      unavailable ? 1 : 0,
      DateTime.now().millisecondsSinceEpoch,
      source.id,
      source.root,
    ],
  );
  Future<Map<String, dynamic>> metadata(Item item) async =>
      CatalogIdentityStore(
        db,
      ).resolve(item, (await record('metadata:${item.id}'))?.data ?? {});
  Future<void> saveMetadata(Item item, Map<String, dynamic> data) =>
      db.transaction(() async {
        final store = CatalogIdentityStore(db);
        for (final entry in data.entries) {
          if (MediaRecordContract.fields('metadata')!.contains(entry.key) &&
              ![
                'matchState',
                'source',
                'providerId',
                'providerItemId',
              ].contains(entry.key)) {
            await store.override(
              item,
              entry.key,
              entry.value,
              remove: entry.value == null,
            );
          }
        }
      });
  Future<void> setFavorite(Item item, bool value) => db.transaction(() async {
    final old = (await record('organization:${item.id}'))?.data ?? {};
    await save(
      'organization:${item.id}',
      'organization',
      item.libraryId,
      {...old, 'favorite': value},
      itemId: item.id,
      changedFields: {'favorite'},
    );
  });

  Future<void> setTags(Item item, List<String> tags) =>
      db.transaction(() async {
        final unique = <String, String>{};
        for (final raw in tags) {
          final tag = raw.trim();
          if (tag.isNotEmpty) unique.putIfAbsent(tag.toLowerCase(), () => tag);
        }
        if (unique.length > 100 || unique.values.any((t) => t.length > 200))
          throw const FormatException(
            'Use at most 100 tags of up to 200 characters.',
          );
        final old = (await record('organization:${item.id}'))?.data ?? {};
        await save(
          'organization:${item.id}',
          'organization',
          item.libraryId,
          {...old, 'tags': unique.values.toList()},
          itemId: item.id,
          changedFields: {'tags'},
        );
      });

  Future<void> saveCollection(
    String libraryId,
    String title,
    List<String> itemIds, {
    String? id,
    String type = 'collection',
  }) => db.transaction(() async {
    if (itemIds.length > 1000 ||
        title.trim().isEmpty ||
        title.trim().length > 200)
      throw const FormatException(
        'Collections require a name of up to 200 characters and at most 1,000 members.',
      );
    if (!{'collection', 'album', 'playlist'}.contains(type))
      throw const FormatException('Invalid collection type');
    final valid = <String>[];
    for (final itemId in itemIds.toSet()) {
      if ((await db.getItemById(itemId))?.libraryId != libraryId)
        throw const FormatException(
          'Collection member is outside this library',
        );
      valid.add(itemId);
    }
    final identity = id ?? const Uuid().v4();
    await save(identity, type, libraryId, {
      'title': title.trim(),
      'items': valid,
    });
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.customStatement(
      'UPDATE catalog_memberships SET deleted=1,updated_at=? WHERE collection_id=?',
      [now, identity],
    );
    for (var position = 0; position < valid.length; position++) {
      final item = valid[position];
      await db.customStatement(
        'INSERT INTO catalog_memberships(id,library_id,collection_id,kind,item_id,position,deleted,updated_at) VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET position=excluded.position,deleted=0,updated_at=excluded.updated_at',
        [
          stableId('$identity:$item'),
          libraryId,
          identity,
          type,
          item,
          position,
          0,
          now,
        ],
      );
    }
  });
  static Map<String, dynamic> parseFilename(String filename) =>
      CatalogIdentityStore.filenameHints(filename);
}
