import 'package:flutter/material.dart';

import '../services/api_client.dart';

class BusinessFormScreen extends StatefulWidget {
  const BusinessFormScreen({
    required this.api,
    required this.latitude,
    required this.longitude,
    super.key,
  });

  final ApiClient api;
  final double latitude;
  final double longitude;

  @override
  State<BusinessFormScreen> createState() => _BusinessFormScreenState();
}

class _BusinessFormScreenState extends State<BusinessFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _description = TextEditingController();
  var _category = 'dhaba';
  var _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final phoneNumber = _phone.text.trim();
      await widget.api.createBusiness({
        'name': _name.text.trim(),
        'category': _category,
        'description': _description.text.trim(),
        if (phoneNumber.isNotEmpty) 'phoneNumber': phoneNumber,
        'latitude': widget.latitude,
        'longitude': widget.longitude,
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (mounted) _showError(error.message);
    } catch (error) {
      if (mounted) _showError('Could not submit this place: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Add a local place')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Text(
                'Pin location',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
              const SizedBox(height: 5),
              Text(
                  '${widget.latitude.toStringAsFixed(5)}, ${widget.longitude.toStringAsFixed(5)}'),
              const SizedBox(height: 16),
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Place name'),
                validator: (value) => value == null || value.trim().length < 2
                    ? 'Enter a place name.'
                    : null,
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Type of place'),
                items: const [
                  DropdownMenuItem(value: 'dhaba', child: Text('Dhaba')),
                  DropdownMenuItem(value: 'mechanic', child: Text('Mechanic')),
                  DropdownMenuItem(value: 'homestay', child: Text('Homestay')),
                  DropdownMenuItem(
                      value: 'medical_shop', child: Text('Medical shop')),
                ],
                onChanged: (value) =>
                    setState(() => _category = value ?? 'dhaba'),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _description,
                maxLines: 3,
                decoration:
                    const InputDecoration(labelText: 'Description (optional)'),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                    labelText: 'Business phone (optional)'),
                validator: (value) => value != null &&
                        value.trim().isNotEmpty &&
                        !RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(value.trim())
                    ? 'Use international format, for example +911234567890.'
                    : null,
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Adding…' : 'Add place'),
              ),
              const SizedBox(height: 8),
              const Text(
                'Places appear to nearby travelers immediately. Community-submitted '
                'details are not independently verified.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
