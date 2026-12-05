import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required super.notifier, required super.child});

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

void showError(BuildContext context, Object e) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
}

Future<String?> askText(BuildContext context, {required String title, required String label, String? hint, String action = 'OK'}) {
  final ctrl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        decoration: InputDecoration(labelText: label, hintText: hint),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(action)),
      ],
    ),
  );
}

class Avatar extends StatelessWidget {
  final String name;
  final String? userId; // pour afficher sa photo de profil
  final bool group;
  final double radius;
  const Avatar(this.name, {super.key, this.userId, this.group = false, this.radius = 22});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final photo = userId == null ? null : AppScope.of(context).avatar(userId!);
    if (photo != null) {
      return CircleAvatar(radius: radius, backgroundColor: cs.surfaceContainerHighest, backgroundImage: MemoryImage(photo));
    }
    return CircleAvatar(
      radius: radius,
      backgroundColor: group ? cs.tertiaryContainer : cs.primaryContainer,
      child: group
          ? Icon(Icons.groups_rounded, color: cs.onTertiaryContainer, size: radius)
          : Text(name.isEmpty ? '?' : name[0].toUpperCase(),
              style: TextStyle(color: cs.onPrimaryContainer, fontWeight: FontWeight.w600, fontSize: radius * 0.8)),
    );
  }
}
