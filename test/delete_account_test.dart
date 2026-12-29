import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:entangl_app/core/theme/entangl_colors.dart';
import 'package:entangl_app/data/models/post_model.dart';
import 'package:entangl_app/data/repositories/auth_repository.dart';
import 'package:entangl_app/domain/scrap/scrap_content.dart';
import 'package:entangl_app/features/auth/providers/auth_provider.dart';
import 'package:entangl_app/features/feed/providers/post_reactions_provider.dart';
import 'package:entangl_app/features/settings/widgets/delete_account_dialog.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeAuthRepo implements AuthRepository {
  bool shouldFail = false;
  bool emailPassword = true;
  bool google = false;
  Object? errorToThrow;
  int deleteCalls = 0;
  String? lastPassword;

  @override
  bool get hasEmailPasswordIdentity => emailPassword;

  @override
  bool get hasGoogleIdentity => google;

  @override
  Stream<AuthState> get authStateChanges => const Stream.empty();

  @override
  Future<void> deleteAccount({String password = ''}) async {
    deleteCalls++;
    lastPassword = password;
    if (shouldFail) {
      throw errorToThrow ??
          Exception('Could not delete account. Please try again.');
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PostModel _post() => const PostModel(
      id: 'p1',
      userId: 'u1',
      content: TextContent('hello'),
      createdAt: '2026-01-01T00:00:00Z',
      likeCount: 1,
      isLiked: true,
    );

void main() {
  test('select_account requests a new Google grant for deletion', () {
    expect(
      googleOAuthQueryParams(selectAccount: true),
      {'prompt': 'select_account'},
    );
    expect(googleOAuthQueryParams(selectAccount: false), isNull);
  });

  test('failed deleteAccount preserves reactions state and exposes error', () async {
    final repo = _FakeAuthRepo()..shouldFail = true;
    final container = ProviderContainer(
      overrides: [authRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    container.read(postReactionsProvider.notifier).syncFromServer([_post()]);
    expect(container.read(postReactionsProvider).containsKey('p1'), isTrue);

    await container
        .read(authNotifierProvider.notifier)
        .deleteAccount(password: 'wrong-password');

    expect(repo.deleteCalls, 1);
    expect(container.read(authNotifierProvider).hasError, isTrue);
    expect(container.read(postReactionsProvider).containsKey('p1'), isTrue);
  });

  test('successful deleteAccount clears reactions state', () async {
    final repo = _FakeAuthRepo()..shouldFail = false;
    final container = ProviderContainer(
      overrides: [authRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    container.read(postReactionsProvider.notifier).syncFromServer([_post()]);
    await container
        .read(authNotifierProvider.notifier)
        .deleteAccount(password: 'valid-password');

    expect(repo.deleteCalls, 1);
    expect(container.read(authNotifierProvider).hasError, isFalse);
    expect(container.read(postReactionsProvider), isEmpty);
  });

  testWidgets('DeleteAccountDialog keeps dialog open and shows error on failure',
      (tester) async {
    final repo = _FakeAuthRepo()..shouldFail = true;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          theme: ThemeData(extensions: const [EntanglColors.light]),
          home: const Scaffold(body: DeleteAccountDialog()),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField).at(0), 'DELETE');
    await tester.enterText(find.byType(TextField).at(1), 'secret');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(repo.deleteCalls, 1);
    expect(repo.lastPassword, 'secret');
    expect(find.byType(DeleteAccountDialog), findsOneWidget);
    expect(find.textContaining('Could not delete account'), findsOneWidget);
  });

  testWidgets('Google-only DeleteAccountDialog hides password and invokes deleteAccount',
      (tester) async {
    final repo = _FakeAuthRepo()
      ..emailPassword = false
      ..google = true
      ..shouldFail = false;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          theme: ThemeData(extensions: const [EntanglColors.light]),
          home: const Scaffold(body: DeleteAccountDialog()),
        ),
      ),
    );

    expect(find.textContaining('confirm with Google'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'DELETE');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(repo.deleteCalls, 1);
    expect(repo.lastPassword, '');
  });

  testWidgets('Google-only cancelled re-auth keeps dialog open without blank error',
      (tester) async {
    final repo = _FakeAuthRepo()
      ..emailPassword = false
      ..google = true
      ..shouldFail = true
      ..errorToThrow = GoogleSignInCancelled();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          theme: ThemeData(extensions: const [EntanglColors.light]),
          home: const Scaffold(body: DeleteAccountDialog()),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'DELETE');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(repo.deleteCalls, 1);
    expect(find.byType(DeleteAccountDialog), findsOneWidget);
  });
}
