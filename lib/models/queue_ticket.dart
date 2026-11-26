
class QueueTicket {
  final int? id;
  final String ticketNumber;
  final String service;
  final String status;
  final String syncStatus;
  final String ownerId;
  final String createdAt;

  const QueueTicket({
    this.id,
    required this.ticketNumber,
    required this.service,
    required this.status,
    required this.syncStatus,
    required this.ownerId,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'ticket_number': ticketNumber,
      'service': service,
      'status': status,
      'sync_status': syncStatus,
      'owner_id': ownerId,
      'created_at': createdAt,
    };
  }

  factory QueueTicket.fromMap(Map<String, dynamic> map) {
    return QueueTicket(
      id: map['id'] as int?,
      ticketNumber: map['ticket_number'] as String,
      service: map['service'] as String,
      status: map['status'] as String,
      syncStatus: map['sync_status'] as String,
      ownerId: map['owner_id'] as String,
      createdAt: map['created_at'] as String,
    );
  }

  QueueTicket copyWith({
    int? id,
    String? status,
    String? syncStatus,
  }) {
    return QueueTicket(
      id: id ?? this.id,
      ticketNumber: ticketNumber,
      service: service,
      status: status ?? this.status,
      syncStatus: syncStatus ?? this.syncStatus,
      ownerId: ownerId,
      createdAt: createdAt,
    );
  }
}
