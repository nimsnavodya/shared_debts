import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/currencies.dart';
import '../models/debt.dart';

/// Payload submitted by [AddDebtDialog] when creating split debt records.
class AddDebtResult {
  const AddDebtResult({
    required this.creditorId,
    required this.debtorIds,
    required this.totalAmount,
    required this.submissionId,
    this.isRetry = false,
    this.note,
  });

  final String creditorId;
  final List<String> debtorIds;
  final double totalAmount;
  final String submissionId;
  final bool isRetry;
  final String? note;
}

/// Dialog for adding one or more equal-split debts inside a group.
class AddDebtDialog extends StatefulWidget {
  const AddDebtDialog({
    super.key,
    required this.members,
    required this.currentUserId,
    required this.formatMemberLabel,
    required this.formatMemberObjectLabel,
    required this.formatAmount,
    required this.onSave,
    this.currency,
  });

  final List<String> members;
  final String? currentUserId;
  final String Function(String) formatMemberLabel;
  final String Function(String) formatMemberObjectLabel;
  final String Function(double) formatAmount;
  final Future<void> Function(AddDebtResult result) onSave;
  final String? currency;

  @override
  State<AddDebtDialog> createState() => _AddDebtDialogState();
}

class _AddDebtDialogState extends State<AddDebtDialog> {
  static const Duration _saveTimeout = Duration(seconds: 25);
  static final RegExp _amountFormatPattern =
      RegExp(r'^(\d+|\d{1,3}(,\d{3})+)(\.\d+)?$');
  static final Random _random = Random();

  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();

  late String _paidById;
  late final Set<String> _selectedDebtorIds;
  String? _debtorsError;
  String? _saveError;
  bool _isSaving = false;
  String? _pendingSubmissionId;
  bool _hasAttemptedSubmission = false;

