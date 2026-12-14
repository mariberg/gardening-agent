import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:garden_app/auth/auth_notifier.dart';
import 'package:garden_app/auth/auth_provider.dart';
import 'package:garden_app/auth/auth_service.dart';
import 'package:garden_app/auth/auth_state.dart';
import 'package:garden_app/auth/mock_auth_service.dart';
import 'package:garden_app/auth/mock_token_store.dart';
import 'package:garden_app/auth/pending_location_store.dart';
import 'package:garden_app/models/garden_location.dart';
import 'package:garden_app/services/geocoding_service.dart';
import 'package:garden_app/screens/auth/confirm_sign_up_screen.dart';
import 'package:garden_app/screens/auth/login_screen.dart';
import 'package:garden_app/screens/auth/sign_up_screen.dart';

/// An [AuthService] with no sign-up support.
class _NoSignUpAuthService implements AuthService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _london = GardenLocation(
    latitude: 51.5, longitude: -0.12, label: 'London, England, United Kingdom');
const _londonOntario = GardenLocation(
    latitude: 42.98, longitude: -81.25, label: 'London, Ontario, Canada');

/// Returns canned places for any query, or throws when [failWith] is set.
class _FakeGeocoding implements GeocodingService {
  List<GardenLocation> results = const [_london, _londonOntario];
  GeocodingException? failWith;
  final queries = <String>[];

  @override
  Future<List<GardenLocation>> search(String query) async {
    queries.add(query);
    if (failWith != null) throw failWith!;
    return results;
  }
}

late _FakeGeocoding _geocoding;
late MemoryPendingLocationStore _pendingStore;

({AuthNotifier notifier, MockAuthService service, Widget app}) _build() {
  _geocoding = _FakeGeocoding();
  _pendingStore = MemoryPendingLocationStore();
  final notifier = AuthNotifier()..setState(const AuthState.unauthenticated());
  final service =
      MockAuthService(notifier: notifier, tokenStore: MockTokenStore());
  final app = AuthProvider(
    notifier: notifier,
    authService: service,
    child: MaterialApp(
      home: LoginScreen(
        geocoding: _geocoding,
        pendingLocationStore: _pendingStore,
      ),
    ),
  );
  return (notifier: notifier, service: service, app: app);
}

Future<void> _fillSignUp(WidgetTester tester,
    {String email = 'nina@example.com',
    String password = 'Sunflower1!',
    String confirm = 'Sunflower1!',
    bool pickLocation = true}) async {
  await tester.enterText(find.byKey(const Key('signup_name_field')), 'Nina');
  await tester.enterText(find.byKey(const Key('signup_email_field')), email);
  await tester.enterText(
      find.byKey(const Key('signup_password_field')), password);
  await tester.enterText(
      find.byKey(const Key('signup_confirm_field')), confirm);
  if (pickLocation) await _pickLocation(tester);
}

Future<void> _pickLocation(WidgetTester tester, {int index = 0}) async {
  await tester.enterText(
      find.byKey(const Key('signup_location_field')), 'London');
  await tester.tap(find.byKey(const Key('signup_location_search_button')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('signup_location_result_$index')));
  await tester.pumpAndSettle();
}

