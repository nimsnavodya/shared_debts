import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/currencies.dart';

/// Dialog opened from the Profile menu to choose the user's personal default
/// currency for newly created groups.
class DefaultCurrencyDialog extends StatefulWidget {
  const DefaultCurrencyDialog({
    super.key,
    required this.currentDefaultCurrency,
  });

  final String currentDefaultCurrency;

  @override
  State<DefaultCurrencyDialog> createState() => _DefaultCurrencyDialogState();
}

class _DefaultCurrencyDialogState extends State<DefaultCurrencyDialog> {
  late String _selectedCurrency;

  @override
  void initState() {
    super.initState();
    _selectedCurrency =
        normalizeCurrencyCode(widget.currentDefaultCurrency) ?? defaultCurrency;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Default currency'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Choose the default currency for new groups you create.',
              style: TextStyle(color: AppColors.muted, fontSize: 14),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _selectedCurrency,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Default currency',
              ),
              items: supportedCurrencies.map((option) {
                return DropdownMenuItem<String>(
                  value: option.code,
                  child: Text(option.displayLabel),
                );
              }).toList(),
              onChanged: (value) {
                if (value != null) {
                  setState(() => _selectedCurrency = value);
                }
              },
            ),
            const SizedBox(height: 12),
            const Text(
              'Changing your default currency applies to new groups only. '
              'Existing groups keep their own currency.',
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.muted,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _selectedCurrency),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Dialog opened from a group's details screen to view or (for the group
/// creator) change that group's shared currency.
class GroupCurrencyDialog extends StatefulWidget {
  const GroupCurrencyDialog({
    super.key,
    required this.groupName,
    required this.currentCurrency,
    required this.isCreator,
  });

  final String groupName;
  final String currentCurrency;
  final bool isCreator;

  @override
  State<GroupCurrencyDialog> createState() => _GroupCurrencyDialogState();
}

class _GroupCurrencyDialogState extends State<GroupCurrencyDialog> {
  late String _selectedCurrency;

  @override
  void initState() {
    super.initState();
    _selectedCurrency =
        normalizeCurrencyCode(widget.currentCurrency) ?? defaultCurrency;
  }

  Future<void> _confirmAndSubmit() async {
    final normalizedCurrent =
        normalizeCurrencyCode(widget.currentCurrency) ?? defaultCurrency;
    if (_selectedCurrency == normalizedCurrent) {
      Navigator.pop(context);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm currency change'),
        content: Text(
          'Change ${widget.groupName}\'s currency from $normalizedCurrent to '
          '$_selectedCurrency?\n\n'
          'This changes the displayed currency label only for all members of '
          'this group. It does not convert or change any stored amounts.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm change'),
          ),
        ],
      ),
    );

    if (!mounted || confirmed != true) return;
    Navigator.pop(context, _selectedCurrency);
  }

  @override
  Widget build(BuildContext context) {
    final normalizedCurrent =
        normalizeCurrencyCode(widget.currentCurrency) ?? defaultCurrency;
    final currentOption = currencyOptionFor(normalizedCurrent);
    final currentLabel = currentOption?.displayLabel ?? normalizedCurrent;

    if (!widget.isCreator) {
      return AlertDialog(
        title: const Text('Group currency'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Current currency: $currentLabel',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'This currency is shared across ${widget.groupName} so all '
              'members see the same currency. Only the group creator can '
              'change it.',
              style: const TextStyle(
                fontSize: 14,
                color: AppColors.muted,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      );
    }

    return AlertDialog(
      title: const Text('Group currency'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Choose the shared currency for ${widget.groupName}. All group '
              'members will see this currency.',
              style: const TextStyle(color: AppColors.muted, fontSize: 14),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _selectedCurrency,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Group currency',
              ),
              items: supportedCurrencies.map((option) {
                return DropdownMenuItem<String>(
                  value: option.code,
                  child: Text(option.displayLabel),
                );
              }).toList(),
              onChanged: (value) {
                if (value != null) {
                  setState(() => _selectedCurrency = value);
                }
              },
            ),
            const SizedBox(height: 12),
            const Text(
              'Changing currency updates the label only and does not convert '
              'or change any stored amounts.',
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.muted,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _confirmAndSubmit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
