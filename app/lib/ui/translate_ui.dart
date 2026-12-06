import 'package:material_ui/material_ui.dart';

import '../services/translator.dart';

/// Choix de la langue dans laquelle les messages sont traduits.
Future<String?> pickTranslationLanguage(BuildContext context, String current) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Traduire en'),
      children: [
        for (final e in translationLanguages.entries)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, e.key),
            child: Row(children: [
              Expanded(child: Text(e.value)),
              if (e.key == current) const Icon(Icons.check, size: 18),
            ]),
          ),
      ],
    ),
  );
}
