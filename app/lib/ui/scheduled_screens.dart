// Publication programmée : annonces des commerçants (Story + message privé aux contacts cochés)
// et messages programmés dans une discussion. Tout part tout seul à l'heure choisie, même téléphone éteint.
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'scope.dart';
import 'storage_screen.dart' show isStorageFull, showStorageFullDialog;

const _days = ['lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'];
const _months = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];

String _two(int n) => n.toString().padLeft(2, '0');

/// « aujourd'hui à 18 h 30 », « demain à 8 h 00 », « sam. 13 déc. à 9 h 00 ».
String formatSendTime(DateTime t) {
  final now = DateTime.now();
  final d = DateTime(t.year, t.month, t.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = d.difference(today).inDays;
  final day = switch (diff) {
    0 => 'aujourd’hui',
    1 => 'demain',
    -1 => 'hier',
    _ => '${_days[t.weekday - 1]} ${t.day} ${_months[t.month - 1]}',
  };
  return '$day à ${t.hour} h ${_two(t.minute)}';
}

/// Choix de la date et de l'heure d'envoi, en français (raccourcis + jour, heure, minutes).
Future<DateTime?> pickSendTime(BuildContext context, {DateTime? initial}) {
  return showModalBottomSheet<DateTime>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _SendTimeSheet(initial: initial),
  );
}

class _SendTimeSheet extends StatefulWidget {
  final DateTime? initial;
  const _SendTimeSheet({this.initial});
  @override
  State<_SendTimeSheet> createState() => _SendTimeSheetState();
}

class _SendTimeSheetState extends State<_SendTimeSheet> {
  late DateTime _day;
  late int _hour;
  late int _minute;

  @override
  void initState() {
    super.initState();
    final t = widget.initial ?? DateTime.now().add(const Duration(hours: 1));
    _day = DateTime(t.year, t.month, t.day);
    _hour = t.hour;
    _minute = (t.minute ~/ 5) * 5;
  }

  DateTime get _value => DateTime(_day.year, _day.month, _day.day, _hour, _minute);

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final quick = <(String, DateTime)>[
      ('Dans 1 heure', now.add(const Duration(hours: 1))),
      if (now.hour < 18) ('Ce soir 19 h', DateTime(now.year, now.month, now.day, 19)),
      ('Demain 8 h', tomorrow.add(const Duration(hours: 8))),
      ('Demain 12 h', tomorrow.add(const Duration(hours: 12))),
    ];
    final past = !_value.isAfter(now);
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Quand envoyer ?', style: text.titleLarge),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final q in quick) ActionChip(label: Text(q.$1), onPressed: () => Navigator.pop(context, q.$2)),
          ]),
          const SizedBox(height: 16),
          Text('Ou choisis le jour et l’heure', style: text.titleSmall),
          const SizedBox(height: 8),
          SizedBox(
            height: 40,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (var i = 0; i < 30; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Builder(builder: (_) {
                    final d = today.add(Duration(days: i));
                    final label = i == 0 ? 'Aujourd’hui' : i == 1 ? 'Demain' : '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
                    return ChoiceChip(label: Text(label), selected: d == _day, onSelected: (_) => setState(() => _day = d));
                  }),
                ),
            ]),
          ),
          const SizedBox(height: 12),
          Row(children: [
            const Icon(Icons.schedule),
            const SizedBox(width: 12),
            DropdownButton<int>(
              value: _hour,
              items: [for (var h = 0; h < 24; h++) DropdownMenuItem(value: h, child: Text('$h h'))],
              onChanged: (v) => setState(() => _hour = v ?? _hour),
            ),
            const SizedBox(width: 12),
            DropdownButton<int>(
              value: _minute,
              items: [for (var m = 0; m < 60; m += 5) DropdownMenuItem(value: m, child: Text(_two(m)))],
              onChanged: (v) => setState(() => _minute = v ?? _minute),
            ),
          ]),
          const SizedBox(height: 8),
          Text(past ? 'Cette heure est déjà passée.' : 'Envoi ${formatSendTime(_value)}',
              style: TextStyle(color: past ? Theme.of(context).colorScheme.error : null)),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(onPressed: past ? null : () => Navigator.pop(context, _value), child: const Text('Valider')),
          ),
        ]),
      ),
    );
  }
}

