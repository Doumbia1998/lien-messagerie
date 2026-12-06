import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/image_utils.dart';
import 'beta_notice.dart';
import 'chat_screen.dart';
import 'scope.dart';

// ---------------------------------------------------------------------------
// Images du catalogue (mises en cache par version).
// ---------------------------------------------------------------------------
final _imgCache = <String, Uint8List>{};

class CatalogImage extends StatefulWidget {
  final Map<String, dynamic> item;
  final double? size;
  const CatalogImage(this.item, {super.key, this.size});
  @override
  State<CatalogImage> createState() => _CatalogImageState();
}

class _CatalogImageState extends State<CatalogImage> {
  Uint8List? _bytes;
  String? _key;

  void _load() {
    final ver = widget.item['imageVer'];
    if (ver == null) return;
    final key = '${widget.item['id']}@$ver';
    if (key == _key) return;
    _key = key;
    _bytes = _imgCache[key];
    if (_bytes != null) return;
    AppScope.read(context).api!.getBytes('/api/business/catalog/${widget.item['id']}/image?v=$ver').then((b) {
      _imgCache[key] = b;
      if (mounted && _key == key) setState(() => _bytes = b);
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    _load();
    final cs = Theme.of(context).colorScheme;
    final child = _bytes != null
        ? Image.memory(_bytes!, fit: BoxFit.cover)
        : Container(color: cs.surfaceContainerHighest, child: Icon(Icons.shopping_bag_outlined, color: cs.onSurfaceVariant));
    return SizedBox(width: widget.size, height: widget.size, child: child);
  }
}

// ---------------------------------------------------------------------------
// Mon compte Business (onglet Outils).
// ---------------------------------------------------------------------------
class MyBusinessScreen extends StatefulWidget {
  const MyBusinessScreen({super.key});
  @override
  State<MyBusinessScreen> createState() => _MyBusinessScreenState();
}

class _MyBusinessScreenState extends State<MyBusinessScreen> {
  bool _loading = true;
  Map<String, dynamic>? _profile;
  List<Map<String, dynamic>> _catalog = [];
  String? _payment;
  bool _paymentsOpen = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = AppScope.read(context).api!;
    try {
      final r = await api.get('/api/business/me');
      final info = await api.get('/api/business/info');
      if (!mounted) return;
      setState(() {
        _profile = r['profile'] == null ? null : Map<String, dynamic>.from(r['profile']);
        _catalog = [for (final i in r['catalog'] as List) Map<String, dynamic>.from(i)];
        _payment = info['payment'] as String?;
        // Fermé tant que le serveur ne dit pas explicitement que les paiements sont ouverts.
        _paymentsOpen = info['paymentsOpen'] == true;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showError(context, e);
      }
    }
  }

  Future<void> _editProfile() async {
    final saved = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(builder: (_) => _BusinessForm(initial: _profile)));
    if (saved != null) await _load();
  }

  Future<void> _editItem([Map<String, dynamic>? item]) async {
    final changed = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => _ItemForm(item: item)));
    if (changed == true) await _load();
  }

  Future<void> _leave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Repasser en compte personnel ?'),
        content: const Text('Ton profil professionnel, ton badge et ton catalogue seront supprimés. Tes discussions sont conservées.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Supprimer le profil')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).api!.delete('/api/business/me');
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = _profile;
    return Scaffold(
      appBar: AppBar(title: const Text('Compte Business')),
      floatingActionButton: p == null
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _editItem(), icon: const Icon(Icons.add), label: const Text('Ajouter un article')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : p == null
              ? _intro(cs)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
                    _statusCard(cs, p),
                    if (!_paymentsOpen && p['status'] != 'active')
                      const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: BetaNotice()),
                    ListTile(
                      leading: Avatar(p['name'] as String, userId: AppScope.of(context).myId),
                      title: NameWithBadge(p['name'] as String,
                          verified: p['verified'] == true, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text([p['category'], p['address']].whereType<String>().join(' · ').ifEmpty('Profil professionnel')),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: _editProfile,
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text('Le logo est ta photo de profil (onglet Outils).', style: TextStyle(fontSize: 12)),
                    ),
                    const Divider(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Text('Catalogue (${_catalog.length})', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700)),
                    ),
                    if (_catalog.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                            'Ajoute tes produits ou services avec une photo et un prix. Tes clients les verront depuis la discussion.',
                            style: TextStyle(color: cs.onSurfaceVariant)),
                      ),
                    for (final it in _catalog)
                      ListTile(
                        leading: ClipRRect(borderRadius: BorderRadius.circular(8), child: CatalogImage(it, size: 52)),
                        title: Text(it['name'] as String),
                        subtitle: Text([it['price'], it['description']].whereType<String>().join(' · '),
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                        onTap: () => _editItem(it),
                      ),
                    const Divider(),
                    ListTile(
                      leading: Icon(Icons.person_outline, color: cs.error),
                      title: Text('Repasser en compte personnel', style: TextStyle(color: cs.error)),
                      onTap: _leave,
                    ),
                  ]),
                ),
    );
  }

  Widget _intro(ColorScheme cs) => ListView(padding: const EdgeInsets.all(20), children: [
        Icon(Icons.storefront_outlined, size: 64, color: cs.primary),
        const SizedBox(height: 12),
        Text('Passe en compte Business', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        const _Benefit(Icons.verified, 'Badge ✓ « Compte vérifié » à côté de ton nom'),
        const _Benefit(Icons.badge_outlined, 'Profil pro : catégorie, description, adresse, horaires, contacts'),
        const _Benefit(Icons.grid_view_rounded, 'Catalogue de produits avec photos et prix, visible par tes clients'),
        const _Benefit(Icons.search, 'Présence dans la liste des entreprises d’Axis Free'),
        const _Benefit(Icons.lock_outline, 'Tes discussions restent chiffrées de bout en bout'),
        if (!_paymentsOpen) ...[
          const SizedBox(height: 12),
          const BetaNotice(
              extra: 'Tu peux déjà préparer ton profil et ton catalogue. L’activation du badge sera proposée après la bêta.'),
        ],
        const SizedBox(height: 20),
        FilledButton.icon(onPressed: _editProfile, icon: const Icon(Icons.arrow_forward), label: const Text('Créer mon profil Business')),
      ]);

  Widget _statusCard(ColorScheme cs, Map<String, dynamic> p) {
    final status = p['status'] as String;
    final (icon, color, title, body) = switch (status) {
      'active' => (Icons.verified, Colors.green, 'Compte vérifié', 'Ton badge ✓ et ton catalogue sont visibles par tous les utilisateurs.'),
      'suspended' => (Icons.pause_circle_outline, cs.error, 'Compte suspendu', 'Contacte le propriétaire du serveur pour le réactiver.'),
      _ => (
          Icons.hourglass_top,
          Colors.orange,
          'En attente d’activation',
          !_paymentsOpen
              ? 'Ton profil est enregistré. L’activation payante sera proposée à la fin de la bêta : aucun paiement n’est demandé pour l’instant.'
              : _payment == null || _payment!.isEmpty
              ? 'Le propriétaire du serveur activera ton compte après le paiement. Contacte-le pour les modalités.'
              : 'Pour activer ton compte :\n$_payment\n\nLe propriétaire l’active dès réception du paiement.',
        ),
    };
    return Card(
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 4),
              SelectableText(body),
            ]),
          ),
        ]),
      ),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

