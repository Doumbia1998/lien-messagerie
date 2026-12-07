// Axis Store (bêta) : boutique intégrée à Axis Free.
// Vitrine par catégories, fiches produit, panier, boutiques avec avis et bouton « Signaler »,
// espace vendeur (« Ma boutique ») et suivi des commandes.
// Le paiement (Orange Money, Moov Money, Wave) passe par le propriétaire du serveur et reste fermé
// pendant la bêta : l'offre affiche alors « Pas disponible pour le moment ».
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart' show brandAccent;
import '../services/image_utils.dart';
import 'chat_screen.dart';
import 'scope.dart';

/// Nom affiché partout dans l'appli.
const storeName = 'Axis Store';

/// Prix en francs CFA : 2000 → « 2 000 CFA ».
String formatCfa(num amount) {
  final digits = amount.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) b.write(' ');
    b.write(digits[i]);
  }
  return '$b CFA';
}

Map<String, dynamic> _map(Object? o) => Map<String, dynamic>.from(o as Map);
List<Map<String, dynamic>> _list(Object? o) => [for (final x in (o as List? ?? const [])) _map(x)];

/// Libellé et couleur de chaque étape d'une commande.
(String, Color) orderStatus(String s) => switch (s) {
      'awaiting_payment' => ('En attente du paiement', Colors.orange),
      'paid' => ('Payée : argent bloqué jusqu’à la réception', Colors.blue),
      'received' => ('Reçue par l’acheteur', Colors.teal),
      'released' => ('Terminée : argent reversé au vendeur', Colors.green),
      'refunded' => ('Remboursée', Colors.grey),
      'cancelled' => ('Annulée', Colors.grey),
      _ => (s, Colors.grey),
    };

IconData _catIcon(String? name) => switch (name) {
      'checkroom' => Icons.checkroom_rounded,
      'smartphone' => Icons.smartphone_rounded,
      'kitchen' => Icons.kitchen_rounded,
      'solar_power' => Icons.solar_power_rounded,
      'celebration' => Icons.celebration_rounded,
      'restaurant' => Icons.restaurant_rounded,
      'shopping_basket' => Icons.shopping_basket_rounded,
      'chair' => Icons.chair_rounded,
      'two_wheeler' => Icons.two_wheeler_rounded,
      'handyman' => Icons.handyman_rounded,
      _ => Icons.sell_rounded,
    };

// ---------------------------------------------------------------------------
// Infos d'Axis Store (catégories, paiement ouvert ou non), gardées en mémoire.
// ---------------------------------------------------------------------------
Map<String, dynamic>? _info;

Future<Map<String, dynamic>> storeInfo(BuildContext context, {bool refresh = false}) async {
  if (_info != null && !refresh) return _info!;
  _info = _map(await AppScope.read(context).api!.get('/api/store/info'));
  return _info!;
}

// ---------------------------------------------------------------------------
// Panier : produits groupés par boutique (une commande par boutique).
// ---------------------------------------------------------------------------
class StoreCart extends ChangeNotifier {
  StoreCart._();
  static final instance = StoreCart._();

  /// id du produit → (produit, quantité)
  final Map<String, (Map<String, dynamic>, int)> lines = {};

  int get count => lines.values.fold(0, (a, l) => a + l.$2);

  void add(Map<String, dynamic> p) {
    final cur = lines[p['id']];
    lines[p['id'] as String] = (p, (cur?.$2 ?? 0) + 1);
    notifyListeners();
  }

  void setQty(String id, int qty) {
    final cur = lines[id];
    if (cur == null) return;
    if (qty <= 0) {
      lines.remove(id);
    } else {
      lines[id] = (cur.$1, qty.clamp(1, 99));
    }
    notifyListeners();
  }

  void clearShop(String shopId) {
    lines.removeWhere((_, l) => l.$1['shopId'] == shopId);
    notifyListeners();
  }

  /// Lignes groupées par boutique.
  Map<String, List<(Map<String, dynamic>, int)>> get byShop {
    final m = <String, List<(Map<String, dynamic>, int)>>{};
    for (final l in lines.values) {
      m.putIfAbsent(l.$1['shopId'] as String, () => []).add(l);
    }
    return m;
  }
}

// ---------------------------------------------------------------------------
// Photos des produits (mises en cache par version).
// ---------------------------------------------------------------------------
final _imgCache = <String, Uint8List>{};

class ProductImage extends StatefulWidget {
  final Map<String, dynamic> product;

  /// Photo d'un produit pas encore publié, vue par le propriétaire du serveur.
  final bool owner;
  const ProductImage(this.product, {super.key, this.owner = false});
  @override
  State<ProductImage> createState() => _ProductImageState();
}

class _ProductImageState extends State<ProductImage> {
  Uint8List? _bytes;
  String? _key;

  void _load() {
    final ver = widget.product['imageVer'];
    if (ver == null) return;
    final id = widget.product['id'];
    final key = '$id@$ver';
    if (key == _key) return;
    _key = key;
    _bytes = _imgCache[key];
    if (_bytes != null) return;
    final state = AppScope.read(context);
    final f = widget.owner
        ? state.ownerBytes('/api/admin/store/products/$id/image?v=$ver')
        : state.api!.getBytes('/api/store/products/$id/image?v=$ver');
    f.then((b) {
      _imgCache[key] = b;
      if (mounted && _key == key) setState(() => _bytes = b);
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    _load();
    final cs = Theme.of(context).colorScheme;
    return _bytes != null
        ? Image.memory(_bytes!, fit: BoxFit.cover)
        : Container(
            color: cs.surfaceContainerHighest,
            child: Center(child: Icon(Icons.shopping_bag_outlined, color: cs.onSurfaceVariant, size: 36)),
          );
  }
}

/// Carte d'un produit : photo, étiquette « Nouveauté ! », nom et prix.
class ProductCard extends StatelessWidget {
  final Map<String, dynamic> product;
  final VoidCallback onTap;
  const ProductCard(this.product, {super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Stack(clipBehavior: Clip.none, children: [
      Card(
        margin: const EdgeInsets.only(top: 10),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: cs.outlineVariant)),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(10), child: ProductImage(product))),
              const SizedBox(height: 10),
              Text((product['name'] as String).toUpperCase(),
                  textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(letterSpacing: .3)),
              const SizedBox(height: 4),
              Text(formatCfa(product['price'] as num),
                  textAlign: TextAlign.center, style: const TextStyle(color: brandAccent, fontWeight: FontWeight.w700, fontSize: 15)),
            ]),
          ),
        ),
      ),
      if (product['isNew'] == true)
        Positioned(
          left: 6,
          top: 0,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: const BoxDecoration(
              color: Color(0xFF3DB37A),
              borderRadius: BorderRadius.only(topLeft: Radius.circular(10), topRight: Radius.circular(6), bottomRight: Radius.circular(6)),
            ),
            child: const Text('Nouveauté !', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
          ),
        ),
    ]);
  }
}

