// Cotisations du grin : baptêmes, mariages, décès… Un membre annonce l'événement dans le groupe,
// le collecteur coche qui a cotisé, l'appli calcule le total et le reste, et rappelle le jour J à tout le monde.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/cotisation_text.dart';
import '../state/app_state.dart';
import 'scope.dart';

int _int(Object? v) => (v as num?)?.toInt() ?? 0;
DateTime _eventAt(Map<String, dynamic> c) => DateTime.fromMillisecondsSinceEpoch(_int(c['eventAt']));

/// Liste des cotisations d'un groupe ([convId]) ou de tous mes groupes.
class CotisationsScreen extends StatefulWidget {
  final String? convId;
  const CotisationsScreen({super.key, this.convId});
  @override
  State<CotisationsScreen> createState() => _CotisationsScreenState();
}

class _CotisationsScreenState extends State<CotisationsScreen> {
  List<Map<String, dynamic>>? _items;
  Object? _error;
  int _version = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final v = AppScope.of(context).cotisationVersion;
    if (v != _version) {
      _version = v;
      _load();
    }
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    try {
      final items = widget.convId != null ? await state.groupCotisations(widget.convId!) : await state.myCotisations();
      if (mounted) {
        setState(() {
          _items = items;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _new() async {
    final state = AppScope.read(context);
    var convId = widget.convId;
    if (convId == null) {
      final groups = state.conversations.where((c) => c.isGroup).toList();
      if (groups.isEmpty) return showError(context, 'Crée d’abord un groupe pour ton grin.');
      convId = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('Dans quel groupe ?', style: TextStyle(fontWeight: FontWeight.w600))),
            for (final g in groups)
              ListTile(
                leading: Avatar(g.title(state.myId!), group: true),
                title: Text(g.title(state.myId!)),
                subtitle: Text('${g.members.length} membres'),
                onTap: () => Navigator.pop(ctx, g.id),
              ),
          ]),
        ),
      );
      if (convId == null || !mounted) return;
    }
    final created = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(builder: (_) => CotisationFormScreen(convId: convId!)));
    if (created != null && mounted) {
      await _load();
      if (!mounted) return;
      Navigator.push(context, MaterialPageRoute(builder: (_) => CotisationDetailScreen(id: created['id'] as String)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final group = widget.convId != null ? state.conv(widget.convId!) : null;
    final items = _items;
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Cotisations'),
          Text(group != null ? group.title(state.myId!) : 'Baptêmes, mariages… de tous mes groupes', style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _new,
        icon: const Icon(Icons.add),
        label: const Text('Nouvelle cotisation'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _error != null && items == null
            ? ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text('Impossible de charger : $_error'))])
            : items == null
                ? const Center(child: CircularProgressIndicator())
                : items.isEmpty
                    ? ListView(padding: const EdgeInsets.all(24), children: const [_EmptyHelp()])
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                        children: [
                          for (final c in items)
                            CotisationCard(
                              c,
                              showGroup: widget.convId == null,
                              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CotisationDetailScreen(id: c['id'] as String))),
                            ),
                        ],
                      ),
      ),
    );
  }
}

class _EmptyHelp extends StatelessWidget {
  const _EmptyHelp();
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(children: [
      const SizedBox(height: 24),
      const Text('👶 💍 🕊️', style: TextStyle(fontSize: 40)),
      const SizedBox(height: 16),
      Text('Aucune cotisation pour le moment', style: t.titleMedium, textAlign: TextAlign.center),
      const SizedBox(height: 8),
      Text(
        'Quand la femme d’un membre accouche, ou qu’un membre se marie, touche « Nouvelle cotisation ». '
        'Tout le groupe est prévenu, tu coches qui a cotisé, et chacun reçoit un rappel la veille et le jour de l’événement.',
        style: t.bodyMedium,
        textAlign: TextAlign.center,
      ),
    ]);
  }
}

