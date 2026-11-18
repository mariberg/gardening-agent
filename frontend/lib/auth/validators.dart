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
