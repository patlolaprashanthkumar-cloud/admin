import 'dart:developer' as developer;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/network/supabase_client.dart';
import '../../domain/models/instructor_user.dart';
import '../../domain/repositories/auth_repository.dart';

class SupabaseAuthRepository implements AuthRepository {
  final SupabaseClient _client;

  SupabaseAuthRepository({SupabaseClient? client})
      : _client = client ?? AppSupabase.client;

  @override
  Stream<bool> get authStateChanges =>
      _client.auth.onAuthStateChange.map((event) => event.session != null);

  @override
  Future<InstructorUser?> getCurrentInstructor() async {
    final session = _client.auth.currentSession;
    if (session == null) return null;

    final userId = session.user.id;
    try {
      // 1. Fetch profile to check role
      final profileRow = await _client
          .from('profiles')
          .select('id, role')
          .eq('id', userId)
          .maybeSingle();

      if (profileRow == null || profileRow['role'] != 'instructor') {
        developer.log('Non-instructor session detected: ${profileRow?['role']}');
        return null;
      }

      // 2. Fetch instructor details
      final instructorRow = await _client
          .from('instructors')
          .select('*')
          .or('profile_id.eq.$userId,email.eq.${session.user.email}')
          .maybeSingle();

      if (instructorRow == null) {
        developer.log('No instructor row found for user $userId');
        return null;
      }

      final instructorId = instructorRow['id'].toString();

      // If profile_id was not linked, link it now
      if (instructorRow['profile_id'] == null) {
        try {
          await _client
              .from('instructors')
              .update({'profile_id': userId})
              .eq('id', instructorId);
        } catch (_) {}
      }

      // 3. Fetch assigned category IDs
      final List<String> categoryIds = [];
      try {
        final jRows = await _client
            .from('instructor_categories')
            .select('category_id')
            .eq('instructor_id', instructorId);
        for (final j in jRows) {
          final cId = j['category_id']?.toString();
          if (cId != null && cId.isNotEmpty) {
            categoryIds.add(cId);
          }
        }
      } catch (e) {
        developer.log('Error fetching instructor_categories: $e');
      }

      return InstructorUser.fromJson(
        instructorRow,
        assignedCategoryIds: categoryIds,
      );
    } catch (e) {
      developer.log('Error fetching current instructor: $e');
      return null;
    }
  }

  @override
  Future<InstructorUser> signInWithPassword({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim().toLowerCase();

    // 1. Authenticate with Supabase Auth
    final AuthResponse res;
    try {
      res = await _client.auth.signInWithPassword(
        email: cleanEmail,
        password: password,
      );
    } on AuthException catch (ae) {
      throw Exception(ae.message);
    } catch (e) {
      throw Exception('Authentication error: ${e.toString()}');
    }

    final user = res.user;
    if (user == null) {
      throw Exception('Login failed: Invalid credentials or session not established.');
    }

    // 2. Role verification
    final profileRow = await _client
        .from('profiles')
        .select('id, role')
        .eq('id', user.id)
        .maybeSingle();

    if (profileRow == null || profileRow['role'] != 'instructor') {
      await _client.auth.signOut();
      throw Exception(
        'Access denied: This portal is exclusively for IIECM Faculty and Instructors. '
        'Please use the Student or Admin application.',
      );
    }

    // 3. Fetch Instructor record
    final instructorRow = await _client
        .from('instructors')
        .select('*')
        .or('profile_id.eq.${user.id},email.eq.$cleanEmail')
        .maybeSingle();

    if (instructorRow == null) {
      await _client.auth.signOut();
      throw Exception(
        'Instructor record not found. Please contact the administrator to verify your faculty profile.',
      );
    }

    if (instructorRow['account_status'] != 'active') {
      await _client.auth.signOut();
      throw Exception(
        'Your faculty account is currently marked as ${instructorRow['account_status']}. '
        'Please contact the institutional office.',
      );
    }

    final instructorId = instructorRow['id'].toString();

    // Link profile_id if missing
    if (instructorRow['profile_id'] == null) {
      try {
        await _client
            .from('instructors')
            .update({'profile_id': user.id})
            .eq('id', instructorId);
      } catch (_) {}
    }

    // 4. Fetch assigned categories
    final List<String> categoryIds = [];
    try {
      final jRows = await _client
          .from('instructor_categories')
          .select('category_id')
          .eq('instructor_id', instructorId);
      for (final j in jRows) {
        final cId = j['category_id']?.toString();
        if (cId != null && cId.isNotEmpty) {
          categoryIds.add(cId);
        }
      }
    } catch (e) {
      developer.log('Error fetching instructor_categories: $e');
    }

    return InstructorUser.fromJson(
      instructorRow,
      assignedCategoryIds: categoryIds,
    );
  }

  @override
  Future<void> sendPasswordResetEmail(String email) async {
    try {
      await _client.auth.resetPasswordForEmail(
        email.trim().toLowerCase(),
        redirectTo: 'https://auth.iiecm.org/reset-password',
      );
    } on AuthException catch (ae) {
      throw Exception(ae.message);
    } catch (e) {
      throw Exception('Failed to send reset link: $e');
    }
  }

  @override
  Future<void> signOut() async {
    try {
      await _client.auth.signOut();
    } catch (e) {
      developer.log('SignOut error: $e');
    }
  }
}
