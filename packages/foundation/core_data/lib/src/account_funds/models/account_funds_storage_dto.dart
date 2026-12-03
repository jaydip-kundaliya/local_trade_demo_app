import 'local_fund_deposit_dto.dart';

class AccountFundsStorageDto {
  const AccountFundsStorageDto({
    required this.availableBalance,
    required this.deposits,
    this.reservedBalance = 0,
    this.utilisedBalance = 0,
    this.settledBalance,
    this.withdrawals = const [],
    this.primaryBankId,
  });

  factory AccountFundsStorageDto.empty() => const AccountFundsStorageDto(
    availableBalance: 0,
    deposits: <LocalFundDepositDto>[],
  );

  factory AccountFundsStorageDto.fromJson(Map<String, dynamic> json) {
    if (json['availableBalance'] is! num || json['deposits'] is! List) {
      throw const FormatException('Invalid account funds document.');
    }
    return AccountFundsStorageDto(
      availableBalance: (json['availableBalance'] as num).toDouble(),
      primaryBankId: json['primaryBankId'] as String?,
      withdrawals: List<LocalFundDepositDto>.unmodifiable((json['withdrawals'] as List? ?? const []).map((v) => LocalFundDepositDto.fromJson(v as Map<String, dynamic>))),
      deposits: List<LocalFundDepositDto>.unmodifiable(
        (json['deposits'] as List).map((value) {
          if (value is! Map<String, dynamic>) {
            throw const FormatException('Invalid fund deposit entry.');
          }
          return LocalFundDepositDto.fromJson(value);
        }),
      ),
    );
  }

  final double availableBalance;
  final double reservedBalance;
  final double utilisedBalance;
  final double? settledBalance;
  final List<LocalFundDepositDto> deposits;
  final List<LocalFundDepositDto> withdrawals;
  final String? primaryBankId;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'availableBalance': availableBalance,
    'primaryBankId': primaryBankId,
    'withdrawals': withdrawals.map((v) => v.toJson()).toList(),
    'deposits': deposits.map((deposit) => deposit.toJson()).toList(),
  };
}
