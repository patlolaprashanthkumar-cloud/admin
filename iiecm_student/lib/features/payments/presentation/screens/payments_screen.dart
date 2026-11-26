import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../shared/widgets/app_button.dart';
import '../../../../shared/widgets/app_card.dart';
import '../../../courses/domain/models/student_course.dart';
import '../../../courses/presentation/providers/courses_provider.dart';
import '../../domain/models/fee_payment_request.dart';
import '../providers/payments_provider.dart';
import '../providers/payments_state.dart';
import '../widgets/payment_card.dart';
import '../widgets/payment_filter_chips.dart';
import '../widgets/payment_request_checkout_sheet.dart';

/// Student Fee Status & Receipts directory screen
///
/// Follows the IIECM Modern Academic design language with institutional branding,
/// fee summary overview, live search & filtering, and structured payment transaction cards.
class PaymentsScreen extends ConsumerStatefulWidget {
  const PaymentsScreen({super.key});

  @override
  ConsumerState<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends ConsumerState<PaymentsScreen> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final paymentsState = ref.watch(studentPaymentsNotifierProvider);
    final paymentsNotifier = ref.read(studentPaymentsNotifierProvider.notifier);
    final coursesState = ref.watch(enrolledCoursesNotifierProvider);

    final filteredPayments = paymentsState.filteredPayments;
    final isLoading = paymentsState.isLoading && paymentsState.payments.isEmpty;
    final hasError = paymentsState.hasError && paymentsState.payments.isEmpty;

