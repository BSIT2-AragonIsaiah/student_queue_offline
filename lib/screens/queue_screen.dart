
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/queue_ticket.dart';
import '../repositories/queue_repository.dart';
import '../services/connectivity_service.dart';
import '../services/sync_service.dart';

class QueueScreen extends StatefulWidget {
  const QueueScreen({super.key});

  @override
  State<QueueScreen> createState() => _QueueScreenState();
}

class _QueueScreenState extends State<QueueScreen> {
  final QueueRepository _repository = QueueRepository();
  final ConnectivityService _connectivity = ConnectivityService();

  late final SyncService _syncService = SyncService(
    repository: _repository,
  );

  StreamSubscription<bool>? _connectionSubscription;

  List<QueueTicket> _tickets = [];

  bool _isOnline = false;
  bool _isLoading = true;
  bool _isSyncing = false;

  int _pendingCount = 0;

  String get _ownerId => FirebaseAuth.instance.currentUser!.uid;

  @override
  void initState() {
    super.initState();
    _startScreen();
  }

  Future<void> _startScreen() async {
    await _loadTickets();

    final initialStatus =
        await _connectivity.hasNetworkInterface();

    if (!mounted) return;

    setState(() => _isOnline = initialStatus);

    _connectionSubscription =
        _connectivity.connectionStream.listen((online) async {
      if (!mounted) return;

      setState(() => _isOnline = online);

      if (online) {
        await _synchronize();
      }
    });

    if (initialStatus) {
      await _synchronize();
    }
  }

  Future<void> _loadTickets() async {
    try {
      final tickets = await _repository.getTickets(_ownerId);
      final count = await _repository.getPendingCount(_ownerId);

      if (!mounted) return;

      setState(() {
        _tickets = tickets;
        _pendingCount = count;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() => _isLoading = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not load local tickets: $error'),
        ),
      );
    }
  }

  Future<void> _synchronize() async {
    if (!_isOnline || _isSyncing) return;

    setState(() => _isSyncing = true);

    try {
      await _syncService.synchronize(_ownerId);
      await _loadTickets();
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Sync attempt failed: $error'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSyncing = false);
      }
    }
  }

  Future<void> _createTicket() async {
    String selectedService = 'Registrar';

    final service = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('New Queue Ticket'),
              content: DropdownButtonFormField<String>(
                value: selectedService,
                decoration: const InputDecoration(
                  labelText: 'Select Office',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'Registrar',
                    child: Text('Registrar'),
                  ),
                  DropdownMenuItem(
                    value: 'IT Help Desk',
                    child: Text('IT Help Desk'),
                  ),
                  DropdownMenuItem(
                    value: 'Guidance Office',
                    child: Text('Guidance Office'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(() {
                      selectedService = value;
                    });
                  }
                },
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(dialogContext);
                  },
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    Navigator.pop(
                      dialogContext,
                      selectedService,
                    );
                  },
                  child: const Text('Create'),
                ),
              ],
            );
          },
        );
      },
    );

    if (service == null) return;

    try {
      final now = DateTime.now();

      final ticket = QueueTicket(
        ticketNumber: 'Q-${now.millisecondsSinceEpoch}',
        service: service,
        status: 'waiting',
        syncStatus: 'pending',
        ownerId: _ownerId,
        createdAt: now.toIso8601String(),
      );

      await _repository.createTicket(ticket);
      await _loadTickets();

      if (_isOnline) {
        await _synchronize();
      }

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isOnline
                ? 'Ticket saved locally. Sync was attempted.'
                : 'Ticket saved locally while offline.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not create ticket: $error'),
        ),
      );
    }
  }

  Future<void> _changeStatus(
    QueueTicket ticket,
    String newStatus,
  ) async {
    if (ticket.id == null) return;

    await _repository.updateTicket(
      ticket.id!,
      newStatus,
    );

    await _loadTickets();

    if (_isOnline) {
      await _synchronize();
    }
  }

  Future<void> _deleteTicket(QueueTicket ticket) async {
    if (ticket.id == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete ticket?'),
        content: const Text(
          'This ticket will be removed locally. If it was already '
          'uploaded, its cloud copy will be deleted when synchronization '
          'succeeds.',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext, false);
            },
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dialogContext, true);
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    await _repository.deleteTicket(
      ticket.id!,
      _ownerId,
    );

    await _loadTickets();

    if (_isOnline) {
      await _synchronize();
    }
  }

  Future<void> _signOut() async {
    await FirebaseAuth.instance.signOut();
  }

  Widget _ticketCard(QueueTicket ticket) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.confirmation_number_outlined,
                  color: Colors.indigo,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    ticket.ticketNumber,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Delete ticket',
                  onPressed: () => _deleteTicket(ticket),
                  icon: const Icon(
                    Icons.delete_outline,
                    color: Colors.red,
                  ),
                ),
              ],
            ),
            Text('Office: ${ticket.service}'),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('Status: '),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButton<String>(
                    value: ticket.status,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(
                        value: 'waiting',
                        child: Text('Waiting'),
                      ),
                      DropdownMenuItem(
                        value: 'serving',
                        child: Text('Serving'),
                      ),
                      DropdownMenuItem(
                        value: 'completed',
                        child: Text('Completed'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        _changeStatus(ticket, value);
                      }
                    },
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Icon(
                  ticket.syncStatus == 'synced'
                      ? Icons.cloud_done
                      : Icons.cloud_upload_outlined,
                  size: 18,
                  color: ticket.syncStatus == 'synced'
                      ? Colors.green
                      : Colors.orange,
                ),
                const SizedBox(width: 6),
                Text(
                  ticket.syncStatus == 'synced'
                      ? 'Synced with Firebase'
                      : 'Pending synchronization',
                  style: TextStyle(
                    fontSize: 12,
                    color: ticket.syncStatus == 'synced'
                        ? Colors.green
                        : Colors.orange,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              'Created: ${ticket.createdAt}',
              style: const TextStyle(
                color: Colors.grey,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _connectionSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Student Queue'),
        actions: [
          IconButton(
            tooltip: 'Synchronize',
            onPressed: _isOnline && !_isSyncing
                ? _synchronize
                : null,
            icon: _isSyncing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.sync),
          ),
          IconButton(
            tooltip: 'Sign out',
            onPressed: _signOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: _isOnline
                ? Colors.green.shade100
                : Colors.orange.shade100,
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(
                  _isOnline ? Icons.wifi : Icons.wifi_off,
                  color: _isOnline
                      ? Colors.green.shade900
                      : Colors.orange.shade900,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _isOnline
                        ? 'Online – Sync is available'
                        : 'Offline – Changes saved locally',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'My Queue Tickets',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Chip(
                  avatar: const Icon(
                    Icons.cloud_upload,
                    size: 17,
                  ),
                  label: Text('$_pendingCount Pending'),
                ),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(
                    child: CircularProgressIndicator(),
                  )
                : _tickets.isEmpty
                    ? const Center(
                        child: Text(
                          'No queue tickets yet.\n'
                          'Tap New Ticket to begin.',
                          textAlign: TextAlign.center,
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _loadTickets,
                        child: ListView.builder(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                          ),
                          itemCount: _tickets.length,
                          itemBuilder: (context, index) {
                            return _ticketCard(_tickets[index]);
                          },
                        ),
                      ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createTicket,
        icon: const Icon(Icons.add),
        label: const Text('New Ticket'),
      ),
    );
  }
}
