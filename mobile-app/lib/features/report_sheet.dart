import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/settings.dart';
import '../shared/widgets.dart';

const _reasons = [
  'spam',
  'harassment',
  'hate',
  'sexual',
  'violence',
  'impersonation',
  'scam',
  'other',
];

Future<void> showReport(
  BuildContext context, {
  required String targetType,
  required String targetId,
  String? messageKey,
}) async {
  final sent = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ReportSheet(targetType, targetId, messageKey),
  );
  if (sent == true && context.mounted) toast(context, context.s('reportSent'));
}

class _ReportSheet extends ConsumerStatefulWidget {
  const _ReportSheet(this.targetType, this.targetId, this.messageKey);
  final String targetType, targetId;

  /// An encrypted private message: its key goes with the report, so the team reads exactly what was sent.
  final String? messageKey;
  @override
  ConsumerState<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends ConsumerState<_ReportSheet> {
  final _details = TextEditingController();
  String? _reason;
  String? _error;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    try {
      await ref.read(apiProvider).post('/reports', {
        'targetType': widget.targetType,
        'targetId': widget.targetId,
        'reason': _reason,
        'details': _details.text.trim(),
        if (widget.messageKey != null) 'messageKey': widget.messageKey,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      // Shown here: a snack bar would sit behind this sheet.
      if (mounted) setState(() => _error = errorText(context, e));
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.s('report'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final r in _reasons)
                ChoiceChip(
                  label: Text(context.s(r)),
                  selected: _reason == r,
                  onSelected: (_) => setState(() => _reason = r),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _details,
            maxLines: 3,
            maxLength: 1000,
            decoration: InputDecoration(hintText: context.s('reportDetails')),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          SizedBox(
            width: double.infinity,
            child: BusyButton(
              label: context.s('send'),
              onPressed: _reason == null ? null : _send,
            ),
          ),
        ],
      ),
    ),
  );
}