class _Benefit extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Benefit(this.icon, this.text);
  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
        title: Text(text),
      );
}

class _BusinessForm extends StatefulWidget {
  final Map<String, dynamic>? initial;
  const _BusinessForm({this.initial});
  @override
  State<_BusinessForm> createState() => _BusinessFormState();
}

class _BusinessFormState extends State<_BusinessForm> {
  static const _fields = [
    ('name', 'Nom de l’entreprise *', Icons.storefront_outlined, 1),
    ('category', 'Catégorie (ex. Boutique, Restaurant, Services)', Icons.category_outlined, 1),
    ('description', 'Description', Icons.notes, 4),
    ('address', 'Adresse', Icons.place_outlined, 2),
    ('hours', 'Horaires (ex. Lun-Sam 8h-20h)', Icons.schedule, 2),
    ('phone', 'Téléphone professionnel', Icons.phone_outlined, 1),
    ('website', 'Site web ou page', Icons.public, 1),
  ];
  late final Map<String, TextEditingController> _c = {
    for (final f in _fields) f.$1: TextEditingController(text: widget.initial?[f.$1] as String? ?? ''),
  };
  bool _saving = false;

  Future<void> _save() async {
    if (_c['name']!.text.trim().length < 2) {
      showError(context, 'Indique le nom de l’entreprise.');
      return;
    }
    setState(() => _saving = true);
    try {
      final r = await AppScope.read(context).api!.putJson('/api/business/me', {for (final e in _c.entries) e.key: e.value.text.trim()});
      if (mounted) Navigator.pop(context, Map<String, dynamic>.from(r));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.initial == null ? 'Profil Business' : 'Modifier le profil'),
          actions: [TextButton(onPressed: _saving ? null : _save, child: const Text('Enregistrer'))],
        ),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          for (final f in _fields)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                controller: _c[f.$1],
                minLines: 1,
                maxLines: f.$4,
                keyboardType: f.$1 == 'phone' ? TextInputType.phone : (f.$1 == 'website' ? TextInputType.url : TextInputType.text),
                decoration: InputDecoration(labelText: f.$2, prefixIcon: Icon(f.$3), border: const OutlineInputBorder()),
              ),
            ),
          FilledButton(onPressed: _saving ? null : _save, child: const Text('Enregistrer')),
        ]),
      );
}

