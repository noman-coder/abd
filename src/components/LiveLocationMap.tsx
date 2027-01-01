import React, { useEffect, useRef, useState } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import { Store, authHeaders } from '../services/store';

export const isLiveStatus = (s: string) => ['assigned', 'on_the_way', 'work_started'].includes(s);

type Point = { lat: number; lng: number; at: number } | null;

const KHANEWAL: [number, number] = [30.3017, 71.9321];

const km = (a: NonNullable<Point>, b: NonNullable<Point>) => L.latLng(a.lat, a.lng).distanceTo([b.lat, b.lng]) / 1000;

export const LiveLocationMap: React.FC<{ orderId: string }> = ({ orderId }) => {
  const box = useRef<HTMLDivElement>(null);
  const map = useRef<L.Map | null>(null);
  const markers = useRef<Record<string, L.CircleMarker>>({});
  const fitted = useRef(0);
  const [points, setPoints] = useState<{ provider: Point; customer: Point }>({ provider: null, customer: null });
  const [sharing, setSharing] = useState(true);
  const [error, setError] = useState('');

  const role = Store.getCurrentUser()?.role; // admin only watches
  const url = `/api/orders/${encodeURIComponent(orderId)}/location`;

  const call = async (body?: object) => {
    try {
      const r = await fetch(url, body
        ? { method: 'POST', headers: { 'Content-Type': 'application/json', ...authHeaders() }, body: JSON.stringify(body) }
        : { headers: authHeaders() });
      const d = await r.json();
      if (r.ok) { setPoints({ provider: d.provider, customer: d.customer }); setError(''); }
      else setError(d.error || 'Server error');
    } catch { setError('Internet se rabta nahi ho saka.'); }
  };

  // Map (free OpenStreetMap tiles, no API key)
  useEffect(() => {
    const m = L.map(box.current!).setView(KHANEWAL, 13);
    L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', { maxZoom: 19, attribution: '© OpenStreetMap' }).addTo(m);
    map.current = m;
    return () => { m.remove(); map.current = null; markers.current = {}; };
  }, []);

  // Get the other side's position every 5 seconds
  useEffect(() => {
    call();
    const t = setInterval(() => call(), 5000);
    return () => clearInterval(t);
  }, [orderId]);

  // Send my own position
  useEffect(() => {
    if (!sharing || (role !== 'customer' && role !== 'provider')) return;
    if (!navigator.geolocation) { setError('Is phone / browser mein location support nahi.'); return; }
    let last: GeolocationPosition | null = null;
    let sentAt = 0;
    const send = () => {
      if (!last) return;
      sentAt = Date.now();
      call({ lat: last.coords.latitude, lng: last.coords.longitude });
    };
    const watch = navigator.geolocation.watchPosition(
      p => { last = p; if (Date.now() - sentAt > 4000) send(); },
      () => setError('Location nahi mili. GPS on karen aur permission den.'),
      { enableHighAccuracy: true, maximumAge: 5000, timeout: 20000 }
    );
    const beat = setInterval(send, 20000); // standing still must not look offline
    let lock: any;
    (navigator as any).wakeLock?.request('screen').then((l: any) => { lock = l; }).catch(() => {});
    return () => {
      navigator.geolocation.clearWatch(watch);
      clearInterval(beat);
      lock?.release().catch(() => {});
    };
  }, [orderId, sharing, role]);

  // Draw markers
  useEffect(() => {
    const m = map.current;
    if (!m) return;
    const seen: [number, number][] = [];
    ([['provider', 'Rider', '#f59e0b'], ['customer', 'Customer', '#10b981']] as const).forEach(([k, label, color]) => {
      const p = points[k];
      if (!p) { markers.current[k]?.remove(); delete markers.current[k]; return; }
      seen.push([p.lat, p.lng]);
      if (markers.current[k]) markers.current[k].setLatLng([p.lat, p.lng]);
      else markers.current[k] = L.circleMarker([p.lat, p.lng], { radius: 10, color: '#fff', weight: 3, fillColor: color, fillOpacity: 1 })
        .bindTooltip(label, { permanent: true, direction: 'top' }).addTo(m);
    });
    // Zoom only when someone appears, so the user can pan freely afterwards
    if (seen.length > fitted.current) m.fitBounds(L.latLngBounds(seen), { padding: [40, 40], maxZoom: 16 });
    fitted.current = seen.length;
  }, [points]);

  const { provider, customer } = points;
  const other = role === 'provider' ? customer : provider;

  return (
    <div className="rounded-2xl overflow-hidden border border-amber-500/40 bg-slate-900 text-slate-100">
      <div ref={box} className="h-64 w-full relative z-0" />
      <div className="p-3 text-xs space-y-2">
        <div className="flex items-center justify-between gap-2">
          <span className="font-semibold">
            {provider && customer
              ? `Fasla: ${km(provider, customer).toFixed(2)} km (seedha)`
              : other ? 'Live location mil rahi hai' : role === 'provider' ? 'Customer ki location ka intezar' : 'Rider ki location ka intezar'}
          </span>
          {(role === 'customer' || role === 'provider') && (
            <button
              type="button"
              onClick={() => { if (sharing) call({ stop: true }); setSharing(!sharing); }}
              className="px-3 py-1.5 rounded-lg bg-amber-400 text-slate-950 font-bold cursor-pointer"
            >
              {sharing ? 'Meri location band karen' : 'Meri location share karen'}
            </button>
          )}
        </div>
        {other && (
          <a className="text-amber-300 underline" target="_blank" rel="noreferrer"
            href={`https://www.google.com/maps/dir/?api=1&destination=${other.lat},${other.lng}`}>
            Google Maps mein rasta dekhen
          </a>
        )}
        {error && <p className="text-red-300">{error}</p>}
      </div>
    </div>
  );
};
