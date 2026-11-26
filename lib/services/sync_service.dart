
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../repositories/queue_repository.dart';

class SyncService {
  SyncService({
    required QueueRepository repository,
    FirebaseFirestore? firestore,
  })  : _repository = repository,
        _firestore = firestore ?? FirebaseFirestore.instance;

  final QueueRepository _repository;
  final FirebaseFirestore _firestore;

  bool _isSyncing = false;

  Future<void> synchronize(String ownerId) async {
    if (_isSyncing) return;

    _isSyncing = true;

    try {
      final operations =
          await _repository.getPendingOperations(ownerId);

      for (final item in operations) {
        final operationId = item['id'] as int;
        final recordId = item['record_id'] as int;
        final type = item['operation'] as String;

        final payload = jsonDecode(
          item['payload'] as String,
        ) as Map<String, dynamic>;

        // Use a deterministic ID to avoid duplicate documents.
        final documentId = '${ownerId}_$recordId';

        final document = _firestore
            .collection('queueTickets')
            .doc(documentId);

        try {
          await _repository.markOperationSyncing(operationId);

          if (type == 'CREATE' || type == 'UPDATE') {
            await document.set({
              'ownerId': ownerId,
              'ticketNumber': payload['ticket_number'],
              'service': payload['service'],
              'status': payload['status'],
              'createdAt': Timestamp.fromDate(
                DateTime.parse(
                  payload['created_at'] as String,
                ),
              ),
            }, SetOptions(merge: true));
          } else if (type == 'DELETE') {
            await document.delete();
          }

          await _repository.markOperationSynced(
            operationId: operationId,
            recordId: recordId,
            ownerId: ownerId,
            operation: type,
          );
        } catch (error) {
          await _repository.markOperationFailed(operationId);

          // Stop to preserve the order of queued operations.
          // The failed operation can be retried later.
          print('Synchronization failed: $error');
          break;
        }
      }
    } finally {
      _isSyncing = false;
    }
  }
}