  static double? _parseAmountInput(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || !_amountFormatPattern.hasMatch(trimmed)) {
      return null;
    }
    return double.tryParse(trimmed.replaceAll(',', ''));
  }

  String _nextSubmissionId() {
    final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final rand = _random.nextInt(1 << 30).toRadixString(36);
    return 'd_${ts}_$rand';
  }

  void _invalidateSubmissionId() {
    _pendingSubmissionId = null;
    _hasAttemptedSubmission = false;
  }

  List<String> get _eligibleDebtors =>
      widget.members.where((id) => id != _paidById).toList();

  List<String> get _orderedSelectedDebtors => _eligibleDebtors
      .where((id) => _selectedDebtorIds.contains(id))
      .toList();

  @override
  void initState() {
    super.initState();
    // Default "Who paid?" to the signed-in user when present, else first member
    _paidById = (widget.currentUserId != null &&
            widget.members.contains(widget.currentUserId))
        ? widget.currentUserId!
        : widget.members.first;
    // Select all other group members by default (never the payer)
    _selectedDebtorIds = Set<String>.from(_eligibleDebtors);
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _handlePayerChanged(String? newPayerId) {
    if (newPayerId == null || newPayerId == _paidById) return;
    setState(() {
      _paidById = newPayerId;
      // Ensure the payer can never remain selected as someone who pays them back
      _selectedDebtorIds.remove(newPayerId);
      // In a 2-member group, automatically select the only remaining member
      final eligible = _eligibleDebtors;
      if (eligible.length == 1) {
        _selectedDebtorIds.add(eligible.first);
      }
      if (_selectedDebtorIds.isNotEmpty) {
        _debtorsError = null;
      }
      _saveError = null;
      _invalidateSubmissionId();
    });
  }

  ({String summary, String? breakdown, String direction})? _buildSplitPreview() {
    final orderedDebtors = _orderedSelectedDebtors;
    if (orderedDebtors.isEmpty) return null;

    final parsed = _parseAmountInput(_amountController.text);
    if (parsed == null || parsed <= 0) return null;

    final Map<String, double> shares;
    try {
      shares = Debt.calculateEqualSplit(
        totalAmount: parsed,
        debtorIds: orderedDebtors,
        currency: widget.currency,
      );
    } on ArgumentError {
      return null;
    }

    final count = orderedDebtors.length;
    final memberWord = count == 1 ? 'member' : 'members';
    final totalText = widget.formatAmount(parsed);
    final uniqueAmounts = shares.values.toSet().toList()..sort();
    final payerObject = widget.formatMemberObjectLabel(_paidById);

    final String summary;
    final String? breakdown;
    if (uniqueAmounts.length == 1) {
      final eachText = widget.formatAmount(uniqueAmounts.first);
      summary = '$count $memberWord · $totalText total · $eachText each.';
      breakdown = null;
    } else {
      final minText = widget.formatAmount(uniqueAmounts.first);
      final maxText = widget.formatAmount(uniqueAmounts.last);
      summary = '$count $memberWord · $totalText total · $minText–$maxText each.';
      breakdown = orderedDebtors
          .map(
            (id) =>
                '${widget.formatMemberLabel(id)}: ${widget.formatAmount(shares[id]!)}',
          )
          .join(' · ');
    }

    final String direction;
    if (count == 1) {
      final debtorId = orderedDebtors.first;
      final debtorLabel = widget.formatMemberLabel(debtorId);
      final isDebtorYou =
          widget.currentUserId != null && debtorId == widget.currentUserId;
      direction =
          '$debtorLabel ${isDebtorYou ? 'need to pay' : 'needs to pay'} $payerObject $totalText';
    } else {
      direction = 'Payable to $payerObject';
    }

    return (summary: summary, breakdown: breakdown, direction: direction);
  }

  Future<void> _submit() async {
    if (_isSaving) return;

    final orderedDebtors = _orderedSelectedDebtors;
    final formValid = _formKey.currentState!.validate();
    if (orderedDebtors.isEmpty) {
      setState(() {
        _debtorsError = 'Select at least one member to pay back';
      });
      return;
    }
    setState(() {
      _debtorsError = null;
      _saveError = null;
    });
    if (!formValid) return;

    final parsedAmount = _parseAmountInput(_amountController.text);
    if (parsedAmount == null || parsedAmount <= 0) return;

    FocusScope.of(context).unfocus();

    final note = _noteController.text.trim();
    final isRetry = _hasAttemptedSubmission && _pendingSubmissionId != null;
    final submissionId = _pendingSubmissionId ??= _nextSubmissionId();
    final result = AddDebtResult(
      creditorId: _paidById,
      debtorIds: orderedDebtors,
      totalAmount: parsedAmount,
      submissionId: submissionId,
      isRetry: isRetry,
      note: note.isNotEmpty ? note : null,
    );

    setState(() {
      _isSaving = true;
      _saveError = null;
    });

    var didSucceed = false;
    try {
      await widget.onSave(result).timeout(_saveTimeout);
      didSucceed = true;
      _pendingSubmissionId = null;
      _hasAttemptedSubmission = false;
      if (!mounted) return;
      Navigator.pop(context, orderedDebtors.length);
    } on TimeoutException catch (e, stackTrace) {
      _hasAttemptedSubmission = true;
      if (kDebugMode) {
        debugPrint('[AddDebtDialog] Save timed out: $e\n$stackTrace');
      }
      if (!mounted) return;
      setState(() {
        _saveError =
            'Saving timed out waiting for Firestore response. Please try again.';
      });
    } catch (e, stackTrace) {
      _hasAttemptedSubmission = true;
      if (kDebugMode) {
        debugPrint('[AddDebtDialog] Save failed: $e\n$stackTrace');
      }
      if (!mounted) return;
      final cleanMsg = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      setState(() {
        _saveError = cleanMsg.isNotEmpty
            ? 'Could not save debt: $cleanMsg'
            : 'Could not save debt. Please try again.';
      });
    } finally {
      if (!didSucceed && mounted && _isSaving) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final eligibleDebtors = _eligibleDebtors;
    final preview = _buildSplitPreview();
    final minorUnits = currencyMinorUnits(widget.currency);

    return PopScope(
      canPop: !_isSaving,
      child: AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        title: const Text('Add debt'),
        content: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Choose who paid
                const Text(
                  'Who paid?',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  initialValue: _paidById,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                  ),
                  items: widget.members.map((id) {
                    return DropdownMenuItem<String>(
                      value: id,
                      child: Text(
                        widget.formatMemberLabel(id),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }).toList(),
                  onChanged: _isSaving ? null : _handlePayerChanged,
                  validator: (val) {
                    if (val == null || val.isEmpty) {
                      return 'Select who paid';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),

                // 2. Choose who needs to pay them back
                const Text(
                  'Who needs to pay them back?',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                const SizedBox(height: 4),
                const Text(
                  'The total amount will be split equally among the selected members. They will pay the person who paid.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(height: 6),
                Material(
                  color: AppColors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: _debtorsError != null
                          ? AppColors.negative
                          : AppColors.border,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (int i = 0; i < eligibleDebtors.length; i++) ...[
                        if (i > 0)
                          const Divider(height: 1, color: AppColors.divider),
                        CheckboxListTile(
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 0,
                          ),
                          title: Text(
                            widget.formatMemberLabel(eligibleDebtors[i]),
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: AppColors.ink,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          value:
                              _selectedDebtorIds.contains(eligibleDebtors[i]),
                          onChanged: _isSaving
                              ? null
                              : (checked) {
                                  setState(() {
                                    if (checked == true) {
                                      _selectedDebtorIds
                                          .add(eligibleDebtors[i]);
                                    } else {
                                      _selectedDebtorIds
                                          .remove(eligibleDebtors[i]);
                                    }
                                    if (_selectedDebtorIds.isNotEmpty) {
                                      _debtorsError = null;
                                    }
                                    _saveError = null;
                                    _invalidateSubmissionId();
                                  });
                                },
                        ),
                      ],
                    ],
                  ),
                ),
                if (_debtorsError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, left: 4),
                    child: Text(
                      _debtorsError!,
                      style: const TextStyle(
                        color: AppColors.negative,
                        fontSize: 12,
                      ),
                    ),
                  ),
                const SizedBox(height: 16),

                // 3. Total amount
                Text(
                  widget.currency != null
                      ? 'Total amount (${widget.currency})'
                      : 'Total amount',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 6),
                TextFormField(
                  controller: _amountController,
                  enabled: !_isSaving,
                  keyboardType: TextInputType.numberWithOptions(
                    decimal: minorUnits > 0,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'e.g. 900',
                  ),
                  onChanged: (_) => setState(() {
                    _saveError = null;
                    _invalidateSubmissionId();
                  }),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Enter a total amount';
                    }
                    final parsed = _parseAmountInput(val);
                    if (parsed == null || !parsed.isFinite || parsed <= 0) {
                      return 'Enter a positive amount';
                    }
                    if (!Debt.hasValidCurrencyPrecision(
                      parsed,
                      currency: widget.currency,
                    )) {
                      return minorUnits == 0
                          ? 'Enter a whole number for ${widget.currency ?? 'this currency'}'
                          : 'Enter up to $minorUnits decimal places';
                    }
                    final selectedCount = _orderedSelectedDebtors.length;
                    if (selectedCount > 0) {
                      try {
                        Debt.calculateEqualSplit(
                          totalAmount: parsed,
                          debtorIds: _orderedSelectedDebtors,
                          currency: widget.currency,
                        );
                      } on ArgumentError catch (e) {
                        return e.message?.toString() ??
                            'Amount is too small to split among $selectedCount members';
                      }
                    }
                    return null;
                  },
                ),

                // Split preview
                if (preview != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: AppColors.subtleSurface,
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          preview.summary,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                        if (preview.breakdown != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            preview.breakdown!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                        const SizedBox(height: 2),
                        Text(
                          preview.direction,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),

                // 4. Optional note
                const Text(
                  'Note (optional)',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                const SizedBox(height: 6),
                TextFormField(
                  controller: _noteController,
                  enabled: !_isSaving,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => _invalidateSubmissionId(),
                  decoration: const InputDecoration(
                    hintText: 'e.g. Dinner, Fuel, Groceries',
                  ),
                ),

                // Inline save error banner
                if (_saveError != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.negativeSoft,
                      border: Border.all(color: AppColors.negativeBorder),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _saveError!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.negative,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _isSaving ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _isSaving ? null : _submit,
            child: _isSaving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(_saveError != null ? 'Retry' : 'Add debt'),
          ),
        ],
      ),
    );
  }
}
