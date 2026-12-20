import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/constants/app_colors.dart';
import '../../models/booking_model.dart';
import '../../models/chat_models.dart';
import '../../models/worker_model.dart';
import '../../models/worker_profile_model.dart';
import '../../providers/auth_provider.dart';
import '../../providers/chat_providers.dart';
import '../../providers/service_flow_providers.dart';
import '../../services/api_client.dart';
import '../../services/razorpay_checkout_helper.dart';
import '../../widgets/app_map.dart';
import '../../widgets/auth_guard.dart';
import '../../widgets/phone_actions.dart';
import '../../widgets/work_location_picker.dart';
import '../../widgets/worker_card.dart';
import '../booking/service_request_screen.dart';
import '../chat/chat_screen.dart';
import '../maps/map_screen.dart';
import '../worker/worker_profile_screen.dart';
import 'notifications_screen.dart';

class CustomerHomeScreen extends ConsumerStatefulWidget {
  const CustomerHomeScreen({super.key});

  @override
  ConsumerState<CustomerHomeScreen> createState() =>
      _CustomerHomeScreenState();
}

class _CustomerHomeScreenState extends ConsumerState<CustomerHomeScreen> {
  int _selectedIndex = 0;
  String _selectedCommunity = 'Maplewood Community';
  String _selectedCategory = 'All';
  String _searchQuery = '';
  bool _availableOnly = false;
  bool _topRatedOnly = false;
  bool _exploreMapMode = false;
  double? _maxPrice;
  WorkerModel? _selectedMapWorker;

  final TextEditingController _homeSearchController = TextEditingController();
  final TextEditingController _exploreSearchController = TextEditingController();
  final Set<int> _cancellingBookingIds = <int>{};
  final Set<int> _openingChatIds = <int>{};
  final Set<int> _payingBookingIds = <int>{};
  final Set<int> _paymentActionIds = <int>{};
  final RazorpayCheckoutHelper _razorpayCheckout = RazorpayCheckoutHelper();

  static const List<String> _communities = [
    'Maplewood Community',
    'Indiranagar Block',
    'Whitefield Sector',
    'Koramangala Town',
  ];

  static const List<String> _exploreCategories = [
    'All',
    'Plumber',
    'Electrician',
    'Carpenter',
    'Painter',
    'Mason',
    'Agriculture Specialist',
    'Driver',
    'Mechanic',
  ];

  static const List<Map<String, dynamic>> _homeCategoryTiles = [
    {
      'label': 'Plumbing',
      'filter': 'Plumber',
      'icon': Icons.water_drop,
      'bg': Color(0xFFC8E6C9),
      'fg': AppColors.primaryDark,
    },
    {
      'label': 'Electrical',
      'filter': 'Electrician',
      'icon': Icons.bolt,
      'bg': Color(0xFFFFE0B2),
      'fg': Color(0xFFE65100),
    },
    {
      'label': 'Carpenter',
      'filter': 'Carpenter',
      'icon': Icons.home_repair_service,
      'bg': Color(0xFFCFD8DC),
      'fg': Color(0xFF37474F),
    },
    {
      'label': 'Agriculture',
      'filter': 'Agriculture Specialist',
      'icon': Icons.yard,
      'bg': Color(0xFFB2DFDB),
      'fg': Color(0xFF00695C),
    },
  ];

  @override
  void dispose() {
    _razorpayCheckout.dispose();
    _homeSearchController.dispose();
    _exploreSearchController.dispose();
    super.dispose();
  }

