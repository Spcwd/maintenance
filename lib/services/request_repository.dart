import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/maintenance_request.dart';

class RequestRepository {
  static const _table = 'maintenance_requests';

  SupabaseClient get _db => Supabase.instance.client;

  /// All saved requests, newest first.
  Future<List<MaintenanceRequest>> fetchAll() async {
    final rows =
        await _db.from(_table).select().order('created_at', ascending: false);
    return rows
        .map<MaintenanceRequest>((r) => MaintenanceRequest.fromMap(r))
        .toList();
  }

  static String _formatId(int number) =>
      'MR-${number.toString().padLeft(4, '0')}';

  DateTime _requestDate(Map<String, dynamic> row) {
    final value = row['requested_at'] ?? row['date'];
    if (value is! String) {
      throw const FormatException('Request is missing its requested date');
    }
    return DateTime.parse(value).toLocal();
  }

  DateTime _createdAt(Map<String, dynamic> row) {
    final value = row['created_at'];
    if (value is! String) {
      throw const FormatException('Request is missing its creation time');
    }
    return DateTime.parse(value).toLocal();
  }

  /// Calculates the number this request would have in date/time order.
  Future<String> previewIdForDate(
    DateTime date, {
    String? existingId,
    required DateTime enteredAt,
  }) async {
    final rows = await _db
        .from(_table)
        .select('id, requested_at, date, created_at');

    var candidateCreatedAt = enteredAt;
    if (existingId != null) {
      Map<String, dynamic>? target;
      for (final row in rows) {
        if (row['id'] == existingId) {
          target = row;
          break;
        }
      }
      if (target == null) {
        throw StateError('This request no longer exists. Refresh and try again.');
      }
      candidateCreatedAt = _createdAt(target);
    }

    var earlierRequests = 0;
    for (final row in rows) {
      final id = row['id'] as String;
      if (id == existingId) continue;
      final createdAt = _createdAt(row);
      final dateOrder = _requestDate(row).compareTo(date);
      final creationOrder =
          dateOrder == 0 ? createdAt.compareTo(candidateCreatedAt) : 0;
      final idOrder = dateOrder == 0 &&
              creationOrder == 0
          ? id.compareTo(existingId ?? '__mr_new_preview')
          : 0;
      if (dateOrder < 0 ||
          (dateOrder == 0 &&
              (creationOrder < 0 || (creationOrder == 0 && idOrder < 0)))) {
        earlierRequests++;
      }
    }

    return _formatId(earlierRequests + 1);
  }

  /// Saves and resequences requests atomically on the database.
  Future<String> save(MaintenanceRequest request, {String? existingId}) async {
    final result = await _db.rpc(
      'save_maintenance_request',
      params: {
        'p_request': request.toMap(),
        'p_existing_id': existingId,
      },
    );
    if (result is! String || !RegExp(r'^MR-\d{4,}$').hasMatch(result)) {
      throw StateError('The database returned an invalid request number.');
    }
    return result;
  }

  Future<void> updateStatus(
      String id, String status, DateTime? completedAt) async {
    await _db.from(_table).update({
      'status': status,
      'completed_at': completedAt?.toUtc().toIso8601String(),
    }).eq('id', id);
  }

  Future<void> delete(String id) async {
    await _db.rpc('delete_maintenance_request', params: {'p_id': id});
  }
}