import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../models/trip_expense.dart';

/// Result returned from [AddExpenseDialog].
class AddExpenseResult {
  const AddExpenseResult({
    required this.title,
    required this.amount,
    required this.paidById,
    required this.participantIds,
    this.note,
  });

  final String title;
  final double amount;
  final String paidById;
  final List<String> participantIds;
  final String? note;
}

/// Dialog for adding an equally split expense inside a Trip group.
class AddExpenseDialog extends StatefulWidget {
  const AddExpenseDialog({
    super.key,
    required this.members,
    required this.currentUserId,
    required this.formatMemberLabel,
    required this.formatAmount,
    this.currency,
  });

  final List<String> members;
  final String? currentUserId;
  final String Function(String) formatMemberLabel;
  final String Function(double) formatAmount;
  final String? currency;

  @override
  State<AddExpenseDialog> createState() => _AddExpenseDialogState();
}

class _AddExpenseDialogState extends State<AddExpenseDialog> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();

  late String _paidById;
  late final Set<String> _selectedParticipants;
  String? _participantsError;

  @override
  void initState() {
    super.initState();
    _paidById = (widget.currentUserId != null &&
            widget.members.contains(widget.currentUserId))
        ? widget.currentUserId!
        : widget.members.first;
    // Select all group members by default
    _selectedParticipants = Set<String>.from(widget.members);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  String _sharePreviewText() {
    final amount = double.tryParse(_amountController.text.trim());
    if (amount == null || amount <= 0 || _selectedParticipants.isEmpty) {
      return '';
    }
    final ordered = widget.members
        .where((id) => _selectedParticipants.contains(id))
        .toList();
    final shares = TripExpense.calculateEqualShares(
      totalAmount: amount,
      participantIds: ordered,
    );
    final uniqueAmounts = shares.values.toSet();
    if (uniqueAmounts.length == 1) {
      return 'Each person pays ${widget.formatAmount(uniqueAmounts.first)}';
    }
    return ordered
        .map((id) =>
            '${widget.formatMemberLabel(id)}: ${widget.formatAmount(shares[id]!)}')
        .join(' · ');
  }

  void _submit() {
    final validForm = _formKey.currentState!.validate();
    if (_selectedParticipants.isEmpty) {
      setState(() => _participantsError = 'Select at least one member');
      return;
    }
    setState(() => _participantsError = null);
    if (!validForm) return;

    final parsedAmount = double.tryParse(_amountController.text.trim());
    if (parsedAmount == null || parsedAmount <= 0) return;

    final orderedParticipants = widget.members
        .where((id) => _selectedParticipants.contains(id))
        .toList();
    final note = _noteController.text.trim();

    Navigator.pop(
      context,
      AddExpenseResult(
        title: _titleController.text.trim(),
        amount: parsedAmount,
        paidById: _paidById,
        participantIds: orderedParticipants,
        note: note.isNotEmpty ? note : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = _sharePreviewText();

    return AlertDialog(
      title: const Text('Add expense'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _titleController,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Expense name',
                  hintText: 'e.g. Hotel, Dinner, Fuel',
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Enter an expense name';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _amountController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: widget.currency != null
                      ? 'Total amount (${widget.currency})'
                      : 'Total amount',
                  hintText: 'e.g. 300',
                ),
                onChanged: (_) => setState(() {}),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Enter an amount';
                  }
                  final parsed = double.tryParse(val.trim());
                  if (parsed == null || parsed <= 0) {
                    return 'Enter a positive number';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              const Text(
                'Who paid?',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                initialValue: _paidById,
                decoration: const InputDecoration(
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                ),
                items: widget.members.map((id) {
                  return DropdownMenuItem<String>(
                    value: id,
                    child: Text(widget.formatMemberLabel(id)),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _paidById = val);
                },
              ),
              const SizedBox(height: 12),
              const Text(
                'Shared by',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const SizedBox(height: 4),
              for (final memberId in widget.members)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(widget.formatMemberLabel(memberId)),
                  value: _selectedParticipants.contains(memberId),
                  onChanged: (checked) {
                    setState(() {
                      if (checked == true) {
                        _selectedParticipants.add(memberId);
                      } else {
                        _selectedParticipants.remove(memberId);
                      }
                      _participantsError = null;
                    });
                  },
                ),
              if (_participantsError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _participantsError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 12,
                    ),
                  ),
                ),
              if (preview.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: AppColors.subtleSurface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    preview,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextFormField(
                controller: _noteController,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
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
          child: const Text('Add expense'),
        ),
      ],
    );
  }
}
