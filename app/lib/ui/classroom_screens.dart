// Salles de classe et conférences en ligne : un formateur loue à Axis Free un espace Live pour donner un cours.
// Le prix dépend du nombre de places. Une fois la demande validée, la salle reçoit un code d'accès que le formateur
// donne à ses participants (inscrits sur Axis Free). À l'heure du cours, il ouvre la salle : un Live réservé aux
// inscrits, avec partage d'écran, chat, parole donnée à un participant et liste de présence.
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:share_plus/share_plus.dart';

import 'live_screens.dart' show LiveRoomScreen;
import 'scope.dart';

String _money(num n) {
  final s = n.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '$b FCFA';
}

String _two(int n) => n.toString().padLeft(2, '0');
const _days = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

/// « mardi 15/12/2026 à 18:00 ».
String _when(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${_days[d.weekday - 1]} ${_two(d.day)}/${_two(d.month)}/${d.year} à ${_two(d.hour)}:${_two(d.minute)}';
}

String _hour(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${_two(d.hour)}:${_two(d.minute)}';
}

String _duration(int min) {
  final h = min ~/ 60, m = min % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h ${_two(m)}';
}

/// « 15/12 18:00 ».
String _short(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${_two(d.day)}/${_two(d.month)} ${_two(d.hour)}:${_two(d.minute)}';
}

/// Débuts des séances d'une salle (une seule pour les anciennes salles).
List<int> _sessionsOf(Map<String, dynamic> r) {
  final list = r['sessions'] as List?;
  if (list == null || list.isEmpty) return [(r['startsAt'] as num).toInt()];
  return [for (final s in list) ((s as Map)['startsAt'] as num).toInt()];
}

/// Ligne d'horaire : « mardi 15/12/2026 à 18:00 · 2 h », ou « 5 séances de 2 h · prochaine : … · 15/12 18:00, 22/12 18:00… ».
String _schedule(Map<String, dynamic> r) {
  final list = _sessionsOf(r);
  final d = _duration(r['durationMin'] as int);
  if (list.length == 1) return '${_when(list.first)} · $d';
  final next = r['ended'] == true ? 'terminé' : 'prochaine : ${_when((r['startsAt'] as num).toInt())}';
  return '${list.length} séances de $d · $next\n${list.map(_short).join(', ')}';
}

String _kind(Map<String, dynamic> r) => r['kind'] == 'conference' ? 'Conférence' : 'Salle de classe';
IconData _kindIcon(Map<String, dynamic> r) => r['kind'] == 'conference' ? Icons.campaign_outlined : Icons.school_outlined;

/// Choix de la date puis de l'heure du cours (null si annulé).
Future<DateTime?> pickClassroomStart(BuildContext context, DateTime? current) async {
  final now = DateTime.now();
  final d = await showDatePicker(
    context: context,
    firstDate: DateTime(now.year, now.month, now.day),
    lastDate: now.add(const Duration(days: 365)),
    initialDate: current != null && !current.isBefore(DateTime(now.year, now.month, now.day)) ? current : now.add(const Duration(days: 1)),
    helpText: 'Date du cours',
  );
  if (d == null || !context.mounted) return null;
  final t = await showTimePicker(
    context: context,
    initialTime: current != null ? TimeOfDay.fromDateTime(current) : const TimeOfDay(hour: 9, minute: 0),
    helpText: 'Heure de début',
  );
  if (t == null) return null;
  return DateTime(d.year, d.month, d.day, t.hour, t.minute);
}

/// Entrée de l'onglet Story (section Lives).
class ClassroomsTile extends StatelessWidget {
  const ClassroomsTile({super.key});
  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
        leading: CircleAvatar(radius: 26, backgroundColor: Colors.indigo, child: const Icon(Icons.school_rounded, color: Colors.white)),
        title: const Text('Salles de classe et conférences', style: TextStyle(fontWeight: FontWeight.w600)),
        subtitle: const Text('Loue une salle pour donner un cours en ligne, ou entre le code donné par ton formateur'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ClassroomsScreen())),
      );
}

class ClassroomsScreen extends StatefulWidget {
  const ClassroomsScreen({super.key});
  @override
  State<ClassroomsScreen> createState() => _ClassroomsScreenState();
}

class _ClassroomsScreenState extends State<ClassroomsScreen> {
  Map<String, dynamic>? _data;
  Object? _error;
  int _seenVersion = -1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await AppScope.read(context).classrooms();
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  List<Map<String, dynamic>> _list(String key) => [for (final r in (_data?[key] as List? ?? const [])) Map<String, dynamic>.from(r as Map)];

