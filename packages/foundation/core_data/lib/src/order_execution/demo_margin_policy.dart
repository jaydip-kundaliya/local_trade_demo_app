import '../account_funds/api/account_funds_local_api.dart';
import '../account_funds/models/order_cash_ledger.dart';
import '../orderbook/models/order_dto.dart';
import '../account_funds/models/account_funds_storage_dto.dart';

/// Hypothetical paper-trading policy only. Never authorizes an execution.
/// Existing cash-funded execution rules remain authoritative.
final class DemoMarginPolicy {
  const DemoMarginPolicy();

  static const version = 'demo-margin-v1';
  static const leverageExecutionEnabled = false;
  static const shortExecutionEnabled = false;
  static const _maxPaise = 9007199254740991;

  /// Rates are basis points of notional (premium for long options).
  /// Cash-funded products have no maintenance margin obligation.
  DemoMarginRates? rates({required String instrumentType,
      required String product, required bool short}) {
    final type = instrumentType.trim().toLowerCase();
    final mode = product.trim().toLowerCase();
    return switch ((type, mode, short)) {
      ('equity', 'delivery', false) => const DemoMarginRates(10000, 0),
      ('equity', 'intraday', _) => const DemoMarginRates(2500, 2000),
      ('future', 'intraday', _) => const DemoMarginRates(2500, 2000),
      ('future', 'overnight', _) => const DemoMarginRates(3500, 3000),
      ('option', 'intraday' || 'overnight', false) =>
        const DemoMarginRates(10000, 0),
      // Short options need scenario-based underlying/strike risk, not premium.
      _ => null,
    };
  }

  /// Whole units, not lots. For derivatives, units must match lot size.
  /// Prices and results are integer paise; obligations round upward.
  DemoMarginRequirement? calculate({required String instrumentType,
      required String product, required bool short, required int quantity,
      required int pricePaise, required int lotSize}) {
    if (quantity <= 0 || pricePaise <= 0 || lotSize <= 0) {
      throw ArgumentError('Quantity, price and lot size must be positive.');
    }
    final type = instrumentType.trim().toLowerCase();
    if (type != 'equity' && quantity % lotSize != 0) {
      throw ArgumentError('Derivative quantity must be a whole number of lots.');
    }
    final rule = rates(instrumentType: type, product: product, short: short);
    if (rule == null) return null;
    final notional = _checked(BigInt.from(quantity) * BigInt.from(pricePaise));
    return DemoMarginRequirement(
      notionalPaise: notional,
      initialPaise: _ceilRate(notional, rule.initialBps),
      maintenancePaise: _ceilRate(notional, rule.maintenanceBps),
      rates: rule,
    );
  }

  static int _ceilRate(int amount, int bps) => _checked(
      (BigInt.from(amount) * BigInt.from(bps) + BigInt.from(9999)) ~/
          BigInt.from(10000));

  static int _checked(BigInt value) {
    if (value.abs() > BigInt.from(_maxPaise)) {
      throw RangeError('Amount exceeds supported exact paise range.');
    }
    return value.toInt();
  }

  static int _paise(double amount) {
    if (!amount.isFinite || amount.abs() > _maxPaise / 100) {
      throw ArgumentError('Invalid account amount.');
    }
    return (amount * 100).round();
  }

  /// Uses committed cash after existing reservations. Does not subtract
  /// invested cost again, or count unrealised profits as spendable funds.
  DemoAvailableMargin available(AccountFundsStorageDto account) {
    final cash = _paise(account.availableBalance);
    final reserved = _paise(account.reservedBalance);
    final settled = account.settledBalance;
    if (reserved < 0 || (settled != null &&
        _paise(settled) - reserved != cash)) {
      throw StateError('Account balances do not reconcile.');
    }
    return DemoAvailableMargin(
      availablePaise: cash > 0 ? cash : 0,
      deficitPaise: cash < 0 ? -cash : 0,
      reservedCashPaise: reserved,
      settledCashPaise: settled == null ? null : _paise(settled),
    );
  }

  /// Assess the incremental full-cash impact of an order mutation against
  /// the committed account, inside the existing serialized mutation boundary.
  /// This does not authorize leverage or a short position.
  DemoCashFundingAssessment assessCashMutation(AccountFundsStorageDto account, {
    OrderDto? before, required OrderDto after,
  }) {
    if (before != null && (before.id != after.id || before.side != after.side ||
        before.productType != after.productType || before.fundId != after.fundId ||
        before.exchange != after.exchange || before.productScoped != after.productScoped)) {
      throw ArgumentError('Order funding identity changed.');
    }
    if (after.side != 'buy') throw ArgumentError('Expected a buy order.');
    final cash = available(account);
    final previous = OrderCashLedger(before == null ? const <OrderDto>[] : [before]);
    final next = OrderCashLedger([after]);
    final delta = _checked(BigInt.from(next.settledPaise) -
        BigInt.from(next.reservedPaise) - BigInt.from(previous.settledPaise) +
        BigInt.from(previous.reservedPaise));
    final remaining = _checked(BigInt.from(cash.availablePaise) -
        BigInt.from(cash.deficitPaise) + BigInt.from(delta));
    return DemoCashFundingAssessment(deltaPaise: delta,
        availableAfterPaise: remaining, reservedBeforePaise: previous.reservedPaise,
        reservedAfterPaise: next.reservedPaise);
  }

