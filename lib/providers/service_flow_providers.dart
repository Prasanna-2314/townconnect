import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/booking_model.dart';
import '../models/payment_models.dart';
import '../models/worker_profile_model.dart';
import '../services/api_client.dart';
import '../services/app_update_service.dart';
import '../services/booking_service.dart';
import '../services/google_maps_api_service.dart';
import '../services/payment_service.dart';
import '../services/worker_service.dart';
import 'auth_provider.dart';

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient(ref));

final googleMapsApiServiceProvider = Provider<GoogleMapsApiService>(
  (ref) => GoogleMapsApiService(),
);

final workerServiceProvider = Provider<WorkerService>(
  (ref) => WorkerService(ref.watch(apiClientProvider)),
);

final bookingServiceProvider = Provider<BookingService>(
  (ref) => BookingService(ref.watch(apiClientProvider)),
);

final paymentServiceProvider = Provider<PaymentService>(
  (ref) => PaymentService(ref.watch(apiClientProvider)),
);

final appUpdateServiceProvider = Provider<AppUpdateService>(
  (ref) => AppUpdateService(apiClient: ref.watch(apiClientProvider)),
);

class MyWorkerProfileNotifier extends AsyncNotifier<WorkerProfileModel?> {
  @override
  Future<WorkerProfileModel?> build() async {
    final user = ref.watch(authProvider.select((s) => s.user));
    if (user == null || user.role != 'Worker') {
      return null;
    }
    return ref.read(workerServiceProvider).getMyProfile();
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final user = ref.read(authProvider).user;
      if (user == null || user.role != 'Worker') {
        return null;
      }
      return ref.read(workerServiceProvider).getMyProfile();
    });
  }

  Future<WorkerProfileModel> saveProfile(WorkerProfileUpsertInput input) async {
    final saved = await ref.read(workerServiceProvider).upsertMyProfile(input);
    state = AsyncData(saved);
    ref.invalidate(workersListProvider);
    return saved;
  }

  Future<WorkerProfileModel> setAvailability({
    required bool isAvailable,
    double? locationLat,
    double? locationLng,
  }) async {
    final updated = await ref.read(workerServiceProvider).updateAvailability(
          isAvailable: isAvailable,
          locationLat: locationLat,
          locationLng: locationLng,
        );
    state = AsyncData(updated);
    ref.invalidate(workersListProvider);
    return updated;
  }

  Future<WorkerProfileModel> submitPayoutAccount(
    PayoutAccountInput input,
  ) async {
    final updated =
        await ref.read(paymentServiceProvider).submitPayoutAccount(input);
    state = AsyncData(updated);
    ref.invalidate(workerEarningsProvider);
    ref.invalidate(workersListProvider);
    return updated;
  }
}

final myWorkerProfileProvider =
    AsyncNotifierProvider<MyWorkerProfileNotifier, WorkerProfileModel?>(
  MyWorkerProfileNotifier.new,
);

final workersListProvider = FutureProvider<List<WorkerProfileModel>>((ref) async {
  final user = ref.watch(authProvider.select((s) => s.user));
  if (user == null) {
    return [];
  }
  return ref.read(workerServiceProvider).listWorkers();
});

class BookingsNotifier extends AsyncNotifier<List<BookingModel>> {
  @override
  Future<List<BookingModel>> build() async {
    final user = ref.watch(authProvider.select((s) => s.user));
    if (user == null) {
      return [];
    }
    return ref.read(bookingServiceProvider).getMyBookings();
  }

  Future<void> refresh() async {
    final previous = state.valueOrNull;
    if (previous == null) {
      state = const AsyncLoading();
    }
    state = await AsyncValue.guard(() async {
      final user = ref.read(authProvider).user;
      if (user == null) {
        return <BookingModel>[];
      }
      return ref.read(bookingServiceProvider).getMyBookings();
    });
  }

  Future<BookingModel> createBooking({
    required int workerProfileId,
    required String serviceType,
    required String description,
    required String preferredDate,
    required String preferredTime,
    double? workLat,
    double? workLng,
    String? workAddress,
    String? workLandmark,
    double? customerLat,
    double? customerLng,
    String? serviceAddress,
    bool consentShared = true,
  }) async {
    final created = await ref.read(bookingServiceProvider).createBooking(
          workerProfileId: workerProfileId,
          serviceType: serviceType,
          description: description,
          preferredDate: preferredDate,
          preferredTime: preferredTime,
          workAddress: workAddress,
          workLandmark: workLandmark,
          workLat: workLat,
          workLng: workLng,
          serviceAddress: serviceAddress,
          customerLat: customerLat,
          customerLng: customerLng,
          consentShared: consentShared,
        );
    final current = state.valueOrNull ?? const <BookingModel>[];
    state = AsyncData([created, ...current]);
    return created;
  }