/// Bouton rond du panier, avec le nombre d'articles.
class CartButton extends StatelessWidget {
  const CartButton({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: StoreCart.instance,
        builder: (context, _) => Badge(
          isLabelVisible: StoreCart.instance.count > 0,
          label: Text('${StoreCart.instance.count}'),
          offset: const Offset(-6, 6),
          child: FloatingActionButton.large(
            heroTag: 'axis-store-cart',
            shape: const CircleBorder(),
            backgroundColor: brandAccent,
            foregroundColor: Colors.white,
            tooltip: 'Panier',
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CartScreen())),
            child: const Icon(Icons.shopping_basket_outlined, size: 36),
          ),
        ),
      );
}

/// Carte « Bêta » : le paiement n'est pas encore ouvert.
class StoreBetaBanner extends StatelessWidget {
  final String? notice;
  const StoreBetaBanner({super.key, this.notice});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: cs.secondaryContainer,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.science_outlined, color: cs.onSecondaryContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              notice ?? 'Pas disponible pour le moment : Axis Store est en version bêta. Contacte le vendeur par message.',
              style: TextStyle(color: cs.onSecondaryContainer, fontSize: 13),
            ),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Vitrine : onglets de catégories, sous-catégories, grille de produits.
// ---------------------------------------------------------------------------
class AxisStoreScreen extends StatefulWidget {
  const AxisStoreScreen({super.key});
  @override
  State<AxisStoreScreen> createState() => _AxisStoreScreenState();
}

class _AxisStoreScreenState extends State<AxisStoreScreen> with TickerProviderStateMixin {
  Map<String, dynamic>? _info;
  List<Map<String, dynamic>> _cats = [];
  TabController? _tabs;
  String? _sub;
  String _query = '';
  bool _searching = false;
  Future<List<Map<String, dynamic>>>? _products;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _loadInfo();
  }

  @override
  void dispose() {
    _tabs?.dispose();
    super.dispose();
  }

  Future<void> _loadInfo() async {
    try {
      final info = await storeInfo(context, refresh: true);
      if (!mounted) return;
      final cats = [
        {'id': '', 'name': 'Tout', 'icon': 'sell', 'subs': <String>[]},
        ..._list(info['categories']),
      ];
      _tabs?.dispose();
      _tabs = TabController(length: cats.length, vsync: this)
        ..addListener(() {
          if (_tabs!.indexIsChanging) return;
          setState(() => _sub = null);
          _reload();
        });
      setState(() {
        _info = info;
        _cats = cats;
        _error = null;
      });
      _reload();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _reload() {
    final cat = _cats.isEmpty ? '' : _cats[_tabs?.index ?? 0]['id'] as String;
    final qs = <String, String>{
      if (cat.isNotEmpty) 'category': cat,
      if (_sub != null) 'subcategory': _sub!,
      if (_query.trim().isNotEmpty) 'q': _query.trim(),
    };
    final path = '/api/store/products${qs.isEmpty ? '' : '?${Uri(queryParameters: qs).query}'}';
    setState(() => _products = AppScope.read(context).api!.get(path).then(_list));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tabs = _tabs;
    final subs = tabs == null || _cats.isEmpty ? const <String>[] : (_cats[tabs.index]['subs'] as List).cast<String>();
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(hintText: 'Rechercher un produit ou une boutique', border: InputBorder.none),
                onChanged: (v) {
                  _query = v;
                  _reload();
                },
              )
            : const Row(children: [
                Icon(Icons.storefront_rounded, color: brandAccent),
                SizedBox(width: 8),
                Text(storeName, style: TextStyle(fontWeight: FontWeight.w700)),
                SizedBox(width: 8),
                _BetaChip(),
              ]),
        actions: [
          IconButton(
            tooltip: _searching ? 'Fermer la recherche' : 'Rechercher',
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () {
              setState(() => _searching = !_searching);
              if (!_searching && _query.isNotEmpty) {
                _query = '';
                _reload();
              }
            },
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'orders') Navigator.push(context, MaterialPageRoute(builder: (_) => const MyOrdersScreen()));
              if (v == 'shop') Navigator.push(context, MaterialPageRoute(builder: (_) => const MyShopScreen()));
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'orders', child: ListTile(leading: Icon(Icons.receipt_long_outlined), title: Text('Mes commandes'))),
              PopupMenuItem(value: 'shop', child: ListTile(leading: Icon(Icons.store_outlined), title: Text('Ma boutique (vendre)'))),
            ],
          ),
        ],
        bottom: tabs == null
            ? null
            : TabBar(
                controller: tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                labelColor: brandAccent,
                indicatorColor: brandAccent,
                labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                tabs: [for (final c in _cats) Tab(text: c['name'] as String)],
              ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: const CartButton(),
      body: _error != null
          ? _ErrorView(error: _error!, onRetry: _loadInfo)
          : tabs == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: () async => _reload(),
                  child: CustomScrollView(slivers: [
                    if (_info?['paymentsOpen'] != true) SliverToBoxAdapter(child: StoreBetaBanner(notice: _info?['notice'] as String?)),
                    if (subs.isNotEmpty)
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height: 60,
                          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.fromLTRB(12, 10, 12, 4), children: [
                            for (final s in subs)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(s, style: const TextStyle(fontWeight: FontWeight.w600)),
                                  selected: _sub == s,
                                  selectedColor: brandAccent.withValues(alpha: .25),
                                  shape: const StadiumBorder(),
                                  onSelected: (on) {
                                    setState(() => _sub = on ? s : null);
                                    _reload();
                                  },
                                ),
                              ),
                          ]),
                        ),
                      ),
                    FutureBuilder<List<Map<String, dynamic>>>(
                      future: _products,
                      builder: (context, snap) {
                        if (snap.hasError) {
                          return SliverFillRemaining(hasScrollBody: false, child: _ErrorView(error: snap.error!, onRetry: _reload));
                        }
                        if (!snap.hasData) {
                          return const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()));
                        }
                        final items = snap.data!;
                        if (items.isEmpty) {
                          return SliverFillRemaining(
                            hasScrollBody: false,
                            child: Padding(
                              padding: const EdgeInsets.all(32),
                              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                                Icon(Icons.storefront_outlined, size: 56, color: cs.onSurfaceVariant),
                                const SizedBox(height: 12),
                                Text(
                                  _query.isNotEmpty ? 'Aucun produit trouvé.' : 'Pas encore de produits ici.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: cs.onSurfaceVariant),
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton.icon(
                                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyShopScreen())),
                                  icon: const Icon(Icons.add_business_outlined),
                                  label: const Text('Vendre sur Axis Store'),
                                ),
                              ]),
                            ),
                          );
                        }
                        return SliverPadding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 140),
                          sliver: SliverGrid.builder(
                            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 240, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: .68),
                            itemCount: items.length,
                            itemBuilder: (_, i) => ProductCard(items[i], onTap: () => showProduct(context, items[i])),
                          ),
                        );
                      },
                    ),
                  ]),
                ),
    );
  }
}

