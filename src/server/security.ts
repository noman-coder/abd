// Password protection.
//  1. Passwords never leave the server in any JSON response.
//  2. A write without a password keeps the stored one (no data is lost).
//  3. Only the admin, or the user himself, may change an existing account's login fields.
// No table or column is changed.
import crypto from 'crypto';
import type { Express, Request, Response, NextFunction } from 'express';
import { getRequestActor } from './session.js';
import { isDbConnected, query } from './db.js';

/** Random per server start. Lets the server's own app APIs read full records. */
export const INTERNAL_KEY = crypto.randomBytes(32).toString('hex');

const HIDDEN = new Set(['password', 'adminPasswordOverride']);
export const scrub = (body: any) => JSON.parse(JSON.stringify(body, (k, v) => (HIDDEN.has(k) ? undefined : v)));

const isInternal = (req: Request) => req.get('x-internal-key') === INTERNAL_KEY;
const lower = (v: any) => String(v || '').trim().toLowerCase();
const digits = (v: any) => String(v || '').replace(/[\s-]/g, '');

export function installSecurity(app: Express, getUsers: () => any[]) {
  app.use((req, res, next) => {
    if (!isInternal(req)) {
      const json = res.json.bind(res);
      res.json = (body: any) => json(body === undefined ? body : scrub(body));
    }
    next();
  });

  // MySQL is authoritative; memory fills in when MySQL is not in use
  const storedUsers = async (): Promise<any[]> => {
    const memory = getUsers().filter(Boolean);
    if (!isDbConnected()) return memory;
    const rows = await query('SELECT id, email, phone, password, role, status FROM users');
    const ids = new Set(rows.map((r: any) => r.id));
    return [...rows, ...memory.filter(u => !ids.has(u.id))];
  };

  const find = (all: any[], u: any) =>
    all.find(x => x.id === u.id) ||
    all.find(x => (u.email && lower(x.email) === lower(u.email)) || (u.phone && digits(x.phone) === digits(u.phone)));

  /** Returns the safe version of an incoming user, or null if this caller may not write it. */
  const guard = (req: Request, all: any[], u: any): any => {
    const actor = getRequestActor(req);
    const admin = isInternal(req) || actor?.role === 'admin';
    const old = find(all, u);
    if (!old) return admin || !u.role || u.role === 'customer' ? u : null; // only admin creates workers
    const self = actor?.id === old.id && u.id === old.id;
    // Someone else's email / phone on a different id would overwrite that account in MySQL
    if (!admin && u.id !== old.id) return null;
    const safe = { ...u };
    if (!safe.password || (!admin && !self)) safe.password = old.password;
    if (!admin) {
      safe.role = old.role;
      safe.status = old.status;
      if (!self) { safe.email = old.email; safe.phone = old.phone; }
    }
    return safe;
  };

  const protect = async (req: Request, res: Response, next: NextFunction) => {
    if (req.method !== 'POST') return next();
    try {
      if (Array.isArray(req.body?.users)) {
        const all = await storedUsers();
        req.body.users = req.body.users.filter(Boolean).map((u: any) => guard(req, all, u)).filter(Boolean);
      } else if (req.baseUrl === '/api/users' && req.path === '/' && req.body?.id) {
        const safe = guard(req, await storedUsers(), req.body);
        if (!safe) return res.status(403).json({ success: false, error: 'Ijazat nahi hai. Logout kar ke dobara login karen.' });
        req.body = safe;
      }
      next();
    } catch (e: any) {
      console.warn('[Security] user check failed:', e.message);
      res.status(503).json({ success: false, error: 'Database se rabta nahi ho saka.' }); // never write blind
    }
  };
  app.use('/api/users', protect);
  app.use('/api/sync/all-state', protect);

  // Restoring a backup that has no passwords must keep the current ones
  app.use('/api/db/snapshot/restore', async (req, res, next) => {
    const users = req.body?.snapshot?.data?.users || req.body?.data?.users;
    if (!Array.isArray(users)) return next();
    try {
      const all = await storedUsers();
      for (const u of users) if (u && !u.password) u.password = find(all, u)?.password || crypto.randomBytes(9).toString('base64url');
      next();
    } catch {
      res.status(503).json({ success: false, error: 'Database se rabta nahi ho saka.' });
    }
  });
}
