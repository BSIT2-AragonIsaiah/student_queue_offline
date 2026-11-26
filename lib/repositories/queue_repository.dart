
import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../database/app_database.dart';
import '../models/queue_ticket.dart';

class QueueRepository {
  Future<int> createTicket(QueueTicket ticket) async {
    final db = await AppDatabase.instance.database;

    return db.transaction((txn) async {
      final values = ticket.toMap()..remove('id');

      final id = await txn.insert('queue_tickets', values);
      final savedTicket = ticket.copyWith(id: id);

      await _addOperation(
        txn,
        recordId: id,
        ownerId: ticket.ownerId,
        operation: 'CREATE',
        payload: savedTicket.toMap(),
      );

      return id;
    });
  }

  Future<List<QueueTicket>> getTickets(String ownerId) async {
    final db = await AppDatabase.instance.database;

    final rows = await db.query(
      'queue_tickets',
      where: 'owner_id = ?',
      whereArgs: [ownerId],
      orderBy: 'id DESC',
    );

    return rows.map(QueueTicket.fromMap).toList();
  }

  Future<void> updateTicket(int id, String newStatus) async {
    final db = await AppDatabase.instance.database;

    await db.transaction((txn) async {
      final rows = await txn.query(
        'queue_tickets',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );

      if (rows.isEmpty) return;

      final oldTicket = QueueTicket.fromMap(rows.first);

      final updatedTicket = oldTicket.copyWith(
        status: newStatus,
        syncStatus: 'pending',
      );

      await txn.update(
        'queue_tickets',
        updatedTicket.toMap()..remove('id'),
        where: 'id = ?',
        whereArgs: [id],
      );

      await _addOperation(
        txn,
        recordId: id,
        ownerId: oldTicket.ownerId,
        operation: 'UPDATE',
        payload: updatedTicket.toMap(),
      );
    });
  }

  Future<void> deleteTicket(int id, String ownerId) async {
    final db = await AppDatabase.instance.database;

    await db.transaction((txn) async {
      final rows = await txn.query(
        'queue_tickets',
        where: 'id = ? AND owner_id = ?',
        whereArgs: [id, ownerId],
        limit: 1,
      );

      if (rows.isEmpty) return;

      final ticket = QueueTicket.fromMap(rows.first);

      // Save a deletion operation before removing the local record.
      // This allows the cloud copy to be deleted after reconnection.
      await _addOperation(
        txn,
        recordId: id,
        ownerId: ownerId,
        operation: 'DELETE',
        payload: ticket.toMap(),
      );

      await txn.delete(
        'queue_tickets',
        where: 'id = ? AND owner_id = ?',
        whereArgs: [id, ownerId],
      );
    });
  }

  Future<void> _addOperation(
    Transaction txn, {
    required int recordId,
    required String ownerId,
    required String operation,
    required Map<String, dynamic> payload,
  }) async {
    await txn.insert('sync_queue', {
      'record_id': recordId,
      'owner_id': ownerId,
      'operation': operation,
      'payload': jsonEncode(payload),
      'sync_state': 'pending',
      'retry_count': 0,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<Map<String, dynamic>>> getPendingOperations(
    String ownerId,
  ) async {
    final db = await AppDatabase.instance.database;

    // Include interrupted operations so they can be retried.
    return db.query(
      'sync_queue',
      where: 'owner_id = ? AND sync_state IN (?, ?, ?)',
      whereArgs: [
        ownerId,
        'pending',
        'failed',
        'syncing',
      ],
      orderBy: 'id ASC',
    );
  }

  Future<void> markOperationSyncing(int operationId) async {
    final db = await AppDatabase.instance.database;

    await db.update(
      'sync_queue',
      {'sync_state': 'syncing'},
      where: 'id = ?',
      whereArgs: [operationId],
    );
  }

  Future<void> markOperationFailed(int operationId) async {
    final db = await AppDatabase.instance.database;

    await db.rawUpdate(
      '''
      UPDATE sync_queue
      SET sync_state = 'failed',
          retry_count = retry_count + 1
      WHERE id = ?
      ''',
      [operationId],
    );
  }

  Future<void> markOperationSynced({
    required int operationId,
    required int recordId,
    required String ownerId,
    required String operation,
  }) async {
    final db = await AppDatabase.instance.database;

    await db.transaction((txn) async {
      await txn.update(
        'sync_queue',
        {'sync_state': 'synced'},
        where: 'id = ?',
        whereArgs: [operationId],
      );

      if (operation != 'DELETE') {
        final remaining = await txn.query(
          'sync_queue',
          columns: ['id'],
          where: '''
            record_id = ?
            AND owner_id = ?
            AND sync_state IN (?, ?, ?)
          ''',
          whereArgs: [
            recordId,
            ownerId,
            'pending',
            'failed',
            'syncing',
          ],
        );

        if (remaining.isEmpty) {
          await txn.update(
            'queue_tickets',
            {'sync_status': 'synced'},
            where: 'id = ? AND owner_id = ?',
            whereArgs: [recordId, ownerId],
          );
        }
      }
    });
  }

  Future<int> getPendingCount(String ownerId) async {
    final db = await AppDatabase.instance.database;

    final result = await db.rawQuery(
      '''
      SELECT COUNT(*) AS total
      FROM sync_queue
      WHERE owner_id = ?
      AND sync_state IN (?, ?, ?)
      ''',
      [
        ownerId,
        'pending',
        'failed',
        'syncing',
      ],
    );

    return Sqflite.firstIntValue(result) ?? 0;
  }
}