class _BetaChip extends StatelessWidget {
  const _BetaChip();
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: brandAccent.withValues(alpha: .2), borderRadius: BorderRadius.circular(6)),
        child: const Text('bêta', style: TextStyle(fontSize: 11, color: brandAccent, fontWeight: FontWeight.w700)),
      );
}

class _ErrorView extends StatelessWidget {
  final Object error;
  final VoidCallback onRetry;
  const _ErrorView({required this.error, required this.onRetry});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
              '$error'.contains('404')
                  ? 'Axis Store n’est pas encore installé sur ce serveur. Le propriétaire doit faire « Redeploy » dans Coolify.'
                  : '$error',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: const Text('Réessayer')),
          ]),
        ),
      );
}

// ---------------------------------------------------------------------------
// Fiche produit.
// ---------------------------------------------------------------------------
Future<void> showProduct(BuildContext context, Map<String, dynamic> p) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .85,
        maxChildSize: .95,
        builder: (ctx, scroll) => _ProductSheet(p, scroll: scroll),
      ),
    );

class _ProductSheet extends StatelessWidget {
  final Map<String, dynamic> p;
  final ScrollController scroll;
  const _ProductSheet(this.p, {required this.scroll});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mine = p['shopId'] == AppScope.of(context).myId;
    return ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
      ClipRRect(borderRadius: BorderRadius.circular(16), child: AspectRatio(aspectRatio: 1, child: ProductImage(p))),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(child: Text(p['name'] as String, style: Theme.of(context).textTheme.titleLarge)),
        if (p['isNew'] == true)
          const Chip(label: Text('Nouveauté !'), visualDensity: VisualDensity.compact, side: BorderSide(color: Color(0xFF3DB37A))),
      ]),
      Text(formatCfa(p['price'] as num), style: const TextStyle(color: brandAccent, fontWeight: FontWeight.w800, fontSize: 20)),
      if (p['subcategory'] != null) Text(p['subcategory'] as String, style: TextStyle(color: cs.onSurfaceVariant)),
      if (p['description'] != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(p['description'] as String)),
      const SizedBox(height: 8),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.storefront_outlined),
        title: Text(p['shopName'] as String? ?? 'Boutique'),
        subtitle: const Text('Voir la boutique, les avis et les autres produits'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () {
          Navigator.pop(context);
          Navigator.push(context, MaterialPageRoute(builder: (_) => ShopScreen(shopId: p['shopId'] as String)));
        },
      ),
      const SizedBox(height: 8),
      if (!mine) ...[
        FilledButton.icon(
          style:
              FilledButton.styleFrom(backgroundColor: brandAccent, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(48)),
          icon: const Icon(Icons.add_shopping_cart),
          label: const Text('Ajouter au panier'),
          onPressed: () {
            StoreCart.instance.add(p);
            Navigator.pop(context);
            showError(context, '${p['name']} ajouté au panier');
          },
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: const Icon(Icons.chat_outlined),
          label: const Text('Contacter le vendeur'),
          onPressed: () => contactSeller(context, p['shopId'] as String,
              'Bonjour, je suis intéressé(e) par « ${p['name']} » (${formatCfa(p['price'] as num)}) vu sur $storeName.'),
        ),
        TextButton.icon(
          icon: Icon(Icons.flag_outlined, color: cs.error),
          label: Text('Signaler ce produit', style: TextStyle(color: cs.error)),
          onPressed: () => reportShop(context, p['shopId'] as String, productId: p['id'] as String),
        ),
      ],
    ]);
  }
}

/// Ouvre la discussion avec le vendeur (chiffrée de bout en bout) et y envoie [text].
Future<void> contactSeller(BuildContext context, String shopId, String? text) async {
  final state = AppScope.read(context);
  final nav = Navigator.of(context);
  try {
    final shop = _map((await state.api!.get('/api/store/shops/$shopId'))['shop']);
    final c = await state.directWith(shopId, shop['username'] as String);
    if (text != null && text.isNotEmpty) await state.sendText(c.id, text);
    nav.popUntil((r) => r.isFirst || r.settings.name == 'axis-store');
    nav.push(MaterialPageRoute(builder: (_) => ChatScreen(convId: c.id)));
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<void> reportShop(BuildContext context, String shopId, {String? productId}) async {
  final reason = await askText(context,
      title: productId == null ? 'Signaler la boutique' : 'Signaler le produit',
      label: 'Qu’est-ce qui ne va pas ?',
      hint: 'Ex. arnaque, produit interdit, prix trompeur',
      action: 'Signaler');
  if (reason == null || reason.trim().isEmpty || !context.mounted) return;
  try {
    await AppScope.read(context)
        .api!
        .post('/api/store/reports', {'shopId': shopId, if (productId != null) 'productId': productId, 'reason': reason.trim()});
    if (context.mounted) showError(context, 'Merci : le propriétaire d’Axis Free va vérifier.');
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

// ---------------------------------------------------------------------------
// Page d'une boutique : produits, note, avis, signaler.
// ---------------------------------------------------------------------------
class ShopScreen extends StatefulWidget {
  final String shopId;
  const ShopScreen({super.key, required this.shopId});
  @override
  State<ShopScreen> createState() => _ShopScreenState();
}

class _ShopScreenState extends State<ShopScreen> {
  Future<Map<String, dynamic>>? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() => setState(() => _data = AppScope.read(context).api!.get('/api/store/shops/${widget.shopId}').then(_map));

  Future<void> _review(Map<String, dynamic>? mine) async {
    final r = await showDialog<(int, String)>(context: context, builder: (_) => _ReviewDialog(initial: mine));
    if (r == null || !mounted) return;
    try {
      await AppScope.read(context).api!.putJson('/api/store/shops/${widget.shopId}/review', {'rating': r.$1, 'comment': r.$2});
      _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mine = widget.shopId == AppScope.of(context).myId;
    return Scaffold(
      appBar: AppBar(title: const Text('Boutique'), actions: [
        if (!mine)
          IconButton(
              tooltip: 'Signaler la boutique', icon: const Icon(Icons.flag_outlined), onPressed: () => reportShop(context, widget.shopId)),
      ]),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: const CartButton(),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _data,
        builder: (context, snap) {
          if (snap.hasError) return _ErrorView(error: snap.error!, onRetry: _load);
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final shop = _map(snap.data!['shop']);
          final products = _list(snap.data!['products']);
          final reviews = _list(snap.data!['reviews']);
          final myReview = snap.data!['myReview'] == null ? null : _map(snap.data!['myReview']);
          return CustomScrollView(slivers: [
            SliverToBoxAdapter(
              child: Column(children: [
                const SizedBox(height: 12),
                Avatar(shop['name'] as String, userId: widget.shopId, radius: 40),
                const SizedBox(height: 8),
                Text(shop['name'] as String, style: Theme.of(context).textTheme.titleLarge),
                if (shop['city'] != null) Text(shop['city'] as String, style: TextStyle(color: cs.onSurfaceVariant)),
                const SizedBox(height: 4),
                Stars(rating: (shop['rating'] as num?)?.toDouble() ?? 0, count: shop['reviews'] as int? ?? 0),
                if (shop['description'] != null)
                  Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                      child: Text(shop['description'] as String, textAlign: TextAlign.center)),
                const SizedBox(height: 12),
                if (!mine)
                  Wrap(spacing: 8, children: [
                    FilledButton.icon(
                        onPressed: () => contactSeller(context, widget.shopId, null),
                        icon: const Icon(Icons.chat_outlined),
                        label: const Text('Écrire')),
                    OutlinedButton.icon(
                        onPressed: () => _review(myReview),
                        icon: const Icon(Icons.star_outline),
                        label: Text(myReview == null ? 'Donner un avis' : 'Modifier mon avis')),
                  ]),
                const Divider(height: 28),
              ]),
            ),
            if (products.isEmpty)
              SliverToBoxAdapter(
                  child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('Pas encore de produits publiés.', style: TextStyle(color: cs.onSurfaceVariant)))),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 240, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: .68),
                itemCount: products.length,
                itemBuilder: (_, i) => ProductCard(products[i], onTap: () => showProduct(context, products[i])),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
                child: Text('Avis (${reviews.length})', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700)),
              ),
            ),
            if (reviews.isEmpty)
              SliverToBoxAdapter(
                  child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text('Pas encore d’avis.', style: TextStyle(color: cs.onSurfaceVariant)))),
            SliverList.builder(
              itemCount: reviews.length,
              itemBuilder: (_, i) {
                final r = reviews[i];
                return ListTile(
                  title: Row(children: [
                    Flexible(child: Text(r['name'] as String, overflow: TextOverflow.ellipsis)),
                    const SizedBox(width: 8),
                    Stars(rating: (r['rating'] as num).toDouble()),
                  ]),
                  subtitle: r['comment'] == null ? null : Text(r['comment'] as String),
                );
              },
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 140)),
          ]);
        },
      ),
    );
  }
}

