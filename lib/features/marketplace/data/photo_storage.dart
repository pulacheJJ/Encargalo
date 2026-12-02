import 'dart:io';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Upload side of the photo bucket. Tests provide a double; the app uses
/// [SupabasePhotoStorage].
abstract interface class PhotoStorage {
  Future<void> upload(String path, File file);

  /// Size of a stored object, or null when it cannot be read.
  Future<int?> size(String path);
}

class SupabasePhotoStorage implements PhotoStorage {
  final SupabaseClient cloud;
  const SupabasePhotoStorage(this.cloud);

  @override
  Future<void> upload(String path, File file) => cloud.storage
      .from('references')
      .upload(
        path,
        file,
        fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false),
      );

  @override
  Future<int?> size(String path) async {
    final object = await cloud.storage.from('references').info(path);
    return object.size ?? object.metadata?['size'] as int?;
  }
}
