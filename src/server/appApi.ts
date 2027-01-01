// Secure APIs for the Flutter apps. They reuse the existing routes internally,
// so MySQL, memory cache and snapshots behave exactly as before.
import crypto from 'crypto';
import type { Express, Request, Response } from 'express';
import { INTERNAL_KEY } from './security.js';
import { issueSessionToken, getRequestActor, SessionActor } from './session.js';

// FCM HTTP v1 with topics (no device tokens to store). Off when the secret is missing.
let access = { token: '', until: 0 };
async function push(topic: string, title: string, body: string) {
  try {
    const raw = process.env.FIREBASE_SERVICE_ACCOUNT;
    if (!raw) return;
    const sa = JSON.parse(raw);
    if (Date.now() > access.until) {
      const enc = (o: any) => Buffer.from(JSON.stringify(o)).toString('base64url');
      const iat = Math.floor(Date.now() / 1000);
      const data = `${enc({ alg: 'RS256', typ: 'JWT' })}.${enc({ iss: sa.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud: 'https://oauth2.googleapis.com/token', iat, exp: iat + 3600 })}`;
      const jwt = `${data}.${crypto.sign('RSA-SHA256', Buffer.from(data), sa.private_key).toString('base64url')}`;
      const r: any = await (await fetch('https://oauth2.googleapis.com/token', { method: 'POST', body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: jwt }) })).json();
      if (!r.access_token) throw new Error('FCM login failed');
      access = { token: r.access_token, until: Date.now() + 50 * 60000 };
    }
    const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${access.token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ message: { topic, notification: { title, body }, android: { priority: 'HIGH' } } }),
    });
    if (!res.ok) console.warn('[Push]', res.status);
  } catch (e: any) {
    console.warn('[Push]', e.message);
  }
}