class Stars extends StatelessWidget {
  final double rating;
  final int? count;
  const Stars({super.key, required this.rating, this.count});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 1; i <= 5; i++)
          Icon(rating >= i ? Icons.star_rounded : (rating >= i - .5 ? Icons.star_half_rounded : Icons.star_outline_rounded),
              color: Colors.amber, size: 18),
        if (count != null)
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Text(count == 0 ? 'aucun avis' : '${rating.toStringAsFixed(1)} · $count avis', style: const TextStyle(fontSize: 12)),
          ),
      ]);
}

class _ReviewDialog extends StatefulWidget {
  final Map<String, dynamic>? initial;
  const _ReviewDialog({this.initial});
  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  late int _rating = widget.initial?['rating'] as int? ?? 0;
  late final _comment = TextEditingController(text: widget.initial?['comment'] as String? ?? '');

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Ton avis'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 1; i <= 5; i++)
              IconButton(
                tooltip: '$i étoile${i > 1 ? 's' : ''}',
                icon: Icon(_rating >= i ? Icons.star_rounded : Icons.star_outline_rounded, color: Colors.amber, size: 32),
                onPressed: () => setState(() => _rating = i),
              ),
          ]),
          TextField(
            controller: _comment,
            minLines: 2,
            maxLines: 4,
            maxLength: 500,
            decoration: const InputDecoration(labelText: 'Commentaire (facultatif)', border: OutlineInputBorder()),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
          FilledButton(
            onPressed: _rating == 0 ? null : () => Navigator.pop(context, (_rating, _comment.text.trim())),
            child: const Text('Publier'),
          ),
        ],
      );
}

// ---------------------------------------------------------------------------
// Panier et commande.
// ---------------------------------------------------------------------------
class CartScreen extends StatelessWidget {
  const CartScreen({super.key});

  Future<void> _order(BuildContext context, String shopId, List<(Map<String, dynamic>, int)> lines) async {
    Map<String, dynamic> info;
    try {
      info = await storeInfo(context, refresh: true);
    } catch (e) {
      if (context.mounted) showError(context, e);
      return;
    }
    if (!context.mounted) return;
    final summary = lines.map((l) => '• ${l.$1['name']} × ${l.$2} : ${formatCfa((l.$1['price'] as num) * l.$2)}').join('\n');
    final total = lines.fold<num>(0, (a, l) => a + (l.$1['price'] as num) * l.$2);
    if (info['paymentsOpen'] != true) {
      // Bêta : paiement en pause, on propose d'écrire au vendeur.
      final contact = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.schedule_rounded),
          title: const Text('Pas disponible pour le moment'),
          content: Text('${(info['notice'] as String? ?? 'Le paiement dans Axis Store n’est pas encore ouvert.').replaceFirst('Pas disponible pour le moment : ', '')}\n\n'
              'Tu peux envoyer ta commande au vendeur par message :\n$summary\nTotal : ${formatCfa(total)}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer')),
            FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, true), icon: const Icon(Icons.chat_outlined), label: const Text('Écrire au vendeur')),
          ],
        ),
      );
      if (contact == true && context.mounted) {
        await contactSeller(context, shopId, 'Bonjour, je souhaite commander sur $storeName :\n$summary\nTotal : ${formatCfa(total)}');
      }
      return;
    }
    final done = await Navigator.push<bool>(
        context, MaterialPageRoute(builder: (_) => _CheckoutScreen(shopId: shopId, lines: lines, info: info, total: total)));
    if (done == true) StoreCart.instance.clearShop(shopId);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Panier')),
      body: ListenableBuilder(
        listenable: StoreCart.instance,
        builder: (context, _) {
          final groups = StoreCart.instance.byShop;
          if (groups.isEmpty) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.shopping_basket_outlined, size: 64, color: cs.onSurfaceVariant),
                const SizedBox(height: 8),
                Text('Ton panier est vide.', style: TextStyle(color: cs.onSurfaceVariant)),
              ]),
            );
          }
          return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
            for (final g in groups.entries) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Row(children: [
                  const Icon(Icons.storefront_outlined, size: 20),
                  const SizedBox(width: 8),
                  Text(g.value.first.$1['shopName'] as String? ?? 'Boutique', style: const TextStyle(fontWeight: FontWeight.w700)),
                ]),
              ),
              for (final l in g.value)
                ListTile(
                  leading:
                      ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox.square(dimension: 52, child: ProductImage(l.$1))),
                  title: Text(l.$1['name'] as String, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(formatCfa((l.$1['price'] as num) * l.$2), style: const TextStyle(color: brandAccent)),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                        tooltip: 'Retirer un',
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: () => StoreCart.instance.setQty(l.$1['id'] as String, l.$2 - 1)),
                    Text('${l.$2}'),
                    IconButton(
                        tooltip: 'Ajouter un',
                        icon: const Icon(Icons.add_circle_outline),
                        onPressed: () => StoreCart.instance.setQty(l.$1['id'] as String, l.$2 + 1)),
                  ]),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: FilledButton(
                  style: FilledButton.styleFrom(
                      backgroundColor: brandAccent, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(46)),
                  onPressed: () => _order(context, g.key, g.value),
                  child: Text('Commander · ${formatCfa(g.value.fold<num>(0, (a, l) => a + (l.$1['price'] as num) * l.$2))}'),
                ),
              ),
              const Divider(height: 24),
            ],
          ]);
        },
      ),
    );
  }
}