  List<WorkerModel> _resolveWorkersList(
    List<WorkerProfileModel> remoteProfiles, {
    required bool applyFilters,
  }) {
    final source = remoteProfiles.isNotEmpty
        ? remoteProfiles.map((p) => p.toWorkerModel()).toList()
        : dummyWorkers;

    if (!applyFilters) {
      return source;
    }

    return source.where((w) {
      if (_selectedCategory != 'All') {
        final target = _selectedCategory.toLowerCase();
        final prof = w.profession.toLowerCase();
        final skills = w.skills.toLowerCase();
        if (!prof.contains(target) && !skills.contains(target)) {
          return false;
        }
      }
      if (_availableOnly && !w.isAvailable) {
        return false;
      }
      if (_topRatedOnly && w.rating < 4.8) {
        return false;
      }
      if (_maxPrice != null && w.startingPrice > _maxPrice!) {
        return false;
      }
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        final matches = w.name.toLowerCase().contains(q) ||
            w.profession.toLowerCase().contains(q) ||
            w.skills.toLowerCase().contains(q) ||
            w.serviceArea.toLowerCase().contains(q);
        if (!matches) return false;
      }
      return true;
    }).toList();
  }

  void _openExploreWithCategory(String category) {
    setState(() {
      _selectedCategory = category;
      _selectedIndex = 1;
    });
  }

  Future<void> _openWorkerProfile(WorkerModel worker) async {
    final booked = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => WorkerProfileScreen(worker: worker),
      ),
    );
    if (!mounted) return;
    if (booked == true) {
      await ref.read(bookingsProvider.notifier).refresh();
      if (!mounted) return;
      setState(() => _selectedIndex = 2);
    }
  }

  Future<void> _openRequestForWorker(WorkerModel worker) async {
    final booked = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ServiceRequestScreen(worker: worker),
      ),
    );
    if (!mounted) return;
    if (booked == true) {
      await ref.read(bookingsProvider.notifier).refresh();
      if (!mounted) return;
      setState(() => _selectedIndex = 2);
    }
  }

  Future<void> _openChatWithWorker({
    required int? workerUserId,
    required String workerName,
    int? bookingId,
    int loadingKey = 0,
  }) async {
    if (workerUserId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Worker chat account is unavailable.')),
      );
      return;
    }
    setState(() => _openingChatIds.add(loadingKey));
    try {
      final conv = await ref
          .read(conversationsProvider.notifier)
          .openOrCreateConversation(
            otherUserId: workerUserId,
            bookingId: bookingId,
          );
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            conversationId: conv.id,
            otherUserName: workerName.isEmpty ? 'Worker' : workerName,
          ),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _openingChatIds.remove(loadingKey));
      }
    }
  }

  Future<void> _openTrackingMap(int bookingId) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MapScreen(bookingId: bookingId),
      ),
    );
    if (!mounted) return;
    await ref.read(bookingsProvider.notifier).refresh();
  }

  Future<void> _callWorker(String phone, String name) async {
    await launchPhoneCall(context, phone: phone, label: name);
  }

  Future<void> _payForBooking(BookingModel booking) async {
    final amountController = TextEditingController(
      text: booking.agreedPrice != null && booking.agreedPrice! > 0
          ? booking.agreedPrice!.toStringAsFixed(0)
          : '',
    );
    double? chosenAmount;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Pay via Razorpay'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${booking.serviceType} with ${booking.workerName}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              const Text(
                'Payment stays safely on hold until the job is completed and confirmed.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amountController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Amount (INR, optional override)',
                  hintText: 'Leave blank to use worker starting fee',
                  prefixText: '₹ ',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Proceed to Pay'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final rawAmount = amountController.text.trim();
      if (rawAmount.isNotEmpty) {
        final parsed = double.tryParse(rawAmount);
        if (parsed == null || parsed < 1) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Enter a valid amount of at least ₹1.'),
              backgroundColor: AppColors.errorColor,
            ),
          );
          return;
        }
        chosenAmount = parsed;
      }
    } finally {
      amountController.dispose();
    }

    setState(() => _payingBookingIds.add(booking.id));
    try {
      final paymentService = ref.read(paymentServiceProvider);
      final order = await paymentService.createJobPayOrder(
        booking.id,
        amountInr: chosenAmount,
      );
      final user = ref.read(authProvider).user;
      late final RazorpayCheckoutResult checkoutRes;
      if (order.orderId.startsWith('order_dev_')) {
        if (!mounted) return;
        final approved = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Razorpay Test Simulation'),
            content: Text(
              'Total: ₹${order.amountInr.toStringAsFixed(2)}\n'
              'Platform Fee: ₹${order.commissionInr.toStringAsFixed(2)}\n'
              'Worker Payout (Held): ₹${order.workerAmountInr.toStringAsFixed(2)}\n\n'
              'Confirm simulated test payment?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Pay Test Order'),
              ),
            ],
          ),
        );
        if (approved != true) {
          throw const RazorpayCheckoutException('Payment cancelled.');
        }
        checkoutRes = RazorpayCheckoutResult(
          paymentId: 'pay_dev_${order.orderId.substring(10)}',
          orderId: order.orderId,
          signature: 'sig_dev_${order.orderId}',
        );
      } else {
        checkoutRes = await _razorpayCheckout.openCheckout(
          keyId: order.keyId,
          orderId: order.orderId,
          amountPaise: order.amountPaise,
          name: 'VillageConnect',
          description: '${booking.serviceType} (${booking.workerName})',
          prefillContact: user?.phone,
          prefillEmail: user?.email,
        );
      }
      await paymentService.verifyPayment(
        orderId: checkoutRes.orderId,
        paymentId: checkoutRes.paymentId,
        signature: checkoutRes.signature,
      );
      ref.invalidate(jobPaymentProvider(booking.id));
      await ref.read(bookingsProvider.notifier).refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Payment verified! Worker payout is safely held until completion.',
          ),
          backgroundColor: AppColors.successColor,
        ),
      );
    } on RazorpayCheckoutException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Payment failed: $e'),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _payingBookingIds.remove(booking.id));
      }
    }
  }

  Future<void> _confirmCompletionAndRelease(BookingModel booking) async {
    setState(() => _paymentActionIds.add(booking.id));
    try {
      await ref.read(paymentServiceProvider).confirmJobCompletion(booking.id);
      ref.invalidate(jobPaymentProvider(booking.id));
      await ref.read(bookingsProvider.notifier).refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Completion confirmed and payout released to worker.'),
          backgroundColor: AppColors.successColor,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _paymentActionIds.remove(booking.id));
      }
    }
  }

  Future<void> _raiseDispute(BookingModel booking) async {
    final reasonController = TextEditingController();
    String? reason;
    try {
      final submitted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Raise Payment Dispute'),
          content: TextField(
            controller: reasonController,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Describe the issue (min 5 characters)',
              hintText: 'E.g. Work was not completed as agreed...',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.errorColor,
                foregroundColor: Colors.white,
              ),
              child: const Text('Submit Dispute'),
            ),
          ],
        ),
      );
      if (submitted != true || !mounted) return;
      reason = reasonController.text.trim();
    } finally {
      reasonController.dispose();
    }

    if (reason.length < 5) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter at least 5 characters for the dispute.'),
          backgroundColor: AppColors.errorColor,
        ),
      );
      return;
    }

    setState(() => _paymentActionIds.add(booking.id));
    try {
      await ref.read(paymentServiceProvider).disputeJob(booking.id, reason);
      ref.invalidate(jobPaymentProvider(booking.id));
      await ref.read(bookingsProvider.notifier).refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Dispute filed. Payout remains on hold for admin review.'),
          backgroundColor: Colors.orange,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _paymentActionIds.remove(booking.id));
      }
    }
  }

  Future<void> _editWorkLocation(BookingModel booking) async {
    final pickerKey = GlobalKey<WorkLocationPickerState>();
    WorkLocationValue? draft = booking.hasExactWorkLocation
        ? WorkLocationValue(
            lat: booking.effectiveWorkLat!,
            lng: booking.effectiveWorkLng!,
            address: booking.effectiveWorkAddress ?? '',
            landmark: booking.workLandmark ?? '',
          )
        : null;
    var isSaving = false;
    String? sheetError;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 16,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Edit Work Location',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  if (sheetError != null) ...[
                    Text(
                      sheetError!,
                      style: const TextStyle(
                        color: AppColors.errorColor,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  WorkLocationPicker(
                    key: pickerKey,
                    initialLat: booking.effectiveWorkLat,
                    initialLng: booking.effectiveWorkLng,
                    initialAddress: booking.effectiveWorkAddress,
                    initialLandmark: booking.workLandmark,
                    onChanged: (val) => draft = val,
                  ),
                  const SizedBox(height: 14),
                  ElevatedButton(
                    onPressed: isSaving
                        ? null
                        : () async {
                            setSheetState(() {
                              isSaving = true;
                              sheetError = null;
                            });
                            final current = draft ??
                                await pickerKey.currentState
                                    ?.ensureFreshCoordinates();
                            if (current == null ||
                                current.address.isEmpty ||
                                (current.lat.abs() < 1e-6 &&
                                    current.lng.abs() < 1e-6)) {
                              setSheetState(() {
                                isSaving = false;
                                sheetError = 'Please confirm the work location';
                              });
                              return;
                            }
                            try {
                              await ref
                                  .read(bookingsProvider.notifier)
                                  .updateWorkLocation(
                                    bookingId: booking.id,
                                    workLat: current.lat,
                                    workLng: current.lng,
                                    workAddress: current.address,
                                    workLandmark: current.landmark.isEmpty
                                        ? null
                                        : current.landmark,
                                  );
                              if (ctx.mounted) {
                                Navigator.of(ctx).pop();
                              }
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Work location updated and worker notified.',
                                    ),
                                    backgroundColor: AppColors.successColor,
                                  ),
                                );
                              }
                            } on ApiException catch (e) {
                              setSheetState(() {
                                sheetError = e.message;
                                isSaving = false;
                              });
                            } catch (e) {
                              setSheetState(() {
                                sheetError = 'Could not update location: $e';
                                isSaving = false;
                              });
                            }
                          },
                    child: isSaving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Save Work Location'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _cancelBooking(BookingModel booking) async {
    setState(() => _cancellingBookingIds.add(booking.id));
    try {
      await ref
          .read(bookingsProvider.notifier)
          .updateStatus(bookingId: booking.id, status: 'Cancelled');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Booking cancelled.')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppColors.errorColor,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _cancellingBookingIds.remove(booking.id));
      }
    }
  }

  void _openCommunityPicker() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Select Community',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
            ..._communities.map(
              (c) => ListTile(
                leading: const Icon(
                  Icons.location_on,
                  color: AppColors.primaryColor,
                ),
                title: Text(c),
                trailing: c == _selectedCommunity
                    ? const Icon(Icons.check, color: AppColors.primaryColor)
                    : null,
                onTap: () {
                  setState(() => _selectedCommunity = c);
                  Navigator.pop(ctx);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openFilterSheet() {
    var tempCategory = _selectedCategory;
    var tempAvailable = _availableOnly;
    var tempTopRated = _topRatedOnly;
    var tempMaxPrice = _maxPrice ?? 1000.0;
    var limitPrice = _maxPrice != null;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Filter Professionals',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            setState(() {
                              _selectedCategory = 'All';
                              _availableOnly = false;
                              _topRatedOnly = false;
                              _maxPrice = null;
                            });
                            Navigator.pop(ctx);
                          },
                          child: const Text('Reset'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Category',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _exploreCategories.map((cat) {
                        return ChoiceChip(
                          label: Text(cat),
                          selected: tempCategory == cat,
                          onSelected: (_) =>
                              setModalState(() => tempCategory = cat),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Available now only'),
                      value: tempAvailable,
                      onChanged: (v) => setModalState(() => tempAvailable = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Top rated (4.8★ & above)'),
                      value: tempTopRated,
                      onChanged: (v) => setModalState(() => tempTopRated = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        limitPrice
                            ? 'Max starting price: ₹${tempMaxPrice.round()}'
                            : 'Limit max starting price',
                      ),
                      value: limitPrice,
                      onChanged: (v) => setModalState(() => limitPrice = v),
                    ),
                    if (limitPrice)
                      Slider(
                        value: tempMaxPrice,
                        min: 100,
                        max: 2000,
                        divisions: 19,
                        label: '₹${tempMaxPrice.round()}',
                        onChanged: (v) =>
                            setModalState(() => tempMaxPrice = v),
                      ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () {
                          setState(() {
                            _selectedCategory = tempCategory;
                            _availableOnly = tempAvailable;
                            _topRatedOnly = tempTopRated;
                            _maxPrice = limitPrice ? tempMaxPrice : null;
                            _selectedIndex = 1;
                          });
                          Navigator.pop(ctx);
                        },
                        child: const Text('Apply Filters'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _refreshAll() async {
    ref.invalidate(workersListProvider);
    await ref.read(bookingsProvider.notifier).refresh();
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).user;
    final workersAsync = ref.watch(workersListProvider);
    final bookingsAsync = ref.watch(bookingsProvider);
    final conversationsAsync = ref.watch(conversationsProvider);
    final unreadMessagesCount = ref.watch(unreadCountProvider);
    final bookingsCount =
        (bookingsAsync.valueOrNull ?? const <BookingModel>[]).length;

    return AuthGuard(
      child: Scaffold(
        backgroundColor: AppColors.backgroundColor,
        body: SafeArea(
          child: IndexedStack(
            index: _selectedIndex,
            children: [
              _buildHomeTab(
                userName: user?.name ?? 'Neighbor',
                workersAsync: workersAsync,
                bookingsAsync: bookingsAsync,
              ),
              _buildExploreTab(workersAsync),
              _buildBookingsTab(bookingsAsync),
              _buildMessagesTab(conversationsAsync),
              _buildProfileTab(
                name: user?.name ?? 'Customer',
                email: user?.email ?? '',
                phone: user?.phone ?? '',
                role: user?.role ?? 'Customer',
                bookingsCount: bookingsCount,
              ),
            ],
          ),
        ),
        bottomNavigationBar: BottomNavigationBar(
          currentIndex: _selectedIndex,
          onTap: (index) => setState(() => _selectedIndex = index),
          type: BottomNavigationBarType.fixed,
          selectedItemColor: AppColors.primaryColor,
          unselectedItemColor: AppColors.textSecondary,
          items: [
            const BottomNavigationBarItem(
              icon: Icon(Icons.home_filled),
              label: 'Home',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.search),
              label: 'Explore',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.calendar_today_outlined),
              label: 'Bookings',
            ),
            BottomNavigationBarItem(
              icon: Badge(
                isLabelVisible: unreadMessagesCount > 0,
                label: Text('$unreadMessagesCount'),
                child: const Icon(Icons.chat_bubble_outline),
              ),
              label: 'Messages',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.person_outline),
              label: 'Profile',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopHeader(String userName) {
    final initial = userName.isNotEmpty ? userName[0].toUpperCase() : 'N';
    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: _openCommunityPicker,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.location_on,
                    color: AppColors.primaryColor,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      _selectedCommunity,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  const Icon(Icons.keyboard_arrow_down, size: 18),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Notifications',
          icon: const Icon(Icons.notifications_none),
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const NotificationsScreen()),
            );
          },
        ),
        IconButton(
          tooltip: 'Logout',
          icon: const Icon(Icons.logout, color: AppColors.errorColor),
          onPressed: () => ref.read(authProvider.notifier).logout(),
        ),
        GestureDetector(
          onTap: () => setState(() => _selectedIndex = 4),
          child: CircleAvatar(
            radius: 16,
            backgroundColor: AppColors.primaryColor,
            child: Text(
              initial,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHomeTab({
    required String userName,
    required AsyncValue<List<WorkerProfileModel>> workersAsync,
    required AsyncValue<List<BookingModel>> bookingsAsync,
  }) {
    final bookings = bookingsAsync.valueOrNull ?? const <BookingModel>[];
    BookingModel? activeBooking;
    for (final b in bookings) {
      if (b.isActiveForCustomer) {
        activeBooking = b;
        break;
      }
    }

    return RefreshIndicator(
      onRefresh: _refreshAll,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _buildTopHeader(userName),
          const SizedBox(height: 16),
          Text(
            'Good morning, $userName',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          const Text(
            'What do you need help with in the neighborhood today?',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _homeSearchController,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (value) {
                    _exploreSearchController.text = value;
                    setState(() {
                      _searchQuery = value;
                      _selectedIndex = 1;
                    });
                  },
                  decoration: InputDecoration(
                    hintText: 'Search plumbers, electricians...',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: Colors.grey.shade300),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Material(
                color: const Color(0xFFEDF2F7),
                borderRadius: BorderRadius.circular(12),
                child: IconButton(
                  tooltip: 'Filter workers',
                  icon: const Icon(Icons.tune),
                  onPressed: _openFilterSheet,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilterChip(
                  label: const Text('Available Now'),
                  selected: _availableOnly,
                  onSelected: (v) {
                    setState(() {
                      _availableOnly = v;
                      _selectedIndex = 1;
                    });
                  },
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('Top Rated 4.8+'),
                  selected: _topRatedOnly,
                  onSelected: (v) {
                    setState(() {
                      _topRatedOnly = v;
                      _selectedIndex = 1;
                    });
                  },
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('Under ₹350'),
                  selected: _maxPrice == 350,
                  onSelected: (v) {
                    setState(() {
                      _maxPrice = v ? 350 : null;
                      _selectedIndex = 1;
                    });
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),

          // Active Request Card (live booking or clean empty state)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Active Requests',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              TextButton(
                onPressed: () => setState(() => _selectedIndex = 2),
                child: const Text('History >'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          bookingsAsync.when(
            loading: () => const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              ),
            ),
            error: (err, _) => Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        err.toString(),
                        style: const TextStyle(color: AppColors.errorColor),
                      ),
                    ),
                    TextButton(
                      onPressed: () =>
                          ref.read(bookingsProvider.notifier).refresh(),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
            data: (_) {
              if (activeBooking == null) {
                return Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.grey.shade200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'No active booking. Explore workers to get started',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 10),
                      ElevatedButton.icon(
                        onPressed: () => setState(() => _selectedIndex = 1),
                        icon: const Icon(Icons.search),
                        label: const Text('Explore Workers'),
                      ),
                    ],
                  ),
                );
              }
              return _buildActiveBookingBanner(activeBooking);
            },
          ),
          const SizedBox(height: 24),

          // Categories
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Categories',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              TextButton(
                onPressed: () => _openExploreWithCategory('All'),
                child: const Text('View all >'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: _homeCategoryTiles.map((tile) {
              return Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () =>
                      _openExploreWithCategory(tile['filter'] as String),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: tile['bg'] as Color,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Icon(
                            tile['icon'] as IconData,
                            color: tile['fg'] as Color,
                            size: 26,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          tile['label'] as String,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 24),

          // Featured / Nearby Workers
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Nearby Professionals',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              TextButton(
                onPressed: () => _openExploreWithCategory('All'),
                child: const Text('See all'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _buildWorkersSection(
            workersAsync,
            applyFilters: false,
            maxItems: 4,
          ),
        ],
      ),
    );
  }

  Widget _buildActiveBookingBanner(BookingModel active) {
    final initial = active.workerName.isNotEmpty
        ? active.workerName[0].toUpperCase()
        : 'W';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFC8E6C9),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              '● ${active.displayStatus}',
              style: const TextStyle(
                color: AppColors.primaryDark,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '${active.serviceType} Request',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Text(
            'Scheduled for ${active.preferredDate}, ${active.preferredTime}',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
            ),
          ),
          const Divider(height: 22),
          Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: AppColors.primaryColor,
                child: Text(
                  initial,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      active.workerName.isEmpty
                          ? 'Assigned Worker'
                          : active.workerName,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      '${active.workerProfession} • ★ ${active.workerRating.toStringAsFixed(1)}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Chat Worker',
                onPressed: _openingChatIds.contains(active.id)
                    ? null
                    : () => _openChatWithWorker(
                          workerUserId: active.workerUserId,
                          workerName: active.workerName,
                          bookingId: active.id,
                          loadingKey: active.id,
                        ),
                icon: const Icon(Icons.chat_outlined,
                    color: AppColors.primaryDark),
              ),
              IconButton(
                tooltip: 'Call Worker',
                onPressed: () =>
                    _callWorker(active.workerPhone ?? '', active.workerName),
                icon: const Icon(Icons.call, color: AppColors.primaryDark),
              ),
              const SizedBox(width: 4),
              ElevatedButton.icon(
                onPressed: () => _openTrackingMap(active.id),
                icon: const Icon(Icons.near_me, size: 16),
                label: const Text('Track'),
              ),
            ],
          ),
          if ((active.workerPhone ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            PhoneActionRow(
              phone: active.workerPhone!,
              contactLabel: active.workerName,
              compact: true,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildExploreTab(AsyncValue<List<WorkerProfileModel>> workersAsync) {
    return RefreshIndicator(
      onRefresh: _refreshAll,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Explore Workers',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
              ),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.list, size: 16),
                    label: Text('List'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.map_outlined, size: 16),
                    label: Text('Map'),
                  ),
                ],
                selected: {_exploreMapMode},
                onSelectionChanged: (selection) {
                  setState(() => _exploreMapMode = selection.first);
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _exploreSearchController,
                  onChanged: (value) => setState(() => _searchQuery = value),
                  decoration: InputDecoration(
                    hintText: 'Search by name, skill, profession, area...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _exploreSearchController.clear();
                              setState(() => _searchQuery = '');
                            },
                            icon: const Icon(Icons.clear),
                          )
                        : null,
                    filled: true,
                    fillColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Material(
                color: const Color(0xFFEDF2F7),
                borderRadius: BorderRadius.circular(12),
                child: IconButton(
                  tooltip: 'Filter',
                  onPressed: _openFilterSheet,
                  icon: const Icon(Icons.tune),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _exploreCategories.map((cat) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(cat),
                    selected: _selectedCategory == cat,
                    onSelected: (_) => setState(() => _selectedCategory = cat),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              FilterChip(
                label: const Text('Available Only'),
                selected: _availableOnly,
                onSelected: (v) => setState(() => _availableOnly = v),
              ),
              const SizedBox(width: 8),
              if (_maxPrice != null)
                InputChip(
                  label: Text('Max ₹${_maxPrice!.round()}'),
                  onDeleted: () => setState(() => _maxPrice = null),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (_exploreMapMode)
            _buildExploreMapSection(workersAsync)
          else
            _buildWorkersSection(workersAsync, applyFilters: true),
        ],
      ),
    );
  }

  Widget _buildExploreMapSection(
    AsyncValue<List<WorkerProfileModel>> workersAsync,
  ) {
    return workersAsync.when(
      loading: () => const SizedBox(
        height: 360,
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Text(
        err.toString(),
        style: const TextStyle(color: AppColors.errorColor),
      ),
      data: (remoteProfiles) {
        final filtered = _resolveWorkersList(remoteProfiles, applyFilters: true);
        final withCoords = filtered
            .where((w) => w.latitude != null && w.longitude != null)
            .toList();

        if (withCoords.isEmpty) {
          return Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Column(
              children: [
                const Icon(Icons.location_off_outlined,
                    size: 44, color: AppColors.textSecondary),
                const SizedBox(height: 8),
                const Text(
                  'No workers with saved map locations match your filter',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: () => setState(() => _exploreMapMode = false),
                  child: const Text('Switch to List view'),
                ),
              ],
            ),
          );
        }

        final selected = (_selectedMapWorker != null &&
                withCoords.any((w) => w.id == _selectedMapWorker!.id))
            ? _selectedMapWorker!
            : withCoords.first;

        final markers = withCoords.map((w) {
          return AppMapMarker(
            id: 'worker_${w.id}',
            position: AppLatLng(w.latitude!, w.longitude!),
            title: w.name,
            snippet: '${w.profession} • ★ ${w.rating}',
            color: w.id == selected.id
                ? AppMarkerColor.green
                : AppMarkerColor.orange,
            badgeLabel: w.name.isNotEmpty ? w.name[0].toUpperCase() : 'W',
            onTap: () => setState(() => _selectedMapWorker = w),
          );
        }).toList();

        final center = AppLatLng(selected.latitude!, selected.longitude!);

        return Column(
          children: [
            if (AppMap.isMapAvailable) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AppMap(
                  height: 360,
                  initialCenter: center,
                  initialZoom: 13.0,
                  markers: markers,
                  fitBoundsPoints: withCoords
                      .map((w) => AppLatLng(w.latitude!, w.longitude!))
                      .toList(),
                  myLocationEnabled: true,
                ),
              ),
              const SizedBox(height: 12),
            ],
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.grey.shade200),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: AppColors.primaryColor,
                        child: Text(
                          selected.name.isNotEmpty
                              ? selected.name[0].toUpperCase()
                              : 'W',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              selected.name,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              '${selected.profession} • ★ ${selected.rating.toStringAsFixed(1)} • ${selected.distance} km away',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (selected.isSample)
                        const Chip(
                          label: Text('Sample', style: TextStyle(fontSize: 11)),
                        ),
                    ],
                  ),
                  if (selected.phone.trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    PhoneActionRow(
                      phone: selected.phone,
                      contactLabel: selected.name,
                      compact: true,
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _openWorkerProfile(selected),
                          child: const Text('View profile'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () => _openRequestForWorker(selected),
                          child: const Text('Request service'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildWorkersSection(
    AsyncValue<List<WorkerProfileModel>> workersAsync, {
    required bool applyFilters,
    int? maxItems,
  }) {
    return workersAsync.when(
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: CircularProgressIndicator(),
        ),
      ),
      error: (err, _) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.errorColor.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          children: [
            Text(
              err.toString(),
              style: const TextStyle(color: AppColors.errorColor),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => ref.invalidate(workersListProvider),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
      data: (remoteProfiles) {
        final usingSample = remoteProfiles.isEmpty;
        final list = _resolveWorkersList(
          remoteProfiles,
          applyFilters: applyFilters,
        );
        final displayList =
            maxItems != null && list.length > maxItems ? list.sublist(0, maxItems) : list;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (usingSample)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.amber.shade200),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.info_outline, size: 16, color: Colors.orange),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Showing sample data — workers will appear here once they publish their work profiles.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            if (displayList.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.search_off,
                        size: 40, color: AppColors.textSecondary),
                    const SizedBox(height: 8),
                    const Text(
                      'No matching professionals found',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () {
                        _exploreSearchController.clear();
                        setState(() {
                          _selectedCategory = 'All';
                          _searchQuery = '';
                          _availableOnly = false;
                          _topRatedOnly = false;
                          _maxPrice = null;
                        });
                      },
                      child: const Text('Clear all filters'),
                    ),
                  ],
                ),
              )
            else
              ...displayList.map(
                (worker) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (worker.isSample)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 4, left: 4),
                        child: Text(
                          'Sample data',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.orange,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    WorkerCard(
                      worker: worker,
                      onTap: () => _openWorkerProfile(worker),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildBookingsTab(AsyncValue<List<BookingModel>> bookingsAsync) {
    return RefreshIndicator(
      onRefresh: () => ref.read(bookingsProvider.notifier).refresh(),
      child: bookingsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(err.toString(), style: const TextStyle(color: AppColors.errorColor)),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () => ref.read(bookingsProvider.notifier).refresh(),
              child: const Text('Retry'),
            ),
          ],
        ),
        data: (bookings) {
          if (bookings.isEmpty) {
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Text(
                  'My Bookings',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 60),
                Icon(Icons.calendar_today_outlined,
                    size: 56, color: Colors.grey.shade400),
                const SizedBox(height: 12),
                const Text(
                  'No bookings yet',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Browse workers in Explore and request your first service.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 16),
                Center(
                  child: ElevatedButton(
                    onPressed: () => setState(() => _selectedIndex = 1),
                    child: const Text('Explore Workers'),
                  ),
                ),
              ],
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.all(20),
            itemCount: bookings.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return const Padding(
                  padding: EdgeInsets.only(bottom: 14),
                  child: Text(
                    'My Bookings',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                  ),
                );
              }
              final b = bookings[index - 1];
              final isCancelling = _cancellingBookingIds.contains(b.id);
              return Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Chip(
                          label: Text(b.displayStatus),
                          backgroundColor: b.isTrackable
                              ? AppColors.primaryColor.withValues(alpha: 0.12)
                              : Colors.grey.shade100,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${b.preferredDate} • ${b.preferredTime}',
                            textAlign: TextAlign.right,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${b.serviceType} — ${b.workerName}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      b.description,
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                    if ((b.effectiveWorkAddress ?? '').trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Work Address: ${b.effectiveWorkAddress}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                    if ((b.workLandmark ?? '').trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Landmark: ${b.workLandmark}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                    if ((b.workerPhone ?? '').trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      PhoneActionRow(
                        phone: b.workerPhone!,
                        contactLabel: b.workerName,
                        compact: true,
                      ),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (b.isActiveForCustomer)
                          ElevatedButton.icon(
                            onPressed: () => _openTrackingMap(b.id),
                            icon: const Icon(Icons.map_outlined, size: 16),
                            label: const Text('Track'),
                          ),
                        if (b.isActiveForCustomer)
                          OutlinedButton.icon(
                            onPressed: () => _editWorkLocation(b),
                            icon: const Icon(Icons.edit_location_alt_outlined,
                                size: 16),
                            label: const Text('Edit location'),
                          ),
                        OutlinedButton.icon(
                          onPressed: _openingChatIds.contains(b.id)
                              ? null
                              : () => _openChatWithWorker(
                                    workerUserId: b.workerUserId,
                                    workerName: b.workerName,
                                    bookingId: b.id,
                                    loadingKey: b.id,
                                  ),
                          icon: _openingChatIds.contains(b.id)
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.chat_outlined, size: 16),
                          label: const Text('Chat'),
                        ),
                        if (b.status == 'Requested' || b.status == 'Accepted')
                          OutlinedButton(
                            onPressed:
                                isCancelling ? null : () => _cancelBooking(b),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.errorColor,
                            ),
                            child: isCancelling
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Text('Cancel'),
                          ),
                      ],
                    ),
                    _buildBookingPaymentSection(b),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildBookingPaymentSection(BookingModel b) {
    final paymentAsync = ref.watch(jobPaymentProvider(b.id));
    final payment = paymentAsync.valueOrNull;
    final isPaying = _payingBookingIds.contains(b.id);
    final isActing = _paymentActionIds.contains(b.id);

    final canPay = (b.status == 'Accepted' ||
            b.status == 'OnTheWay' ||
            b.status == 'Arrived' ||
            b.status == 'Completed') &&
        (payment == null ||
            payment.status == 'created' ||
            payment.status == 'failed') &&
        b.disputeStatus != 'resolved_refund';

    final canConfirmRelease = b.status == 'Completed' &&
        payment != null &&
        payment.canRelease &&
        b.customerConfirmedAt == null &&
        b.disputeStatus != 'open';

    final canDispute = payment != null &&
        (payment.status == 'paid' || payment.status == 'held') &&
        b.disputeStatus != 'open' &&
        (b.status == 'Accepted' ||
            b.status == 'OnTheWay' ||
            b.status == 'Arrived' ||
            b.status == 'Completed');

    if (payment == null &&
        !canPay &&
        !canConfirmRelease &&
        !canDispute &&
        (b.disputeStatus ?? '').isEmpty) {
      return const SizedBox.shrink();
    }

    Color badgeColor = Colors.orange;
    if (payment != null) {
      if (payment.status == 'released') {
        badgeColor = AppColors.successColor;
      } else if (payment.status == 'refunded' || payment.status == 'failed') {
        badgeColor = AppColors.errorColor;
      }
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (payment != null)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'Payment: ${payment.displayStatus} • ₹${payment.amountInr.toStringAsFixed(0)}',
                style: TextStyle(
                  color: badgeColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (b.disputeStatus == 'open')
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.errorColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'Dispute Open: ${b.disputeReason ?? 'Pending admin review'}',
                style: const TextStyle(
                  color: AppColors.errorColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (canPay)
                ElevatedButton.icon(
                  onPressed: isPaying ? null : () => _payForBooking(b),
                  icon: isPaying
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.payment, size: 16),
                  label: Text(isPaying ? 'Starting Checkout...' : 'Pay Now'),
                ),
              if (canConfirmRelease)
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.successColor,
                    foregroundColor: Colors.white,
                  ),
                  onPressed:
                      isActing ? null : () => _confirmCompletionAndRelease(b),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.verified_outlined, size: 16),
                      SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Confirm Release',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              if (canDispute)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.errorColor,
                  ),
                  onPressed: isActing ? null : () => _raiseDispute(b),
                  icon: const Icon(Icons.report_problem_outlined, size: 16),
                  label: const Text('Raise Dispute'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMessagesTab(
    AsyncValue<List<ConversationModel>> conversationsAsync,
  ) {
    return RefreshIndicator(
      onRefresh: () => ref.read(conversationsProvider.notifier).refresh(),
      child: conversationsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Messages',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            Text(
              err.toString(),
              style: const TextStyle(color: AppColors.errorColor),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () =>
                  ref.read(conversationsProvider.notifier).refresh(),
              child: const Text('Retry'),
            ),
          ],
        ),
        data: (conversations) {
          if (conversations.isEmpty) {
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Text(
                  'Messages',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 60),
                Icon(Icons.chat_bubble_outline,
                    size: 56, color: Colors.grey.shade400),
                const SizedBox(height: 12),
                const Text(
                  'No messages yet',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Open a worker profile or booking and tap Chat to message them.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              ],
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.all(20),
            itemCount: conversations.length + 1,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              if (index == 0) {
                return const Text(
                  'Messages',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                );
              }
              final conv = conversations[index - 1];
              final name = conv.otherUserName.isEmpty
                  ? 'Worker'
                  : conv.otherUserName;
              final timeStr =
                  DateFormat('h:mm a').format(conv.lastMessageAt.toLocal());
              return ListTile(
                tileColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: Colors.grey.shade200),
                ),
                leading: CircleAvatar(
                  backgroundColor: AppColors.primaryColor,
                  child: Text(
                    name[0].toUpperCase(),
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      timeStr,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                subtitle: Text(
                  conv.lastMessagePreview ?? 'Tap to start chatting',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: conv.unreadCount > 0
                    ? CircleAvatar(
                        radius: 12,
                        backgroundColor: AppColors.primaryColor,
                        child: Text(
                          '${conv.unreadCount}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      )
                    : const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ChatScreen(
                        conversationId: conv.id,
                        otherUserName: name,
                      ),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildProfileTab({
    required String name,
    required String email,
    required String phone,
    required String role,
    required int bookingsCount,
  }) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'My Profile',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: AppColors.primaryColor,
                child: Text(
                  name.isNotEmpty ? name[0].toUpperCase() : 'C',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (email.isNotEmpty) Text(email),
                    if (phone.isNotEmpty)
                      Text(
                        phone,
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                  ],
                ),
              ),
              Chip(label: Text(role)),
            ],
          ),
        ),
        const SizedBox(height: 16),
        ListTile(
          tileColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Colors.grey.shade200),
          ),
          leading: const Icon(Icons.calendar_today_outlined,
              color: AppColors.primaryColor),
          title: const Text('My Bookings'),
          trailing: Text('$bookingsCount'),
          onTap: () => setState(() => _selectedIndex = 2),
        ),
        const SizedBox(height: 10),
        ListTile(
          tileColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Colors.grey.shade200),
          ),
          leading: const Icon(Icons.notifications_none,
              color: AppColors.primaryColor),
          title: const Text('Notifications'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const NotificationsScreen()),
            );
          },
        ),
        const SizedBox(height: 10),
        ListTile(
          tileColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Colors.grey.shade200),
          ),
          leading:
              const Icon(Icons.help_outline, color: AppColors.textSecondary),
          title: const Text('Help & Support'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Customer support center coming soon.')),
            );
          },
        ),
        const SizedBox(height: 20),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.errorColor,
            foregroundColor: Colors.white,
          ),
          onPressed: () => ref.read(authProvider.notifier).logout(),
          icon: const Icon(Icons.logout),
          label: const Text('Logout'),
        ),
      ],
    );
  }
}