/// Programme un message texte dans une discussion. Renvoie vrai s'il a été programmé.
Future<bool> scheduleMessageFlow(BuildContext context, String convId, String text) async {
  final state = AppScope.read(context);
  final at = await pickSendTime(context);
  if (at == null || !context.mounted) return false;
  try {
    await state.scheduleText(convId, text, at);
    if (context.mounted) showError(context, 'Message programmé : envoi ${formatSendTime(at)}.');
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

/// Liste des envois programmés et accès à la création d'une annonce.
class ScheduledScreen extends StatefulWidget {
  const ScheduledScreen({super.key});
  @override
  State<ScheduledScreen> createState() => _ScheduledScreenState();
}

class _ScheduledScreenState extends State<ScheduledScreen> {
  Future<List<Map<String, dynamic>>>? _items;
  int _version = -1;

  void _load(AppState state) {
    _version = state.scheduledVersion;
    _items = state.scheduledList();
  }

  Future<void> _cancel(Map<String, dynamic> item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Annuler cet envoi ?'),
        content: const Text('Rien ne sera envoyé.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Garder')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Annuler l’envoi')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).cancelScheduled(item['id'] as String);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (_version != state.scheduledVersion) _load(state);
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Publication programmée')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.push(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => const AnnounceComposerScreen())),
        icon: const Icon(Icons.campaign_outlined),
        label: const Text('Nouvelle annonce'),
      ),
      body: RefreshIndicator(
        onRefresh: () async => setState(() => _load(state)),
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _items,
          builder: (context, snap) {
            final intro = Card(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              color: cs.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  'Nouvelle marchandise ? Prépare une annonce avec photos, texte et prix, choisis le jour et l’heure : '
                  'elle part toute seule dans ta Story et en message privé aux contacts que tu coches, même si ton téléphone est éteint.\n\n'
                  'Pour programmer un simple message, écris-le dans une discussion puis appuie longtemps sur le bouton d’envoi.',
                  style: TextStyle(color: cs.onSecondaryContainer),
                ),
              ),
            );
            if (snap.hasError) return ListView(children: [intro, ListTile(title: Text('${snap.error}'))]);
            if (!snap.hasData) return ListView(children: [intro, const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))]);
            final items = snap.data!;
            final pending = items.where((i) => i['status'] == 'pending').toList();
            final done = items.where((i) => i['status'] != 'pending').toList();
            return ListView(padding: const EdgeInsets.only(bottom: 96), children: [
              intro,
              if (items.isEmpty)
                const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Aucun envoi programmé pour l’instant.'))),
              if (pending.isNotEmpty) _header(context, 'À venir'),
              for (final i in pending) _tile(context, i),
              if (done.isNotEmpty) _header(context, 'Déjà envoyés'),
              for (final i in done) _tile(context, i),
            ]);
          },
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(t, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );

  Widget _tile(BuildContext context, Map<String, dynamic> i) {
    final note = Map<String, dynamic>.from(i['note'] as Map? ?? const {});
    final announce = i['kind'] == 'announce';
    final at = DateTime.fromMillisecondsSinceEpoch(i['sendAt'] as int);
    final status = i['status'] as String;
    final result = i['result'] is Map ? Map<String, dynamic>.from(i['result']) : null;
    final title = announce
        ? [note['text'], if ((note['price'] as String?)?.isNotEmpty == true) note['price']].whereType<String>().where((s) => s.isNotEmpty).join(' · ')
        : (note['text'] as String? ?? 'Message');
    final where = announce
        ? [
            '${note['photos'] ?? 0} photo${(note['photos'] ?? 0) == 1 ? '' : 's'}',
            if (note['story'] == true) 'Story',
            if ((note['contacts'] ?? 0) > 0) '${note['contacts']} contact${note['contacts'] == 1 ? '' : 's'}',
          ].join(' · ')
        : 'À ${note['title'] ?? 'une discussion'}';
    final when = switch (status) {
      'pending' => 'Envoi ${formatSendTime(at)}',
      'sent' => 'Envoyé ${formatSendTime(DateTime.fromMillisecondsSinceEpoch((i['sentAt'] as int?) ?? i['sendAt'] as int))}'
          '${announce && result != null && (note['contacts'] ?? 0) > 0 ? ' · reçu par ${result['delivered'] ?? 0} contact${result['delivered'] == 1 ? '' : 's'}' : ''}',
      'cancelled' => 'Annulé',
      _ => 'Pas envoyé (discussion quittée ou espace plein)',
    };
    return ListTile(
      leading: CircleAvatar(child: Icon(announce ? Icons.campaign_outlined : Icons.schedule_send_outlined)),
      title: Text(title.isEmpty ? (announce ? 'Annonce' : 'Message') : title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text('$where\n$when'),
      isThreeLine: true,
      trailing: status == 'pending' ? IconButton(tooltip: 'Annuler', icon: const Icon(Icons.close), onPressed: () => _cancel(i)) : null,
    );
  }
}