class _CheckoutScreen extends StatefulWidget {
  final String shopId;
  final List<(Map<String, dynamic>, int)> lines;
  final Map<String, dynamic> info;
  final num total;
  const _CheckoutScreen({required this.shopId, required this.lines, required this.info, required this.total});
  @override
  State<_CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<_CheckoutScreen> {
  String _method = 'orange';
  final _phone = TextEditingController();
  final _name = TextEditingController();
  final _address = TextEditingController();
  bool _sending = false;

  Future<void> _send() async {
    setState(() => _sending = true);
    try {
      final r = _map(await AppScope.read(context).api!.post('/api/store/orders', {
        'shopId': widget.shopId,
        'items': [
          for (final l in widget.lines) {'id': l.$1['id'], 'qty': l.$2}
        ],
        'method': _method,
        'payerPhone': _phone.text.trim(),
        'payerName': _name.text.trim(),
        'address': _address.text.trim(),
      }));
      if (!mounted) return;
      final o = _map(r['order']);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.check_circle_outline, color: Colors.green),
          title: const Text('Commande enregistrée'),
          content: SelectableText('Montant à payer : ${formatCfa(o['total'] as num)} par ${o['methodName']}.\n\n'
              '${r['payment'] ?? 'Le propriétaire d’Axis Free te contacte pour le paiement.'}\n\n'
              'L’argent reste bloqué par Axis Free jusqu’à ce que tu confirmes avoir reçu le produit '
              '(Axis Store › Mes commandes). Il est ensuite reversé au vendeur.'),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Compris'))],
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final methods = _list(widget.info['methods']);
    return Scaffold(
      appBar: AppBar(title: const Text('Paiement')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        for (final l in widget.lines) Text('${l.$1['name']} × ${l.$2} : ${formatCfa((l.$1['price'] as num) * l.$2)}'),
        const SizedBox(height: 6),
        Text('Total : ${formatCfa(widget.total)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: brandAccent)),
        const SizedBox(height: 16),
        const Text('Payer avec', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, children: [
          for (final m in methods)
            ChoiceChip(
                label: Text(m['name'] as String),
                selected: _method == m['id'],
                onSelected: (_) => setState(() => _method = m['id'] as String)),
        ]),
        const SizedBox(height: 12),
        TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Numéro Mobile Money *', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Nom du titulaire', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(
            controller: _address,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Adresse de livraison', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text('Paiement protégé : tu paies Axis Free, qui garde l’argent jusqu’à ce que tu confirmes la réception. '
                'Le vendeur est payé ensuite. En cas de problème, le propriétaire peut te rembourser.'),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          style:
              FilledButton.styleFrom(backgroundColor: brandAccent, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(48)),
          onPressed: _sending ? null : _send,
          child: const Text('Confirmer la commande'),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Mes commandes (acheteur).
// ---------------------------------------------------------------------------
class MyOrdersScreen extends StatefulWidget {
  const MyOrdersScreen({super.key});
  @override
  State<MyOrdersScreen> createState() => _MyOrdersScreenState();
}

class _MyOrdersScreenState extends State<MyOrdersScreen> {
  Future<List<Map<String, dynamic>>>? _orders;
  int _seen = -1;

  void _load() => setState(() => _orders = AppScope.read(context).api!.get('/api/store/orders').then(_list));

  Future<void> _act(String method, String path, String done) async {
    try {
      final api = AppScope.read(context).api!;
      if (method == 'DELETE') {
        await api.delete(path);
      } else {
        await api.post(path);
      }
      if (mounted) showError(context, done);
      _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = AppScope.of(context).storeVersion;
    if (v != _seen) {
      _seen = v;
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Mes commandes')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _orders,
        builder: (context, snap) {
          if (snap.hasError) return _ErrorView(error: snap.error!, onRetry: _load);
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          if (snap.data!.isEmpty) return const Center(child: Text('Aucune commande pour l’instant.'));
          return ListView(children: [
            for (final o in snap.data!)
              OrderTile(o, actions: [
                if (o['status'] == 'paid')
                  FilledButton(
                      onPressed: () => _act('POST', '/api/store/orders/${o['id']}/received', 'Merci ! Le vendeur va être payé.'),
                      child: const Text('J’ai reçu le produit')),
                if (o['status'] == 'awaiting_payment')
                  TextButton(
                      onPressed: () => _act('DELETE', '/api/store/orders/${o['id']}', 'Commande annulée'), child: const Text('Annuler')),
                TextButton(onPressed: () => contactSeller(context, o['shopId'] as String, null), child: const Text('Écrire au vendeur')),
              ]),
          ]);
        },
      ),
    );
  }
}

/// Ligne d'une commande (acheteur, vendeur ou propriétaire).
class OrderTile extends StatelessWidget {
  final Map<String, dynamic> o;
  final List<Widget> actions;
  final bool showPayout;
  const OrderTile(this.o, {super.key, this.actions = const [], this.showPayout = false});

  @override
  Widget build(BuildContext context) {
    final (label, color) = orderStatus(o['status'] as String);
    final items = _list(o['items']);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(o['shopName'] as String? ?? 'Boutique', style: const TextStyle(fontWeight: FontWeight.w700))),
            Text(formatCfa(o['total'] as num), style: const TextStyle(fontWeight: FontWeight.w700, color: brandAccent)),
          ]),
          const SizedBox(height: 4),
          for (final i in items) Text('• ${i['name']} × ${i['qty']}', style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 6),
          Row(children: [
            Icon(Icons.circle, size: 10, color: color),
            const SizedBox(width: 6),
            Expanded(child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13))),
          ]),
          Text(
              [
                '${o['methodName']} ${o['payerPhone'] ?? ''}'.trim(),
                if (o['buyerName'] != null) 'client : ${o['buyerName']}',
                if (o['address'] != null) 'livraison : ${o['address']}',
                if (showPayout) 'à reverser : ${formatCfa(o['payout'] as num)} (commission ${formatCfa(o['commission'] as num)})',
              ].join(' · '),
              style: Theme.of(context).textTheme.bodySmall),
          if (actions.isNotEmpty) Wrap(alignment: WrapAlignment.end, spacing: 4, children: actions),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Ma boutique (vendeur).
// ---------------------------------------------------------------------------
class MyShopScreen extends StatefulWidget {
  const MyShopScreen({super.key});
  @override
  State<MyShopScreen> createState() => _MyShopScreenState();
}

class _MyShopScreenState extends State<MyShopScreen> {
  bool _loading = true;
  Map<String, dynamic>? _shop;
  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _orders = [];
  int _seen = -1;

  Future<void> _load() async {
    try {
      final r = _map(await AppScope.read(context).api!.get('/api/store/me'));
      if (!mounted) return;
      setState(() {
        _shop = r['shop'] == null ? null : _map(r['shop']);
        _products = _list(r['products']);
        _orders = _list(r['orders']);
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showError(context, e);
      }
    }
  }

  Future<void> _editShop() async {
    final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => _ShopForm(initial: _shop)));
    if (ok == true) await _load();
  }

  Future<void> _editProduct([Map<String, dynamic>? p]) async {
    final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => _ProductForm(product: p)));
    if (ok == true) await _load();
  }

