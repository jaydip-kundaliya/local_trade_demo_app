import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'order_engine_rules_test.dart' show MemoryOrders, sample;

class WalletMemoryStorage implements KeyValueStorage {
  final values = <String,String>{};
  @override Future<String?> getString(String key) async => values[key];
  @override Future<void> setString(String key,String value) async { values[key]=value; }
  @override Future<void> remove(String key) async { values.remove(key); }
  @override Future<void> clear() async { values.clear(); }
}
void main() {
  const bank = 'bank_hdfc_demo';
  test('withdrawals survive reload and cannot be duplicated', () async {
    final storage = WalletMemoryStorage();
    final api = AccountFundsLocalApiImpl.forTests(storage);
    await api.addFunds(depositId:'d1',amount:1000,bankId:bank);
    await api.withdrawFunds(withdrawalId:'w1',amount:200,bankId:bank);
    await api.selectPrimaryBank('bank_axis_demo');
    await api.addFunds(depositId:'d2',amount:10,bankId:bank);
    final restored = AccountFundsLocalApiImpl.forTests(storage);
    final view = await restored.read();
    expect(view.availableBalance,810);
    expect(view.withdrawals.single.amount,200);
    expect(view.primaryBankId,'bank_axis_demo');
    await expectLater(restored.withdrawFunds(withdrawalId:'w1',amount:200,bankId:bank),throwsA(isA<AccountFundsException>()));
  });
  test('pending order reserves cash; cancellation releases it', () async {
    final store=OrderStore(MemoryOrders());
    final api=AccountFundsLocalApiImpl.forTests(WalletMemoryStorage(),orders:store);
    await api.addFunds(depositId:'d',amount:1500,bankId:bank);
    await store.append(sample('pending'));
    expect((await api.read()).reservedBalance,1001);
    await expectLater(api.withdrawFunds(withdrawalId:'w',amount:500,bankId:bank),throwsA(isA<AccountFundsException>()));
    await store.cancel('pending');
    expect((await api.withdrawFunds(withdrawalId:'w',amount:500,bankId:bank)).availableBalance,1000);
    await expectLater(api.resetWallet(),throwsA(isA<AccountFundsException>()));
  });
  test('concurrent withdrawals cannot overdraw', () async {
    final api=AccountFundsLocalApiImpl.forTests(WalletMemoryStorage(),orders:OrderStore(MemoryOrders()));
    await api.addFunds(depositId:'d',amount:100,bankId:bank);
    Future<bool> withdraw(String id) async {try {await api.withdrawFunds(withdrawalId:id,amount:75,bankId:bank);return true;} on AccountFundsException {return false;}}
    expect((await Future.wait([withdraw('a'),withdraw('b')])).where((v)=>v).length,1);
    expect((await api.read()).availableBalance,25);
    expect((await api.resetWallet()).availableBalance,0);
  });
  test('legacy wallet JSON defaults new fields', () {
    final dto=AccountFundsStorageDto.fromJson({'availableBalance':42,'deposits':[]});
    expect(dto.withdrawals,isEmpty);
    expect(dto.primaryBankId,isNull);
  });
}