    return Scaffold(
      backgroundColor: isDark
          ? AppColors.darkBackground
          : AppColors.backgroundWarmOffWhite,
      appBar: AppBar(
        backgroundColor: isDark
            ? AppColors.darkSurface
            : AppColors.backgroundWarmOffWhite,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 16,
        title: Row(
          children: [
            // Institutional Brand Emblem
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.darkSurfaceElevated
                    : AppColors.forestSoft,
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppColors.primaryNavy.withValues(alpha: 0.15),
                  width: 1.2,
                ),
              ),
              child: const Center(
                child: Icon(
                  Icons.receipt_long_rounded,
                  color: AppColors.primaryNavy,
                  size: 20,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          'Fee Status & Receipts',
                          style: TextStyle(
                            color: isDark
                                ? Colors.white
                                : AppColors.textPrimary,
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (!paymentsState.isLoading &&
                          paymentsState.payments.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primaryNavy.withValues(
                              alpha: isDark ? 0.3 : 0.08,
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${paymentsState.payments.length}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: isDark
                                  ? AppColors.accentOrangeLight
                                  : AppColors.primaryNavy,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  Text(
                    'Official Billing Records & Receipts',
                    style: TextStyle(
                      color: isDark
                          ? AppColors.darkTextSecondary
                          : AppColors.textSecondary,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh Records',
            icon: const Icon(Icons.refresh_rounded),
            color: isDark ? AppColors.darkTextPrimary : AppColors.textPrimary,
            onPressed: () => paymentsNotifier.refresh(),
          ),
          const SizedBox(width: AppConstants.spacingSm),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.primaryNavy,
          onRefresh: () => paymentsNotifier.refresh(),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(AppConstants.spacingMd),
            children: [
              // 1. Institutional Financial Summary Hero Card
              _buildOverviewCard(paymentsState, coursesState.courses, isDark, theme),
              const SizedBox(height: AppConstants.spacingMd),

              // 2. Active Fee Demands / Payment Requests
              if (paymentsState.payableFeeRequests.isNotEmpty) ...[
                _buildPayableRequestsSection(
                  context,
                  paymentsState.payableFeeRequests,
                  isDark,
                  theme,
                ),
                const SizedBox(height: AppConstants.spacingMd),
              ],

              // 2b. Enrolled Courses Fee Status Section
              if (coursesState.courses.isNotEmpty) ...[
                _buildEnrolledCoursesFeeStatusSection(
                  context,
                  coursesState.courses,
                  paymentsState.payableFeeRequests,
                  isDark,
                  theme,
                ),
                const SizedBox(height: AppConstants.spacingMd),
              ],

              // 3. Search Field
              TextField(
                controller: _searchController,
                onChanged: (val) {
                  paymentsNotifier.setSearchQuery(val);
                  setState(() {});
                },
                style: TextStyle(
                  fontSize: 13.5,
                  color: isDark ? Colors.white : AppColors.textPrimary,
                ),
                decoration: InputDecoration(
                  hintText: 'Search receipt number, transaction ref, course...',
                  hintStyle: TextStyle(
                    fontSize: 13,
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.textMuted,
                  ),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 20,
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.primaryNavy,
                  ),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            _searchController.clear();
                            paymentsNotifier.setSearchQuery('');
                            setState(() {});
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: isDark
                      ? AppColors.darkSurfaceElevated
                      : AppColors.white,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppConstants.radiusMd),
                    borderSide: BorderSide(
                      color: isDark ? AppColors.darkBorder : AppColors.border,
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppConstants.radiusMd),
                    borderSide: BorderSide(
                      color: isDark ? AppColors.darkBorder : AppColors.border,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppConstants.radiusMd),
                    borderSide: const BorderSide(
                      color: AppColors.primaryNavy,
                      width: 1.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppConstants.spacingSm + 2),

              // 3. Status Filter Chips
              PaymentFilterChips(
                selectedFilter: paymentsState.filter,
                onFilterSelected: paymentsNotifier.setFilter,
                counts: {
                  PaymentFilterType.all: paymentsState.totalPaymentsCount,
                  PaymentFilterType.verified: paymentsState.verifiedCount,
                  PaymentFilterType.pending: paymentsState.pendingCount,
                  PaymentFilterType.failed: paymentsState.payments
                      .where((p) => p.isFailed || p.isRejected)
                      .length,
                  PaymentFilterType.refunded: paymentsState.payments
                      .where((p) => p.isRefunded)
                      .length,
                },
              ),
              const SizedBox(height: AppConstants.spacingMd),

              // 4. Content State Dispatcher
              if (isLoading)
                _buildLoadingState(isDark)
              else if (hasError)
                _buildErrorState(
                  paymentsState.errorMessage ?? 'Failed to load payments',
                )
              else if (filteredPayments.isEmpty)
                _buildEmptyState(context, paymentsState)
              else
                ...filteredPayments.map(
                  (payment) => PaymentCard(
                    payment: payment,
                    onTap: () => context.push('/payments/${payment.id}'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPayableRequestsSection(
    BuildContext context,
    List<FeePaymentRequest> requests,
    bool isDark,
    ThemeData theme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(
              Icons.notifications_active_rounded,
              color: AppColors.terracotta,
              size: 20,
            ),
            const SizedBox(width: 8),
            Text(
              'Action Required: Pending Fee Invoices',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 14.5,
                color: isDark ? AppColors.darkTextPrimary : AppColors.textPrimary,
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.terracotta.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '${requests.length}',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.terracotta,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ...requests.map((req) => _buildRequestDemandCard(context, req, isDark, theme)),
      ],
    );
  }

  Widget _buildRequestDemandCard(
    BuildContext context,
    FeePaymentRequest req,
    bool isDark,
    ThemeData theme,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(AppConstants.spacingMd),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceElevated : AppColors.white,
        borderRadius: BorderRadius.circular(AppConstants.radiusLg),
        border: Border.all(
          color: req.isOverdue
              ? AppColors.terracotta.withValues(alpha: 0.5)
              : AppColors.primaryNavy.withValues(alpha: 0.2),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      req.courseTitle ?? 'Tuition Fee Demand',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                        color: AppColors.primaryNavy,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'Invoice #: ${req.requestNumber}',
                      style: TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: (req.isOverdue ? AppColors.terracotta : AppColors.primaryNavy)
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  req.isOverdue ? 'OVERDUE' : (req.isFlexible ? 'FLEXIBLE' : 'DUE'),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: req.isOverdue ? AppColors.terracotta : AppColors.primaryNavy,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Balance Due: ₹${req.remainingAmount.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 16,
                      color: req.isOverdue ? AppColors.terracotta : AppColors.primaryNavy,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Due by ${req.dueDate.day}/${req.dueDate.month}/${req.dueDate.year}',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
              FilledButton.icon(
                onPressed: () => PaymentRequestCheckoutSheet.show(context, req),
                icon: const Icon(Icons.payment, size: 15),
                label: const Text('Pay Now'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primaryNavy,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ],
          ),
          if (req.notes != null && req.notes!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Note: ${req.notes}',
              style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic),
            ),
          ],
        ],
      ),
    );
  }

  /// Institutional summary hero card displaying tuition and fee metrics
  Widget _buildOverviewCard(
    PaymentsState state,
    List<StudentCourse> courses,
    bool isDark,
    ThemeData theme,
  ) {
    final totalAgreedTuition = courses.fold<double>(
      0.0,
      (sum, c) => sum + c.effectiveFee,
    );
    final totalPaidTuition = state.totalRetainedTuition > 0
        ? state.totalRetainedTuition
        : state.totalVerifiedAmount;
    final outstandingBalance = (totalAgreedTuition - totalPaidTuition).clamp(
      0.0,
      double.infinity,
    );
    final pendingExcess = state.totalExcessBalance;

    return Container(
      padding: const EdgeInsets.all(AppConstants.spacingMd),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceElevated : AppColors.white,
        borderRadius: BorderRadius.circular(AppConstants.radiusLg),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.border,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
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
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.darkBackground
                      : AppColors.forestSoft,
                  borderRadius: BorderRadius.circular(AppConstants.radiusSm),
                ),
                child: const Icon(
                  Icons.account_balance_wallet_rounded,
                  color: AppColors.primaryNavy,
                  size: 20,
                ),
              ),
              const SizedBox(width: AppConstants.spacingSm + 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tuition & Fee Records',
                      style: TextStyle(
                        color: isDark ? Colors.white : AppColors.textPrimary,
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Authoritative institutional tuition accounting and balance',
                      style: TextStyle(
                        color: isDark
                            ? AppColors.darkTextSecondary
                            : AppColors.textSecondary,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppConstants.spacingMd),
          Divider(
            height: 1,
            color: isDark ? AppColors.darkBorder : AppColors.borderSubtle,
          ),
          const SizedBox(height: AppConstants.spacingMd),

          // Row 1: Agreed Tuition & Verified Paid
          Row(
            children: [
              Expanded(
                child: _buildMetricItem(
                  label: 'Total Agreed Tuition',
                  value: '₹${totalAgreedTuition.toStringAsFixed(0)}',
                  color: isDark ? Colors.white : AppColors.textPrimary,
                  icon: Icons.school_outlined,
                  isDark: isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMetricItem(
                  label: 'Verified Paid Tuition',
                  value: '₹${totalPaidTuition.toStringAsFixed(0)}',
                  color: AppColors.success,
                  icon: Icons.verified_outlined,
                  isDark: isDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Row 2: Outstanding Balance & Pending Excess / Invoices
          Row(
            children: [
              Expanded(
                child: _buildMetricItem(
                  label: 'Outstanding Balance',
                  value: '₹${outstandingBalance.toStringAsFixed(0)}',
                  color: outstandingBalance > 0
                      ? AppColors.terracotta
                      : AppColors.success,
                  icon: Icons.pending_actions_rounded,
                  isDark: isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: pendingExcess > 0
                    ? _buildMetricItem(
                        label: 'Excess Queued Refund',
                        value: '₹${pendingExcess.toStringAsFixed(0)}',
                        color: AppColors.accentOrange,
                        icon: Icons.currency_exchange_rounded,
                        isDark: isDark,
                      )
                    : _buildMetricItem(
                        label: 'Verified Invoices',
                        value: state.verifiedCount.toString(),
                        color: isDark ? Colors.white : AppColors.textPrimary,
                        icon: Icons.receipt_rounded,
                        isDark: isDark,
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEnrolledCoursesFeeStatusSection(
    BuildContext context,
    List<StudentCourse> courses,
    List<FeePaymentRequest> activeRequests,
    bool isDark,
    ThemeData theme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(
              Icons.school_rounded,
              color: AppColors.primaryNavy,
              size: 20,
            ),
            const SizedBox(width: 8),
            Text(
              'Enrolled Courses Fee Status',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 14.5,
                color: isDark ? AppColors.darkTextPrimary : AppColors.textPrimary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ...courses.map((course) {
          final matchingReq = activeRequests.cast<FeePaymentRequest?>().firstWhere(
            (r) =>
                r?.enrollmentId != null &&
                r?.enrollmentId == course.enrollmentId,
            orElse: () => null,
          );

          final feeText = course.isTuitionFree
              ? (course.feeCategory == 'scholarship_waiver'
                  ? 'SCHOLARSHIP WAIVER'
                  : 'TUITION FREE')
              : 'Agreed Fee: ₹${course.effectiveFee.toStringAsFixed(0)}';

          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(AppConstants.spacingMd),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurfaceElevated : AppColors.white,
              borderRadius: BorderRadius.circular(AppConstants.radiusLg),
              border: Border.all(
                color: isDark ? AppColors.darkBorder : AppColors.border,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        course.title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: course.isTuitionFree
                                  ? AppColors.successSoft
                                  : AppColors.forestSoft,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              feeText,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: course.isTuitionFree
                                    ? AppColors.success
                                    : AppColors.primaryNavy,
                              ),
                            ),
                          ),
                          if (course.waiverReason != null &&
                              course.waiverReason!.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                course.waiverReason!,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  color: AppColors.textSecondary,
                                  fontStyle: FontStyle.italic,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (matchingReq != null)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primaryNavy,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    onPressed: () =>
                        PaymentRequestCheckoutSheet.show(context, matchingReq),
                    icon: const Icon(Icons.payment, size: 14),
                    label: const Text('Pay Fee'),
                  )
                else if (course.isTuitionFree)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.successSoft,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'No Fee Due',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.success,
                      ),
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.darkBackground
                          : AppColors.warmCreamLight,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'Up to date',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildMetricItem({
    required String label,
    required String value,
    required Color color,
    required IconData icon,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkBackground : AppColors.warmCreamLight,
        borderRadius: BorderRadius.circular(AppConstants.radiusMd),
        border: Border.all(
          color: isDark
              ? AppColors.darkBorder.withValues(alpha: 0.6)
              : AppColors.borderSubtle,
          width: 0.8,
        ),
      ),
      child: Column(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                color: color,
                fontSize: 16,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              color: isDark
                  ? AppColors.darkTextSecondary
                  : AppColors.textSecondary,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingState(bool isDark) {
    return Column(
      children: List.generate(
        3,
        (_) => Container(
          height: 120,
          margin: const EdgeInsets.only(bottom: AppConstants.spacingMd),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : AppColors.white,
            borderRadius: BorderRadius.circular(AppConstants.radiusLg),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.border,
            ),
          ),
          child: const Center(
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(AppColors.primaryNavy),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorState(String message) {
    return AppCard(
      padding: const EdgeInsets.all(AppConstants.spacingLg),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              color: AppColors.errorSoft,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.error_outline_rounded,
              size: 32,
              color: AppColors.error,
            ),
          ),
          const SizedBox(height: AppConstants.spacingSm + 4),
          const Text(
            'Unable to Load Payments',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              color: AppColors.textSecondary,
              height: 1.35,
            ),
          ),
          const SizedBox(height: AppConstants.spacingMd),
          AppButton(
            label: 'Retry Connection',
            icon: Icons.refresh_rounded,
            isFullWidth: false,
            height: 40,
            onPressed: () =>
                ref.read(studentPaymentsNotifierProvider.notifier).refresh(),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, PaymentsState state) {
    final hasSearch = state.searchQuery.trim().isNotEmpty;
    final hasFilter = state.filter != PaymentFilterType.all;

    return AppCard(
      padding: const EdgeInsets.all(AppConstants.spacingXl),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: hasSearch || hasFilter
                  ? AppColors.terracottaSoft
                  : AppColors.forestSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(
              hasSearch || hasFilter
                  ? Icons.filter_alt_off_outlined
                  : Icons.receipt_long_outlined,
              size: 36,
              color: hasSearch || hasFilter
                  ? AppColors.terracotta
                  : AppColors.primaryNavy,
            ),
          ),
          const SizedBox(height: AppConstants.spacingMd),
          Text(
            hasSearch || hasFilter
                ? 'No Matching Transactions'
                : 'No Payment Records on File',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            hasSearch || hasFilter
                ? 'Try adjusting your search criteria or reset the current status filter.'
                : 'No fee invoices or payment receipts have been recorded for your student account yet.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              color: AppColors.textSecondary,
              height: 1.35,
            ),
          ),
          const SizedBox(height: AppConstants.spacingLg),
          if (hasSearch || hasFilter)
            AppButton(
              label: 'Reset Filters',
              icon: Icons.refresh_rounded,
              isFullWidth: false,
              height: 40,
              variant: AppButtonVariant.outline,
              onPressed: () {
                _searchController.clear();
                ref
                    .read(studentPaymentsNotifierProvider.notifier)
                    .setSearchQuery('');
                ref
                    .read(studentPaymentsNotifierProvider.notifier)
                    .setFilter(PaymentFilterType.all);
                setState(() {});
              },
            ),
        ],
      ),
    );
  }
}
