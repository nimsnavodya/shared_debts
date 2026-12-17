import 'package:flutter/material.dart';

/// Result returned from [RequestPaymentDialog].
class RequestPaymentResult {
  const RequestPaymentResult({required this.amount, this.note});

  final double amount;
  final String? note;
}

/// Dialog allowing a payer to send a cash/transfer confirmation request to a
/// recipient.
class RequestPaymentDialog extends StatefulWidget {
  const RequestPaymentDialog({
    super.key,
    required this.payerLabel,
    required this.recipientLabel,
    required this.initialAmount,
    this.currency,
  });

  final String payerLabel;
  final String recipientLabel;
  final String initialAmount;
  final String? currency;

  @override
  State<RequestPaymentDialog> createState() => _RequestPaymentDialogState();
}

class _RequestPaymentDialogState extends State<RequestPaymentDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amountController;
  final _noteController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _amountController = TextEditingController(text: widget.initialAmount);
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final parsed = double.tryParse(_amountController.text.trim());
    if (parsed == null || parsed <= 0) return;
    final note = _noteController.text.trim();
    Navigator.pop(
      context,
      RequestPaymentResult(
        amount: parsed,
        note: note.isNotEmpty ? note : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Send payment request'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${widget.payerLabel} → ${widget.recipientLabel}',
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _amountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: widget.currency != null
                    ? 'Amount paid (${widget.currency})'
                    : 'Amount paid',
              ),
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
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Send request'),
        ),
      ],
    );
  }
}