/// Préparer une annonce : photos, texte, prix, date et heure, Story et contacts à prévenir.
class AnnounceComposerScreen extends StatefulWidget {
  const AnnounceComposerScreen({super.key});
  @override
  State<AnnounceComposerScreen> createState() => _AnnounceComposerScreenState();
}

class _AnnounceComposerScreenState extends State<AnnounceComposerScreen> {
  static const _maxPhotos = 6;
  final _photos = <({String name, Uint8List bytes})>[];
  final _text = TextEditingController();
  final _price = TextEditingController();
  DateTime? _at;
  bool _story = true;
  final _selected = <String>{};
  String? _busy;
  Map<String, dynamic>? _limits;

  @override
  void dispose() {
    _text.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _addPhotos() async {
    final picked = await FilePicker.pickFiles(type: FileType.image);
    for (final f in picked) {
      if (_photos.length >= _maxPhotos) break;
      final size = await f.length();
      if (size != null && size > 20 * 1024 * 1024) continue;
      _photos.add((name: f.name, bytes: await f.readAsBytes()));
    }
    if (mounted) setState(() {});
  }

  Future<void> _pickTime() async {
    final at = await pickSendTime(context, initial: _at);
    if (at == null || !mounted) return;
    setState(() => _at = at);
    try {
      final l = await AppScope.read(context).announceLimits(at);
      if (mounted) setState(() => _limits = l);
    } catch (_) {}
  }

  int? get _remaining {
    final l = _limits;
    if (l == null) return null;
    return (l['recipientsPerDay'] as int) - (l['usedRecipients'] as int);
  }

  Future<void> _submit() async {
    final state = AppScope.read(context);
    if (_photos.isEmpty) return showError(context, 'Ajoute au moins une photo.');
    if (_at == null) return showError(context, 'Choisis le jour et l’heure d’envoi.');
    if (!_story && _selected.isEmpty) return showError(context, 'Coche la Story ou au moins un contact.');
    if (!_at!.isAfter(DateTime.now())) return showError(context, 'Cette heure est déjà passée : choisis-en une autre.');
    setState(() => _busy = 'Préparation des photos');
    try {
      await state.scheduleAnnouncement(
        photos: _photos,
        text: _text.text,
        price: _price.text,
        at: _at!,
        toStory: _story,
        convIds: _selected.toList(),
        progress: (s) {
          if (mounted) setState(() => _busy = s);
        },
      );
      if (!mounted) return;
      showError(context, 'Annonce programmée : envoi ${formatSendTime(_at!)}.');
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = null);
      if (isStorageFull(e)) {
        await showStorageFullDialog(context, e);
      } else {
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final contacts = state.conversations.where((c) => !c.isGroup && c.other(state.myId!) != null).toList()
      ..sort((a, b) => a.title(state.myId!).toLowerCase().compareTo(b.title(state.myId!).toLowerCase()));
    final remaining = _remaining;
    final over = remaining != null && _selected.length > remaining;
    return Scaffold(
      appBar: AppBar(title: const Text('Nouvelle annonce')),
      body: AbsorbPointer(
        absorbing: _busy != null,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 120), children: [
          Text('Photos de la marchandise (${_photos.length}/$_maxPhotos)', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SizedBox(
            height: 96,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (var i = 0; i < _photos.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Stack(children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(_photos[i].bytes, width: 96, height: 96, fit: BoxFit.cover, cacheWidth: 200,
                          errorBuilder: (_, __, ___) => Container(width: 96, height: 96, color: cs.surfaceContainerHighest)),
                    ),
                    Positioned(
                      right: 0,
                      top: 0,
                      child: IconButton.filledTonal(
                        visualDensity: VisualDensity.compact,
                        iconSize: 16,
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => _photos.removeAt(i)),
                      ),
                    ),
                  ]),
                ),
              if (_photos.length < _maxPhotos)
                InkWell(
                  onTap: _addPhotos,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(border: Border.all(color: cs.outline), borderRadius: BorderRadius.circular(10)),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(Icons.add_photo_alternate_outlined, color: cs.primary),
                      Text('Ajouter', style: TextStyle(color: cs.primary)),
                    ]),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _text,
            minLines: 2,
            maxLines: 5,
            maxLength: 500,
            decoration: const InputDecoration(labelText: 'Texte', hintText: 'Ex. : Nouvel arrivage de chaussures, toutes les tailles !'),
          ),
          TextField(
            controller: _price,
            maxLength: 60,
            decoration: const InputDecoration(labelText: 'Prix', hintText: 'Ex. : 15 000 FCFA'),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.event_outlined),
              title: Text(_at == null ? 'Choisir le jour et l’heure' : 'Envoi ${formatSendTime(_at!)}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pickTime,
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.amp_stories_outlined),
            title: const Text('Publier dans ma Story'),
            subtitle: const Text('Tous tes contacts la voient pendant 24 heures'),
            value: _story,
            onChanged: (v) => setState(() => _story = v),
          ),
          const Divider(),
          Row(children: [
            Expanded(child: Text('Envoyer aussi en message privé à…', style: Theme.of(context).textTheme.titleSmall)),
            TextButton(
              onPressed: contacts.isEmpty
                  ? null
                  : () => setState(() => _selected.length == contacts.length
                      ? _selected.clear()
                      : _selected.addAll(contacts.map((c) => c.id))),
              child: Text(_selected.length == contacts.length && contacts.isNotEmpty ? 'Tout décocher' : 'Tout cocher'),
            ),
          ]),
          Text(
            '${_selected.length} contact${_selected.length > 1 ? 's' : ''} coché${_selected.length > 1 ? 's' : ''}'
            '${remaining != null ? ' · encore $remaining possible${remaining > 1 ? 's' : ''} ce jour-là' : ''}. '
            'Pour ne pas déranger, une annonce peut toucher ${_limits?['recipientsPerDay'] ?? 200} personnes par jour, '
            'et chacun peut couper tes annonces.',
            style: TextStyle(fontSize: 12.5, color: over ? cs.error : cs.onSurfaceVariant),
          ),
          if (contacts.isEmpty)
            const Padding(padding: EdgeInsets.all(16), child: Text('Tu n’as pas encore de discussion privée avec un contact.')),
          for (final c in contacts)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _selected.contains(c.id),
              onChanged: (v) => setState(() => v == true ? _selected.add(c.id) : _selected.remove(c.id)),
              secondary: Avatar(c.title(state.myId!), userId: c.other(state.myId!)?.id, radius: 18),
              title: Text(c.title(state.myId!)),
            ),
        ]),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (_busy != null) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 6),
              Text(_busy!, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 6),
            ],
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _busy != null || over ? null : _submit,
                icon: const Icon(Icons.schedule_send_outlined),
                label: const Text('Programmer l’annonce'),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