  Future<void> _close() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Fermer ma boutique ?'),
        content: const Text('Tes produits, leurs photos et les avis seront supprimés. Tes discussions sont conservées.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Fermer la boutique')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).api!.delete('/api/store/me');
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final v = AppScope.of(context).storeVersion;
    if (v != _seen) {
      _seen = v;
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
    final s = _shop;
    final canSell = s != null && s['status'] != 'suspended';
    return Scaffold(
      appBar: AppBar(title: const Text('Ma boutique')),
      floatingActionButton: canSell
          ? FloatingActionButton.extended(
              onPressed: () => _editProduct(), icon: const Icon(Icons.add), label: const Text('Ajouter un produit'))
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : s == null
              ? _intro(cs)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
                    _statusCard(cs, s),
                    ListTile(
                      leading: Avatar(s['name'] as String, userId: AppScope.of(context).myId),
                      title: Text(s['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text([s['city'], s['phone']].whereType<String>().join(' · ')),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: _editShop,
                    ),
                    if (s['status'] == 'active')
                      ListTile(
                        leading: const Icon(Icons.visibility_outlined),
                        title: const Text('Voir ma boutique comme un client'),
                        subtitle: Stars(rating: (s['rating'] as num?)?.toDouble() ?? 0, count: s['reviews'] as int? ?? 0),
                        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ShopScreen(shopId: s['userId'] as String))),
                      ),
                    const Divider(),
                    _header(cs, 'Produits (${_products.length})'),
                    if (_products.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                            'Ajoute tes produits avec une photo, un prix en CFA et une catégorie. '
                            'Chaque produit est vérifié par Axis Free avant d’être publié.',
                            style: TextStyle(color: cs.onSurfaceVariant)),
                      ),
                    for (final p in _products)
                      ListTile(
                        leading: ClipRRect(
                            borderRadius: BorderRadius.circular(8), child: SizedBox.square(dimension: 52, child: ProductImage(p))),
                        title: Text(p['name'] as String),
                        subtitle: Text([
                          formatCfa(p['price'] as num),
                          switch (p['status']) {
                            'active' => '✅ publié',
                            'rejected' => '❌ refusé${p['note'] != null ? ' : ${p['note']}' : ''}',
                            _ => '⏳ en vérification',
                          },
                        ].join(' · ')),
                        onTap: () => _editProduct(p),
                      ),
                    if (_orders.isNotEmpty) ...[
                      const Divider(),
                      _header(cs, 'Commandes reçues (${_orders.length})'),
                      for (final o in _orders)
                        OrderTile(o, actions: [
                          TextButton(
                            onPressed: () async {
                              final state = AppScope.read(context);
                              final c = await state.directWith(o['buyerId'] as String, o['buyerName'] as String? ?? '');
                              if (context.mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(convId: c.id)));
                            },
                            child: const Text('Écrire au client'),
                          ),
                        ]),
                    ],
                    const Divider(),
                    ListTile(
                      leading: Icon(Icons.store_mall_directory_outlined, color: cs.error),
                      title: Text('Fermer ma boutique', style: TextStyle(color: cs.error)),
                      onTap: _close,
                    ),
                  ]),
                ),
    );
  }

  Widget _header(ColorScheme cs, String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text(t, style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700)),
      );

  Widget _intro(ColorScheme cs) => ListView(padding: const EdgeInsets.all(20), children: [
        const Icon(Icons.storefront_rounded, size: 64, color: brandAccent),
        const SizedBox(height: 12),
        Text('Vends sur $storeName', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        const _Benefit(Icons.verified_outlined, 'Ta demande est validée par le propriétaire d’Axis Free'),
        const _Benefit(Icons.photo_library_outlined, 'Tes produits avec photo et prix en CFA, classés par catégories'),
        const _Benefit(Icons.chat_outlined, 'Les clients t’écrivent directement dans la messagerie, chiffrée de bout en bout'),
        const _Benefit(Icons.star_outline, 'Avis des clients sur ta boutique'),
        const _Benefit(Icons.account_balance_wallet_outlined,
            'Bientôt : paiement Orange Money, Moov Money ou Wave, protégé par Axis Free et reversé sur ton compte'),
        const SizedBox(height: 20),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: brandAccent, foregroundColor: Colors.white),
          onPressed: _editShop,
          icon: const Icon(Icons.arrow_forward),
          label: const Text('Demander à ouvrir ma boutique'),
        ),
      ]);

  Widget _statusCard(ColorScheme cs, Map<String, dynamic> s) {
    final (icon, color, title, body) = switch (s['status']) {
      'active' => (Icons.verified, Colors.green, 'Boutique ouverte', 'Tes produits vérifiés sont visibles dans $storeName.'),
      'rejected' => (
          Icons.cancel_outlined,
          cs.error,
          'Demande refusée',
          '${s['note'] ?? 'Le propriétaire n’a pas validé ta demande.'}\nModifie ta boutique pour envoyer une nouvelle demande.'
        ),
      'suspended' => (
          Icons.pause_circle_outline,
          cs.error,
          'Boutique suspendue',
          'Contacte le propriétaire d’Axis Free pour la réactiver.'
        ),
      _ => (
          Icons.hourglass_top,
          Colors.orange,
          'Demande envoyée',
          'Le propriétaire d’Axis Free va valider ta boutique. Tu peux déjà ajouter tes produits : ils seront vérifiés puis publiés.'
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
              Text(body),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Benefit extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Benefit(this.icon, this.text);
  @override
  Widget build(BuildContext context) =>
      ListTile(contentPadding: EdgeInsets.zero, leading: Icon(icon, color: brandAccent), title: Text(text));
}

class _ShopForm extends StatefulWidget {
  final Map<String, dynamic>? initial;
  const _ShopForm({this.initial});
  @override
  State<_ShopForm> createState() => _ShopFormState();
}

class _ShopFormState extends State<_ShopForm> {
  late final _name = TextEditingController(text: widget.initial?['name'] as String? ?? '');
  late final _desc = TextEditingController(text: widget.initial?['description'] as String? ?? '');
  late final _city = TextEditingController(text: widget.initial?['city'] as String? ?? '');
  late final _phone = TextEditingController(text: widget.initial?['phone'] as String? ?? '');
  bool _saving = false;

  Future<void> _save() async {
    if (_name.text.trim().length < 2) return showError(context, 'Indique le nom de ta boutique.');
    setState(() => _saving = true);
    try {
      await AppScope.read(context).api!.putJson('/api/store/me',
          {'name': _name.text.trim(), 'description': _desc.text.trim(), 'city': _city.text.trim(), 'phone': _phone.text.trim()});
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.initial == null ? 'Ouvrir ma boutique' : 'Modifier ma boutique')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(
              controller: _name,
              decoration: const InputDecoration(
                  labelText: 'Nom de la boutique *', prefixIcon: Icon(Icons.storefront_outlined), border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
              controller: _desc,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(labelText: 'Ce que tu vends', prefixIcon: Icon(Icons.notes), border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
              controller: _city,
              decoration: const InputDecoration(
                  labelText: 'Ville (ex. Bamako)', prefixIcon: Icon(Icons.place_outlined), border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                  labelText: 'Numéro Orange Money, Moov Money ou Wave',
                  helperText: 'Pour recevoir l’argent de tes ventes quand le paiement sera ouvert',
                  prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                  border: OutlineInputBorder())),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(widget.initial == null ? 'Envoyer ma demande' : 'Enregistrer'),
          ),
        ]),
      );
}

class _ProductForm extends StatefulWidget {
  final Map<String, dynamic>? product;
  const _ProductForm({this.product});
  @override
  State<_ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<_ProductForm> {
  late final _name = TextEditingController(text: widget.product?['name'] as String? ?? '');
  late final _price = TextEditingController(text: widget.product?['price']?.toString() ?? '');
  late final _desc = TextEditingController(text: widget.product?['description'] as String? ?? '');
  late String? _cat = widget.product?['category'] as String?;
  late String? _sub = widget.product?['subcategory'] as String?;
  List<Map<String, dynamic>> _cats = [];
  Uint8List? _image;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    storeInfo(context).then((i) {
      if (mounted) setState(() => _cats = _list(i['categories']));
    }).catchError((Object e) {
      if (mounted) showError(context, e);
    });
  }

  Future<void> _pick() async {
    final picked = await FilePicker.pickFiles(type: FileType.image);
    if (picked.isEmpty) return;
    try {
      final b = await squareJpeg(await picked.first.readAsBytes());
      setState(() => _image = b);
    } catch (e) {
      if (mounted) showError(context, 'Image illisible : $e');
    }
  }

  Future<void> _save() async {
    if (_name.text.trim().length < 2) return showError(context, 'Indique le nom du produit.');
    if (_cat == null) return showError(context, 'Choisis une catégorie.');
    if (widget.product == null && _image == null) return showError(context, 'Ajoute une photo du produit.');
    setState(() => _saving = true);
    final api = AppScope.read(context).api!;
    try {
      final body = {
        'name': _name.text.trim(),
        'price': _price.text.trim(),
        'category': _cat,
        'subcategory': _sub,
        'description': _desc.text.trim()
      };
      final r = widget.product == null
          ? await api.post('/api/store/me/products', body)
          : await api.putJson('/api/store/me/products/${widget.product!['id']}', body);
      if (_image != null) await api.putBytes('/api/store/me/products/${r['id']}/image', _image!, 'image/jpeg');
      if (mounted) {
        showError(context, 'Produit envoyé : il sera publié après vérification.');
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    try {
      await AppScope.read(context).api!.delete('/api/store/me/products/${widget.product!['id']}');
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cat = _cats.where((c) => c['id'] == _cat).firstOrNull;
    final subs = cat == null ? const <String>[] : (cat['subs'] as List).cast<String>();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.product == null ? 'Nouveau produit' : 'Modifier le produit'),
        actions: [
          if (widget.product != null)
            IconButton(tooltip: 'Supprimer', icon: Icon(Icons.delete_outline, color: cs.error), onPressed: _delete),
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
                dimension: 200,
                child: _image != null
                    ? Image.memory(_image!, fit: BoxFit.cover)
                    : widget.product?['imageVer'] != null
                        ? ProductImage(widget.product!)
                        : Container(
                            color: cs.surfaceContainerHighest,
                            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                              Icon(Icons.add_a_photo_outlined, size: 40, color: cs.onSurfaceVariant),
                              const SizedBox(height: 6),
                              const Text('Ajouter une photo *'),
                            ]),
                          ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Nom du produit *', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(
            controller: _price,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Prix *', suffixText: 'CFA', hintText: 'ex. 15000', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _cat,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Catégorie *', border: OutlineInputBorder()),
          items: [
            for (final c in _cats)
              DropdownMenuItem(
                  value: c['id'] as String,
                  child:
                      Row(children: [Icon(_catIcon(c['icon'] as String?), size: 20), const SizedBox(width: 8), Text(c['name'] as String)])),
          ],
          onChanged: (v) => setState(() {
            _cat = v;
            _sub = null;
          }),
        ),
        if (subs.isNotEmpty) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey(_cat),
            initialValue: subs.contains(_sub) ? _sub : null,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Sous-catégorie', border: OutlineInputBorder()),
            items: [for (final s in subs) DropdownMenuItem(value: s, child: Text(s))],
            onChanged: (v) => setState(() => _sub = v),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
            controller: _desc,
            minLines: 2,
            maxLines: 6,
            decoration: const InputDecoration(labelText: 'Description', border: OutlineInputBorder())),
        const SizedBox(height: 8),
        Text('Le produit est vérifié par Axis Free avant d’être publié, et à nouveau après chaque modification.',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 16),
        FilledButton(onPressed: _saving ? null : _save, child: const Text('Envoyer pour vérification')),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Espace propriétaire › Axis Store : boutiques à valider, produits à vérifier,
// signalements, commandes (argent bloqué puis reversé) et réglages du paiement.
// ---------------------------------------------------------------------------
class OwnerStoreScreen extends StatefulWidget {
  const OwnerStoreScreen({super.key});
  @override
  State<OwnerStoreScreen> createState() => _OwnerStoreScreenState();
}

class _OwnerStoreScreenState extends State<OwnerStoreScreen> {
  Map<String, dynamic>? _data;
  Object? _error;
  int _seen = -1;

  Future<void> _load() async {
    try {
      final r = _map(await AppScope.read(context).ownerCall('GET', '/api/admin/store'));
      if (mounted) {
        setState(() {
          _data = r;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _call(String path, Map<String, dynamic> body, [String? done]) async {
    try {
      await AppScope.read(context).ownerCall('POST', path, body);
      if (done != null && mounted) showError(context, done);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<String?> _reason(String title) => askText(context, title: title, label: 'Raison (montrée au vendeur)', action: 'Refuser');

  Future<void> _editSettings() async {
    final s = _map(_data!['settings']);
    final pay = TextEditingController(text: s['payment'] as String? ?? '');
    final com = TextEditingController(text: '${s['commission'] ?? 8}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Paiement d’Axis Store'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: pay,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
                labelText: 'Comment te payer',
                hintText: 'Ex. Orange Money au 70 00 00 00, Wave au 76 00 00 00 (nom : …)',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: com,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Commission sur chaque vente', suffixText: '%', border: OutlineInputBorder()),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).ownerCall('PUT', '/api/admin/store/settings',
          {'payment': pay.text.trim(), 'commission': num.tryParse(com.text.replaceAll(',', '.').trim()) ?? -1});
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final v = AppScope.of(context).storeVersion;
    if (v != _seen) {
      _seen = v;
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
    final d = _data;
    return Scaffold(
      appBar: AppBar(title: const Text('$storeName : gestion'), actions: [
        IconButton(tooltip: 'Actualiser', icon: const Icon(Icons.refresh), onPressed: _load),
      ]),
      body: _error != null
          ? _ErrorView(error: _error!, onRetry: _load)
          : d == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.only(bottom: 48), children: _body(cs, d))),
    );
  }

  List<Widget> _body(ColorScheme cs, Map<String, dynamic> d) {
    final settings = _map(d['settings']);
    final shops = _list(d['shops']);
    final pending = _list(d['pendingProducts']);
    final reports = _list(d['reports']);
    final orders = _list(d['orders']);
    Widget header(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(t, style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700)),
        );
    Widget empty(String t) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6), child: Text(t, style: TextStyle(color: cs.onSurfaceVariant)));
    return [
      ListTile(
        leading: Icon(settings['paymentsOpen'] == true ? Icons.lock_open_rounded : Icons.lock_clock_outlined),
        title: Text(settings['paymentsOpen'] == true ? 'Paiement ouvert' : 'Paiement en pause (bêta)'),
        subtitle: Text(settings['paymentsOpen'] == true
            ? 'Les clients paient par Orange Money, Moov Money ou Wave. Case « Paiement d’Axis Store » dans l’Espace propriétaire.'
            : 'Les clients voient « Pas disponible pour le moment » et écrivent au vendeur. '
                'Coche « Paiement d’Axis Store » dans l’Espace propriétaire pour ouvrir.'),
        isThreeLine: true,
      ),
      ListTile(
        leading: const Icon(Icons.payments_outlined),
        title: Text('Commission : ${settings['commission']} %'),
        subtitle: Text(
            (settings['payment'] as String?)?.isNotEmpty == true ? settings['payment'] as String : 'Comment te payer : non renseigné',
            maxLines: 3,
            overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.edit_outlined),
        onTap: _editSettings,
      ),
      const Divider(),
      header('Produits à vérifier (${pending.length})'),
      if (pending.isEmpty) empty('Aucun produit en attente.'),
      for (final p in pending)
        Card(
          margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox.square(dimension: 84, child: ProductImage(p, owner: true))),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(formatCfa(p['price'] as num), style: const TextStyle(color: brandAccent, fontWeight: FontWeight.w600)),
                  Text([p['shopName'], p['category'], p['subcategory']].whereType<String>().join(' · '),
                      style: Theme.of(context).textTheme.bodySmall),
                  if (p['description'] != null)
                    Text(p['description'] as String, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                  Wrap(spacing: 4, children: [
                    FilledButton(
                        onPressed: () =>
                            _call('/api/admin/store/products/${p['id']}/status', {'status': 'active'}, '${p['name']} est publié.'),
                        child: const Text('Publier')),
                    TextButton(
                      onPressed: () async {
                        final why = await _reason('Refuser ${p['name']}');
                        if (why != null) await _call('/api/admin/store/products/${p['id']}/status', {'status': 'rejected', 'note': why});
                      },
                      child: const Text('Refuser'),
                    ),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
      const Divider(height: 28),
      header('Boutiques (${shops.length})'),
      if (shops.isEmpty) empty('Aucune demande pour l’instant.'),
      for (final s in shops)
        ListTile(
          leading: Avatar(s['name'] as String, userId: s['userId'] as String),
          title: Text(s['name'] as String),
          subtitle: Text([
            switch (s['status']) {
              'active' => '✅ ouverte',
              'suspended' => '⏸ suspendue',
              'rejected' => '❌ refusée',
              _ => '⏳ demande à valider',
            },
            'compte ${s['username']}',
            if (s['city'] != null) s['city'],
            if (s['phone'] != null) s['phone'],
            '${s['products']} produit(s)',
            if ((s['reviews'] as int? ?? 0) > 0) '★ ${s['rating']} (${s['reviews']})',
          ].join(' · ')),
          isThreeLine: true,
          trailing: PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'rejected') {
                final why = await _reason('Refuser ${s['name']}');
                if (why == null) return;
                await _call('/api/admin/store/shops/${s['userId']}/status', {'status': v, 'note': why});
              } else {
                await _call('/api/admin/store/shops/${s['userId']}/status', {'status': v});
              }
            },
            itemBuilder: (_) => [
              if (s['status'] != 'active') const PopupMenuItem(value: 'active', child: Text('Valider la boutique')),
              if (s['status'] == 'pending') const PopupMenuItem(value: 'rejected', child: Text('Refuser')),
              if (s['status'] == 'active') const PopupMenuItem(value: 'suspended', child: Text('Suspendre')),
            ],
          ),
        ),
      const Divider(height: 28),
      header('Signalements (${reports.length})'),
      if (reports.isEmpty) empty('Aucun signalement.'),
      for (final r in reports)
        ListTile(
          leading: Icon(Icons.flag_outlined, color: cs.error),
          title: Text('${r['shopName'] ?? 'Boutique'}${r['productName'] != null ? ' › ${r['productName']}' : ''}'),
          subtitle: Text('${r['reason']}\npar ${r['username'] ?? '?'}'),
          isThreeLine: true,
          trailing: TextButton(onPressed: () => _call('/api/admin/store/reports/${r['id']}/close', {}), child: const Text('Traité')),
        ),
      const Divider(height: 28),
      header('Commandes (${orders.length})'),
      if (orders.isEmpty) empty('Aucune commande.'),
      for (final o in orders)
        OrderTile(o, showPayout: true, actions: [
          if (o['status'] == 'awaiting_payment') ...[
            FilledButton(
                onPressed: () => _call('/api/admin/store/orders/${o['id']}/status', {'status': 'paid'}, 'Paiement noté : argent bloqué.'),
                child: const Text('Paiement reçu')),
            TextButton(
                onPressed: () => _call('/api/admin/store/orders/${o['id']}/status', {'status': 'cancelled'}), child: const Text('Annuler')),
          ],
          if (o['status'] == 'paid')
            TextButton(
                onPressed: () => _call('/api/admin/store/orders/${o['id']}/status', {'status': 'refunded'}, 'Commande marquée remboursée.'),
                child: const Text('Remboursé')),
          if (o['status'] == 'received')
            FilledButton(
                onPressed: () => _call('/api/admin/store/orders/${o['id']}/status', {'status': 'released'},
                    'Noté : ${formatCfa(o['payout'] as num)} reversés.'),
                child: Text('Reversé au vendeur (${formatCfa(o['payout'] as num)})')),
        ]),
    ];
  }
}