Future<void> _openSignUp(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('create_account_button')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('login shows "Create account" only when sign-up is supported',
      (tester) async {
    final built = _build();
    await tester.pumpWidget(built.app);
    expect(find.byKey(const Key('create_account_button')), findsOneWidget);

    await tester.pumpWidget(AuthProvider(
      notifier: AuthNotifier()..setState(const AuthState.unauthenticated()),
      authService: _NoSignUpAuthService(),
      child: const MaterialApp(home: LoginScreen()),
    ));
    expect(find.byKey(const Key('create_account_button')), findsNothing);
  });

  testWidgets('the form validates before anything is sent', (tester) async {
    final built = _build();
    await tester.pumpWidget(built.app);
    await _openSignUp(tester);

    await tester.tap(find.byKey(const Key('signup_submit_button')));
    await tester.pumpAndSettle();
    expect(find.text('Name is required'), findsOneWidget);
    expect(built.service.existingEmails, isEmpty);

    await _fillSignUp(tester, password: 'weak', confirm: 'weak');
    await tester.tap(find.byKey(const Key('signup_submit_button')));
    await tester.pumpAndSettle();
    expect(find.text('Use at least 8 characters'), findsOneWidget);
    expect(built.service.existingEmails, isEmpty);

    await _fillSignUp(tester, confirm: 'Different1!');
    await tester.tap(find.byKey(const Key('signup_submit_button')));
    await tester.pumpAndSettle();
    expect(find.text('Passwords do not match'), findsOneWidget);
    expect(built.service.existingEmails, isEmpty);
  });

  testWidgets('sign up, confirm with the code, then get signed in',
      (tester) async {
    final built = _build();
    await tester.pumpWidget(built.app);
    await _openSignUp(tester);
    await _fillSignUp(tester);

    await tester.tap(find.byKey(const Key('signup_submit_button')));
    await tester.pumpAndSettle();

    // Moved on to the confirmation screen.
    expect(built.service.existingEmails, {'nina@example.com'});
    expect(find.text('Confirm your email'), findsOneWidget);

    // A wrong code is rejected and stays on the screen.
    await tester.enterText(
        find.byKey(const Key('confirm_code_field')), '000000');
    await tester.tap(find.byKey(const Key('confirm_submit_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirm_error')), findsOneWidget);
    expect(built.notifier.state.status, AuthStatus.unauthenticated);

    // The right code confirms the account, signs in and closes the screens.
    await tester.enterText(
        find.byKey(const Key('confirm_code_field')), MockAuthService.validCode);
    await tester.tap(find.byKey(const Key('confirm_submit_button')));
    await tester.pumpAndSettle();

    expect(built.service.confirmedEmails, {'nina@example.com'});
    expect(built.notifier.state.status, AuthStatus.authenticated);
    expect(find.byType(ConfirmSignUpScreen), findsNothing);
    expect(find.byType(SignUpScreen), findsNothing);
  });

  testWidgets('an email that already exists offers to enter a code',
      (tester) async {
    final built = _build();
    built.service.existingEmails.add('nina@example.com');
    await tester.pumpWidget(built.app);
    await _openSignUp(tester);
    await _fillSignUp(tester);

    await tester.tap(find.byKey(const Key('signup_submit_button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('signup_error')), findsOneWidget);
    // The form is taller than the test screen now; scroll the button into view.
    await tester.ensureVisible(
        find.byKey(const Key('signup_enter_code_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('signup_enter_code_button')));
    await tester.pumpAndSettle();
    expect(find.text('Confirm your email'), findsOneWidget);
  });

  testWidgets('"Send a new code" asks the service to resend', (tester) async {
    final built = _build();
    await tester.pumpWidget(built.app);
    await _openSignUp(tester);
    await _fillSignUp(tester);
    await tester.tap(find.byKey(const Key('signup_submit_button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('confirm_resend_button')));
    await tester.pumpAndSettle();

    expect(built.service.resendCount, 1);
    expect(find.byKey(const Key('confirm_info')), findsOneWidget);
  });

  testWidgets('explains why the garden location is asked for', (tester) async {
    final built = _build();
    await tester.pumpWidget(built.app);
    await _openSignUp(tester);

    expect(find.byKey(const Key('signup_location_field')), findsOneWidget);
    expect(find.textContaining('fetch the weather'), findsOneWidget);
  });

  testWidgets('a location must be searched for and picked', (tester) async {
    final built = _build();
    await tester.pumpWidget(built.app);
    await _openSignUp(tester);

    // Everything else is valid, but no place has been picked.
    await _fillSignUp(tester, pickLocation: false);
    await tester.tap(find.byKey(const Key('signup_submit_button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('pick it from the list'), findsOneWidget);
    expect(built.service.existingEmails, isEmpty);

    // Typed but not picked is not enough either.
    await tester.enterText(
        find.byKey(const Key('signup_location_field')), 'London');
    await tester.tap(find.byKey(const Key('signup_submit_button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('pick it from the list'), findsOneWidget);
    expect(built.service.existingEmails, isEmpty);
  });

  testWidgets('search lists places and picking one selects it',
      (tester) async {
    final built = _build();
    await tester.pumpWidget(built.app);
    await _openSignUp(tester);

    await tester.enterText(
        find.byKey(const Key('signup_location_field')), 'London');
    await tester.tap(find.byKey(const Key('signup_location_search_button')));
    await tester.pumpAndSettle();
    expect(_geocoding.queries, ['London']);
    expect(find.text('London, England, United Kingdom'), findsOneWidget);
    expect(find.text('London, Ontario, Canada'), findsOneWidget);

    await tester.tap(find.byKey(const Key('signup_location_result_1')));
    await tester.pumpAndSettle();
    // The list closes and the choice is shown in the field.
    expect(find.byKey(const Key('signup_location_result_0')), findsNothing);
    expect(find.text('London, Ontario, Canada'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);

    // Editing the text drops the choice again.
    await tester.enterText(
        find.byKey(const Key('signup_location_field')), 'Londo');
    await tester.pump();
    expect(find.byIcon(Icons.check_circle), findsNothing);
  });

  testWidgets('shows a message when nothing matches or the search fails',
      (tester) async {
    final built = _build();
    await tester.pumpWidget(built.app);
    await _openSignUp(tester);

    _geocoding.results = const [];
    await tester.enterText(
        find.byKey(const Key('signup_location_field')), 'Nowhereville');
    await tester.tap(find.byKey(const Key('signup_location_search_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('signup_location_no_results')), findsOneWidget);

    _geocoding.failWith = const GeocodingException('Search is down.');
    await tester.tap(find.byKey(const Key('signup_location_search_button')));
    await tester.pumpAndSettle();
    expect(find.text('Search is down.'), findsOneWidget);
    expect(find.byKey(const Key('signup_location_no_results')), findsNothing);
  });

  testWidgets('the chosen location is kept for after sign-in', (tester) async {
    final built = _build();
    await tester.pumpWidget(built.app);
    await _openSignUp(tester);
    await _fillSignUp(tester);

    await tester.tap(find.byKey(const Key('signup_submit_button')));
    await tester.pumpAndSettle();

    expect(find.text('Confirm your email'), findsOneWidget);
    expect(await _pendingStore.read('nina@example.com'), _london);
  });

  testWidgets('a taken email keeps the location for the account to confirm',
      (tester) async {
    final built = _build();
    built.service.existingEmails.add('nina@example.com');
    await tester.pumpWidget(built.app);
    await _openSignUp(tester);
    await _fillSignUp(tester);
    await tester.tap(find.byKey(const Key('signup_submit_button')));
    await tester.pumpAndSettle();

    // Taken email: the chosen location is kept for the account being confirmed.
    expect(await _pendingStore.read('nina@example.com'), _london);
  });
}
