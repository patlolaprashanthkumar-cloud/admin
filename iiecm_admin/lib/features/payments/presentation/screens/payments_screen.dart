import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/widgets/responsive_layout.dart';
import '../providers/payment_providers.dart';
import '../widgets/create_fee_request_sheet.dart';
import '../widgets/fee_requests_tab.dart';
import '../widgets/payment_dashboard_tab.dart';
import '../widgets/payment_reports_tab.dart';
import '../widgets/payment_transactions_tab.dart';
import '../widgets/reconciliation_tab.dart';
import '../widgets/record_payment_sheet.dart';

class PaymentsScreen extends ConsumerStatefulWidget {
  const PaymentsScreen({super.key});

  @override
  ConsumerState<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends ConsumerState<PaymentsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.warmCream,
      appBar: AppBar(
        title: const Text('Fee Payments & Invoices'),
        backgroundColor: isDark ? AppColors.darkSurface : AppColors.warmCream,
        actions: [
          IconButton(
            tooltip: 'Issue Fee Request',
            icon: const Icon(Icons.note_add_outlined),
            onPressed: () => CreateFeeRequestSheet.show(context),
          ),
          IconButton(
            tooltip: 'Record Payment',
            icon: const Icon(Icons.add_card_rounded),
            onPressed: () => RecordPaymentSheet.show(context),
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              ref.invalidate(paymentSummaryProvider);
              ref.invalidate(paymentsListProvider);
              ref.invalidate(allStudentFeeProfilesProvider);
              ref.invalidate(allFeePaymentRequestsProvider);
              ref.invalidate(unmatchedCapturesProvider);
              ref.invalidate(pendingRefundExceptionsProvider);
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppColors.primaryForest,
          indicatorWeight: 3,
          labelColor: AppColors.primaryForest,
          unselectedLabelColor: isDark
              ? AppColors.darkTextSecondary
              : AppColors.textSecondary,
          labelStyle: const TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 12.5,
          ),
          unselectedLabelStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 12.5,
          ),
          isScrollable: true,
          tabs: const [
            Tab(
              icon: Icon(Icons.dashboard_rounded, size: 18),
              text: 'Dashboard',
            ),
            Tab(
              icon: Icon(Icons.outbox_rounded, size: 18),
              text: 'Fee Requests',
            ),
            Tab(
              icon: Icon(Icons.receipt_long_rounded, size: 18),
              text: 'Transactions',
            ),
            Tab(
              icon: Icon(Icons.balance_rounded, size: 18),
              text: 'Reconciliation',
            ),
            Tab(
              icon: Icon(Icons.assessment_outlined, size: 18),
              text: 'Reports',
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: ResponsiveLayout(
          child: TabBarView(
            controller: _tabController,
            children: const [
              PaymentDashboardTab(),
              FeeRequestsTab(),
              PaymentTransactionsTab(),
              ReconciliationTab(),
              PaymentReportsTab(),
            ],
          ),
        ),
      ),
    );
  }
}
