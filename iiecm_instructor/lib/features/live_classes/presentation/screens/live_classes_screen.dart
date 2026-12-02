import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/loading_view.dart';
import '../../../../core/widgets/empty_state_view.dart';
import '../../domain/models/live_class_model.dart';
import '../providers/live_class_provider.dart';
import '../widgets/schedule_live_class_dialog.dart';
import '../widgets/upload_recording_dialog.dart';

class LiveClassesScreen extends ConsumerStatefulWidget {
  const LiveClassesScreen({super.key});

  @override
  ConsumerState<LiveClassesScreen> createState() => _LiveClassesScreenState();
}

class _LiveClassesScreenState extends ConsumerState<LiveClassesScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final liveClassesAsync = ref.watch(instructorLiveClassesProvider);

    return Scaffold(
      backgroundColor: AppColors.warmOffWhite,
      appBar: AppBar(
        title: const Text('Live Classes & Recordings'),
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppColors.primaryNavy,
          unselectedLabelColor: AppColors.textSecondary,
          indicatorColor: AppColors.accentTerracotta,
          tabs: const [
            Tab(text: 'Upcoming Sessions'),
            Tab(text: 'Past & Recorded Classes'),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.video_library_rounded, color: AppColors.primaryNavy),
            tooltip: 'Upload Recorded Video',
            onPressed: () async {
              final uploaded = await showDialog<bool>(
                context: context,
                builder: (_) => const UploadRecordingDialog(),
              );
              if (uploaded == true) {
                ref.invalidate(instructorLiveClassesProvider);
                ref.invalidate(instructorCourseRecordedVideosProvider);
              }
            },
          ),
          IconButton(
            icon: const Icon(Icons.add_circle_outline, color: AppColors.primaryNavy),
            tooltip: 'Schedule Live Session',
            onPressed: () async {
              final added = await showDialog<bool>(
                context: context,
                builder: (_) => const ScheduleLiveClassDialog(),
              );
              if (added == true) {
                ref.invalidate(instructorLiveClassesProvider);
              }
            },
          ),
        ],
      ),
      body: liveClassesAsync.when(
        loading: () => const LoadingView(message: 'Loading faculty live sessions...'),
        error: (err, _) => Center(child: Text('Error loading live sessions: $err')),
        data: (sessions) {
          final upcoming = sessions.where((s) => s.isUpcoming || s.isLive).toList();
          final past = sessions.where((s) => s.isCompleted || s.hasRecording).toList();

          return TabBarView(
            controller: _tabController,
            children: [
              _buildUpcomingList(context, upcoming),
              _buildPastList(context, past),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final added = await showDialog<bool>(
            context: context,
            builder: (_) => const ScheduleLiveClassDialog(),
          );
          if (added == true) {
            ref.invalidate(instructorLiveClassesProvider);
          }
        },
        backgroundColor: AppColors.primaryNavy,
        foregroundColor: AppColors.white,
        icon: const Icon(Icons.videocam_rounded),
        label: const Text('Schedule Live Session'),
      ),
    );
  }

  Widget _buildUpcomingList(BuildContext context, List<LiveClassModel> sessions) {
    if (sessions.isEmpty) {
      return EmptyStateView(
        icon: Icons.video_camera_front_outlined,
        title: 'No Upcoming Live Sessions',
        message: 'Schedule your next clinical masterclass or live Q&A session with meeting link.',
        buttonLabel: 'Schedule Session',
        onButtonPressed: () async {
          final added = await showDialog<bool>(
            context: context,
            builder: (_) => const ScheduleLiveClassDialog(),
          );
          if (added == true) {
            ref.invalidate(instructorLiveClassesProvider);
          }
        },
      );
    }

    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(instructorLiveClassesProvider),
      child: ListView.builder(
        padding: const EdgeInsets.all(20),
        itemCount: sessions.length,
        itemBuilder: (ctx, idx) => _buildSessionCard(context, sessions[idx], isUpcoming: true),
      ),
    );
  }

  Future<void> _openStandaloneRecordingUpload() async {
    final uploaded = await showDialog<bool>(
      context: context,
      builder: (_) => const UploadRecordingDialog(),
    );
    if (uploaded == true) {
      ref.invalidate(instructorLiveClassesProvider);
      ref.invalidate(instructorCourseRecordedVideosProvider);
    }
  }

  Widget _buildPastList(BuildContext context, List<LiveClassModel> sessions) {
    final recordingsAsync = ref.watch(instructorCourseRecordedVideosProvider);
    final uploadedVideos =
        recordingsAsync.value ?? const <InstructorRecordedVideoEntry>[];

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(instructorLiveClassesProvider);
        ref.invalidate(instructorCourseRecordedVideosProvider);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 96),
        children: [
          // Always-available standalone recorded video upload card irrespective of live sessions
          AppCard(
            margin: const EdgeInsets.only(bottom: 16),
            color: AppColors.forestSoft.withValues(alpha: 0.55),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.primaryNavy,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.video_call_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Add Recorded Video',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryNavy,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Select a course and upload a recorded lecture directly for students & admins.',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _openStandaloneRecordingUpload,
                  icon: const Icon(Icons.upload_rounded, size: 16),
                  label: const Text('Upload'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryNavy,
                    foregroundColor: Colors.white,
                  ),
                ),
              ],
            ),
          ),

          if (recordingsAsync.isLoading && uploadedVideos.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 14),
              child: LinearProgressIndicator(),
            ),

          if (uploadedVideos.isNotEmpty) ...[
            Text(
              'Uploaded Course Recordings (${uploadedVideos.length})',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppColors.primaryNavy,
              ),
            ),
            const SizedBox(height: 10),
            ...uploadedVideos.map((entry) => _buildUploadedVideoCard(entry)),
            const SizedBox(height: 8),
          ],

          if (sessions.isNotEmpty) ...[
            Text(
              'Completed Live Sessions (${sessions.length})',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppColors.primaryNavy,
              ),
            ),
            const SizedBox(height: 10),
            ...sessions.map((s) => _buildSessionCard(context, s, isUpcoming: false)),
          ] else if (uploadedVideos.isEmpty && !recordingsAsync.isLoading)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: EmptyStateView(
                icon: Icons.history_edu_rounded,
                title: 'No Recorded Videos Yet',
                message:
                    'Use the Upload button above to publish a recorded class under any assigned course.',
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildUploadedVideoCard(InstructorRecordedVideoEntry entry) {
    final v = entry.video;
    final dateStr = DateFormat('EEE, dd MMM yyyy').format(v.createdAt);
    return AppCard(
      margin: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.forestSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.ondemand_video_rounded,
              size: 22,
              color: AppColors.primaryNavy,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  v.title,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryNavy,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Course: ${entry.courseTitle} • $dateStr${v.durationMinutes > 0 ? " • ${v.durationMinutes} mins" : ""}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copy Video URL',
            icon: const Icon(Icons.copy_rounded, size: 17),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: v.videoUrl));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Video URL copied to clipboard')),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSessionCard(BuildContext context, LiveClassModel session, {required bool isUpcoming}) {
    final dateStr = DateFormat('EEE, dd MMM yyyy - hh:mm a').format(session.scheduledAt);

    return AppCard(
      margin: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isUpcoming ? AppColors.forestSoft : AppColors.warmCream,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isUpcoming ? 'UPCOMING SESSION' : 'COMPLETED SESSION',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: isUpcoming ? AppColors.forest : AppColors.textSecondary,
                  ),
                ),
              ),
              Text(
                '${session.durationMinutes} mins',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            session.title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.primaryNavy),
          ),
          const SizedBox(height: 4),
          Text(
            'Course: ${session.courseName}',
            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.access_time_rounded, size: 14, color: AppColors.textMuted),
              const SizedBox(width: 6),
              Text(dateStr, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
            ],
          ),
          const Divider(height: 20),

          // Action buttons & Meeting link
          if (session.meetingLink != null && session.meetingLink!.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.primaryNavy.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.link, size: 16, color: AppColors.primaryNavy),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      session.meetingLink!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: AppColors.primaryNavy, fontFamily: 'monospace'),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy, size: 16),
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Copy Link',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: session.meetingLink!));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Meeting link copied to clipboard')),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],

          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (session.hasRecording)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppColors.forestSoft,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.forest.withValues(alpha: 0.3)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle, size: 14, color: AppColors.forest),
                      SizedBox(width: 6),
                      Text(
                        'Recording Uploaded (Permanent)',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.forest),
                      ),
                    ],
                  ),
                )
              else
                FilledButton.icon(
                  onPressed: () async {
                    final uploaded = await showDialog<bool>(
                      context: context,
                      builder: (_) => UploadRecordingDialog(session: session),
                    );
                    if (uploaded == true) {
                      ref.invalidate(instructorLiveClassesProvider);
                    }
                  },
                  icon: const Icon(Icons.upload_file, size: 16),
                  label: const Text('Upload Live Recording'),
                  style: FilledButton.styleFrom(backgroundColor: AppColors.accentTerracotta),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