class _ItemForm extends StatefulWidget {
  final Map<String, dynamic>? item;
  const _ItemForm({this.item});
  @override
  State<_ItemForm> createState() => _ItemFormState();
}

class _ItemFormState extends State<_ItemForm> {
  late final _name = TextEditingController(text: widget.item?['name'] as String? ?? '');
  late final _price = TextEditingController(text: widget.item?['price'] as String? ?? '');
  late final _desc = TextEditingController(text: widget.item?['description'] as String? ?? '');
  Uint8List? _image;
  bool _saving = false;

  Future<void> _pick() async {
    final picked = await FilePicker.pickFiles(type: FileType.image);
    if (picked.isEmpty) return;
    try {
      final b = await squareThumbnail(await picked.first.readAsBytes(), size: 400);
      setState(() => _image = b);
    } catch (e) {
      if (mounted) showError(context, 'Image illisible : $e');
    }
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      showError(context, 'Indique le nom de l’article.');
      return;
    }
    setState(() => _saving = true);
    final api = AppScope.read(context).api!;
    try {
      final body = {'name': _name.text.trim(), 'price': _price.text.trim(), 'description': _desc.text.trim()};
      final r = widget.item == null
          ? await api.post('/api/business/me/catalog', body)
          : await api.putJson('/api/business/me/catalog/${widget.item!['id']}', body);
      if (_image != null) await api.putBytes('/api/business/me/catalog/${r['id']}/image', _image!, 'image/png');
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    try {
      await AppScope.read(context).api!.delete('/api/business/me/catalog/${widget.item!['id']}');
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.item == null ? 'Nouvel article' : 'Modifier l’article'),
        actions: [
          if (widget.item != null) IconButton(tooltip: 'Supprimer', icon: Icon(Icons.delete_outline, color: cs.error), onPressed: _delete),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Center(
          child: InkWell(
            onTap: _pick,
            borderRadius: BorderRadius.circular(16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox.square(
                dimension: 180,
                child: _image != null
                    ? Image.memory(_image!, fit: BoxFit.cover)
                    : widget.item?['imageVer'] != null
                        ? CatalogImage(widget.item!)
                        : Container(
                            color: cs.surfaceContainerHighest,
                            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                              Icon(Icons.add_a_photo_outlined, size: 40, color: cs.onSurfaceVariant),
                              const SizedBox(height: 6),
                              const Text('Ajouter une photo'),
                            ]),
                          ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Nom *', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: _price, decoration: const InputDecoration(labelText: 'Prix (ex. 15 000 FCFA)', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(
            controller: _desc,
            minLines: 2,
            maxLines: 5,
            decoration: const InputDecoration(labelText: 'Description', border: OutlineInputBorder())),
        const SizedBox(height: 16),
        FilledButton(onPressed: _saving ? null : _save, child: const Text('Enregistrer')),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Profil public d'une entreprise (depuis la discussion ou la liste).
// ---------------------------------------------------------------------------
class BusinessProfileScreen extends StatefulWidget {
  final String userId;
  final String username;
  final String? fromChatId; // ouvert depuis cette discussion : on y revient
  const BusinessProfileScreen({super.key, required this.userId, required this.username, this.fromChatId});
  @override
  State<BusinessProfileScreen> createState() => _BusinessProfileScreenState();
}

class _BusinessProfileScreenState extends State<BusinessProfileScreen> {
  Future<Map<String, dynamic>>? _data;

  @override
  void initState() {
    super.initState();
    _data = AppScope.read(context).api!.get('/api/business/${widget.userId}').then((r) => Map<String, dynamic>.from(r));
  }

  Future<void> _openChat({String? text}) async {
    final state = AppScope.read(context);
    try {
      final c = await state.directWith(widget.userId, widget.username);
      if (text != null) await state.sendText(c.id, text);
      if (!mounted) return;
      // Revient à la discussion si on en vient, sinon l'ouvre.
      if (widget.fromChatId == c.id) {
        Navigator.pop(context);
      } else {
        Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ChatScreen(convId: c.id)));
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _showItem(Map<String, dynamic> it) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (it['imageVer'] != null)
              ClipRRect(borderRadius: BorderRadius.circular(16), child: AspectRatio(aspectRatio: 1, child: CatalogImage(it))),
            const SizedBox(height: 12),
            Text(it['name'] as String, style: Theme.of(ctx).textTheme.titleLarge),
            if (it['price'] != null)
              Text(it['price'] as String,
                  style: TextStyle(color: Theme.of(ctx).colorScheme.primary, fontWeight: FontWeight.w700, fontSize: 16)),
            if (it['description'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(it['description'] as String)),
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.chat_outlined),
              label: const Text('Je suis intéressé(e)'),
              onPressed: () {
                Navigator.pop(ctx);
                _openChat(text: 'Bonjour, je suis intéressé(e) par : ${it['name']}${it['price'] != null ? ' (${it['price']})' : ''}');
              },
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mine = widget.userId == AppScope.of(context).myId;
    return Scaffold(
      appBar: AppBar(title: const Text('Profil Business')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _data,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: Text('Ce compte n’est pas (ou plus) un compte Business vérifié.', style: TextStyle(color: cs.onSurfaceVariant)));
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final p = Map<String, dynamic>.from(snap.data!['profile']);
          final items = [for (final i in snap.data!['catalog'] as List) Map<String, dynamic>.from(i)];
          String? s(String k) => p[k] as String?;
          return CustomScrollView(slivers: [
            SliverToBoxAdapter(
              child: Column(children: [
                const SizedBox(height: 12),
                Avatar(s('name')!, userId: widget.userId, radius: 44),
                const SizedBox(height: 10),
                NameWithBadge(s('name')!, verified: p['verified'] == true, style: Theme.of(context).textTheme.titleLarge),
                if (s('category') != null) Text(s('category')!, style: TextStyle(color: cs.onSurfaceVariant)),
                if (p['verified'] == true)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('Compte Business vérifié', style: TextStyle(color: cs.primary, fontSize: 12)),
                  ),
                if (!mine)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child:
                        FilledButton.icon(onPressed: () => _openChat(), icon: const Icon(Icons.chat_outlined), label: const Text('Écrire')),
                  ),
                if (s('description') != null)
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Text(s('description')!, textAlign: TextAlign.center)),
                const SizedBox(height: 8),
                if (s('address') != null) ListTile(leading: const Icon(Icons.place_outlined), title: Text(s('address')!)),
                if (s('hours') != null) ListTile(leading: const Icon(Icons.schedule), title: Text(s('hours')!)),
                if (s('phone') != null)
                  ListTile(
                    leading: const Icon(Icons.phone_outlined),
                    title: Text(s('phone')!),
                    onTap: () => launchUrl(Uri(scheme: 'tel', path: s('phone')!.replaceAll(' ', ''))),
                  ),
                if (s('website') != null)
                  ListTile(
                    leading: const Icon(Icons.public),
                    title: Text(s('website')!),
                    onTap: () {
                      final w = s('website')!;
                      launchUrl(Uri.parse(w.startsWith('http') ? w : 'https://$w'), mode: LaunchMode.externalApplication);
                    },
                  ),
                const Divider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Catalogue (${items.length})', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700)),
                  ),
                ),
                if (items.isEmpty)
                  Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('Pas encore d’articles.', style: TextStyle(color: cs.onSurfaceVariant))),
              ]),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 200, mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 0.78),
                itemCount: items.length,
                itemBuilder: (_, i) {
                  final it = items[i];
                  return InkWell(
                    onTap: () => _showItem(it),
                    borderRadius: BorderRadius.circular(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(12), child: SizedBox.expand(child: CatalogImage(it)))),
                      const SizedBox(height: 6),
                      Text(it['name'] as String,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (it['price'] != null) Text(it['price'] as String, style: TextStyle(color: cs.primary, fontSize: 13)),
                    ]),
                  );
                },
              ),
            ),
          ]);
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Liste des entreprises vérifiées.
// ---------------------------------------------------------------------------
class BusinessDirectoryScreen extends StatefulWidget {
  const BusinessDirectoryScreen({super.key});
  @override
  State<BusinessDirectoryScreen> createState() => _BusinessDirectoryScreenState();
}

