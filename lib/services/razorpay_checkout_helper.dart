import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

class RazorpayCheckoutResult {
  final String paymentId;
  final String orderId;
  final String signature;

  const RazorpayCheckoutResult({
    required this.paymentId,
    required this.orderId,
    required this.signature,
  });
}

class RazorpayCheckoutException implements Exception {
  final String message;
  final int? code;

  const RazorpayCheckoutException(this.message, {this.code});

  @override
  String toString() => message;
}

class RazorpayCheckoutHelper {
  Razorpay? _razorpay;

  bool get isSupportedPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<RazorpayCheckoutResult> openCheckout({
    required String keyId,
    required String orderId,
    required int amountPaise,
    required String name,
    required String description,
    String? prefillContact,
    String? prefillEmail,
  }) async {
    if (!isSupportedPlatform) {
      throw const RazorpayCheckoutException(
        'Razorpay native Checkout is available on Android and iOS devices.',
      );
    }

    _razorpay?.clear();
    final razorpay = Razorpay();
    _razorpay = razorpay;
    final completer = Completer<RazorpayCheckoutResult>();

    razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, (dynamic response) {
      if (completer.isCompleted) return;
      final res = response as PaymentSuccessResponse;
      final paymentId = (res.paymentId ?? '').trim();
      final resOrderId = (res.orderId ?? orderId).trim();
      final signature = (res.signature ?? '').trim();
      razorpay.clear();
      if (paymentId.isEmpty || resOrderId.isEmpty || signature.isEmpty) {
        completer.completeError(
          const RazorpayCheckoutException(
            'Payment completed, but verification fields were incomplete.',
          ),
        );
        return;
      }
      completer.complete(
        RazorpayCheckoutResult(
          paymentId: paymentId,
          orderId: resOrderId,
          signature: signature,
        ),
      );
    });

    razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, (dynamic response) {
      if (completer.isCompleted) return;
      final res = response as PaymentFailureResponse;
      razorpay.clear();
      completer.completeError(
        RazorpayCheckoutException(
          res.message?.trim().isNotEmpty == true
              ? res.message!.trim()
              : 'Payment cancelled or failed.',
          code: res.code,
        ),
      );
    });

    razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, (dynamic response) {
      // Wallet selection continues in external app before emitting success/error.
    });

    final options = <String, dynamic>{
      'key': keyId,
      'amount': amountPaise,
      'currency': 'INR',
      'name': name,
      'description': description,
      'order_id': orderId,
      'prefill': {
        if (prefillContact != null && prefillContact.trim().isNotEmpty)
          'contact': prefillContact.trim(),
        if (prefillEmail != null && prefillEmail.trim().isNotEmpty)
          'email': prefillEmail.trim(),
      },
      'theme': {'color': '#1B5E20'},
    };

    try {
      razorpay.open(options);
    } catch (e) {
      razorpay.clear();
      throw RazorpayCheckoutException('Could not launch Razorpay Checkout: $e');
    }

    return completer.future;
  }

  void dispose() {
    _razorpay?.clear();
    _razorpay = null;
  }
}