  Future<void> _enterCode() async {
    final c = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.key_rounded),
        title: const Text('Code d’accès'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Entre le code que ton formateur t’a donné. Tu prends une place dans sa salle.'),
          const SizedBox(height: 12),
          TextField(
            controller: c,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 22, letterSpacing: 3, fontWeight: FontWeight.w700),
            decoration: const InputDecoration(hintText: 'ABCD-EFGH', border: OutlineInputBorder()),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Valider')),
        ],
      ),
    );
    if (code == null || code.trim().isEmpty || !mounted) return;
    try {
      final r = await AppScope.read(context).joinClassroom(code);
      await _load();
      if (!mounted) return;
      showError(context, 'Tu es inscrit à « ${r['title']} » (${_sessionsOf(r).length > 1 ? '${_sessionsOf(r).length} séances, ' : ''}${_when(r['startsAt'] as int)}).');
      if (r['liveId'] != null) _enter(r);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _enter(Map<String, dynamic> r) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LiveRoomScreen.watch({
          'id': r['liveId'],
          'hostId': r['ownerId'],
          'hostName': r['ownerName'],
          'title': r['title'],
          'classroom': {'id': r['id']},
        }),
      ),
    );
    _load();
  }

  Future<void> _open(Map<String, dynamic> r) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => LiveRoomScreen.classroom(r['id'] as String, r['title'] as String? ?? '')));
    _load();
  }

  Future<void> _cancel(Map<String, dynamic> r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Annuler la demande ?'),
        content: Text('La demande pour « ${r['title']} » sera retirée.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Non')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Oui, annuler')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).cancelClassroom(r['id'] as String);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _leave(Map<String, dynamic> r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Te désinscrire ?'),
        content: Text('Ta place dans « ${r['title']} » sera libérée. Pour revenir, il faudra entrer le code à nouveau.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Non')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Me désinscrire')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).leaveClassroom(r['id'] as String);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Formateur : changer la date d'une séance. Même nombre de séances, même durée, mêmes places, donc même prix ;
  /// code et inscrits gardés. Une séance déjà finie ne bouge pas.
  Future<void> _reschedule(Map<String, dynamic> r) async {
    final sessions = _sessionsOf(r);
    final done = [for (final s in (r['sessions'] as List? ?? const [])) (s as Map)['done'] == true];
    var index = 0;
    if (sessions.length > 1) {
      final picked = await showModalBottomSheet<int>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('Quelle séance déplacer ?', style: TextStyle(fontWeight: FontWeight.w700))),
            for (var i = 0; i < sessions.length; i++)
              ListTile(
                leading: CircleAvatar(radius: 14, child: Text('${i + 1}', style: const TextStyle(fontSize: 12))),
                title: Text(_when(sessions[i])),
                subtitle: i < done.length && done[i] ? const Text('Séance terminée') : null,
                enabled: !(i < done.length && done[i]),
                trailing: const Icon(Icons.edit_calendar_outlined),
                onTap: () => Navigator.pop(ctx, i),
              ),
          ]),
        ),
      );
      if (picked == null || !mounted) return;
      index = picked;
    }
    final start = await pickClassroomStart(context, DateTime.fromMillisecondsSinceEpoch(sessions[index]));
    if (start == null || !mounted) return;
    final next = [...sessions]..[index] = start.millisecondsSinceEpoch;
    next.sort();
    final approved = r['status'] == 'approved';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.edit_calendar_outlined),
        title: Text(sessions.length > 1 ? 'Déplacer la séance ${index + 1} ?' : 'Changer la date ?'),
        content: Text('Nouvel horaire : ${_when(start.millisecondsSinceEpoch)} · ${_duration(r['durationMin'] as int)}.\n\n'
            '${approved ? 'Le code d’accès et les inscrits restent les mêmes. Les ${r['registered']} participant(s) inscrits sont prévenus.' : 'Ta demande reste en attente de validation.'}'
            '\nLa durée, les places et le prix ne changent pas.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Changer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).rescheduleClassroom(r['id'] as String, next);
      await _load();
      if (mounted) showError(context, 'Nouvel horaire enregistré : ${_when(start.millisecondsSinceEpoch)}.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _newCode(Map<String, dynamic> r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Changer le code ?'),
        content: const Text('L’ancien code ne marchera plus. Les participants déjà inscrits gardent leur place.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Non')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Nouveau code')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).newClassroomCode(r['id'] as String);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Widget _docsButton(Map<String, dynamic> r) => TextButton.icon(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => ClassroomDocumentsScreen(classroomId: r['id'] as String, title: r['title'] as String? ?? '')),
        ).then((_) => _load()),
        icon: const Icon(Icons.picture_as_pdf_outlined),
        label: Text('Documents${(r['documents'] as num? ?? 0) > 0 ? ' (${r['documents']})' : ''}'),
      );

  String _invitation(Map<String, dynamic> r) => 'Tu es invité à « ${r['title']} » sur Axis Free (${_kind(r).toLowerCase()}).\n'
      '📅 ${_sessionsOf(r).length == 1 ? '${_when(_sessionsOf(r).first)} · ${_duration(r['durationMin'] as int)}' : '${_sessionsOf(r).length} séances de ${_duration(r['durationMin'] as int)} :\n${_sessionsOf(r).map((s) => '   • ${_when(s)}').join('\n')}'}\n'
      '🔑 Code d’accès : ${r['code']}\n\n'
      'Dans Axis Free : onglet Story > Salles de classe et conférences > Entrer un code.';

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (_seenVersion != state.classroomVersion) {
      if (_seenVersion != -1) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
      _seenVersion = state.classroomVersion;
    }
    final text = Theme.of(context).textTheme;
    final mine = _list('mine');
    final joined = _list('joined');
    return Scaffold(
      appBar: AppBar(title: const Text('Salles de classe')),
      body: _data == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Indisponible (serveur pas encore à jour ?) : $_error', textAlign: TextAlign.center)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Cours en ligne et conférences', style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      const Text('Formateur : loue une salle, puis donne le code d’accès à tes participants. '
                          'Le jour du cours, ouvre la salle : caméra, partage d’écran, chat, tu donnes la parole et tu vois qui est présent.\n\n'
                          'Participant : entre le code donné par ton formateur.'),
                      const SizedBox(height: 12),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        FilledButton.icon(onPressed: _enterCode, icon: const Icon(Icons.key_rounded), label: const Text('Entrer un code')),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final created = await Navigator.push<bool>(
                                context, MaterialPageRoute(builder: (_) => ClassroomRequestScreen(offer: Map<String, dynamic>.from(_data!['offer'] as Map))));
                            if (created == true) _load();
                          },
                          icon: const Icon(Icons.add_business_outlined),
                          label: const Text('Louer une salle'),
                        ),
                      ]),
                    ]),
                  ),
                ),
                if (joined.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('Mes inscriptions', style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  for (final r in joined) _joinedCard(r),
                ],
                if (mine.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('Mes salles (formateur)', style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  for (final r in mine) _mineCard(r),
                ],
                if (mine.isEmpty && joined.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Aucune salle pour le moment.', textAlign: TextAlign.center),
                  ),
              ]),
            ),
    );
  }

  Widget _joinedCard(Map<String, dynamic> r) {
    final live = r['liveId'] != null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(_kindIcon(r), color: Colors.indigo),
            const SizedBox(width: 8),
            Expanded(child: Text('${r['title']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
            if (live) const _Chip('EN COURS', Colors.red),
          ]),
          const SizedBox(height: 4),
          Text('${_kind(r)} de ${r['ownerName']}\n${_schedule(r)}'),
          Row(children: [
            if (live)
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                onPressed: () => _enter(r),
                icon: const Icon(Icons.login_rounded),
                label: const Text('Entrer en classe'),
              )
            else
              Text(r['ended'] == true ? 'Terminé' : 'Pas encore commencé : tu seras prévenu à l’ouverture.',
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12)),
            const Spacer(),
            if (r['ended'] != true) TextButton(onPressed: () => _leave(r), child: const Text('Me désinscrire')),
          ]),
          Align(alignment: Alignment.centerLeft, child: _docsButton(r)),
        ]),
      ),
    );
  }

  Widget _mineCard(Map<String, dynamic> r) {
    final cs = Theme.of(context).colorScheme;
    final status = r['status'] as String?;
    final approved = status == 'approved';
    final ended = r['ended'] == true;
    final code = r['code'] as String?;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(_kindIcon(r), color: Colors.indigo),
            const SizedBox(width: 8),
            Expanded(child: Text('${r['title']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
            if (r['liveId'] != null)
              const _Chip('OUVERTE', Colors.red)
            else if (status == 'pending')
              const _Chip('EN ATTENTE', Colors.orange)
            else if (status == 'rejected')
              _Chip('REFUSÉE', cs.error)
            else if (ended)
              const _Chip('TERMINÉE', Colors.grey)
            else
              const _Chip('VALIDÉE', Colors.green),
          ]),
          const SizedBox(height: 4),
          Text('${_kind(r)} · ${_schedule(r)}\n'
              '${r['registered']} / ${r['seats']} places prises · ${r['price']}'),
          if (status == 'pending')
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('⏳ En attente de validation par Axis Free. Tu seras prévenu.'),
                Wrap(alignment: WrapAlignment.end, children: [
                  _docsButton(r),
                  TextButton.icon(
                      onPressed: () => _reschedule(r), icon: const Icon(Icons.edit_calendar_outlined), label: const Text('Changer la date')),
                  TextButton(onPressed: () => _cancel(r), child: const Text('Annuler')),
                ]),
              ]),
            ),
          if (status == 'rejected')
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 6),
              child: Text('Demande refusée${(r['note'] as String?)?.isNotEmpty == true ? ' : ${r['note']}' : '.'}', style: TextStyle(color: cs.error)),
            ),
          if (approved && ended) Align(alignment: Alignment.centerLeft, child: _docsButton(r)),
          if (approved && code != null && !ended) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                const Icon(Icons.key_rounded, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: SelectableText(code, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: 2)),
                ),
                IconButton(
                  tooltip: 'Copier le code',
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: code));
                    showError(context, 'Code copié');
                  },
                ),
                IconButton(
                  tooltip: 'Partager l’invitation',
                  icon: const Icon(Icons.share_outlined),
                  onPressed: () => SharePlus.instance.share(ShareParams(text: _invitation(r), subject: 'Invitation : ${r['title']}')),
                ),
              ]),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                onPressed: r['canOpen'] == true ? () => _open(r) : null,
                icon: const Icon(Icons.videocam_rounded),
                label: Text(r['liveId'] != null ? 'Revenir dans la salle' : 'Ouvrir la salle'),
              ),
              TextButton.icon(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  showDragHandle: true,
                  builder: (_) => ClassroomAttendanceSheet(classroomId: r['id'] as String),
                ).then((_) => _load()),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Participants'),
              ),
              _docsButton(r),
              if (r['liveId'] == null)
                TextButton.icon(
                    onPressed: () => _reschedule(r), icon: const Icon(Icons.edit_calendar_outlined), label: const Text('Changer la date')),
              TextButton(onPressed: () => _newCode(r), child: const Text('Nouveau code')),
            ]),
            if (r['canOpen'] != true)
              Text('Tu pourras ouvrir la salle une heure avant le début.', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ],
        ]),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final Color color;
  const _Chip(this.label, this.color);
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4)),
        child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
      );
}

