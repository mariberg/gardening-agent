import 'package:flutter_test/flutter_test.dart';
import 'package:garden_app/auth/validators.dart';

void main() {
  group('validateNewPassword (matches the user pool policy)', () {
    test('accepts a compliant password', () {
      expect(validateNewPassword('Sunflower1!'), isNull);
    });

    test('rejects each missing requirement', () {
      expect(validateNewPassword(''), isNotNull);
      expect(validateNewPassword('Ab1!'), contains('8'));
      expect(validateNewPassword('sunflower1!'), contains('upper'));
      expect(validateNewPassword('SUNFLOWER1!'), contains('lower'));
      expect(validateNewPassword('Sunflower!!'), contains('number'));
      expect(validateNewPassword('Sunflower12'), contains('symbol'));
    });
  });

  test('validatePasswordMatch', () {
    expect(validatePasswordMatch('abc', 'abc'), isNull);
    expect(validatePasswordMatch('abc', 'abd'), 'Passwords do not match');
    expect(validatePasswordMatch('abc', ''), isNotNull);
  });

  test('validateName', () {
    expect(validateName('Nina'), isNull);
    expect(validateName('   '), isNotNull);
    expect(validateName(null), isNotNull);
  });

  test('validateConfirmationCode', () {
    expect(validateConfirmationCode('123456'), isNull);
    expect(validateConfirmationCode(' 123456 '), isNull);
    expect(validateConfirmationCode(''), isNotNull);
    expect(validateConfirmationCode('abc123'), isNotNull);
  });
}
