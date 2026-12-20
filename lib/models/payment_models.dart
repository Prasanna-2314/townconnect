class PayoutAccountInput {
  final String fullName;
  final String phone;
  final String email;
  final String pan;
  final String businessType;
  final String? bankAccountNumber;
  final String? ifscCode;
  final String? upiId;

  const PayoutAccountInput({
    required this.fullName,
    required this.phone,
    required this.email,
    required this.pan,
    this.businessType = 'individual',
    this.bankAccountNumber,
    this.ifscCode,
    this.upiId,
  });

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'full_name': fullName.trim(),
      'phone': phone.trim(),
      'email': email.trim(),
      'pan': pan.trim().toUpperCase(),
      'business_type': businessType.trim(),
    };
    if (bankAccountNumber != null && bankAccountNumber!.trim().isNotEmpty) {
      map['bank_account_number'] = bankAccountNumber!.trim();
    }
    if (ifscCode != null && ifscCode!.trim().isNotEmpty) {
      map['ifsc_code'] = ifscCode!.trim().toUpperCase();
    }
    if (upiId != null && upiId!.trim().isNotEmpty) {
      map['upi_id'] = upiId!.trim();
    }
    return map;
  }
}

class JobPayOrderModel {
  final int paymentId;
  final int bookingId;
  final String orderId;
  final int amountPaise;
  final int commissionPaise;
  final int workerAmountPaise;
  final String currency;
  final String keyId;

  const JobPayOrderModel({
    required this.paymentId,
    required this.bookingId,
    required this.orderId,
    required this.amountPaise,
    required this.commissionPaise,
    required this.workerAmountPaise,
    required this.currency,
    required this.keyId,
  });

  double get amountInr => amountPaise / 100.0;
  double get commissionInr => commissionPaise / 100.0;
  double get workerAmountInr => workerAmountPaise / 100.0;

  factory JobPayOrderModel.fromJson(Map<String, dynamic> json) {
    return JobPayOrderModel(
      paymentId: (json['payment_id'] as num).toInt(),
      bookingId: (json['booking_id'] as num).toInt(),
      orderId: (json['order_id'] as String?) ?? '',
      amountPaise: (json['amount'] as num).toInt(),
      commissionPaise: (json['commission_paise'] as num?)?.toInt() ?? 0,
      workerAmountPaise: (json['worker_amount_paise'] as num?)?.toInt() ?? 0,
      currency: (json['currency'] as String?) ?? 'INR',
      keyId: (json['key_id'] as String?) ?? '',
    );
  }
}

