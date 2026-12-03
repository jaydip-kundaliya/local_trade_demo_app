import 'package:account_funds/src/wallet_repository.dart';
import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryStorage implements KeyValueStorage {
  final values = <String, String>{};
  bool failRemove = false;
  @override Future<String?> getString(String key) async => values[key];
  @override Future<void> setString(String key, String value) async { values[key] = value; }
  @override Future<void> remove(String key) async { if (failRemove) throw StateError('simulated crash'); values.remove(key); }
  @override Future<void> clear() async { values.clear(); }
}
class MemoryOrders implements OrderBookLocalApi {
  @override dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
void main() {
  test('bank changes persist and default bank cannot be removed', () async {
    final storage = MemoryStorage();
    final api = AccountFundsLocalApiImpl.forTests(storage);
    final repo = WalletRepository(api, OrderStore(MemoryOrders()), storage);
    await repo.saveBank(name: 'Fictional Test', last4: '1234', type: 'current');
    final restored = AccountFundsLocalApiImpl.forTests(storage);
    await restored.read();
    final bank = restored.linkedBanks.singleWhere((b) => b.bankName == 'Fictional Test');
    expect(bank.last4, '1234');
    await expectLater(restored.removeDemoBank('bank_hdfc_demo'), throwsA(isA<AccountFundsException>()));
    await restored.removeDemoBank(bank.id);
    expect(restored.linkedBanks.any((b) => b.id == bank.id), isFalse);
  });
  test('transfer lifecycle records completed and preflight failed requests', () async {
    final storage = MemoryStorage();
    final api = AccountFundsLocalApiImpl.forTests(storage);
    final repo = WalletRepository(api, OrderStore(MemoryOrders()), storage);
    await repo.transfer(deposit: true, amount: 100, bank: 'bank_hdfc_demo');
    await expectLater(repo.transfer(deposit: false, amount: 101, bank: 'bank_hdfc_demo'), throwsStateError);
    expect((await repo.transferHistory()).map((r) => r.status), ['Completed', 'Failed']);
    expect(await repo.pendingTransfer(), isNull);
    expect((await api.read()).availableBalance, 100);
  });
  test('committed transfer with failed intent cleanup retries same ID after reload', () async {
    final storage = MemoryStorage();
    final store = OrderStore(MemoryOrders());
    final api = AccountFundsLocalApiImpl.forTests(storage);
    final first = WalletRepository(api, store, storage);
    storage.failRemove = true;
    await expectLater(first.transfer(deposit: true, amount: 100, bank: 'bank_hdfc_demo'), throwsStateError);
    final pending = await first.pendingTransfer();
    expect(pending, isNotNull);
    expect((await api.read()).availableBalance, 100);
    storage.failRemove = false;
    final restored = WalletRepository(AccountFundsLocalApiImpl.forTests(storage), store, storage);
    expect((await restored.pendingTransfer())!.id, pending!.id);
    await restored.retryPendingTransfer();
    expect(await restored.pendingTransfer(), isNull);
    expect((await api.read()).availableBalance, 100);
  });
  test('pending intent blocks new transfers and wallet reset', () async {
    final storage = MemoryStorage();
    final repo = WalletRepository(AccountFundsLocalApiImpl.forTests(storage), OrderStore(MemoryOrders()), storage);
    storage.failRemove = true;
    await expectLater(repo.transfer(deposit: true, amount: 100, bank: 'bank_hdfc_demo'), throwsStateError);
    await expectLater(repo.transfer(deposit: true, amount: 100, bank: 'bank_hdfc_demo'), throwsStateError);
    await expectLater(repo.reset(), throwsStateError);
  });
}
