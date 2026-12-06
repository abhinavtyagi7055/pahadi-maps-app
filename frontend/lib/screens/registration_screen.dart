import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../widgets/pahadi_maps_logo.dart';

class RegistrationScreen extends StatefulWidget {
  const RegistrationScreen({
    required this.api,
    required this.onRegistered,
    super.key,
  });

  final ApiClient api;
  final ValueChanged<UserSession> onRegistered;

  @override
  State<RegistrationScreen> createState() => _RegistrationScreenState();
}

class _RegistrationScreenState extends State<RegistrationScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _code = TextEditingController();
  var _role = 'traveler';
  var _login = false;
  var _busy = false;
  var _sendingCode = false;
  var _gotCode = false;
  String? _devCode;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _requestVerificationCode() async {
    final phone = _phone.text.trim();
    if (!RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(phone)) {
      setState(() =>
          _error = 'Enter your phone number in international format first.');
      return;
    }
    setState(() {
      _sendingCode = true;
      _gotCode = false;
      _devCode = null;
      _code.clear();
      _error = null;
    });
    try {
      // In dev, the backend sends the code back so we can test without SMS.
      final code = await widget.api.requestPhoneVerification(phone);
      if (mounted) {
        setState(() {
          _devCode = code;
          _gotCode = true;
          if (code != null) _code.text = code;
        });
      }
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not send verification code: $error');
      }
    } finally {
      if (mounted) setState(() => _sendingCode = false);
    }
  }

  Future<void> _register() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final session = _login
          ? await widget.api.login(
              phoneNumber: _phone.text.trim(),
              phoneVerificationCode: _code.text.trim(),
            )
          : await widget.api.register(
              name: _name.text.trim(),
              phoneNumber: _phone.text.trim(),
              role: _role,
              phoneVerificationCode: _code.text.trim(),
            );
      if (mounted) widget.onRegistered(session);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = 'Registration failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const PahadiMapsLogo(height: 110),
                    const SizedBox(height: 12),
                    Text(
                      'Mountain navigation, local knowledge, and community safety.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 28),
                    Text(
                      _login
                          ? 'Sign in to your account'
                          : 'Create your Pahadi Maps account',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: ValueKey(_login ? 'login-phone' : 'register-name'),
                      controller: _login ? _phone : _name,
                      keyboardType:
                          _login ? TextInputType.phone : TextInputType.name,
                      textCapitalization: _login
                          ? TextCapitalization.none
                          : TextCapitalization.words,
                      decoration: InputDecoration(
                        labelText: _login ? 'Phone number' : 'Your name',
                        hintText: _login ? '+911234567890' : null,
                        helperText: _login
                            ? 'Use the international format, including country code.'
                            : null,
                      ),
                      validator: (value) {
                        if (_login) {
                          return value == null ||
                                  !RegExp(r'^\+[1-9]\d{7,14}$')
                                      .hasMatch(value.trim())
                              ? 'Enter a valid international phone number.'
                              : null;
                        }
                        return value == null || value.trim().isEmpty
                            ? 'Enter your name.'
                            : null;
                      },
                    ),
                    if (!_login) const SizedBox(height: 14),
                    if (!_login)
                      TextFormField(
                        controller: _phone,
                        keyboardType: TextInputType.phone,
                        onChanged: (_) => setState(() {
                          _gotCode = false;
                          _devCode = null;
                          _code.clear();
                          _error = null;
                        }),
                        decoration: const InputDecoration(
                          labelText: 'Phone number',
                          hintText: '+911234567890',
                          helperText:
                              'Use the international format, including country code.',
                        ),
                        validator: (value) => value == null ||
                                !RegExp(r'^\+[1-9]\d{7,14}$')
                                    .hasMatch(value.trim())
                            ? 'Enter a valid international phone number.'
                            : null,
                      ),
                    if (!_login) const SizedBox(height: 14),
                    if (!_login)
                      DropdownButtonFormField<String>(
                        initialValue: _role,
                        decoration: const InputDecoration(
                            labelText: 'How will you use Pahadi Maps?'),
                        items: const [
                          DropdownMenuItem(
                              value: 'traveler', child: Text('Traveler')),
                          DropdownMenuItem(
                              value: 'helper',
                              child: Text('Local community helper')),
                        ],
                        onChanged: (value) =>
                            setState(() => _role = value ?? 'traveler'),
                      ),
                    if (!_login) const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: _sendingCode || _gotCode
                          ? null
                          : _requestVerificationCode,
                      icon: const Icon(Icons.sms_outlined),
                      label: Text(
                        _sendingCode
                            ? 'Sending code…'
                            : _devCode != null
                                ? 'Development code ready (no SMS)'
                                : _gotCode
                                    ? 'Verification code sent'
                                    : 'Send verification code',
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _code,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: const InputDecoration(
                        labelText: 'Phone verification code',
                      ),
                      validator: (value) {
                        if (!_gotCode) {
                          return 'Request a phone verification code first.';
                        }
                        if (value == null ||
                            !RegExp(r'^\d{6}$').hasMatch(value.trim())) {
                          return 'Enter the 6-digit verification code.';
                        }
                        return null;
                      },
                    ),
                    if (_devCode != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Development OTP (no SMS sent): $_devCode',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _busy ? null : _register,
                      child: Text(
                        _busy
                            ? 'Verifying…'
                            : _login
                                ? 'Sign in'
                                : 'Create account',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _login = !_login;
                                _error = null;
                                _gotCode = false;
                                _devCode = null;
                                _code.clear();
                              }),
                      child: Text(
                        _login
                            ? 'New to Pahadi Maps? Create an account'
                            : 'Already registered? Sign in',
                      ),
                    ),
                    const Text(
                      'Phone verification uses a development-only code; no SMS is sent. '
                      'Your contact number is shared with someone requesting help only '
                      'after you choose to share it.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.black87),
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