/// Formateur : demander une salle (date, durée, nombre de places). Le prix dépend du nombre de places.
class ClassroomRequestScreen extends StatefulWidget {
  final Map<String, dynamic> offer;
  const ClassroomRequestScreen({super.key, required this.offer});
  @override
  State<ClassroomRequestScreen> createState() => _ClassroomRequestScreenState();
}

class _ClassroomRequestScreenState extends State<ClassroomRequestScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  late final _seats = TextEditingController(text: '${_clampSeats(20)}');
  late final _name = TextEditingController(text: AppScope.read(context).myName);
  late final _phone = TextEditingController(text: AppScope.read(context).myPhone ?? '');
  final _ref = TextEditingController();
  String _kind = 'classe';
  final _starts = <DateTime>[]; // séances, dans l'ordre
  int _durationMin = 120;
  bool _sending = false;

  Map<String, dynamic> get _o => widget.offer;
  int get _min => (_o['minSeats'] as num?)?.toInt() ?? 5;
  int get _max => (_o['maxSeats'] as num?)?.toInt() ?? 300;
  int get _maxHours => (_o['maxHours'] as num?)?.toInt() ?? 8;
  int get _maxSessions => (_o['maxSessions'] as num?)?.toInt() ?? 20;
  num get _seatPrice => (_o['seatPrice'] as num?) ?? 500;
  bool get _paid => _o['paymentsOpen'] == true;
  int _clampSeats(int n) => n.clamp(_min, _max);
  int? get _seatCount => int.tryParse(_seats.text.trim());

  /// Ajouter une séance, ou changer la séance [index].
  Future<void> _pickDate([int? index]) async {
    final d = await pickClassroomStart(context, index != null ? _starts[index] : (_starts.isEmpty ? null : _starts.last.add(const Duration(days: 7))));
    if (d == null || !mounted) return;
    setState(() {
      if (index != null) {
        _starts[index] = d;
      } else if (_starts.length < _maxSessions) {
        _starts.add(d);
      }
      _starts.sort();
    });
  }

  /// Répéter la première séance chaque semaine (même jour, même heure).
  Future<void> _repeatWeekly() async {
    if (_starts.isEmpty) return;
    var n = math.max(_starts.length, 4).clamp(2, _maxSessions);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          icon: const Icon(Icons.repeat_rounded),
          title: const Text('Chaque semaine'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('À partir du ${_when(_starts.first.millisecondsSinceEpoch)}, même heure, chaque semaine.'),
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton.filledTonal(onPressed: n > 2 ? () => setD(() => n--) : null, icon: const Icon(Icons.remove)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text('$n séances', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              IconButton.filledTonal(onPressed: n < _maxSessions ? () => setD(() => n++) : null, icon: const Icon(Icons.add)),
            ]),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Valider')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final first = _starts.first;
    setState(() => _starts
      ..clear()
      ..addAll([for (var i = 0; i < n; i++) DateTime(first.year, first.month, first.day + 7 * i, first.hour, first.minute)]));
  }

  Future<void> _send() async {
    if (!_form.currentState!.validate()) return;
    if (_starts.isEmpty) {
      showError(context, 'Choisis la date et l’heure du cours.');
      return;
    }
    setState(() => _sending = true);
    try {
      await AppScope.read(context).requestClassroom({
        'title': _title.text.trim(),
        'kind': _kind,
        'description': _description.text.trim(),
        'sessions': [for (final d in _starts) d.millisecondsSinceEpoch],
        'durationMin': _durationMin,
        'seats': _seatCount,
        if (_paid) ...{'payerName': _name.text.trim(), 'payerPhone': _phone.text.trim(), 'reference': _ref.text.trim()},
      });
      if (!mounted) return;
      showError(context, 'Demande envoyée : Axis Free est prévenu et va valider ta salle. Tu recevras ensuite le code d’accès.');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final seats = _seatCount;
    final n = math.max(_starts.length, 1);
    final total = seats == null ? null : seats * _seatPrice * n;
    final payment = _o['payment'] as String?;
    final durations = [for (var m = 30; m <= _maxHours * 60; m += m < 120 ? 30 : 60) m];
    if (!durations.contains(_durationMin)) _durationMin = durations.contains(120) ? 120 : durations.last;
    return Scaffold(
      appBar: AppBar(title: const Text('Louer une salle')),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'classe', icon: Icon(Icons.school_outlined), label: Text('Classe virtuelle')),
              ButtonSegment(value: 'conference', icon: Icon(Icons.campaign_outlined), label: Text('Conférence')),
            ],
            selected: {_kind},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _kind = v.first),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _title,
            maxLength: 100,
            decoration: const InputDecoration(labelText: 'Titre du cours', hintText: 'Ex. : Initiation à Excel'),
            validator: (v) => (v ?? '').trim().length >= 3 ? null : 'Donne un titre à ta salle',
          ),
          TextFormField(
            controller: _description,
            maxLength: 500,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Description (facultatif)'),
          ),
          Text(_starts.length > 1 ? '${_starts.length} séances (même code, mêmes participants)' : 'Date du cours',
              style: text.titleSmall),
          for (var i = 0; i < _starts.length; i++)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(radius: 14, child: Text('${i + 1}', style: const TextStyle(fontSize: 12))),
              title: Text(_when(_starts[i].millisecondsSinceEpoch)),
              onTap: () => _pickDate(i),
              trailing: IconButton(
                tooltip: 'Retirer cette séance',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _starts.removeAt(i)),
              ),
            ),
          Wrap(spacing: 8, children: [
            TextButton.icon(
              onPressed: _starts.length < _maxSessions ? () => _pickDate() : null,
              icon: const Icon(Icons.event_outlined),
              label: Text(_starts.isEmpty ? 'Choisir la date et l’heure' : 'Ajouter une séance'),
            ),
            if (_starts.isNotEmpty)
              TextButton.icon(onPressed: _repeatWeekly, icon: const Icon(Icons.repeat_rounded), label: const Text('Chaque semaine…')),
          ]),
          Row(children: [
            const Icon(Icons.timer_outlined),
            const SizedBox(width: 16),
            const Text('Durée'),
            const Spacer(),
            DropdownButton<int>(
              value: _durationMin,
              items: [for (final m in durations) DropdownMenuItem(value: m, child: Text(_duration(m)))],
              onChanged: (v) => setState(() => _durationMin = v ?? _durationMin),
            ),
          ]),
          const SizedBox(height: 8),
          TextFormField(
            controller: _seats,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Nombre de places (participants)',
              helperText: 'De $_min à $_max places · ${_money(_seatPrice)} par place',
              prefixIcon: const Icon(Icons.event_seat_outlined),
            ),
            validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              return n != null && n >= _min && n <= _max ? null : 'Entre $_min et $_max places';
            },
          ),
          const SizedBox(height: 16),
          Card(
            color: cs.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Prix de la location', style: text.titleSmall),
                Text(total == null ? '—' : _money(total), style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                if (seats != null) Text('$seats places × ${_money(_seatPrice)}${n > 1 ? ' × $n séances' : ''}'),
                if (!_paid)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('${_o['notice'] ?? ''}', style: text.bodySmall),
                  ),
              ]),
            ),
          ),
          if (_paid) ...[
            const SizedBox(height: 12),
            Text(payment == null || payment.isEmpty
                ? '1. Paie par Mobile Money (Orange Money, Moov, Wave…) au numéro d’Axis Free.'
                : '1. Paie par Mobile Money :\n$payment'),
            const SizedBox(height: 6),
            const Text('2. Indique le nom et le numéro qui ont payé. La salle est validée dès que le paiement est vu.'),
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Nom', prefixIcon: Icon(Icons.person_outline)),
              validator: (v) => (v ?? '').trim().length >= 2 ? null : 'Écris ton nom',
            ),
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Numéro qui a payé', prefixIcon: Icon(Icons.phone_outlined)),
              validator: (v) => RegExp(r'^\+?[0-9][0-9 ().-]{5,24}$').hasMatch((v ?? '').trim()) ? null : 'Numéro invalide',
            ),
            TextFormField(
              controller: _ref,
              decoration: const InputDecoration(labelText: 'Référence du paiement (facultatif)', prefixIcon: Icon(Icons.receipt_long_outlined)),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _sending ? null : _send,
            icon: const Icon(Icons.send_rounded),
            label: const Text('Envoyer ma demande'),
          ),
          const SizedBox(height: 8),
          Text('Après validation, tu reçois un code d’accès à donner à tes participants. Chacun doit avoir un compte Axis Free.',
              style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}

