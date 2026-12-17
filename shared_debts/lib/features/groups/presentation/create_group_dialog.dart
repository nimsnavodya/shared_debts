import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../models/group.dart';

/// Result returned from [CreateGroupDialog].
class CreateGroupFormResult {
  const CreateGroupFormResult({
    required this.name,
    required this.kind,
  });

  final String name;
  final GroupKind kind;
}

/// Dialog for creating a new Shared or Trip group using the user's default
/// currency.
class CreateGroupDialog extends StatefulWidget {
  const CreateGroupDialog({
    super.key,
    required this.defaultCurrency,
  });

  final String defaultCurrency;

  @override
  State<CreateGroupDialog> createState() => _CreateGroupDialogState();
}

class _CreateGroupDialogState extends State<CreateGroupDialog> {
  final _nameController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  var _selectedKind = GroupKind.shared;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;

    Navigator.pop(
      context,
      CreateGroupFormResult(
        name: _nameController.text.trim(),
        kind: _selectedKind,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Create a group'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _nameController,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Group name',
                  hintText: 'For example, Ella Trip',
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Enter a group name';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 20),
              const Text(
                'Group type',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<GroupKind>(
                  segments: const [
                    ButtonSegment(
                      value: GroupKind.shared,
                      label: Text('Shared'),
                      icon: Icon(Icons.groups_outlined),
                    ),
                    ButtonSegment(
                      value: GroupKind.trip,
                      label: Text('Trip'),
                      icon: Icon(Icons.flight_takeoff_outlined),
                    ),
                  ],
                  selected: {_selectedKind},
                  onSelectionChanged: (selection) {
                    setState(() {
                      _selectedKind = selection.first;
                    });
                  },
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Icon(
                    Icons.currency_exchange,
                    size: 15,
                    color: AppColors.muted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Currency: ${widget.defaultCurrency} (your default)',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.muted,
                      ),
                    ),
                  ),
                ],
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
          child: const Text('Create'),
        ),
      ],
    );
  }
}