class _BusinessDirectoryScreenState extends State<BusinessDirectoryScreen> {
  Future<List<Map<String, dynamic>>>? _list;

  void _search(String q) {
    final api = AppScope.read(context).api!;
    final state = AppScope.read(context);
    setState(() => _list = api.get('/api/businesses?q=${Uri.encodeQueryComponent(q.trim())}').then((r) {
          final list = [for (final b in r as List) Map<String, dynamic>.from(b)];
          for (final b in list) {
            state.avatarVers.putIfAbsent(b['userId'] as String, () => b['avatarVer'] as int?); // logos des entreprises
          }
          return list;
        }));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _search(''));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Entreprises')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: TextField(
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'Nom ou catégorie',
              filled: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
            ),
            onChanged: _search,
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: _list,
            builder: (_, snap) {
              if (snap.hasError) return Center(child: Text('${snap.error}'));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final list = snap.data!;
              if (list.isEmpty) {
                return Center(child: Text('Aucune entreprise vérifiée pour l’instant.', style: TextStyle(color: cs.onSurfaceVariant)));
              }
              return ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final b = list[i];
                  return ListTile(
                    leading: Avatar(b['name'] as String, userId: b['userId'] as String),
                    title: NameWithBadge(b['name'] as String, verified: true, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text([b['category'], b['address']].whereType<String>().join(' · ')),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => BusinessProfileScreen(userId: b['userId'] as String, username: b['username'] as String)),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}