/// Carte résumé : événement, date, progression, ma situation.
class CotisationCard extends StatelessWidget {
  final Map<String, dynamic> c;
  final bool showGroup;
  final VoidCallback? onTap;
  const CotisationCard(this.c, {super.key, this.showGroup = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final at = _eventAt(c);
    final paid = _int(c['paidCount']), expected = _int(c['expectedCount']);
    final status = c['status'] as String?;
    final past = at.isBefore(DateTime.now());
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: cs.secondaryContainer,
                child: Text(cotisationEmoji(c['kind'] as String?), style: const TextStyle(fontSize: 22)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${c['title']}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('${formatEventDate(at)} · ${eventCountdown(at)}', style: t.bodySmall),
                  if (showGroup && c['groupName'] != null) Text('Groupe : ${c['groupName']}', style: t.bodySmall),
                ]),
              ),
              if (status == 'closed') const Chip(label: Text('Clôturée'), visualDensity: VisualDensity.compact)
              else if (past) const Chip(label: Text('Passée'), visualDensity: VisualDensity.compact),
            ]),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: expected == 0 ? 0 : paid / expected, minHeight: 8),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text('$paid sur $expected ont cotisé · ${formatFcfa(_int(c['total']))}', style: t.bodyMedium)),
              _MyStatus(c),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _MyStatus extends StatelessWidget {
  final Map<String, dynamic> c;
  const _MyStatus(this.c);
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final me = Map<String, dynamic>.from(c['me'] as Map? ?? {});
    final (String text, Color bg, Color fg) = me['due'] != true
        ? ('Pour toi 🎁', cs.tertiaryContainer, cs.onTertiaryContainer)
        : me['paid'] == true
            ? ('Cotisé ✓', Colors.green.withValues(alpha: 0.18), Colors.green.shade800)
            : (c['amount'] != null ? 'À cotiser : ${formatFcfa(c['amount'] as num)}' : 'À cotiser', cs.errorContainer, cs.onErrorContainer);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(text, style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 12.5)),
    );
  }
}

/// Annoncer (ou modifier) une cotisation.
class CotisationFormScreen extends StatefulWidget {
  final String convId;
  final Map<String, dynamic>? existing;
  const CotisationFormScreen({super.key, required this.convId, this.existing});
  @override
  State<CotisationFormScreen> createState() => _CotisationFormScreenState();
}

class _CotisationFormScreenState extends State<CotisationFormScreen> {
  String _kind = 'bapteme';
  String? _beneficiary; // id d'un membre ; null = nom libre
  final _beneficiaryName = TextEditingController();
  String? _collector;
  DateTime? _at;
  final _title = TextEditingController();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  bool _titleEdited = false;
  bool _announce = true;
  bool _busy = false;

