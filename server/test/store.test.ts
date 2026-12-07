import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildApp } from '../src/app.ts';
import { parsePrice } from '../src/store.ts';
import { AxisClient } from '../client/axis-client.ts';

const ADMIN = 'secret-du-proprietaire-store-123';
let app: Awaited<ReturnType<typeof buildApp>>;
let base = '';

const admin = async (method: string, path: string, body?: unknown) => {
  const r = await fetch(base + path, {
    method,
    headers: { authorization: `Bearer ${ADMIN}`, ...(body !== undefined ? { 'content-type': 'application/json' } : {}) },
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  return { status: r.status, body: await r.json() as any };
};
async function user(name: string) {
  const code = (await admin('POST', '/api/admin/invites')).body.code;
  const c = new AxisClient(base);
  await c.register(code, name);
  await c.login();
  return c;
}
const png = Buffer.from('89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d49444154789c6360000000000500010d0a2db40000000049454e44ae426082', 'hex');

before(async () => {
  const dir = mkdtempSync(join(tmpdir(), 'axis-store-'));
  app = await buildApp({ dbPath: join(dir, 'axis.db'), dataDir: dir, adminToken: ADMIN });
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as any).port}`;
});
after(() => app.close());

test('prix en CFA', () => {
  assert.equal(parsePrice('15 000 FCFA'), 15000);
  assert.equal(parsePrice('2000'), 2000);
  assert.equal(parsePrice('3.000F'), 3000);
  assert.equal(parsePrice(420000), 420000);
  assert.equal(parsePrice('gratuit'), null);
  assert.equal(parsePrice(-5), null);
});

test('Axis Store : boutique validée, produit vérifié avant publication, avis, signalement, paiement fermé en bêta', async () => {
  const seller = await user('vendeur1');
  const buyer = await user('client1');

  const info = await buyer.call('GET', '/api/store/info');
  assert.equal(info.paymentsOpen, false);
  assert.match(info.notice, /Pas disponible pour le moment/);
  assert.ok(info.categories.some((c: any) => c.id === 'evenements' && c.subs.includes('Concert Live')));

  // Demande de boutique, en attente du propriétaire.
  await assert.rejects(seller.call('POST', '/api/store/me/products', { name: 'Test', price: 1000, category: 'tech' }), /boutique/);
  const shop = await seller.call('PUT', '/api/store/me', { name: 'KTS Énergie', city: 'Bamako', phone: '+223 70 00 00 00' });
  assert.equal(shop.status, 'pending');
  await assert.rejects(buyer.call('GET', `/api/store/shops/${seller.userId}`), /introuvable/);

  // Produit ajouté : en attente, invisible dans la vitrine.
  await assert.rejects(seller.call('POST', '/api/store/me/products', { name: 'Panneau', price: 'abc', category: 'energie' }), /prix/);
  await assert.rejects(seller.call('POST', '/api/store/me/products', { name: 'Panneau', price: 1000, category: 'inconnue' }), /catégorie/);
  const prod = await seller.call('POST', '/api/store/me/products',
    { name: 'Panneaux solaires 550 W', price: '70 000', category: 'energie', subcategory: 'Kit solaire & Installation' });
  assert.equal(prod.status, 'pending');
  assert.equal(prod.price, 70000);
  const img = await fetch(`${base}/api/store/me/products/${prod.id}/image`, { method: 'PUT', headers: { authorization: `Bearer ${seller.token}`, 'content-type': 'image/png' }, body: new Uint8Array(png) });
  assert.equal(img.status, 200);
  assert.equal((await buyer.call('GET', '/api/store/products')).length, 0);

  // Le propriétaire voit la demande et le produit, valide la boutique puis publie le produit.
  assert.equal((await fetch(base + '/api/admin/store')).status, 403);
  let adm = (await admin('GET', '/api/admin/store')).body;
  assert.equal(adm.shops[0].status, 'pending');
  assert.equal(adm.pendingProducts.length, 1);
  assert.equal((await fetch(`${base}/api/admin/store/products/${prod.id}/image`, { headers: { authorization: `Bearer ${ADMIN}` } })).status, 200);
  assert.equal((await admin('POST', `/api/admin/store/shops/${seller.userId}/status`, { status: 'active' })).status, 200);
  assert.equal((await buyer.call('GET', '/api/store/products')).length, 0, 'produit pas encore vérifié');
  assert.equal((await admin('POST', `/api/admin/store/products/${prod.id}/status`, { status: 'active' })).status, 200);

  let list = await buyer.call('GET', '/api/store/products?category=energie');
  assert.equal(list.length, 1);
  assert.equal(list[0].isNew, true);
  assert.equal(list[0].shopName, 'KTS Énergie');
  assert.equal((await buyer.call('GET', '/api/store/products?category=evenements')).length, 0);
  assert.equal((await buyer.call('GET', '/api/store/products?q=solaire')).length, 1);
  assert.equal((await fetch(`${base}/api/store/products/${prod.id}/image`, { headers: { authorization: `Bearer ${buyer.token}` } })).status, 200);

  // Produit modifié : repasse en vérification.
  const edited = await seller.call('PUT', `/api/store/me/products/${prod.id}`, { name: 'Panneaux solaires 550 W', price: 65000, category: 'energie' });
  assert.equal(edited.status, 'pending');
  assert.equal((await buyer.call('GET', '/api/store/products')).length, 0);
  await admin('POST', `/api/admin/store/products/${prod.id}/status`, { status: 'active' });

  // Avis (pas sur sa propre boutique) et signalement.
  await assert.rejects(seller.call('PUT', `/api/store/shops/${seller.userId}/review`, { rating: 5 }), /propre/);
  await assert.rejects(buyer.call('PUT', `/api/store/shops/${seller.userId}/review`, { rating: 7 }), /étoiles/);
  assert.deepEqual(await buyer.call('PUT', `/api/store/shops/${seller.userId}/review`, { rating: 4, comment: 'Livraison rapide' }), { reviews: 1, rating: 4 });
  const page = await buyer.call('GET', `/api/store/shops/${seller.userId}`);
  assert.equal(page.products.length, 1);
  assert.equal(page.reviews[0].comment, 'Livraison rapide');
  assert.equal(page.myReview.rating, 4);
  await buyer.call('POST', '/api/store/reports', { shopId: seller.userId, productId: prod.id, reason: 'Prix trompeur' });
  adm = (await admin('GET', '/api/admin/store')).body;
  assert.equal(adm.reports.length, 1);
  await admin('POST', `/api/admin/store/reports/${adm.reports[0].id}/close`);
  assert.equal((await admin('GET', '/api/admin/store')).body.reports.length, 0);

  // Bêta : commande refusée tant que la case n'est pas cochée.
  const order = { shopId: seller.userId, items: [{ id: prod.id, qty: 2 }], method: 'wave', payerPhone: '+223 76 00 00 00' };
  await assert.rejects(buyer.call('POST', '/api/store/orders', order), /Pas disponible pour le moment/);
  const st = await admin('PUT', '/api/admin/settings', { storePaymentsOpen: true });
  assert.equal(st.body.storePaymentsOpen, true);
  assert.equal(st.body.paymentsOpen, false, 'les autres paiements restent fermés');

  // Paiement ouvert : argent bloqué, reçu par l'acheteur, puis reversé au vendeur moins la commission.
  await admin('PUT', '/api/admin/store/settings', { commission: 10, payment: 'Envoie le montant au 70 00 00 00 (Orange Money)' });
  const made = await buyer.call('POST', '/api/store/orders', order);
  assert.equal(made.order.total, 130000);
  assert.equal(made.order.commission, 13000);
  assert.equal(made.order.payout, 117000);
  assert.match(made.payment, /70 00 00 00/);
  await assert.rejects(buyer.call('POST', `/api/store/orders/${made.order.id}/received`), /confirmation/);
  assert.equal((await admin('POST', `/api/admin/store/orders/${made.order.id}/status`, { status: 'released' })).status, 400);
  assert.equal((await admin('POST', `/api/admin/store/orders/${made.order.id}/status`, { status: 'paid' })).body.status, 'paid');
  assert.equal((await seller.call('GET', '/api/store/me')).orders[0].status, 'paid');
  assert.equal((await buyer.call('POST', `/api/store/orders/${made.order.id}/received`)).status, 'received');
  assert.equal((await admin('POST', `/api/admin/store/orders/${made.order.id}/status`, { status: 'released' })).body.status, 'released');
  assert.equal((await buyer.call('GET', '/api/store/orders'))[0].status, 'released');
  await admin('PUT', '/api/admin/settings', { storePaymentsOpen: false });

  // Boutique suspendue : plus visible.
  await admin('POST', `/api/admin/store/shops/${seller.userId}/status`, { status: 'suspended' });
  assert.equal((await buyer.call('GET', '/api/store/products')).length, 0);
  await assert.rejects(seller.call('POST', '/api/store/me/products', { name: 'Autre', price: 1000, category: 'tech' }), /suspendue/);
});