class PaymentModel {
  final int id;
  final int bookingId;
  final int customerId;
  final int workerProfileId;
  final String? serviceType;
  final String? customerName;
  final String? workerName;
  final int amountPaise;
  final int commissionPaise;
  final int workerAmountPaise;
  final String currency;
  final String status;
  final String? razorpayOrderId;
  final String? razorpayPaymentId;
  final String? transferId;
  final String? transferStatus;
  final bool onHold;
  final String? refundId;
  final String? failureReason;
  final DateTime? paidAt;
  final DateTime? releasedAt;
  final DateTime? refundedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  const PaymentModel({
    required this.id,
    required this.bookingId,
    required this.customerId,
    required this.workerProfileId,
    this.serviceType,
    this.customerName,
    this.workerName,
    required this.amountPaise,
    required this.commissionPaise,
    required this.workerAmountPaise,
    required this.currency,
    required this.status,
    this.razorpayOrderId,
    this.razorpayPaymentId,
    this.transferId,
    this.transferStatus,
    required this.onHold,
    this.refundId,
    this.failureReason,
    this.paidAt,
    this.releasedAt,
    this.refundedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  double get amountInr => amountPaise / 100.0;
  double get commissionInr => commissionPaise / 100.0;
  double get workerAmountInr => workerAmountPaise / 100.0;

  bool get isPaidOrBeyond =>
      status == 'paid' || status == 'held' || status == 'released';

  bool get canRelease => status == 'paid' || status == 'held';

  String get displayStatus {
    switch (status) {
      case 'created':
        return 'Checkout Started';
      case 'paid':
        return 'Paid';
      case 'held':
        return 'Pending (Held)';
      case 'released':
        return 'Released';
      case 'refunded':
        return 'Refunded';
      case 'failed':
        return 'Failed';
      default:
        return status;
    }
  }

  factory PaymentModel.fromJson(Map<String, dynamic> json) {
    final status = (json['status'] as String?) ?? 'created';
    return PaymentModel(
      id: (json['id'] as num).toInt(),
      bookingId: (json['booking_id'] as num).toInt(),
      customerId: (json['customer_id'] as num).toInt(),
      workerProfileId: (json['worker_profile_id'] as num).toInt(),
      serviceType: json['service_type'] as String?,
      customerName: json['customer_name'] as String?,
      workerName: json['worker_name'] as String?,
      amountPaise: (json['amount_paise'] as num).toInt(),
      commissionPaise: (json['commission_paise'] as num).toInt(),
      workerAmountPaise: (json['worker_amount_paise'] as num).toInt(),
      currency: (json['currency'] as String?) ?? 'INR',
      status: status,
      razorpayOrderId: json['razorpay_order_id'] as String?,
      razorpayPaymentId: json['razorpay_payment_id'] as String?,
      transferId:
          (json['razorpay_transfer_id'] ?? json['transfer_id']) as String?,
      transferStatus: json['transfer_status'] as String?,
      onHold: (json['on_hold'] as bool?) ?? (status == 'paid' || status == 'held'),
      refundId: (json['razorpay_refund_id'] ?? json['refund_id']) as String?,
      failureReason: json['failure_reason'] as String?,
      paidAt: json['paid_at'] != null
          ? DateTime.tryParse(json['paid_at'].toString())
          : null,
      releasedAt: json['released_at'] != null
          ? DateTime.tryParse(json['released_at'].toString())
          : null,
      refundedAt: json['refunded_at'] != null
          ? DateTime.tryParse(json['refunded_at'].toString())
          : null,
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(json['updated_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

class WorkerEarningsModel {
  final String kycStatus;
  final String? razorpayAccountId;
  final String? payoutAccountLast4;
  final int totalEarnedPaise;
  final int pendingHeldPaise;
  final int releasedPaise;
  final int totalCommissionPaise;
  final List<PaymentModel> transactions;

  const WorkerEarningsModel({
    required this.kycStatus,
    this.razorpayAccountId,
    this.payoutAccountLast4,
    required this.totalEarnedPaise,
    required this.pendingHeldPaise,
    required this.releasedPaise,
    required this.totalCommissionPaise,
    required this.transactions,
  });

  double get totalEarnedInr => totalEarnedPaise / 100.0;
  double get pendingHeldInr => pendingHeldPaise / 100.0;
  double get releasedInr => releasedPaise / 100.0;
  double get totalCommissionInr => totalCommissionPaise / 100.0;

  factory WorkerEarningsModel.fromJson(Map<String, dynamic> json) {
    final rawTx = (json['transactions'] as List<dynamic>?) ?? const [];
    return WorkerEarningsModel(
      kycStatus: (json['kyc_status'] as String?) ?? 'not_submitted',
      razorpayAccountId: json['razorpay_account_id'] as String?,
      payoutAccountLast4: json['payout_account_last4'] as String?,
      totalEarnedPaise: (json['total_earned_paise'] as num?)?.toInt() ?? 0,
      pendingHeldPaise: (json['pending_held_paise'] as num?)?.toInt() ?? 0,
      releasedPaise: (json['released_paise'] as num?)?.toInt() ?? 0,
      totalCommissionPaise:
          (json['total_commission_paise'] as num?)?.toInt() ?? 0,
      transactions: rawTx
          .whereType<Map<String, dynamic>>()
          .map(PaymentModel.fromJson)
          .toList(),
    );
  }
}
