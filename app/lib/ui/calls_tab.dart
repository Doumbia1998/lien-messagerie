import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import '../state/call_controller.dart';
import 'home_screen.dart' show formatTime;
import 'scope.dart';

/// Journal des appels (gardé uniquement sur cet appareil).
class CallsTab extends StatelessWidget {
  final void Function(Conversation c) onOpen;
  const CallsTab({super.key, required this.onOpen});

  Future<void> _call(BuildContext context, CallLogEntry e, {required bool video}) async {
    final state = AppScope.read(context);
    try {
      if (e.group) {
        final g = state.conversations.where((c) => c.id == e.peerId).firstOrNull;
        if (g == null) throw 'Tu ne fais plus partie de ce groupe';
        await state.startGroupCall(g, video: video);
        return;
      }
      final c = await state.directWith(e.peerId, e.peerName);
      await state.startCall(c, video: video);
    } catch (err) {
      if (context.mounted) showError(context, err);
    }
  }

  Future<void> _open(BuildContext context, CallLogEntry e) async {
    try {
      final state = AppScope.read(context);
      if (e.group) {
        final g = state.conversations.where((c) => c.id == e.peerId).firstOrNull;
        if (g != null) onOpen(g);
        return;
      }
      onOpen(await state.directWith(e.peerId, e.peerName));
    } catch (err) {
      if (context.mounted) showError(context, err);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    if (state.callLog.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text('Aucun appel pour l’instant.\nOuvre une discussion et touche le combiné ou la caméra pour appeler.',
              textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
        ),
      );
    }
    return ListView.separated(
      itemCount: state.callLog.length,
      separatorBuilder: (_, __) => const Divider(height: 1, indent: 76),
      itemBuilder: (context, i) {
        final e = state.callLog[i];
        final color = e.missed ? cs.error : (e.incoming ? Colors.green : cs.primary);
        final dir = e.missed ? Icons.call_missed : (e.incoming ? Icons.call_received : Icons.call_made);
        final detail = e.durationSec > 0 ? _duration(e.durationSec) : (e.missed ? 'Manqué' : e.outcome);
        return ListTile(
          leading: Avatar(e.peerName, userId: e.group ? null : e.peerId, group: e.group, radius: 26),
          title: Text(e.peerName, style: TextStyle(fontWeight: FontWeight.w600, color: e.missed ? cs.error : null)),
          subtitle: Row(children: [
            Icon(dir, size: 16, color: color),
            const SizedBox(width: 4),
            Flexible(child: Text('${formatTime(e.ts)} · $detail', overflow: TextOverflow.ellipsis)),
          ]),
          trailing: IconButton(
            tooltip: e.video ? 'Rappeler en vidéo' : 'Rappeler',
            icon: Icon(e.video ? Icons.videocam_outlined : Icons.call_outlined, color: cs.primary),
            onPressed: () => _call(context, e, video: e.video),
          ),
          onTap: () => _open(context, e),
        );
      },
    );
  }

  static String _duration(int s) {
    final m = s ~/ 60, r = s % 60;
    return m == 0 ? '$r s' : '$m min ${r.toString().padLeft(2, '0')} s';
  }
}
