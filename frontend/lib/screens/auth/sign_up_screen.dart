import 'package:flutter/material.dart';
import '../../auth/auth_provider.dart';
import '../../auth/pending_location_store.dart';
import '../../auth/sign_up_service.dart';
import '../../auth/validators.dart';
import '../../models/garden_location.dart';
import '../../services/geocoding_service.dart';
import 'confirm_sign_up_screen.dart';

/// Create-account form: name, email, the garden's location and a password that
/// meets the user pool's policy. On success Cognito emails a confirmation code
/// and the user moves on to [ConfirmSignUpScreen].
///
/// The location is needed to fetch weather for the garden. The garden does not
/// exist until the first sign-in, so the chosen place is kept in a
/// [PendingLocationStore] and sent to the backend by `ProfileBootstrapGate`.
class SignUpScreen extends StatefulWidget {
  const SignUpScreen({super.key, this.geocoding, this.pendingLocationStore});

  /// Looks up places by name. Defaults to Open-Meteo; tests pass a fake.
  final GeocodingService? geocoding;

  /// Where the chosen location waits until the account exists. Defaults to
  /// secure storage; tests pass an in-memory store.
  final PendingLocationStore? pendingLocationStore;

  @override
  State<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends State<SignUpScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  final _locationController = TextEditingController();

  late final GeocodingService _geocoding =
      widget.geocoding ?? OpenMeteoGeocodingService();
  late final PendingLocationStore _pendingLocationStore =
      widget.pendingLocationStore ?? SecurePendingLocationStore();

  bool _searching = false;
  bool _searched = false;
  List<GardenLocation> _results = const [];
  GardenLocation? _location;
  String? _locationError;

  bool _passwordVisible = false;
  bool _submitting = false;
  String? _error;
  bool _emailTaken = false;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    _locationController.dispose();
    super.dispose();
  }

  Future<void> _searchLocation() async {
    final query = _locationController.text.trim();
    if (_searching) return;
    if (query.isEmpty) {
      setState(() => _locationError = 'Enter a city or town to search for');
      return;
    }
    setState(() {
      _searching = true;
      _locationError = null;
      _location = null;
      _results = const [];
      _searched = false;
    });
    try {
      final results = await _geocoding.search(query);
      if (!mounted) return;
      setState(() {
        _searching = false;
        _searched = true;
        _results = results;
      });
    } on GeocodingException catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _locationError = e.message;
      });
    }
  }

  void _selectLocation(GardenLocation location) {
    setState(() {
      _location = location;
      _locationError = null;
      _locationController.text = location.label;
      _results = const [];
      _searched = false;
    });
  }

  /// Typing again after picking a place means the pick no longer applies.
  void _onLocationTextChanged(String _) {
    if (_location != null ||
        _results.isNotEmpty ||
        _searched ||
        _locationError != null) {
      setState(() {
        _location = null;
        _results = const [];
        _searched = false;
        _locationError = null;
      });
    }
  }

  Future<void> _openConfirm() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ConfirmSignUpScreen(
          email: _emailController.text.trim(),
          password: _passwordController.text,
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final formValid = _formKey.currentState!.validate();
    final location = _location;
    if (location == null) {
      setState(
        () => _locationError =
            'Search for your town or city and pick it from the list',
      );
    }
    if (!formValid || location == null) return;
    final service = AuthProvider.signUpServiceOf(context);
    if (service == null) return;

    setState(() {
      _submitting = true;
      _error = null;
      _emailTaken = false;
    });
    final email = _emailController.text.trim();
    try {
      // Saved before sign-up so a failure to store it stops us before an
      // account exists that could never get its location.
      try {
        await _pendingLocationStore.save(email, location);
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _submitting = false;
          _error =
              'Could not save your location on this device. '
              'Please try again.';
        });
        return;
      }
      await service.signUp(
        name: _nameController.text.trim(),
        email: email,
        password: _passwordController.text,
      );
      if (!mounted) return;
      setState(() => _submitting = false);
      await _openConfirm();
    } on SignUpException catch (e) {
      // The sign-up did not go through, so drop the saved location. If the
      // email already exists the user may confirm that account instead, and
      // the location just chosen is the one to apply.
      if (!e.isUsernameTaken) {
        try {
          await _pendingLocationStore.clear(email);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.message;
        _emailTaken = e.isUsernameTaken;
      });
    }
  }

  Widget _buildLocationSection() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('signup_location_field'),
          controller: _locationController,
          textInputAction: TextInputAction.search,
          textCapitalization: TextCapitalization.words,
          onChanged: _onLocationTextChanged,
          onSubmitted: (_) => _searchLocation(),
          decoration: InputDecoration(
            labelText: 'Garden location',
            hintText: 'Town or city, e.g. Manchester',
            helperText:
                'We use this to fetch the weather where your garden is, so '
                'watering and care advice matches the conditions outside.',
            helperMaxLines: 3,
            border: const OutlineInputBorder(),
            errorText: _locationError,
            errorMaxLines: 2,
            prefixIcon: _location != null
                ? Icon(Icons.check_circle, color: Colors.green.shade700)
                : const Icon(Icons.location_on_outlined),
            suffixIcon: _searching
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    key: const Key('signup_location_search_button'),
                    tooltip: 'Search',
                    icon: const Icon(Icons.search),
                    onPressed: _searchLocation,
                  ),
          ),
        ),
        if (_searched && _results.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'No places found. Try a nearby town or check the spelling.',
              key: const Key('signup_location_no_results'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (_results.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 8),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.grey.shade300),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              children: [
                for (var i = 0; i < _results.length; i++)
                  ListTile(
                    key: Key('signup_location_result_$i'),
                    dense: true,
                    leading: const Icon(Icons.place_outlined),
                    title: Text(_results[i].label),
                    onTap: () => _selectLocation(_results[i]),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Create account')),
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
                    TextFormField(
                      key: const Key('signup_name_field'),
                      controller: _nameController,
                      textInputAction: TextInputAction.next,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Name',
                        border: OutlineInputBorder(),
                      ),
                      validator: validateName,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const Key('signup_email_field'),
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        border: OutlineInputBorder(),
                      ),
                      validator: validateEmail,
                    ),
                    const SizedBox(height: 16),
                    _buildLocationSection(),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const Key('signup_password_field'),
                      controller: _passwordController,
                      obscureText: !_passwordVisible,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: 'Password',
                        helperText:
                            '8+ characters with upper and lower case, a number and a symbol',
                        helperMaxLines: 2,
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _passwordVisible
                                ? Icons.visibility_off
                                : Icons.visibility,
                          ),
                          onPressed: () => setState(
                            () => _passwordVisible = !_passwordVisible,
                          ),
                        ),
                      ),
                      validator: validateNewPassword,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const Key('signup_confirm_field'),
                      controller: _confirmController,
                      obscureText: !_passwordVisible,
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _submit(),
                      decoration: const InputDecoration(
                        labelText: 'Confirm password',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) =>
                          validatePasswordMatch(_passwordController.text, v),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        key: const Key('signup_error'),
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
                      if (_emailTaken)
                        TextButton(
                          key: const Key('signup_enter_code_button'),
                          onPressed: _openConfirm,
                          child: const Text('Enter a confirmation code'),
                        ),
                    ],
                    const SizedBox(height: 16),
                    ElevatedButton(
                      key: const Key('signup_submit_button'),
                      onPressed: _submitting ? null : _submit,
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
                          : const Text('Create account'),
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
