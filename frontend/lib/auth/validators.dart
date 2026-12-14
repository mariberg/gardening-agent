/// Returns null if [value] is a valid email address, otherwise returns an error message.
/// Valid: non-empty local part + exactly one '@' + domain with at least one '.'.
String? validateEmail(String? value) {
  if (value == null || value.trim().isEmpty) return 'Email is required';
  final parts = value.split('@');
  if (parts.length != 2) return 'Enter a valid email address';
  final local = parts[0];
  final domain = parts[1];
  if (local.isEmpty) return 'Enter a valid email address';
  if (!domain.contains('.')) return 'Enter a valid email address';
  return null;
}

/// Returns null if [value] is a valid password (non-blank), otherwise returns an error message.
String? validatePassword(String? value) {
  if (value == null || value.trim().isEmpty) return 'Password is required';
  return null;
}

/// Returns null if [value] is a non-blank name, otherwise an error message.
String? validateName(String? value) {
  if (value == null || value.trim().isEmpty) return 'Name is required';
  return null;
}

/// Checks a new password against the user pool's policy: at least 8
/// characters with an upper-case letter, a lower-case letter, a number and a
/// symbol. Returns null if it passes, otherwise an error message.
String? validateNewPassword(String? value) {
  if (value == null || value.isEmpty) return 'Password is required';
  if (value.length < 8) return 'Use at least 8 characters';
  if (!RegExp(r'[A-Z]').hasMatch(value)) return 'Add an upper-case letter';
  if (!RegExp(r'[a-z]').hasMatch(value)) return 'Add a lower-case letter';
  if (!RegExp(r'[0-9]').hasMatch(value)) return 'Add a number';
  if (!RegExp(r'[^A-Za-z0-9]').hasMatch(value)) return 'Add a symbol, e.g. !';
  return null;
}

/// Returns null if [confirmation] matches [password], otherwise an error.
String? validatePasswordMatch(String? password, String? confirmation) {
  if (confirmation == null || confirmation.isEmpty) {
    return 'Confirm your password';
  }
  if (confirmation != password) return 'Passwords do not match';
  return null;
}

/// Returns null if [value] looks like a confirmation code (digits only).
String? validateConfirmationCode(String? value) {
  if (value == null || value.trim().isEmpty) return 'Enter the code';
  if (!RegExp(r'^\d{4,8}$').hasMatch(value.trim())) {
    return 'The code is 6 digits';
  }
  return null;
}
