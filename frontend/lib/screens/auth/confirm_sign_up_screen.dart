import 'package:flutter/material.dart';
import '../../auth/auth_provider.dart';
import '../../auth/sign_up_service.dart';
import '../../auth/validators.dart';

/// Second step of sign-up: enter the code Cognito emailed. On success the user
/// is signed in automatically with the password they just chose, and the
/// sign-up screens are closed so the app underneath takes over.
class ConfirmSignUpScreen extends StatefulWidget {
  const ConfirmSignUpScreen({
    super.key,
    required this.email,
    required this.password,
  });

  final String email;
  final String password;

  @override
  State<ConfirmSignUpScreen> createState() => _ConfirmSignUpScreenState();
}

class _ConfirmSignUpScreenState extends State<ConfirmSignUpScreen> {
  final _formKey = GlobalKey<FormState>();
  final _codeController = TextEditingController();

  bool _submitting = false;
  bool _resending = false;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_submitting || !_formKey.currentState!.validate()) return;
    final signUp = AuthProvider.signUpServiceOf(context);
    if (signUp == null) return;
    final auth = AuthProvider.serviceOf(context);

    setState(() {
      _submitting = true;
      _error = null;
      _info = null;
    });
    try {
      await signUp.confirmSignUp(
        email: widget.email,
        code: _codeController.text,
      );
    } on SignUpException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.message;
      });
      return;
    }

    // Confirmed: sign in with the password from the sign-up form. RouteGuard
    // reacts to the auth state, so just close the sign-up screens afterwards.
    await auth.signIn(widget.email, widget.password);
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _resend() async {
    if (_resending) return;
    final signUp = AuthProvider.signUpServiceOf(context);
    if (signUp == null) return;

    setState(() {
      _resending = true;
      _error = null;
      _info = null;
    });
    try {
      await signUp.resendConfirmationCode(widget.email);
      if (!mounted) return;
      setState(() {
        _resending = false;
        _info = 'We sent a new code to ${widget.email}.';
      });
    } on SignUpException catch (e) {
      if (!mounted) return;
      setState(() {
        _resending = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Confirm your email')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'We emailed a code to ${widget.email}. Enter it below to '
                      'finish creating your account.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    TextFormField(
                      key: const Key('confirm_code_field'),
                      controller: _codeController,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _confirm(),
                      decoration: const InputDecoration(
                        labelText: 'Confirmation code',
                        border: OutlineInputBorder(),
                      ),
                      validator: validateConfirmationCode,
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        key: const Key('confirm_error'),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          border: Border.all(color: Colors.red.shade200),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.red.shade800),
                        ),
                      ),
                    ],
                    if (_info != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        _info!,
                        key: const Key('confirm_info'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.green.shade800),
                      ),
                    ],
                    const SizedBox(height: 16),
                    ElevatedButton(
                      key: const Key('confirm_submit_button'),
                      onPressed: _submitting ? null : _confirm,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      child: _submitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('Confirm'),
                    ),
                    TextButton(
                      key: const Key('confirm_resend_button'),
                      onPressed: _resending ? null : _resend,
                      child: const Text('Send a new code'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
