import 'dart:async';

/// One place in the [GpuJobQueue].
class GpuQueueTicket {
  GpuQueueTicket._(this.id);

  final int id;
  final Completer<bool> _gate = Completer<bool>();
  bool _cancelled = false;

  bool get isCancelled => _cancelled;
}

/// Single-slot GPU job queue: only one GPU or encoder job runs at a time.
///
/// The RTX 2060 6 GB target runs one model or one GPU encode at a time; other
/// jobs wait in FIFO order and get the queue position through [onWaiting].
/// [cancel] removes a waiting ticket at once, and lets a running job stop on
/// its own cancel path.
class GpuJobQueue {
  final List<GpuQueueTicket> _waiting = [];
  GpuQueueTicket? _running;
  int _sequence = 0;

  bool get isBusy => _running != null;
  int get waitingCount => _waiting.length;

  /// Adds a job to the queue. [onWaiting] is called with the number of jobs
  /// ahead (1 = next in line) when another job is running.
  GpuQueueTicket enqueue({void Function(int ahead)? onWaiting}) {
    final ticket = GpuQueueTicket._(++_sequence);
    if (_running != null) {
      _waiting.add(ticket);
      onWaiting?.call(_waiting.length);
    } else {
      _running = ticket;
      ticket._gate.complete(true);
    }
    return ticket;
  }

  /// Waits for the turn of [ticket]. False when it was cancelled while waiting.
  Future<bool> wait(GpuQueueTicket ticket) => ticket._gate.future;

  /// True when [ticket] already owns the slot (the queue was free, or the
  /// previous job just released it). Used to start the job without an await.
  bool isGranted(GpuQueueTicket ticket) =>
      identical(_running, ticket) && !ticket._cancelled && ticket._gate.isCompleted;

  /// Releases the slot after the job of [ticket] finished.
  void release(GpuQueueTicket ticket) {
    if (!identical(_running, ticket)) return;
    _running = null;
    _pump();
  }

  void _pump() {
    while (_running == null && _waiting.isNotEmpty) {
      final next = _waiting.removeAt(0);
      if (next._cancelled) {
        if (!next._gate.isCompleted) next._gate.complete(false);
        continue;
      }
      _running = next;
      if (!next._gate.isCompleted) next._gate.complete(true);
    }
  }

  /// Cancels a ticket. A waiting ticket is removed at once; a running ticket is
  /// only marked, so its owner can stop its process and release the slot.
  void cancel(GpuQueueTicket ticket) {
    ticket._cancelled = true;
    if (_waiting.remove(ticket)) {
      if (!ticket._gate.isCompleted) ticket._gate.complete(false);
    }
  }

  /// Runs [task] when the slot is free. Throws [GpuQueueCancelled] when the
  /// ticket is cancelled before it starts.
  Future<T> run<T>(Future<T> Function() task, {void Function(int ahead)? onWaiting}) async {
    final ticket = enqueue(onWaiting: onWaiting);
    final ok = await wait(ticket);
    if (!ok) throw const GpuQueueCancelled();
    try {
      return await task();
    } finally {
      release(ticket);
    }
  }
}

class GpuQueueCancelled implements Exception {
  const GpuQueueCancelled();
}
