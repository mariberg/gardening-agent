/// The garden chat button on Home, the chat screen it opens, and the shared
/// [ChatCubit] behaviour behind it.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:garden_app/data/mock/mock_action_log_repository.dart';
import 'package:garden_app/data/mock/mock_care_instruction_repository.dart';
import 'package:garden_app/data/mock/mock_dashboard_repository.dart';
import 'package:garden_app/data/mock/mock_garden_chat_repository.dart';
import 'package:garden_app/data/mock/mock_photo_repository.dart';
import 'package:garden_app/data/mock/mock_plant_repository.dart';
import 'package:garden_app/data/mock/mock_user_repository.dart';
import 'package:garden_app/data/mock/mock_watering_repository.dart';
import 'package:garden_app/data/repository_provider.dart';
import 'package:garden_app/models/chat_response.dart';
import 'package:garden_app/network/api_client.dart';
import 'package:garden_app/repositories/garden_chat_repository.dart';
import 'package:garden_app/screens/chat/chat_cubit.dart';
import 'package:garden_app/screens/home/app_shell.dart';
import 'package:garden_app/services/session_service.dart';

/// A chat repository whose replies are released by the test.
class _ControlledChatRepository extends MockGardenChatRepository {
  Completer<ChatResponse>? pending;
  Object? sendError;
  final order = <String>[];

  @override
  Future<ChatResponse> sendMessage(String message) {
    order.add('send:$message');
    sent.add(message);
    if (sendError != null) return Future.error(sendError!);
    pending = Completer<ChatResponse>();
    return pending!.future;
  }

  @override
  Future<void> resetChat() async {
    order.add('reset');
    resets++;
  }
}

Widget _buildShell(GardenChatRepository? chatRepo) {
  final dashboard = MockDashboardRepository();
  final user = MockUserRepository();
  return RepositoryProvider(
    plantRepository: MockPlantRepository(),
    actionLogRepository: MockActionLogRepository(),
    careInstructionRepository: MockCareInstructionRepository(),
    photoRepository: MockPhotoRepository(),
    dashboardRepository: dashboard,
    userRepository: user,
    wateringRepository: MockWateringRepository(),
    gardenChatRepository: chatRepo,
    child: MaterialApp(
      home: AppShell(
        sessionService: SessionService(
          dashboardRepo: dashboard,
          userRepo: user,
        ),
      ),
    ),
  );
}

Future<void> _openChat(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('garden_chat_fab')));
  await tester.pumpAndSettle();
}

