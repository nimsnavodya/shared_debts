import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';

/// Confirmation dialog shown to the group creator before permanently deleting a
/// group and all of its related records.
class DeleteGroupDialog extends StatefulWidget {
  const DeleteGroupDialog({
    super.key,
    required this.groupName,
    required this.onConfirmDelete,
  });

  final String groupName;
  final Future<void> Function() onConfirmDelete;

  @override
  State<DeleteGroupDialog> createState() => _DeleteGroupDialogState();
}

class _DeleteGroupDialogState extends State<DeleteGroupDialog> {
  bool _isDeleting = false;
  String? _errorMessage;

  Future<void> _handleDelete() async {
    if (_isDeleting) return;
    setState(() {
      _isDeleting = true;
      _errorMessage = null;
    });

    try {
      await widget.onConfirmDelete();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      final detail = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      setState(() {
        _isDeleting = false;
        _errorMessage = detail.isNotEmpty
            ? 'Could not finish deleting this group: $detail'
            : 'Could not finish deleting this group. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isDeleting,
      child: AlertDialog(
        title: Text('Delete ${widget.groupName}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Delete ${widget.groupName} for everyone? This removes the '
                'group, debts, payments, expenses, activity history, and '
                'invitation links. This cannot be undone.',
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: AppColors.muted,
                ),
              ),
              if (_isDeleting) ...[
                const SizedBox(height: 16),
                const Row(
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: AppColors.negative,
                      ),
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Deleting group and related records...',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.negativeSoft,
                    border: Border.all(color: AppColors.negativeBorder),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _errorMessage!,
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
        actions: [
          TextButton(
            onPressed:
                _isDeleting ? null : () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _isDeleting ? null : _handleDelete,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.negative,
              foregroundColor: Colors.white,
            ),
            child: const Text('Delete group'),
          ),
        ],
      ),
    );
  }
}
