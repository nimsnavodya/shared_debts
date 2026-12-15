import 'package:flutter/material.dart';

import '../utils/currencies.dart';

/// Dialog allowing a group creator to choose the currency for an existing group
/// that does not have a currency set yet.
class ChooseCurrencyDialog extends StatefulWidget {
  const ChooseCurrencyDialog({
    super.key,
    required this.groupName,
  });

  final String groupName;

  @override
  State<ChooseCurrencyDialog> createState() => _ChooseCurrencyDialogState();
}

class _ChooseCurrencyDialogState extends State<ChooseCurrencyDialog> {
  final _formKey = GlobalKey<FormState>();
  String? _selectedCurrency;

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(context, _selectedCurrency);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Choose group currency'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Select the currency for "${widget.groupName}". Existing '
                'stored amounts will not be changed or converted.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _selectedCurrency,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Currency',
                  hintText: 'Select a currency',
                  border: OutlineInputBorder(),
                ),
                items: supportedCurrencies.map((option) {
                  return DropdownMenuItem<String>(
                    value: option.code,
                    child: Text(option.displayLabel),
                  );
                }).toList(),
                onChanged: (value) {
                  setState(() => _selectedCurrency = value);
                },
                validator: (value) {
                  if (value == null || !isSupportedCurrency(value)) {
                    return 'Select a currency';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              Text(
                'Once set, the currency is locked for this group.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.outline,
                    ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Save currency'),
        ),
      ],
    );
  }
}