  /// Read-only preview for a proposed long entry, not order authorization.
  /// The current engine requires full cash even when the hypothetical policy
  /// has a lower initial margin. Per-unit fees match conservative reservation.
  DemoMarginPreview? previewLongEntry({required String instrumentType,
      required String product, required int quantity, required int pricePaise,
      required int lotSize, required int availableCashPaise}) {
    final requirement = calculate(instrumentType: instrumentType,
        product: product, short: false, quantity: quantity,
        pricePaise: pricePaise, lotSize: lotSize);
    if (requirement == null) return null;
    final required = OrderCashLedger.requiredForBuy(quantity, pricePaise, product);
    _checked(BigInt.from(availableCashPaise));
    final available = availableCashPaise < 0 ? 0 : availableCashPaise;
    final deficit = availableCashPaise < 0 ? -availableCashPaise : 0;
    final shortfall = required > available ? required - available : 0;
    return DemoMarginPreview(requirement: requirement,
        fullCashRequiredPaise: required, availableCashPaise: available,
        fullCashShortfallPaise: shortfall, existingCashDeficitPaise: deficit);
  }

  /// Uses a committed wallet read. Callers must still revalidate at execution.
  Future<DemoMarginPreview?> readLongEntryPreview(AccountFundsLocalApi wallet, {
      required String instrumentType, required String product,
      required int quantity, required int pricePaise, required int lotSize}) async {
    final funds = await readAvailable(wallet);
    return previewLongEntry(instrumentType: instrumentType, product: product,
        quantity: quantity, pricePaise: pricePaise, lotSize: lotSize,
        availableCashPaise: funds.availablePaise - funds.deficitPaise);
  }

  /// Reads the existing wallet/ledger service, without modifying any balance.
  Future<DemoAvailableMargin> readAvailable(AccountFundsLocalApi wallet) async =>
      available(await wallet.read());
}

final class DemoMarginRates {
  const DemoMarginRates(this.initialBps, this.maintenanceBps);
  final int initialBps;
  final int maintenanceBps;
}

final class DemoMarginRequirement {
  const DemoMarginRequirement({required this.notionalPaise,
      required this.initialPaise, required this.maintenancePaise,
      required this.rates});
  final int notionalPaise;
  final int initialPaise;
  final int maintenancePaise;
  final DemoMarginRates rates;
}

final class DemoAvailableMargin {
  const DemoAvailableMargin({required this.availablePaise,
      required this.deficitPaise, this.reservedCashPaise = 0,
      this.settledCashPaise});
  final int availablePaise;
  final int deficitPaise;
  final int reservedCashPaise;
  final int? settledCashPaise;
}

/// A hypothetical policy comparison alongside current cash-only funding.
final class DemoMarginPreview {
  const DemoMarginPreview({required this.requirement,
      required this.fullCashRequiredPaise, required this.availableCashPaise,
      required this.fullCashShortfallPaise, this.existingCashDeficitPaise = 0});
  final DemoMarginRequirement requirement;
  final int fullCashRequiredPaise;
  final int availableCashPaise;
  final int fullCashShortfallPaise;
  final int existingCashDeficitPaise;
  /// Read-only funding assessment, not an execution authorization.
  bool get hasFundingWarning => existingCashDeficitPaise > 0 || fullCashShortfallPaise > 0;
  int get totalCashRecoveryRequiredPaise => DemoMarginPolicy._checked(
      BigInt.from(existingCashDeficitPaise) + BigInt.from(fullCashShortfallPaise));
  bool get leverageEnabled => DemoMarginPolicy.leverageExecutionEnabled;
}

/// Incremental full-cash funding result; positive delta releases cash.
final class DemoCashFundingAssessment {
  const DemoCashFundingAssessment({required this.deltaPaise,
      required this.availableAfterPaise, required this.reservedBeforePaise,
      required this.reservedAfterPaise});
  final int deltaPaise;
  final int availableAfterPaise;
  final int reservedBeforePaise;
  final int reservedAfterPaise;
  bool get funded => availableAfterPaise >= 0;
  int get deficitPaise => availableAfterPaise < 0 ? -availableAfterPaise : 0;
}
