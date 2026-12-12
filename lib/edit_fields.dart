import 'package:flutter/material.dart';

/// The dialog owns its input controllers until its route is actually disposed.
/// Wait for the exit transition before the caller refreshes the underlying list
/// or opens a second dialog (e.g. confirm a part assignment).
Future<List<String>?> editFields(
  BuildContext context,
  String title,
  List<String> labels,
  List<String> values, {
  List<int>? limits,
}) async {
  if (!context.mounted) return null;
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<List<String>>(
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    builder: (_) => _EditFieldsDialog(
      title: title, labels: labels, values: values, limits: limits,
    ),
  );
  final result = await navigator.push(route);
  await route.completed;
  return result;
}

class _EditFieldsDialog extends StatefulWidget {
  final String title;
  final List<String> labels, values;
  final List<int>? limits;
  const _EditFieldsDialog({
    required this.title, required this.labels, required this.values, this.limits,
  });

  @override
  State<_EditFieldsDialog> createState() => _EditFieldsDialogState();
}

class _EditFieldsDialogState extends State<_EditFieldsDialog> {
  late final List<TextEditingController> controllers;
  bool closing = false;

  @override
  void initState() {
    super.initState();
    controllers = widget.values.map((v) => TextEditingController(text: v)).toList();
  }

  void close({required bool save}) {
    if (closing || !mounted || ModalRoute.of(context)?.isCurrent != true) return;
    closing = true;
    final result = save ? controllers.map((c) => c.text.trim()).toList() : null;
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop(result);
  }

  @override
  void dispose() {
    for (final controller in controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < widget.labels.length; i++)
            TextField(
              controller: controllers[i],
              maxLength: widget.limits?[i],
              decoration: InputDecoration(labelText: widget.labels[i]),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => close(save: false), child: const Text('Cancel')),
      FilledButton(onPressed: () => close(save: true), child: const Text('Save')),
    ],
  );
}