void main() {
  group('chat button', () {
    testWidgets('shows on Home only, and opens the garden assistant', (
      tester,
    ) async {
      await tester.pumpWidget(_buildShell(MockGardenChatRepository()));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('garden_chat_fab')), findsOneWidget);

      await tester.tap(find.text('Water'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('garden_chat_fab')), findsNothing);

      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      await _openChat(tester);
      expect(find.text('Garden assistant'), findsOneWidget);
      expect(find.byKey(const Key('chat_input')), findsOneWidget);
    });

    testWidgets('is hidden when the app has no garden chat', (tester) async {
      await tester.pumpWidget(_buildShell(null));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('garden_chat_fab')), findsNothing);
    });
  });

  group('chat screen', () {
    testWidgets('sends a message, shows thinking, then the reply', (
      tester,
    ) async {
      final repo = _ControlledChatRepository();
      await tester.pumpWidget(_buildShell(repo));
      await tester.pumpAndSettle();
      await _openChat(tester);

      await tester.enterText(
        find.byKey(const Key('chat_input')),
        'What needs water?',
      );
      await tester.tap(find.byKey(const Key('chat_send_button')));
      await tester.pump();

      expect(find.text('What needs water?'), findsOneWidget);
      expect(find.byKey(const Key('chat_thinking_indicator')), findsOneWidget);
      // Sending is blocked while the assistant answers.
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('chat_send_button')))
            .onPressed,
        isNull,
      );

      repo.pending!.complete(const ChatResponse(reply: 'The rose is thirsty.'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_thinking_indicator')), findsNothing);
      expect(find.text('The rose is thirsty.'), findsOneWidget);
    });

    testWidgets('a suggestion sends that question', (tester) async {
      final repo = MockGardenChatRepository();
      await tester.pumpWidget(_buildShell(repo));
      await tester.pumpAndSettle();
      await _openChat(tester);

      await tester.tap(find.byKey(const Key('chat_suggestion_0')));
      await tester.pumpAndSettle();

      expect(repo.sent, ['What needs watering today?']);
      expect(find.text('You said: What needs watering today?'), findsOneWidget);
      // Suggestions are only for an empty conversation.
      expect(find.byKey(const Key('chat_suggestion_0')), findsNothing);
    });

    testWidgets('a failed turn shows an error message in the chat', (
      tester,
    ) async {
      final repo = _ControlledChatRepository()
        ..sendError = ApiException.synthetic(0, 'chat_error', 'Try again.');
      await tester.pumpWidget(_buildShell(repo));
      await tester.pumpAndSettle();
      await _openChat(tester);

      await tester.enterText(find.byKey(const Key('chat_input')), 'hi');
      await tester.tap(find.byKey(const Key('chat_send_button')));
      await tester.pumpAndSettle();

      expect(find.text('Try again.'), findsOneWidget);
    });

    testWidgets(
      'the conversation survives closing the screen, and the server is '
      'reset only once per session',
      (tester) async {
        final repo = _ControlledChatRepository();
        await tester.pumpWidget(_buildShell(repo));
        await tester.pumpAndSettle();

        await _openChat(tester);
        // Opened for the first time: a fresh start, before anything is sent.
        expect(repo.order, ['reset']);

        await tester.enterText(find.byKey(const Key('chat_input')), 'hello');
        await tester.tap(find.byKey(const Key('chat_send_button')));
        await tester.pump();
        repo.pending!.complete(const ChatResponse(reply: 'Hi there!'));
        await tester.pumpAndSettle();

        await tester.pageBack();
        await tester.pumpAndSettle();
        await _openChat(tester);

        expect(find.text('hello'), findsOneWidget);
        expect(find.text('Hi there!'), findsOneWidget);
        expect(repo.order, ['reset', 'send:hello']); // no second reset
      },
    );

    testWidgets('the reset button clears the conversation', (tester) async {
      final repo = MockGardenChatRepository();
      await tester.pumpWidget(_buildShell(repo));
      await tester.pumpAndSettle();
      await _openChat(tester);
      await tester.tap(find.byKey(const Key('chat_suggestion_1')));
      await tester.pumpAndSettle();
      expect(
        find.text('You said: How is the weather for my plants?'),
        findsOneWidget,
      );
      final resetsBefore = repo.resets;

      await tester.tap(find.byKey(const Key('chat_reset_button')));
      await tester.pumpAndSettle();

      expect(repo.resets, resetsBefore + 1);
      expect(
        find.text('You said: How is the weather for my plants?'),
        findsNothing,
      );
      expect(find.byKey(const Key('chat_suggestion_0')), findsOneWidget);
    });
  });

  group('ChatCubit.custom', () {
    test('ensureFreshSession resets once, blocks sending meanwhile and '
        'ignores failures', () async {
      final gate = Completer<void>();
      var resets = 0;
      final cubit = ChatCubit.custom(
        send: (m) async => ChatResponse(reply: m),
        reset: () async {
          resets++;
          await gate.future;
          throw Exception('offline');
        },
      );

      final first = cubit.ensureFreshSession();
      expect(cubit.isResetting, isTrue);
      expect(cubit.canSend, isFalse);
      await cubit.sendMessage('ignored while resetting');
      expect(cubit.messages, isEmpty);

      gate.complete();
      await first;
      expect(cubit.canSend, isTrue);
      expect(cubit.messages, isEmpty); // the failure is not shown

      await cubit.ensureFreshSession();
      expect(resets, 1);
      cubit.dispose();
    });
  });
}
