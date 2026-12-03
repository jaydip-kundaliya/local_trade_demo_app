import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:account_funds/src/wallet_repository.dart';
void main(){
  test('cash reconciliation matches deposits, withdrawals, reservations',(){
    final at=DateTime.utc(2026,12,3);
    final view=WalletView(AccountFundsStorageDto(availableBalance:700,reservedBalance:100,settledBalance:800,deposits:[LocalFundDepositDto(id:'d',amount:1000,bankId:'bank_hdfc_demo',createdAt:at)],withdrawals:[LocalFundDepositDto(id:'w',amount:200,bankId:'bank_hdfc_demo',createdAt:at)]),DemoLinkedBanks.all,[]);
    expect(view.cashDifferencePaise,0);
    expect(view.reservationDifferencePaise,0);
    expect(view.entries.length,2);
  });
  test('legacy unmatched cash is reported rather than silently repaired',(){
    final view=WalletView(const AccountFundsStorageDto(availableBalance:100,deposits:[]),DemoLinkedBanks.all,[]);
    expect(view.cashDifferencePaise,10000);
  });
}
