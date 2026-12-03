import 'dart:async';

import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../data/order_book_repository.dart';

/// Current public market quote, independent of private order and fill values.
/// Each mounted row owns a lease; the manager deduplicates native subscriptions.
class OrderPublicQuote extends StatefulWidget {
  const OrderPublicQuote({required this.order, required this.repository, super.key});

  final OrderDto order;
  final OrderBookRepository repository;

  @override
  State<OrderPublicQuote> createState() => _OrderPublicQuoteState();
}

class _OrderPublicQuoteState extends State<OrderPublicQuote> {
  LivePriceLease? _lease;
  StreamSubscription<LivePriceBatch>? _subscription;
  String? _marketKey;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_connect());
  }

  @override
  void didUpdateWidget(covariant OrderPublicQuote oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.order.fundId != widget.order.fundId ||
        oldWidget.order.exchange != widget.order.exchange ||
        oldWidget.repository != widget.repository) {
      _marketKey = null;
      unawaited(_connect());
    }
  }

  Future<void> _release() async {
    final subscription = _subscription;
    final lease = _lease;
    _subscription = null;
    _lease = null;
    try {
      await subscription?.cancel();
    } finally {
      await lease?.dispose();
    }
  }

  Future<void> _connect() async {
    final revision = ++_revision;
    try {
      await _release();
      if (!mounted || revision != _revision) return;
      final repository = widget.repository;
      final seed = await repository.publicQuoteSeed(widget.order);
      if (!mounted || revision != _revision || seed == null) return;
      final key = seed.marketKey;
      final lease = repository.prices.acquire(instruments: [seed]);
      _lease = lease;
      _subscription = lease.stream.listen((batch) {
        if (!mounted || revision != _revision) return;
        if (batch.updates.any((tick) => tick.instrumentId == key)) {
          setState(() {});
        }
      }, onError: (Object error, StackTrace stack) {
        AppErrorReporter.report('orderBook.publicQuote', error, stack);
      });
      setState(() => _marketKey = key);
    } catch (error, stack) {
      AppErrorReporter.report('orderBook.publicQuote', error, stack);
    }
  }

  @override
  void dispose() {
    ++_revision;
    unawaited(_release().catchError((Object error, StackTrace stack) {
      AppErrorReporter.report('orderBook.releaseQuote', error, stack);
    }));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final key = _marketKey;
    final tick = key == null ? null : widget.repository.prices.latestFor(key);
    // The timestamp identifies the quote even if the market has since closed.
    return Text(
      tick == null
          ? 'LTP: Unavailable'
          : 'LTP: ${FinancialFormatter.price(tick.ltp)} · ${_clock(tick.timestamp)}',
      style: context.appTextStyles.bodySecondary,
    );
  }

  String _clock(DateTime time) {
    final local = time.toLocal();
    return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}:${local.second.toString().padLeft(2, '0')}';
  }
}
