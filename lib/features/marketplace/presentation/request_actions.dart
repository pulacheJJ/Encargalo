import '../../../core/domain/models.dart';
import '../../../core/storage/local_database.dart';
import '../domain/request_lookup.dart';

enum EditBlock { hasQuotes, pendingOperation }

/// Either a draft ready for the editor or the reason editing is not allowed.
class EditPreparation {
  final RequestDraft? draft;
  final EditBlock? block;
  const EditPreparation.ready(RequestDraft this.draft) : block = null;
  const EditPreparation.blocked(EditBlock this.block) : draft = null;
}

/// Edit and cancel actions of a published request for its owner. The screen
/// keeps the messages, dialogs and navigation; this class owns the checks and
/// the offline queue operations.
class RequestActions {
  final RequestLookup lookup;
  final LocalDatabase local;
  final String owner;
  final Future<void> Function() synchronize;
  RequestActions(
    this.lookup,
    this.local, {
    required this.owner,
    required this.synchronize,
  });

  /// A request with quotes cannot change the requested agreement, and one with
  /// a pending cloud operation must resolve it first.
  Future<EditPreparation> prepareEdit(RequestItem r) async {
    if ((await lookup.quotes(request: r.id)).isNotEmpty) {
      return const EditPreparation.blocked(EditBlock.hasQuotes);
    }
    final pending = await local.pending(owner);
    if (pending.any((o) => o['entity'] == r.id)) {
      return const EditPreparation.blocked(EditBlock.pendingOperation);
    }
    final delivery = await lookup.delivery(r.id);
    return EditPreparation.ready(
      RequestDraft(
        id: r.id,
        ownerId: r.ownerId,
        title: r.title,
        detail: r.detail,
        categoryId: r.categoryId,
        district: r.district,
        quantity: r.quantity,
        desiredDate: r.desiredDate,
        delivery: delivery,
        photos: r.photos,
        remoteVersion: r.version,
        locationCode: r.locationCode,
        specifications: r.specifications,
      ),
    );
  }

  /// Queues the cancellation (a `delete` operation) against the cloud version
  /// the screen showed, then tries to sync it.
  Future<void> cancel(RequestItem r) async {
    final d =
        await local.draft(r.id, r.ownerId) ??
        RequestDraft(
          id: r.id,
          ownerId: r.ownerId,
          title: r.title,
          detail: r.detail,
          quantity: r.quantity,
          categoryId: r.categoryId,
          district: r.district,
          desiredDate: r.desiredDate,
          photos: r.photos,
          remoteVersion: r.version,
        );
    d.remoteVersion = r.version;
    await local.enqueue(d, action: 'delete');
    await synchronize();
  }
}
