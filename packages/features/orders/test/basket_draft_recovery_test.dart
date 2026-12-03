import 'package:flutter_test/flutter_test.dart';
import '../lib/src/order_placement/domain/entities/basket_draft.dart';
import '../lib/src/order_placement/domain/enums/order_enums.dart';

void main() {
  const a = BasketLegDraft(id: 'a', fundId: 'one', exchange: TradeExchange.nse,
    product: TradeProduct.delivery, quantity: 10);
  const b = BasketLegDraft(id: 'b', fundId: 'two', exchange: TradeExchange.bse,
    product: TradeProduct.delivery, quantity: 5, side: OrderSide.sell,
    orderType: TradeOrderType.limit, limitPrice: 100);
  test('request IDs persist across lost acknowledgment and restart', () {
    final started = BasketDraft(id: 'id', legs: [a,b]).begin();
    final restored = BasketDraft.decode(started.encode());
    expect(restored.started, isTrue);
    expect(restored.requestId(restored.legs.first), 'basket_id_a');
    final next = BasketDraft.decode(restored.acknowledge('a').encode());
    expect(next.legs.first.acknowledged, isTrue);
    expect(next.legs.last.acknowledged, isFalse);
    expect(next.requestId(next.legs.last), 'basket_id_b');
    expect(next.acknowledge('b').complete, isTrue);
    expect(next.legs.last.limitPrice, 100);
  });
  test('duplicate IDs and malformed persisted drafts are rejected', () {
    expect(() => BasketDraft(id: 'id', legs: [a,a]), throwsFormatException);
    expect(() => BasketDraft(id: 'id', legs: [a.acknowledge()]), throwsFormatException);
    expect(() => BasketDraft.decode('{"version":2}'), throwsFormatException);
    expect(() => BasketDraft(id: 'id', legs: [], started: true), throwsFormatException);
  });
}