  bool get _editing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _kind = e['kind'] as String? ?? 'autre';
      _beneficiary = (e['beneficiary'] as Map?)?['id'] as String?;
      _collector = (e['collector'] as Map?)?['id'] as String?;
      _at = _eventAt(e);
      _title.text = '${e['title']}';
      _titleEdited = true;
      if (e['amount'] != null) _amount.text = '${e['amount']}';
      _note.text = (e['note'] as String?) ?? '';
    }
  }

  @override
  void dispose() {
    for (final c in [_beneficiaryName, _title, _amount, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  String _suggestTitle(Conversation c) {
    final who = _beneficiary != null ? c.members.where((m) => m.id == _beneficiary).firstOrNull?.name : _beneficiaryName.text.trim();
    final name = (who == null || who.isEmpty) ? '' : who;
    return switch (_kind) {
      'bapteme' => name.isEmpty ? 'Baptême' : 'Baptême chez $name',
      'mariage' => name.isEmpty ? 'Mariage' : 'Mariage de $name',
      'deces' => name.isEmpty ? 'Décès' : 'Décès : soutien à $name',
      _ => name.isEmpty ? 'Événement' : 'Événement pour $name',
    };
  }

  void _refreshTitle(Conversation c) {
    if (!_titleEdited) _title.text = _suggestTitle(c);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final init = _at ?? DateTime(now.year, now.month, now.day + 7, 10);
    final d = await showDatePicker(
      context: context,
      initialDate: init.isBefore(now) ? now : init,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
      helpText: 'Jour de l’événement',
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: init.hour, minute: init.minute), helpText: 'Heure de l’événement');
    if (!mounted) return;
    setState(() => _at = DateTime(d.year, d.month, d.day, t?.hour ?? 10, t?.minute ?? 0));
  }

  Future<void> _save(Conversation c) async {
    final state = AppScope.read(context);
    if (_at == null) return showError(context, 'Choisis le jour de l’événement.');
    if (!_editing && _beneficiary == null && _beneficiaryName.text.trim().isEmpty) {
      return showError(context, 'Choisis pour qui est la cotisation.');
    }
    final amountText = _amount.text.replaceAll(RegExp(r'\D'), '');
    final amount = amountText.isEmpty ? null : int.parse(amountText);
    if (amount == 0) return showError(context, 'Le montant doit être plus grand que 0, ou laisse vide pour une cotisation libre.');
    setState(() => _busy = true);
    try {
      final body = <String, dynamic>{
        'title': _title.text.trim().isEmpty ? _suggestTitle(c) : _title.text.trim(),
        'eventAt': _at!.millisecondsSinceEpoch,
        'amount': amount,
        'note': _note.text.trim(),
        'collectorId': _collector ?? state.myId,
      };
      final Map<String, dynamic> r;
      if (_editing) {
        r = await state.updateCotisation(widget.existing!['id'] as String, body);
      } else {
        r = await state.createCotisation(widget.convId, {
          ...body,
          'kind': _kind,
          if (_beneficiary != null) 'beneficiaryId': _beneficiary else 'beneficiaryName': _beneficiaryName.text.trim(),
        });
        // Message dans la discussion du groupe (chiffré comme les autres messages).
        if (_announce) {
          try {
            await state.sendText(widget.convId, cotisationAnnouncement(r));
          } catch (_) {/* la cotisation est créée : le message est un plus */}
        }
      }
      if (mounted) Navigator.pop(context, r);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = state.conv(widget.convId);
    if (c == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('Groupe introuvable')));
    final members = [...c.members]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(_editing ? 'Modifier la cotisation' : 'Nouvelle cotisation')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (!_editing) ...[
          Text('Quel événement ?', style: t.titleSmall),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final k in cotisationKinds)
              ChoiceChip(
                label: Text('${cotisationEmoji(k)}  ${cotisationKindLabel(k == 'autre' ? null : k)}'),
                selected: _kind == k,
                onSelected: (_) => setState(() {
                  _kind = k;
                  _refreshTitle(c);
                }),
              ),
          ]),
          const SizedBox(height: 20),
          Text('Pour qui ?', style: t.titleSmall),
          Text('La personne qui reçoit l’argent (par exemple le père du nouveau-né). Elle ne cotise pas.', style: t.bodySmall),
          const SizedBox(height: 8),
          DropdownButtonFormField<String?>(
            initialValue: _beneficiary,
            isExpanded: true,
            decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Bénéficiaire'),
            items: [
              for (final m in members) DropdownMenuItem(value: m.id, child: Text(m.id == state.myId ? '${m.name} (moi)' : m.name)),
              const DropdownMenuItem(value: null, child: Text('Quelqu’un hors du groupe…')),
            ],
            onChanged: (v) => setState(() {
              _beneficiary = v;
              _refreshTitle(c);
            }),
          ),
          if (_beneficiary == null) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _beneficiaryName,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Nom', hintText: 'Fatoumata Doumbia'),
              onChanged: (_) => setState(() => _refreshTitle(c)),
            ),
          ],
          const SizedBox(height: 20),
        ],
        TextField(
          controller: _title,
          decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Titre', hintText: 'Baptême chez Moussa'),
          onChanged: (_) => _titleEdited = true,
        ),
        const SizedBox(height: 16),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event_rounded),
          title: Text(_at == null ? 'Choisir le jour et l’heure' : formatEventDate(_at!)),
          subtitle: Text(_at == null ? 'Tout le monde recevra un rappel la veille et le jour même' : eventCountdown(_at!)),
          trailing: const Icon(Icons.edit_calendar_outlined),
          onTap: _pickDate,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _amount,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            labelText: 'Montant par personne (FCFA)',
            hintText: '5000',
            helperText: 'Laisse vide si chacun donne ce qu’il veut',
            suffixText: 'F',
          ),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          initialValue: _collector ?? state.myId,
          isExpanded: true,
          decoration: const InputDecoration(
              border: OutlineInputBorder(), labelText: 'Qui ramasse l’argent ?', helperText: 'Il coche qui a cotisé'),
          items: [for (final m in members) DropdownMenuItem(value: m.id, child: Text(m.id == state.myId ? '${m.name} (moi)' : m.name))],
          onChanged: (v) => setState(() => _collector = v),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _note,
          maxLines: 3,
          minLines: 1,
          decoration: const InputDecoration(
              border: OutlineInputBorder(), labelText: 'Note (facultatif)', hintText: 'Lieu, numéro Orange Money du collecteur…'),
        ),
        if (!_editing)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _announce,
            onChanged: (v) => setState(() => _announce = v),
            title: const Text('Annoncer aussi dans la discussion du groupe'),
          ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : () => _save(c),
          icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.campaign_outlined),
          label: Text(_editing ? 'Enregistrer' : 'Prévenir le groupe'),
        ),
      ]),
    );
  }
}

