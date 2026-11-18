import 'package:flutter/material.dart';

import '../../../theme/app_colors.dart';

/// A full-width button with centre-aligned "Sign Out" text styled in red.
///
/// Used at the bottom of the profile screen to trigger the sign-out flow.
/// Pass `null` for [onTap] to disable the button (e.g. while sign-out is
/// in flight).
class SignOutButton extends StatelessWidget {
  const SignOutButton({super.key, required this.onTap});

  /// Callback invoked when the button is tapped. Pass `null` to disable.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bool isDisabled = onTap == null;
    return InkWell(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 16),
        alignment: Alignment.center,
        child: Text(
          'Sign Out',
          style: TextStyle(
            color: isDisabled
                ? AppColors.statusRed.withValues(alpha: 0.4)
                : AppColors.statusRed,
            fontWeight: FontWeight.w500,
            fontSize: 16,
          ),
        ),
      ),
    );
  }
}