  Future<BookingModel> updateWorkLocation({
    required int bookingId,
    required double workLat,
    required double workLng,
    required String workAddress,
    String? workLandmark,
  }) async {
    final updated = await ref.read(bookingServiceProvider).updateWorkLocation(
          bookingId: bookingId,
          workLat: workLat,
          workLng: workLng,
          workAddress: workAddress,
          workLandmark: workLandmark,
        );
    final current = state.valueOrNull ?? const <BookingModel>[];
    state = AsyncData([
      for (final item in current)
        if (item.id == bookingId) updated else item,
    ]);
    ref.invalidate(trackingProvider(bookingId));
    return updated;
  }

  Future<BookingModel> updateStatus({
    required int bookingId,
    required String status,
  }) async {
    final updated = await ref.read(bookingServiceProvider).updateStatus(
          bookingId: bookingId,
          status: status,
        );
    final current = state.valueOrNull ?? const <BookingModel>[];
    state = AsyncData([
      for (final item in current)
        if (item.id == bookingId) updated else item,
    ]);
    ref.invalidate(trackingProvider(bookingId));
    if (status == 'Completed' || status == 'Cancelled') {
      ref.invalidate(myWorkerProfileProvider);
      ref.invalidate(workersListProvider);
      ref.invalidate(workerEarningsProvider);
      ref.invalidate(jobPaymentProvider(bookingId));
    }
    return updated;
  }

  Future<BookingTrackingModel> pushWorkerLocation({
    required int bookingId,
    required double workerLat,
    required double workerLng,
    double? workerHeading,
  }) async {
    final tracking =
        await ref.read(bookingServiceProvider).updateWorkerLocation(
              bookingId: bookingId,
              workerLat: workerLat,
              workerLng: workerLng,
              workerHeading: workerHeading,
            );
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncData([
        for (final item in current)
          if (item.id == bookingId)
            BookingModel(
              id: item.id,
              customerId: item.customerId,
              workerProfileId: item.workerProfileId,
              workerUserId: item.workerUserId,
              customerName: item.customerName,
              customerPhone: item.customerPhone,
              workerName: item.workerName,
              workerPhone: item.workerPhone,
              workerProfession: item.workerProfession,
              workerRating: item.workerRating,
              workerBaseLat: item.workerBaseLat,
              workerBaseLng: item.workerBaseLng,
              serviceType: item.serviceType,
              description: item.description,
              preferredDate: item.preferredDate,
              preferredTime: item.preferredTime,
              serviceAddress: item.serviceAddress,
              workAddress: item.workAddress,
              workLandmark: item.workLandmark,
              workLocality: item.workLocality,
              workLat: item.workLat,
              workLng: item.workLng,
              workLocationUpdatedAt: item.workLocationUpdatedAt,
              approxLat: item.approxLat,
              approxLng: item.approxLng,
              distanceKm: item.distanceKm,
              status: item.status,
              agreedPrice: item.agreedPrice,
              customerConfirmedAt: item.customerConfirmedAt,
              completedAt: item.completedAt,
              disputeStatus: item.disputeStatus,
              disputeReason: item.disputeReason,
              customerLat: item.customerLat,
              customerLng: item.customerLng,
              workerLat: tracking.workerLat,
              workerLng: tracking.workerLng,
              workerHeading: tracking.workerHeading,
              workerLocationUpdatedAt: tracking.workerLocationUpdatedAt,
              createdAt: item.createdAt,
              updatedAt: tracking.updatedAt,
            )
          else
            item,
      ]);
    }
    return tracking;
  }
}

final bookingsProvider =
    AsyncNotifierProvider<BookingsNotifier, List<BookingModel>>(
  BookingsNotifier.new,
);

final workerEarningsProvider =
    FutureProvider.autoDispose<WorkerEarningsModel?>((ref) async {
  final user = ref.watch(authProvider.select((s) => s.user));
  if (user == null || user.role != 'Worker') {
    return null;
  }
  return ref.read(paymentServiceProvider).getWorkerEarnings();
});

final jobPaymentProvider =
    FutureProvider.autoDispose.family<PaymentModel?, int>((ref, bookingId) async {
  final user = ref.watch(authProvider.select((s) => s.user));
  if (user == null) {
    return null;
  }
  return ref.read(paymentServiceProvider).getJobPayment(bookingId);
});

final trackingProvider =
    StreamProvider.autoDispose.family<BookingTrackingModel, int>(
  (ref, bookingId) {
    final controller = StreamController<BookingTrackingModel>();
    var isFetching = false;
    Timer? timer;

    Future<void> poll() async {
      if (isFetching || controller.isClosed) return;
      isFetching = true;
      try {
        final snapshot =
            await ref.read(bookingServiceProvider).getTracking(bookingId);
        if (!controller.isClosed) {
          controller.add(snapshot);
        }
      } catch (e, st) {
        if (!controller.isClosed) {
          controller.addError(e, st);
        }
      } finally {
        isFetching = false;
      }
    }

    poll();
    timer = Timer.periodic(const Duration(seconds: 3), (_) => poll());

    ref.onDispose(() {
      timer?.cancel();
      if (!controller.isClosed) {
        controller.close();
      }
    });

    return controller.stream;
  },
);