/// Texte posté dans la discussion du groupe à l'annonce.
String cotisationAnnouncement(Map<String, dynamic> c) {
  final at = _eventAt(c);
  final b = StringBuffer('${cotisationEmoji(c['kind'] as String?)} ${c['title']}\n📅 ${formatEventDate(at)}\n');
  final who = (c['beneficiary'] as Map?)?['name'];
  if (who != null) b.write('🎁 Pour : $who\n');
  b.write(c['amount'] != null ? '💰 Cotisation : ${formatFcfa(c['amount'] as num)} par personne\n' : '💰 Cotisation libre\n');
  b.write('🙋 À remettre à : ${(c['collector'] as Map?)?['name']}\n');
  if ((c['note'] as String?)?.isNotEmpty == true) b.write('📝 ${c['note']}\n');
  b.write('\nDétails et qui a cotisé : menu ⋮ > Cotisations');
  return b.toString();
}

/// Point de la cotisation (qui a payé, qui reste) à partager dans le groupe.
String cotisationReport(Map<String, dynamic> c) {
  final people = List<Map<String, dynamic>>.from((c['people'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)));
  final paid = people.where((p) => p['paid'] == true).toList();
  final unpaid = people.where((p) => p['paid'] != true && p['due'] == true).toList();
  final b = StringBuffer('${cotisationEmoji(c['kind'] as String?)} ${c['title']} — point de la cotisation\n');
  b.write('📅 ${formatEventDate(_eventAt(c))}\n');
  b.write('💰 Collecté : ${formatFcfa(_int(c['total']))}');
  if (c['remaining'] != null && _int(c['remaining']) > 0) b.write(' · reste : ${formatFcfa(_int(c['remaining']))}');
  b.write('\n\n✅ Ont cotisé (${paid.length}) :\n');
  for (final p in paid) {
    b.write('• ${p['name']} : ${formatFcfa(p['amount'] as num?)}\n');
  }
  if (unpaid.isNotEmpty) {
    b.write('\n⏳ Pas encore (${unpaid.length}) :\n');
    for (final p in unpaid) {
      b.write('• ${p['name']}\n');
    }
  }
  return b.toString().trimRight();
}

/// Fiche d'une cotisation : calculs, qui a cotisé, actions du collecteur.
class CotisationDetailScreen extends StatefulWidget {
  final String id;
  const CotisationDetailScreen({super.key, required this.id});
  @override
  State<CotisationDetailScreen> createState() => _CotisationDetailScreenState();
}

