import 'package:core_data/core_data.dart';

import '../../domain/entities/order_instrument.dart';
import '../../domain/enums/order_enums.dart';

abstract final class OrderInstrumentMapper {
  static double? _offset(FundDto fund, TradeExchange exchange, bool bid) {
    final selected = fund.forExchange(exchange);
    final levels = bid ? selected.marketDepth.bids : selected.marketDepth.asks;
    final prices = levels.map((level) => level.price).where((price) => price.isFinite && price > 0 && (bid ? price <= selected.ltp : price >= selected.ltp)).toList()..sort();
    if (prices.isEmpty) return null;
    return (bid ? prices.last : prices.first) - selected.ltp;
  }
  static OrderInstrument toDomain(FundDto dto) {
    final type = switch (dto.instrumentType.trim().toUpperCase()) {
      'FUTURE' => OrderInstrumentType.future,
      'OPTION' => OrderInstrumentType.option,
      _ => OrderInstrumentType.equity,
    };
    final exchange = dto.exchange.toUpperCase() == 'BSE'
        ? TradeExchange.bse
        : TradeExchange.nse;
    return OrderInstrument(
      id: dto.id,
      symbol: dto.symbol,
      companyName: dto.companyName,
      instrumentType: type,
      availableExchanges: dto.availableExchanges,
      defaultExchange: exchange,
      exchange: exchange,
      marketByExchange: {
        for (final listing in dto.listings)
          listing.exchange: OrderMarketListing(
            ltp: listing.ltp,
            previousClose: listing.previousClose,
            tickSize: listing.tickSize,
            bidOffset: _offset(dto, listing.exchange, true),
            askOffset: _offset(dto, listing.exchange, false),
          ),
      },
      ltp: dto.ltp,
      change: dto.change,
      changePercent: dto.changePercent,
      lotSize: dto.lotSize < 1 ? 1 : dto.lotSize,
      tickSize: dto.tickSize,
      previousClose: dto.previousClose,
      allowedOrderTypes: TradeOrderType.values,
      allowedProducts: type == OrderInstrumentType.equity
          ? const [TradeProduct.delivery, TradeProduct.intraday]
          : const [TradeProduct.intraday, TradeProduct.overnight],
    );
  }
}
