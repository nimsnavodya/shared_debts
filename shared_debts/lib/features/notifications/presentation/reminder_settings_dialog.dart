import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../models/reminder_settings.dart';

/// Dialog allowing the signed-in user to configure their personal unpaid-balance
/// payment reminder interval.
class ReminderSettingsDialog extends StatefulWidget {
  const ReminderSettingsDialog({
    super.key,
    required this.initialSettings,
    required this.permissionDenied,
  });

  final ReminderSettings initialSettings;
  final bool permissionDenied;

  @override
  State<ReminderSettingsDialog> createState() => _ReminderSettingsDialogState();
}

class _ReminderSettingsDialogState extends State<ReminderSettingsDialog> {
  static const _presetDays = [7, 14, 30];

  final _formKey = GlobalKey<FormState>();
  late bool _enabled;
  late int _selectedDays;
  late bool _isCustom;
  late final TextEditingController _customController;

  @override
  void initState() {
    super.initState();
    _enabled = widget.initialSettings.enabled;
    _selectedDays = widget.initialSettings.intervalDays;
    _isCustom = !_presetDays.contains(_selectedDays);
    _customController = TextEditingController(
      text: _selectedDays.toString(),
    );
  }

  @override
  void dispose() {
    _customController.dispose();
    super.dispose();
  }

  void _save() {
    if (_enabled && _isCustom) {
      if (!_formKey.currentState!.validate()) return;
      _selectedDays = int.parse(_customController.text.trim());
    }

    Navigator.pop(
      context,
      ReminderSettings(
        enabled: _enabled,
        intervalDays: _selectedDays,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Payment reminders'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Remind me about unpaid balances'),
                subtitle: Text(
                  _enabled
                      ? 'Every $_selectedDays ${_selectedDays == 1 ? 'day' : 'days'}'
                      : 'Reminders are turned off',
                ),
                value: _enabled,
                onChanged: (val) => setState(() => _enabled = val),
              ),
              if (widget.permissionDenied) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warningSoft,
                    border: Border.all(color: AppColors.warningBorder),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'Notifications are currently blocked on this device. '
                    'Enable them in Android Settings to see reminders.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.warning,
                    ),
                  ),
                ),
              ],
              if (_enabled) ...[
                const SizedBox(height: 12),
                const Text(
                  'Reminder interval',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final days in _presetDays)
                      ChoiceChip(
                        label: Text('$days days'),
                        selected: !_isCustom && _selectedDays == days,
                        onSelected: (_) {
                          setState(() {
                            _isCustom = false;
                            _selectedDays = days;
                          });
                        },
                      ),
                    ChoiceChip(
                      label: const Text('Custom'),
                      selected: _isCustom,
                      onSelected: (_) {
                        setState(() {
                          _isCustom = true;
                          _customController.text = _selectedDays.toString();
                        });
                      },
                    ),
                  ],
                ),
                if (_isCustom) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _customController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Custom days (1–365)',
                    ),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) {
                        return 'Enter number of days';
                      }
                      final parsed = int.tryParse(val.trim());
                      if (parsed == null ||
                          parsed < ReminderSettings.minIntervalDays ||
                          parsed > ReminderSettings.maxIntervalDays) {
                        return 'Enter a whole number from 1 to 365';
                      }
                      return null;
                    },
                  ),
                ],
              ],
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
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