class _CotisationDetailScreenState extends State<CotisationDetailScreen> {
  Map<String, dynamic>? _c;
  Object? _error;
  int _version = -1;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final v = AppScope.of(context).cotisationVersion;
    if (v != _version) {
      _version = v;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final c = await AppScope.read(context).cotisation(widget.id);
      if (mounted) {
        setState(() {
          _c = c;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(Future<Map<String, dynamic>?> Function() f, {String? done}) async {
    setState(() => _busy = true);
    try {
      final r = await f();
      if (!mounted) return;
      if (r != null) setState(() => _c = r);
      if (done != null) showError(context, done);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _tapPerson(Map<String, dynamic> p) async {
    final c = _c!;
    if (c['canManage'] != true || c['status'] == 'cancelled') return;
    final state = AppScope.read(context);
    final ctrl = TextEditingController(text: '${p['amount'] ?? c['amount'] ?? ''}');
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${p['name']}'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(p['paid'] == true ? 'A cotisé. Tu peux corriger le montant.' : 'Combien a-t-il (elle) donné ?'),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Montant', suffixText: 'F'),
          ),
        ]),
        actions: [
          if (p['paid'] == true)
            TextButton(onPressed: () => Navigator.pop(ctx, 'remove'), child: const Text('Pas encore payé')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'paid'), child: const Text('A cotisé ✓')),
        ],
      ),
    );
    final amount = int.tryParse(ctrl.text) ?? 0;
    ctrl.dispose();
    if (action == 'remove') {
      await _run(() => state.unmarkCotisationPaid(widget.id, p['id'] as String));
    } else if (action == 'paid') {
      if (amount <= 0) return mounted ? showError(context, 'Indique le montant reçu.') : null;
      await _run(() => state.markCotisationPaid(widget.id, p['id'] as String, amount));
    }
  }

  Future<void> _menu(String v) async {
    final state = AppScope.read(context);
    final c = _c!;
    switch (v) {
      case 'remind':
        await _remind();
      case 'share':
        await _run(() async {
          await state.sendText(c['convId'] as String, cotisationReport(c));
          return null;
        }, done: 'Point envoyé dans la discussion du groupe.');
      case 'edit':
        final r = await Navigator.push<Map<String, dynamic>>(
            context, MaterialPageRoute(builder: (_) => CotisationFormScreen(convId: c['convId'] as String, existing: c)));
        if (r != null && mounted) setState(() => _c = r);
      case 'close':
        await _run(() => state.closeCotisation(widget.id), done: 'Cotisation clôturée.');
      case 'reopen':
        await _run(() => state.closeCotisation(widget.id, reopen: true));
      case 'cancel':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Annuler cette cotisation ?'),
            content: const Text('Le groupe sera prévenu et il n’y aura plus de rappels.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Non')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Oui, annuler')),
            ],
          ),
        );
        if (ok != true || !mounted) return;
        try {
          await state.cancelCotisation(widget.id);
          if (mounted) Navigator.pop(context);
        } catch (e) {
          if (mounted) showError(context, e);
        }
    }
  }

  Future<void> _remind() async {
    final state = AppScope.read(context);
    setState(() => _busy = true);
    try {
      final n = await state.remindCotisation(widget.id);
      if (mounted) showError(context, n == 0 ? 'Tout le monde a déjà cotisé 🎉' : 'Rappel envoyé à $n personne${n > 1 ? 's' : ''}.');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Cotisation')),
        body: Center(child: _error != null ? Padding(padding: const EdgeInsets.all(24), child: Text('$_error')) : const CircularProgressIndicator()),
      );
    }
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final at = _eventAt(c);
    final manage = c['canManage'] == true;
    final open = c['status'] == 'open';
    final people = List<Map<String, dynamic>>.from((c['people'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)));
    final unpaid = _int(c['unpaidCount']);
    final me = Map<String, dynamic>.from(c['me'] as Map? ?? {});
    return Scaffold(
      appBar: AppBar(
        title: Text(cotisationKindLabel(c['kind'] as String?)),
        actions: [
          PopupMenuButton<String>(
            onSelected: _menu,
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'share', child: Text('Envoyer le point dans le groupe')),
              if (manage && open) ...[
                const PopupMenuItem(value: 'edit', child: Text('Modifier (date, montant…)')),
                const PopupMenuItem(value: 'close', child: Text('Clôturer (argent remis)')),
              ],
              if (manage && c['status'] == 'closed') const PopupMenuItem(value: 'reopen', child: Text('Rouvrir')),
              if (manage && c['status'] != 'cancelled') const PopupMenuItem(value: 'cancel', child: Text('Annuler l’événement')),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Row(children: [
            CircleAvatar(
              radius: 30,
              backgroundColor: cs.secondaryContainer,
              child: Text(cotisationEmoji(c['kind'] as String?), style: const TextStyle(fontSize: 30)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${c['title']}', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                if (c['groupName'] != null) Text('Groupe : ${c['groupName']}', style: t.bodySmall),
              ]),
            ),
          ]),
          const SizedBox(height: 16),
          _InfoLine(Icons.event_rounded, formatEventDate(at), eventCountdown(at)),
          _InfoLine(Icons.card_giftcard_rounded, 'Pour : ${(c['beneficiary'] as Map?)?['name'] ?? '—'}', null),
          _InfoLine(Icons.payments_outlined,
              c['amount'] != null ? '${formatFcfa(c['amount'] as num)} par personne' : 'Cotisation libre', 'À remettre à ${(c['collector'] as Map?)?['name']}'),
          if ((c['note'] as String?)?.isNotEmpty == true) _InfoLine(Icons.sticky_note_2_outlined, '${c['note']}', null),
          if (c['status'] == 'closed') _InfoLine(Icons.lock_outline, 'Cotisation clôturée', 'L’argent a été remis'),
          if (c['status'] == 'cancelled') _InfoLine(Icons.cancel_outlined, 'Événement annulé', null),
          const SizedBox(height: 12),
          Card(
            color: cs.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(children: [
                _Stat('Collecté', formatFcfa(_int(c['total'])), cs.onPrimaryContainer),
                if (c['remaining'] != null) _Stat('Reste à collecter', formatFcfa(_int(c['remaining'])), cs.onPrimaryContainer),
                _Stat('Ont cotisé', '${c['paidCount']} / ${c['expectedCount']}', cs.onPrimaryContainer),
              ]),
            ),
          ),
          if (me['due'] == true) ...[
            const SizedBox(height: 8),
            Text(
              me['paid'] == true
                  ? 'Ta cotisation de ${formatFcfa(me['amount'] as num?)} est notée ✓'
                  : 'Tu n’as pas encore cotisé. Remets ta part à ${(c['collector'] as Map?)?['name']} : il (elle) la cochera ici.',
              style: t.bodyMedium?.copyWith(color: me['paid'] == true ? Colors.green.shade700 : cs.error, fontWeight: FontWeight.w600),
            ),
          ],
          if (manage && open && unpaid > 0) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _busy ? null : _remind,
              icon: const Icon(Icons.notifications_active_outlined),
              label: Text('Rappeler les $unpaid qui n’ont pas cotisé'),
            ),
          ],
          const SizedBox(height: 20),
          Text('Membres', style: t.titleMedium),
          if (manage && c['status'] != 'cancelled')
            Text('Touche un membre pour noter sa cotisation.', style: t.bodySmall),
          const SizedBox(height: 4),
          for (final p in people)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Avatar('${p['name']}', userId: p['id'] as String?),
              title: Text('${p['name']}'),
              subtitle: Text(p['paid'] == true
                  ? '${formatFcfa(p['amount'] as num?)}${p['markedBy'] != null ? ' · noté par ${p['markedBy']}' : ''}'
                  : p['due'] == true
                      ? 'Pas encore cotisé'
                      : 'Bénéficiaire'),
              trailing: p['paid'] == true
                  ? Icon(Icons.check_circle_rounded, color: Colors.green.shade600)
                  : p['due'] == true
                      ? Icon(Icons.hourglass_empty_rounded, color: cs.outline)
                      : const Text('🎁', style: TextStyle(fontSize: 20)),
              onTap: manage ? () => _tapPerson(p) : null,
            ),
        ]),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? sub;
  const _InfoLine(this.icon, this.title, this.sub);
  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        leading: Icon(icon),
        title: Text(title, style: Theme.of(context).textTheme.bodyLarge),
        subtitle: sub != null ? Text(sub!) : null,
      );
}

class _Stat extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _Stat(this.label, this.value, this.color);
  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(children: [
          Text(value, style: TextStyle(color: color, fontSize: 18, fontWeight: FontWeight.w800), textAlign: TextAlign.center),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(color: color, fontSize: 12), textAlign: TextAlign.center),
        ]),
      );
}
