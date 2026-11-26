import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/core/network/api_client.dart';
import 'package:encargalo/features/marketplace/data/market_repository.dart';
import 'package:encargalo/features/marketplace/data/photo_storage.dart';

// Storage double: fails on the call numbered [failOn] (1-based) once, then works.
class FlakyStorage implements PhotoStorage {
  final uploaded = <String>[];
  int calls = 0;
  int? failOn;
  @override
  Future<void> upload(String path, File file) async {
    calls++;
    if (calls == failOn) {
      failOn = null;
      throw StateError('red caída');
    }
    uploaded.add(path);
  }

  @override
  Future<int?> size(String path) async => null;
}

// Signed-in account double: the repository checks that the user matches the
// active account before every upload.
class SignedInCloud implements SupabaseClient {
  @override
  final GoTrueClient auth;
  SignedInCloud(String id) : auth = _SignedIn(id);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SignedIn implements GoTrueClient {
  @override
  final User? currentUser;
  _SignedIn(String id)
    : currentUser = User(
        id: id,
        appMetadata: const {},
        userMetadata: const {},
        aud: 'authenticated',
        createdAt: '2026-11-26T00:00:00Z',
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class PhotoMarket extends MarketRepository {
  PhotoMarket(PhotoStorage storage)
    : super(
        ApiClient(
          baseUrl: 'https://fixture.invalid',
          publicKey: 'fixture',
          token: () async => 'fixture.token.value',
          client: MockClient((_) async => http.Response('[]', 200)),
        ),
        SignedInCloud('ana'),
        storage: storage,
      );
}

void main() {
  late Directory dir;
  late List<Photo> photos;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'active_user': 'ana'});
    dir = await Directory.systemTemp.createTemp('encargalo-photos');
    photos = [
      for (final id in ['p1', 'p2', 'p3'])
        Photo(
          id: id,
          localPath: '${dir.path}/$id.jpg',
          bytes: 4,
        )..localPath = (File('${dir.path}/$id.jpg')..writeAsBytesSync([1, 2, 3, 4])).path,
    ];
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('Si falla una foto, el reintento sube solo las pendientes y no duplica las subidas', () async {
    final storage = FlakyStorage()..failOn = 2;
    final market = PhotoMarket(storage);
    final owner = 'ana';
    // Fake the signed-in account so _assertAccount passes.
    Future<void> publishPhotos() async {
      for (final p in photos) {
        await market.upload(p, owner, 'r1');
      }
    }

    Object? firstError;
    try {
      await publishPhotos();
    } catch (e) {
      firstError = e;
    }
    expect(firstError, isA<StateError>());
    expect(photos[0].objectPath, 'ana/r1/p1.jpg');
    expect(photos[1].objectPath, isNull);
    expect(photos[2].objectPath, isNull);

    await publishPhotos();
    expect(storage.uploaded, ['ana/r1/p1.jpg', 'ana/r1/p2.jpg', 'ana/r1/p3.jpg']);
    expect(photos.every((p) => p.objectPath != null), isTrue);
  });
}
