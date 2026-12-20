import '../models/payment_models.dart';
import '../models/worker_profile_model.dart';
import 'api_client.dart';

class PaymentService {
  final ApiClient _api;

  PaymentService(this._api);

  Future<WorkerProfileModel> submitPayoutAccount(
    PayoutAccountInput input,
  ) async {
    final response = await _api.post(
      '/workers/payout-account',
      body: input.toJson(),
    );
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return WorkerProfileModel.fromJson(data);
  }

  Future<WorkerEarningsModel> getWorkerEarnings() async {
    final response = await _api.get('/workers/me/earnings');
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return WorkerEarningsModel.fromJson(data);
  }

  Future<JobPayOrderModel> createJobPayOrder(
    int bookingId, {
    double? amountInr,
  }) async {
    final response = await _api.post(
      '/jobs/$bookingId/pay',
      body: {
        if (amountInr != null) 'amount_inr': amountInr,
      },
    );
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return JobPayOrderModel.fromJson(data);
  }

  Future<PaymentModel> verifyPayment({
    required String orderId,
    required String paymentId,
    required String signature,
  }) async {
    final response = await _api.post(
      '/payments/verify',
      body: {
        'razorpay_order_id': orderId,
        'razorpay_payment_id': paymentId,
        'razorpay_signature': signature,
      },
    );
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return PaymentModel.fromJson(data);
  }

  Future<PaymentModel?> getJobPayment(int bookingId) async {
    final response = await _api.get('/jobs/$bookingId/payment');
    if (response.statusCode == 404) {
      return null;
    }
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return PaymentModel.fromJson(data);
  }

  Future<PaymentModel> confirmJobCompletion(int bookingId) async {
    final response = await _api.post('/jobs/$bookingId/confirm-completion');
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return PaymentModel.fromJson(data);
  }

  Future<PaymentModel> disputeJob(int bookingId, String reason) async {
    final response = await _api.post(
      '/jobs/$bookingId/dispute',
      body: {'reason': reason.trim()},
    );
    final data = _api.decodeJsonOrThrow(response) as Map<String, dynamic>;
    return PaymentModel.fromJson(data);
  }
}
