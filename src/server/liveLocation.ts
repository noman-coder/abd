// Live location of rider/provider and customer for an ACTIVE order.
// Kept only in memory (never written to MySQL or snapshots) and removed when stale or the job ends.
import type { Express, Request, Response } from 'express';
import { getRequestActor } from './session.js';

type Point = { lat: number; lng: number; at: number };
type Pair = { provider?: Point; customer?: Point };

const ACTIVE = ['assigned', 'on_the_way', 'work_started'];
const STALE_MS = 2 * 60 * 1000;
const live = new Map<string, Pair>();

export function registerLiveLocationRoutes(app: Express, getOrders: () => any[]) {
  const handle = (req: Request, res: Response) => {
    res.set('Cache-Control', 'no-store');
    const fail = (code: number, error: string) => res.status(code).json({ success: false, error });

    const actor = getRequestActor(req);
    if (!actor) return fail(401, 'Logout kar ke dobara login karen.');
    const order = getOrders().find(o => o.id === req.params.id);
    if (!order) return fail(404, 'Order nahi mila.');

    const who = actor.role === 'provider' && order.assignedProviderId === actor.id ? 'provider'
      : actor.role === 'customer' && order.customerId === actor.id ? 'customer'
      : null;
    if (!who && actor.role !== 'admin') return fail(403, 'Ijazat nahi hai.');

    if (!ACTIVE.includes(order.status)) {
      live.delete(order.id);
      return fail(409, 'Live location sirf chalte hue order par hoti hai.');
    }

    const pair: Pair = live.get(order.id) || {};
    if (req.method === 'POST') {
      if (!who) return fail(403, 'Ijazat nahi hai.');
      if (req.body?.stop) {
        delete pair[who];
      } else {
        const lat = Number(req.body?.lat), lng = Number(req.body?.lng);
        if (!Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 90 || Math.abs(lng) > 180) {
          return fail(400, 'Location sahi nahi.');
        }
        pair[who] = { lat, lng, at: Date.now() };
      }
      live.set(order.id, pair);
    }

    for (const k of ['provider', 'customer'] as const) {
      if (pair[k] && Date.now() - pair[k]!.at > STALE_MS) delete pair[k];
    }
    return res.json({ success: true, provider: pair.provider || null, customer: pair.customer || null });
  };

  app.get('/api/orders/:id/location', handle);
  app.post('/api/orders/:id/location', handle);

  setInterval(() => {
    for (const [id, pair] of live) {
      const newest = Math.max(pair.provider?.at || 0, pair.customer?.at || 0);
      if (Date.now() - newest > STALE_MS) live.delete(id);
    }
  }, STALE_MS).unref();
}