/// Formateur : inscrits et liste de présence (présent maintenant, arrivée, temps passé), retirer un participant.
class ClassroomAttendanceSheet extends StatefulWidget {
  final String classroomId;
  const ClassroomAttendanceSheet({super.key, required this.classroomId});
  @override
  State<ClassroomAttendanceSheet> createState() => _ClassroomAttendanceSheetState();
}

class _ClassroomAttendanceSheetState extends State<ClassroomAttendanceSheet> {
  Map<String, dynamic>? _room;
  int? _session; // début de la séance affichée
  List<Map<String, dynamic>> _list = [];
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await AppScope.read(context).classroom(widget.classroomId, session: _session);
      if (!mounted) return;
      setState(() {
        _room = Map<String, dynamic>.from(r['room'] as Map);
        _session = (r['session'] as num?)?.toInt();
        _list = [for (final m in (r['attendance'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _remove(Map<String, dynamic> m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Retirer ${m['name']} ?'),
        content: const Text('Sa place est libérée. Avec le code, la personne pourrait revenir : change le code si besoin.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Retirer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).removeClassroomMember(widget.classroomId, m['userId'] as String);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final present = _list.where((m) => m['present'] == true).length;
    final came = _list.where((m) => m['firstSeen'] != null).length;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
            child: Row(children: [
              Expanded(
                child: Text(
                  _room == null
                      ? 'Liste de présence'
                      : 'Présence : $present en ce moment · $came venu(s) · ${_list.length} / ${_room!['seats']} inscrits',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(tooltip: 'Actualiser', icon: const Icon(Icons.refresh), onPressed: _load),
            ]),
          ),
          if (_room != null && _sessionsOf(_room!).length > 1)
            SizedBox(
              height: 44,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                for (final (i, s) in _sessionsOf(_room!).indexed)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text('Séance ${i + 1} · ${_short(s)}'),
                      selected: s == _session,
                      onSelected: (_) {
                        setState(() => _session = s);
                        _load();
                      },
                    ),
                  ),
              ]),
            ),
          if (_error != null) Padding(padding: const EdgeInsets.all(16), child: Text('$_error')),
          if (_error == null && _room != null && _list.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Personne n’est encore inscrit. Partage le code d’accès à tes participants.', textAlign: TextAlign.center),
            ),
          Expanded(
            child: ListView(children: [
              for (final m in _list)
                ListTile(
                  leading: Stack(children: [
                    Avatar(m['name'] as String? ?? '', userId: m['userId'] as String?),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: m['present'] == true ? Colors.green : cs.outlineVariant,
                          border: Border.all(color: cs.surface, width: 2),
                        ),
                      ),
                    ),
                  ]),
                  title: Text(m['name'] as String? ?? ''),
                  subtitle: Text('${m['firstSeen'] == null ? 'Pas venu à cette séance' : '${m['present'] == true ? 'Présent' : 'Parti'} · arrivé à ${_hour(m['firstSeen'] as int)} · ${m['minutes']} min'}'
                      '${_room != null && _sessionsOf(_room!).length > 1 ? '\nVenu à ${m['sessionsAttended'] ?? 0} / ${_sessionsOf(_room!).length} séances' : ''}'),
                  isThreeLine: _room != null && _sessionsOf(_room!).length > 1,
                  trailing: IconButton(
                    tooltip: 'Retirer',
                    icon: const Icon(Icons.person_remove_outlined),
                    onPressed: () => _remove(m),
                  ),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Espace propriétaire : prix par place, demandes des formateurs à valider ou refuser, salles validées.
class OwnerClassroomsScreen extends StatefulWidget {
  const OwnerClassroomsScreen({super.key});
  @override
  State<OwnerClassroomsScreen> createState() => _OwnerClassroomsScreenState();
}

class _OwnerClassroomsScreenState extends State<OwnerClassroomsScreen> {
  Map<String, dynamic>? _d;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = Map<String, dynamic>.from(await AppScope.read(context).ownerCall('GET', '/api/admin/classrooms'));
      if (mounted) {
        setState(() {
          _d = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _call(String method, String path, [Object? body]) async {
    try {
      final d = Map<String, dynamic>.from(await AppScope.read(context).ownerCall(method, path, body));
      if (mounted) setState(() => _d = d);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _editSettings() async {
    final d = _d!;
    final price = TextEditingController(text: '${d['seatPrice']}');
    final min = TextEditingController(text: '${d['minSeats']}');
    final max = TextEditingController(text: '${d['maxSeats']}');
    final hours = TextEditingController(text: '${d['maxHours']}');
    final sessions = TextEditingController(text: '${d['maxSessions'] ?? 20}');
    int? n(TextEditingController c) => int.tryParse(c.text.replaceAll(RegExp(r'\s'), ''));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Prix des salles'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: price,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Prix par place', suffixText: 'FCFA', helperText: 'Prix = places × prix par place')),
            TextField(controller: min, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Places au minimum')),
            TextField(
                controller: max,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Places au maximum', helperText: 'Selon la puissance du serveur LiveKit')),
            TextField(controller: hours, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Durée maximum', suffixText: 'heures')),
            TextField(
                controller: sessions,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Séances au maximum par salle', helperText: 'Prix = places × prix par place × séances')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _call('PUT', '/api/admin/classrooms', {
      if (n(price) != null) 'seatPrice': n(price),
      if (n(min) != null) 'minSeats': n(min),
      if (n(max) != null) 'maxSeats': n(max),
      if (n(hours) != null) 'maxHours': n(hours),
      if (n(sessions) != null) 'maxSessions': n(sessions),
    });
  }

  Future<void> _decide(Map<String, dynamic> r, String action) async {
    final note = TextEditingController();
    final who = r['ownerName'] ?? r['ownerUsername'];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(switch (action) { 'approve' => 'Valider la salle ?', 'reject' => 'Refuser la demande ?', _ => 'Annuler cette salle ?' }),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(switch (action) {
            'approve' => _d?['paymentsOpen'] == true
                ? 'As-tu bien reçu ${_money(r['amount'] as num? ?? 0)} de $who (${r['payerPhone'] ?? 'numéro non indiqué'}) ?\n\nLa salle reçoit aussitôt son code d’accès.'
                : 'La salle de $who reçoit aussitôt son code d’accès (gratuit pendant la bêta).',
            'reject' => 'La demande de $who sera refusée. Tu peux indiquer un motif.',
            _ => 'La salle de $who sera fermée et le code ne marchera plus. Pense à rembourser si besoin.',
          }),
          if (action == 'reject')
            TextField(controller: note, maxLength: 300, decoration: const InputDecoration(labelText: 'Motif (facultatif)', hintText: 'Ex. : date indisponible')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Non')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Oui')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _call('POST', '/api/admin/classrooms/${r['id']}/$action', {if (action == 'reject') 'note': note.text.trim()});
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final cs = Theme.of(context).colorScheme;
    final rooms = [for (final r in (d?['rooms'] as List? ?? const [])) Map<String, dynamic>.from(r as Map)];
    return Scaffold(
      appBar: AppBar(title: const Text('Salles de classe')),
      body: d == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Serveur pas encore à jour : fais « Redeploy » dans Coolify.\n$_error', textAlign: TextAlign.center)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
                ListTile(
                  leading: const Icon(Icons.sell_outlined),
                  title: Text('${_money(d['seatPrice'] as num)} par place'),
                  subtitle: Text('De ${d['minSeats']} à ${d['maxSeats']} places · ${d['maxHours']} h et ${d['maxSessions'] ?? 20} séances au maximum'),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: _editSettings,
                ),
                CheckboxListTile(
                  secondary: const Icon(Icons.payments_outlined),
                  title: const Text('Paiement des salles de classe'),
                  subtitle: Text(d['paymentsOpen'] == true
                      ? 'Activé : le formateur paie par Mobile Money, la demande apparaît aussi dans Paiements'
                      : 'Bêta : location gratuite, tu valides les demandes à la main'),
                  value: d['paymentsOpen'] == true,
                  onChanged: (v) => _call('PUT', '/api/admin/classrooms', {'paymentsOpen': v == true}),
                ),
                const Divider(),
                if (rooms.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Aucune demande pour le moment.', textAlign: TextAlign.center)),
                for (final r in rooms)
                  Card(
                    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Icon(_kindIcon(r), color: Colors.indigo),
                          const SizedBox(width: 8),
                          Expanded(child: Text('${r['title']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                          if (r['liveId'] != null)
                            const _Chip('OUVERTE', Colors.red)
                          else
                            _Chip(
                                switch (r['status']) { 'pending' => 'EN ATTENTE', 'approved' => r['ended'] == true ? 'TERMINÉE' : 'VALIDÉE', _ => 'REFUSÉE' },
                                switch (r['status']) { 'pending' => Colors.orange, 'approved' => r['ended'] == true ? Colors.grey : Colors.green, _ => cs.error }),
                        ]),
                        const SizedBox(height: 4),
                        Text('${_kind(r)} de ${r['ownerName']} (@${r['ownerUsername'] ?? '?'})\n'
                            '${_schedule(r)}\n'
                            '${r['seats']} places (${r['registered']} inscrits) · ${r['price']}'
                            '${r['payerPhone'] != null ? '\nPayé par ${r['payerName']} · ${r['payerPhone']}${r['reference'] != null ? ' · réf. ${r['reference']}' : ''}' : ''}'
                            '${r['code'] != null ? '\nCode : ${r['code']}' : ''}'),
                        if (r['status'] == 'pending')
                          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                            TextButton(onPressed: () => _decide(r, 'reject'), child: const Text('Refuser')),
                            FilledButton(onPressed: () => _decide(r, 'approve'), child: const Text('Valider')),
                          ])
                        else if (r['status'] == 'approved' && r['ended'] != true)
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(onPressed: () => _decide(r, 'cancel'), child: const Text('Annuler la salle')),
                          ),
                      ]),
                    ),
                  ),
              ]),
            ),
    );
  }
}

String _size(int bytes) => bytes >= 1024 * 1024 ? '${(bytes / 1024 / 1024).toStringAsFixed(1).replaceAll('.', ',')} Mo' : '${(bytes / 1024).ceil()} Ko';

/// Documents du cours (PDF) : le formateur les dépose, les inscrits les lisent dans Axis Free à tout moment.
/// Lecture seule pour les participants (pas de téléchargement).
class ClassroomDocumentsScreen extends StatefulWidget {
  final String classroomId;
  final String title;
  const ClassroomDocumentsScreen({super.key, required this.classroomId, required this.title});
  @override
  State<ClassroomDocumentsScreen> createState() => _ClassroomDocumentsScreenState();
}

class _ClassroomDocumentsScreenState extends State<ClassroomDocumentsScreen> {
  List<Map<String, dynamic>>? _docs;
  bool _owner = false;
  bool _uploading = false;
  Object? _error;
  int _seenVersion = -1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await AppScope.read(context).classroomDocuments(widget.classroomId);
      if (!mounted) return;
      setState(() {
        _owner = r['owner'] == true;
        _docs = [for (final d in r['documents'] as List) Map<String, dynamic>.from(d as Map)];
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _add() async {
    final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
    final f = picked.firstOrNull;
    if (f == null || !mounted) return;
    final Uint8List bytes;
    try {
      bytes = await f.readAsBytes();
    } catch (e) {
      if (mounted) showError(context, 'Fichier illisible : $e');
      return;
    }
    if (!mounted) return;
    if (bytes.length > 20 * 1024 * 1024) {
      showError(context, 'Ce PDF fait ${_size(bytes.length)} : 20 Mo au maximum.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.picture_as_pdf_outlined, color: Colors.red),
        title: const Text('Ajouter ce document ?'),
        content: Text('${f.name} · ${_size(bytes.length)}\n\n'
            'Tes participants inscrits pourront le lire dans Axis Free à tout moment (lecture seule, sans téléchargement), et seront prévenus.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ajouter')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _uploading = true);
    try {
      await AppScope.read(context).addClassroomDocument(widget.classroomId, f.name, bytes);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
    if (mounted) setState(() => _uploading = false);
  }

  Future<void> _delete(Map<String, dynamic> d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer ce document ?'),
        content: Text('« ${d['name']} » ne sera plus visible par tes participants.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Supprimer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).deleteClassroomDocument(widget.classroomId, d['id'] as String);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _open(Map<String, dynamic> d) => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ClassroomPdfScreen(
            classroomId: widget.classroomId,
            docId: d['id'] as String,
            name: d['name'] as String? ?? 'Document.pdf',
            downloadable: _owner, // lecture seule pour les participants
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (_seenVersion != state.classroomVersion) {
      if (_seenVersion != -1) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
      _seenVersion = state.classroomVersion;
    }
    final cs = Theme.of(context).colorScheme;
    final docs = _docs;
    return Scaffold(
      appBar: AppBar(title: Text('Documents · ${widget.title}', overflow: TextOverflow.ellipsis)),
      floatingActionButton: _owner
          ? FloatingActionButton.extended(
              onPressed: _uploading ? null : _add,
              icon: _uploading
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.upload_file_rounded),
              label: Text(_uploading ? 'Envoi…' : 'Ajouter un PDF'),
            )
          : null,
      body: docs == null
          ? Center(child: _error == null ? const CircularProgressIndicator() : Padding(padding: const EdgeInsets.all(24), child: Text('$_error')))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text(
                    _owner
                        ? 'Dépose ici le programme et les supports du cours (PDF, 20 Mo au maximum). Tes participants inscrits les lisent dans Axis Free quand ils veulent, même après le cours (lecture seule, sans téléchargement).'
                        : 'Programme et supports du cours, à lire dans Axis Free quand tu veux.',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ),
                if (docs.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(_owner ? 'Aucun document pour le moment.' : 'Le formateur n’a pas encore ajouté de document.',
                        textAlign: TextAlign.center),
                  ),
                for (final d in docs)
                  ListTile(
                    leading: const Icon(Icons.picture_as_pdf_rounded, color: Colors.red, size: 36),
                    title: Text(d['name'] as String? ?? ''),
                    subtitle: Text('${_size((d['size'] as num).toInt())} · ajouté le ${_when((d['createdAt'] as num).toInt()).split(' à ').first}'),
                    onTap: () => _open(d),
                    trailing: _owner
                        ? IconButton(tooltip: 'Supprimer', icon: const Icon(Icons.delete_outline), onPressed: () => _delete(d))
                        : const Icon(Icons.chevron_right),
                  ),
              ]),
            ),
    );
  }
}

/// Lecture d'un PDF du cours dans Axis Free ; bouton Télécharger seulement pour le formateur (son propre fichier).
class ClassroomPdfScreen extends StatefulWidget {
  final String classroomId, docId, name;
  final bool downloadable;
  const ClassroomPdfScreen({super.key, required this.classroomId, required this.docId, required this.name, required this.downloadable});
  @override
  State<ClassroomPdfScreen> createState() => _ClassroomPdfScreenState();
}

class _ClassroomPdfScreenState extends State<ClassroomPdfScreen> {
  Uint8List? _bytes;
  Object? _error;

  @override
  void initState() {
    super.initState();
    AppScope.read(context).classroomDocument(widget.classroomId, widget.docId).then((b) {
      if (mounted) setState(() => _bytes = b);
    }, onError: (Object e) {
      if (mounted) setState(() => _error = e);
    });
  }

  Future<void> _download() async {
    final b = _bytes;
    if (b == null) return;
    try {
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(b, name: widget.name, mimeType: 'application/pdf')],
        fileNameOverrides: [widget.name],
      ));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.name, overflow: TextOverflow.ellipsis),
          actions: [
            if (widget.downloadable)
              IconButton(tooltip: 'Télécharger', icon: const Icon(Icons.download_rounded), onPressed: _bytes == null ? null : _download),
          ],
        ),
        body: _bytes != null
            ? PdfViewer.data(_bytes!, sourceName: '${widget.docId}.pdf')
            : Center(
                child: _error == null
                    ? const CircularProgressIndicator()
                    : Padding(padding: const EdgeInsets.all(24), child: Text('Document indisponible : $_error', textAlign: TextAlign.center))),
      );
}