export function registerAppApi(app: Express, port: number | string) {
  const call = async (path: string, method = 'GET', body?: any, auth?: string): Promise<any> => {
    const r = await fetch(`http://127.0.0.1:${port}${path}`, {
      method,
      headers: { 'Content-Type': 'application/json', 'x-internal-key': INTERNAL_KEY, ...(auth ? { Authorization: auth } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    });
    const d: any = await r.json();
    if (!r.ok) throw Object.assign(new Error(d.error || 'Server error'), { code: r.status });
    return d;
  };
  const fail = (code: number, msg: string) => Object.assign(new Error(msg), { code });
  const safe = ({ password, ...u }: any) => u;
  const allUsers = async (): Promise<any[]> => (await call('/api/users')).users;
  const allOrders = async (): Promise<any[]> => (await call('/api/orders')).orders;
  const email = (p: any) => call('/api/notifications/dispatch-email', 'POST', p)
    .catch(e => console.warn('[App API email]', e.message));
  const mailData = (o: any) => ({ ...o, serviceName: o.serviceDetails?.serviceName || o.transportDetails?.vehicleName || o.deliveryDetails?.itemName });

  // role === null: public route. Otherwise a valid token of an ACTIVE user with that role is required.
  const route = (role: string | null, fn: (req: Request, me: any) => Promise<any>) =>
    async (req: Request, res: Response) => {
      try {
        let me: any = null;
        if (role) {
          const actor: SessionActor | null = getRequestActor(req);
          if (!actor) throw fail(401, 'Dobara login karen.');
          me = (await allUsers()).find(u => u.id === actor.id);
          if (!me || me.role !== role || me.status !== 'active') throw fail(403, 'Ijazat nahi hai.');
        }
        res.json({ success: true, ...(await fn(req, me)) });
      } catch (e: any) {
        res.status(e.code || 500).json({ success: false, error: e.code ? e.message : 'Server error' });
      }
    };

  // New order (website or app) -> notify admins. Old orders re-sent by a sync are ignored.
  const notified = new Set<string>();
  app.use((req, res, next) => {
    if (req.method === 'POST' && req.path === '/api/orders') {
      res.on('finish', () => {
        const o = req.body;
        if (res.statusCode >= 300 || !o?.id || notified.has(o.id)) return;
        if (o.status !== 'pending' || !(Math.abs(Date.now() - Date.parse(o.createdAt)) < 10 * 60000)) return;
        notified.add(o.id);
        void push('admins', 'Naya order', `#${o.id}  Rs ${o.pricing?.total}`);
      });
    }
    next();
  });

  // Notify the customer on status / extra-work changes, whether they come from website or app
  app.use((req, res, next) => {
    const m = req.path.match(/^\/api\/orders\/([^/]+)\/(status|extra-work)$/);
    if (m && ['PATCH', 'POST'].includes(req.method)) {
      res.on('finish', () => {
        if (res.statusCode >= 300) return;
        void allOrders().then(list => {
          const o = list.find(x => x.id === decodeURIComponent(m[1]));
          if (o) return push(`user-${o.customerId}`, `Order #${o.id}`, m[2] === 'status' ? `Status: ${String(o.status).replace(/_/g, ' ')}` : 'Extra kaam ki manzoori chahiye');
        }).catch(e => console.warn('[Push]', e.message));
      });
    }
    next();
  });

  app.post('/api/app/login', route(null, async req => {
    const d = await call('/api/auth/login', 'POST', req.body);
    if (d.user.status && d.user.status !== 'active') throw fail(403, 'Account block hai.');
    return { token: d.token, user: safe(d.user) };
  }));

  app.post('/api/app/register', route(null, async req => {
    const name = String(req.body.name || '').trim();
    const mail = String(req.body.email || '').trim().toLowerCase();
    const phone = String(req.body.phone || '').replace(/[\s-]/g, '');
    const password = String(req.body.password || '');
    if (!name || !mail.includes('@') || phone.length < 10 || password.length < 6)
      throw fail(400, 'Naam, sahi email, phone aur kam az kam 6 harf ka password den.');
    const clash = (await allUsers()).some(u => String(u.email).toLowerCase() === mail || String(u.phone || '').replace(/[\s-]/g, '') === phone);
    if (clash) throw fail(409, 'Is email ya phone se account pehle se hai.');
    const user = { id: `usr-${crypto.randomUUID().slice(0, 12)}`, name, email: mail, phone, password, role: 'customer', status: 'active', avatar: '', walletBalance: 0 };
    await call('/api/users', 'POST', user);
    return { token: issueSessionToken(user), user: safe(user) };
  }));

  app.get('/api/app/me/orders', route('customer', async (_req, me) =>
    ({ orders: (await allOrders()).filter(o => o.customerId === me.id) })));

  app.post('/api/app/me/orders', route('customer', async (req, me) => {
    const b = req.body;
    const num = (v: any, d = 0) => (Number.isFinite(Number(v)) && Number(v) >= 0 ? Number(v ?? d) : d);
    const catalog = await call('/api/catalog');
    // Price is calculated here, never trusted from the phone
    let base = 0, fee = 0, amount = 0, helper = 0, platform = 0;
    if (b.category === 'custom_delivery' && b.deliveryDetails) {
      base = b.deliveryDetails.isUrgent ? 350 : 220; fee = 150; platform = 50;
      amount = num(b.deliveryDetails.estimatedBudget);
    } else if (b.category === 'home_services') {
      const s = catalog.services?.find((x: any) => x.id === b.serviceDetails?.serviceId && x.isPublished !== false);
      if (!s) throw fail(400, 'Ye service server par mojood nahi.');
      base = num(s.basePrice);
      fee = num(s.equipmentFee ?? 350) + (b.serviceDetails.urgentDispatch ? num(s.urgentDispatchFee) : 0);
    } else if (b.category === 'transport_cargo') {
      const v = catalog.vehicles?.find((x: any) => x.id === b.transportDetails?.vehicleId && x.isPublished !== false);
      if (!v) throw fail(400, 'Ye gaari server par mojood nahi.');
      base = num(v.baseFare); platform = 150;
      fee = num(b.transportDetails.estimatedDistanceKm) * num(v.perKmRate);
      helper = b.transportDetails.needsHelper ? num(v.helperRate, 500) : 0;
    } else throw fail(400, 'Order sahi nahi hai.');

    const now = new Date().toISOString();
    const order = {
      id: `OS-${crypto.randomUUID().slice(0, 8).toUpperCase()}`, category: b.category,
      deliveryDetails: b.deliveryDetails, serviceDetails: b.serviceDetails, transportDetails: b.transportDetails,
      customerId: me.id, customerName: String(b.customerName || me.name), customerPhone: String(b.customerPhone || me.phone),
      deliveryAddress: String(b.deliveryAddress || ''), status: 'pending', createdAt: now, updatedAt: now,
      paymentMethod: 'cod', paymentStatus: 'pending', currentStepIndex: 0,
      timeline: [{ status: 'pending', label: 'Order placed', timestamp: now }],
      pricing: { baseFee: base, serviceOrDeliveryFee: fee, itemOrDistanceBudget: amount, helperFee: helper, platformFee: platform, total: base + fee + amount + helper + platform },
    };
    await call('/api/orders', 'POST', order);
    const mail = { orderId: order.id, orderData: mailData(order) };
    void email({ ...mail, recipientRole: 'admin', title: `[Khanewal Connect] Naya order #${order.id}` });
    void email({ ...mail, recipientRole: 'customer', recipientEmail: me.email, recipientName: me.name, title: `Aap ka order mil gaya #${order.id}` });
    return { order };
  }));

  const codes = new Map<string, { code: string; until: number; tries: number }>();
  const byEmail = async (mail: any) => (await allUsers()).find(u => u.role === 'customer' && String(u.email).toLowerCase() === String(mail || '').trim().toLowerCase());
  const mine = async (req: Request, me: any) => {
    const o = (await allOrders()).find(x => x.id === req.params.id && x.customerId === me.id);
    if (!o) throw fail(404, 'Order nahi mila.');
    return o;
  };

  app.post('/api/app/forgot', route(null, async req => {
    const u = await byEmail(req.body.email);
    const old = u && codes.get(u.id);
    if (u && !(old && old.until - Date.now() > 9 * 60000)) { // one mail per minute
      const code = String(crypto.randomInt(100000, 1000000));
      codes.set(u.id, { code, until: Date.now() + 10 * 60000, tries: 0 });
      await email({ recipientRole: 'customer', recipientEmail: u.email, recipientName: u.name, title: 'Password reset code', message: `Aap ka code: ${code} (10 minute tak)` });
    }
    return {}; // same answer whether the account exists or not
  }));

  app.post('/api/app/reset', route(null, async req => {
    const u = await byEmail(req.body.email);
    const c = u && codes.get(u.id);
    const password = String(req.body.password || '');
    if (password.length < 6) throw fail(400, 'Password kam az kam 6 harf ka ho.');
    if (!c || c.until < Date.now() || c.tries++ >= 5 || c.code !== String(req.body.code).trim()) throw fail(400, 'Code ghalat ya purana hai.');
    await call('/api/users', 'POST', { ...u, password });
    codes.delete(u.id);
    return {};
  }));

  app.post('/api/app/me/profile', route('customer', async (req, me) => {
    const name = String(req.body.name || '').trim(), phone = String(req.body.phone || '').replace(/[\s-]/g, '');
    if (!name || phone.length < 10) throw fail(400, 'Naam aur sahi phone den.');
    if ((await allUsers()).some(u => u.id !== me.id && String(u.phone || '').replace(/[\s-]/g, '') === phone)) throw fail(409, 'Ye phone kisi aur account par hai.');
    const user = { ...me, name, phone, address: String(req.body.address || '') };
    await call('/api/users', 'POST', user);
    return { user: safe(user) };
  }));

  app.post('/api/app/me/orders/:id/cancel', route('customer', async (req, me) => {
    const o = await mine(req, me);
    if (o.status !== 'pending' || o.assignedProviderId) throw fail(409, 'Ab ye order cancel nahi ho sakta.');
    await call(`/api/orders/${encodeURIComponent(o.id)}/status`, 'PATCH', { status: 'cancelled', stepIndex: 0 }, String(req.headers.authorization));
    void push('admins', 'Order cancel', `#${o.id}`);
    void email({ recipientRole: 'admin', orderId: o.id, title: `Order #${o.id} customer ne cancel kiya`, message: `${me.name} ${me.phone}` });
    return {};
  }));

  app.post('/api/app/me/orders/:id/review', route('customer', async (req, me) => {
    const o = await mine(req, me);
    const rating = Math.round(Number(req.body.rating));
    if (o.status !== 'completed' || o.review || !(rating >= 1 && rating <= 5)) throw fail(400, 'Review nahi ho sakta.');
    await call('/api/orders', 'POST', { ...o, review: { rating, comment: String(req.body.comment || '').slice(0, 300), reviewedAt: new Date().toISOString() } });
    return {};
  }));

  app.get('/api/app/admin/orders', route('admin', async () => ({ orders: await allOrders() })));
  app.get('/api/app/admin/users', route('admin', async () => ({ users: (await allUsers()).map(safe) })));

  app.patch('/api/app/admin/orders/:id/status', route('admin', async req => {
    await call(`/api/orders/${encodeURIComponent(req.params.id)}/status`, 'PATCH', req.body, String(req.headers.authorization));
    const o = (await allOrders()).find(x => x.id === req.params.id);
    const c = o && (await allUsers()).find(u => u.id === o.customerId);
    if (c?.email) void email({ recipientRole: 'customer', recipientEmail: c.email, recipientName: c.name, orderId: o.id, orderData: mailData(o), title: `Order #${o.id}: ${String(o.status).replace(/_/g, ' ')}` });
    return {};
  }));

  app.patch('/api/app/admin/users/:id', route('admin', async req => {
    const u = (await allUsers()).find(x => x.id === req.params.id);
    if (!u || u.role === 'admin') throw fail(404, 'User nahi mila.');
    // full record is sent back so the password is kept
    await call('/api/users', 'POST', { ...u, status: req.body.status === 'active' ? 'active' : 'blocked' });
    return {};
  }));

  const remove = async (path: string) => {
    const r = await fetch(`http://127.0.0.1:${port}${path}`, { method: 'DELETE',
      headers: { 'x-reset-pass': (process.env.RESET_PASS || process.env.VITE_RESET_PASS || process.env.RESET_KEY || process.env.VITE_RESET_KEY || 'RESET_PASS').trim() } });
    if (!r.ok) throw fail(r.status, 'Delete nahi hua.');
    return {};
  };
  const paths: Record<string, string> = { orders: '/api/orders', users: '/api/users', services: '/api/catalog/services', vehicles: '/api/catalog/vehicles' };
  app.delete('/api/app/admin/:kind/:id', route('admin', async req => {
    const { kind, id } = req.params as Record<string, string>;
    if (!paths[kind]) throw fail(404, 'Ghalat request.');
    if (kind === 'users' && (await allUsers()).find(u => u.id === id)?.role === 'admin') throw fail(400, 'Admin delete nahi ho sakta.');
    return remove(`${paths[kind]}/${encodeURIComponent(id)}`);
  }));

  app.post('/api/app/admin/order', route('admin', async req => {
    const o = (await allOrders()).find(x => x.id === req.body.id);
    const total = Number(req.body.total);
    if (!o || !(total >= 0)) throw fail(400, 'Order ya total sahi nahi.');
    const { customerName, customerPhone, deliveryAddress } = req.body;
    await call('/api/orders', 'POST', { ...o, customerName, customerPhone, deliveryAddress, pricing: { ...o.pricing, total } });
    return {};
  }));

  app.post('/api/app/admin/user', route('admin', async req => {
    const b = req.body, all = await allUsers();
    const old = all.find(u => u.id === b.id);
    const name = String(b.name || '').trim(), email = String(b.email || '').trim().toLowerCase();
    const phone = String(b.phone || '').replace(/[\s-]/g, ''), password = String(b.password || '');
    if (old?.role === 'admin' || !['customer', 'provider'].includes(b.role)) throw fail(400, 'Role customer ya provider likhen.');
    if (!name || !email.includes('@') || phone.length < 10 || (!old && password.length < 6)) throw fail(400, 'Naam, email, phone aur password (6+) sahi den.');
    if (all.some(u => u.id !== old?.id && (String(u.email).toLowerCase() === email || String(u.phone || '').replace(/[\s-]/g, '') === phone))) throw fail(409, 'Email ya phone pehle se hai.');
    await call('/api/users', 'POST', { status: 'active', avatar: '', walletBalance: 0, ...old, id: old?.id || `usr-${crypto.randomUUID().slice(0, 12)}`,
      name, email, phone, role: b.role, password: password || old?.password });
    return {};
  }));

  // Add or edit a service / vehicle. A new one copies the first item so the website gets every field.
  app.post('/api/app/admin/item', route('admin', async req => {
    const { type, id, name } = req.body, price = Number(req.body.price);
    const t = type === 'vehicles' ? 'vehicles' : 'services';
    const list: any[] = (await call('/api/catalog'))[t] || [];
    const old = id ? list.find(x => x.id === id) : list[0];
    if (!old || !String(name || '').trim() || !(price >= 0)) throw fail(400, 'Naam aur price sahi den.');
    const item = { ...old, id: id || `${t}-${crypto.randomUUID().slice(0, 8)}`, name: String(name).trim(),
      [t === 'vehicles' ? 'baseFare' : 'basePrice']: price, updatedAt: Date.now() };
    const d = await call('/api/catalog', 'POST', { [t]: [item], partial: true, base: { [t]: { [item.id]: id ? old.updatedAt || 0 : 0 } } });
    return { conflicts: d.conflicts };
  }));

  app.get('/api/app/admin/settings', route('admin', async () => ({ settings: (await call('/api/settings')).settings })));
  app.post('/api/app/admin/settings', route('admin', async req => { await call('/api/settings', 'POST', req.body); return {}; }));

  app.patch('/api/app/admin/catalog', route('admin', async req => {
    const { type, id, price, isPublished } = req.body;
    const key = type === 'vehicles' ? 'baseFare' : 'basePrice';
    const item = (await call('/api/catalog'))[type === 'vehicles' ? 'vehicles' : 'services']?.find((x: any) => x.id === id);
    const change = typeof isPublished === 'boolean' ? { isPublished } : { [key]: Number(price) };
    if (!item || (typeof isPublished !== 'boolean' && !(Number(price) >= 0))) throw fail(400, 'Price sahi nahi.');
    const t = type === 'vehicles' ? 'vehicles' : 'services';
    const d = await call('/api/catalog', 'POST', { [t]: [{ ...item, ...change, updatedAt: Date.now() }], partial: true, base: { [t]: { [id]: item.updatedAt || 0 } } });
    return { conflicts: d.conflicts };
  }));
}
