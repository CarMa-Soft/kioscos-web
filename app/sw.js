// Service worker: para instalar la app y para que ABRA SIN INTERNET (vender en un lugar sin señal, en el celular).
// Guarda en el aparato una copia de los archivos de la app cada vez que se abre con internet:
// - La página (index.html y las demás): primero internet; si no hay (o tarda más de unos segundos), la copia guardada.
// - JS y CSS: al publicar llevan ?v=<commit> (pages.yml), así que cada versión es un juego fijo de archivos. Se usa la copia
//   si la hay y si no se pide. Cuando llega de internet la página de inicio de otra versión, se borran los de las viejas.
// - Las librerías de cdn.jsdelivr.net (con la versión en la dirección): la copia si la hay.
// - Los datos (Supabase) y version.json no pasan por acá: siempre a internet.
// Lo que la app necesita sin internet (catálogo, caja, usuario, ventas guardadas) lo guarda ella misma (sinconexion.js).
const ALCANCE = self.registration.scope;
const COPIA = 'vendalia:' + ALCANCE;   // la app y /prueba/ tienen cada una la suya
const ESPERA_MS = 4000;                // con señal débil, a los 4 s se abre la copia guardada
const INICIO = [ALCANCE, ALCANCE + 'index.html'];

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));

self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin === location.origin) {
    if (!req.url.startsWith(ALCANCE) || url.pathname.endsWith('/version.json')) return;
    if (req.mode === 'navigate') return e.respondWith(pagina(e, url));
    if (url.searchParams.has('v')) return e.respondWith(primeroCopia(e, req));
    return e.respondWith(primeroRed(e, req));
  }
  if (url.hostname === 'cdn.jsdelivr.net') e.respondWith(primeroCopia(e, req));
});

const conTiempo = (promesa, ms) => Promise.race([promesa, new Promise((_, mal) => setTimeout(() => mal(new Error('tarda')), ms))]);

// La página: primero internet; si no hay, la copia de esa página (o la de inicio)
async function pagina(e, url) {
  const cache = await caches.open(COPIA);
  const clave = url.origin + url.pathname;
  const red = fetch(e.request).then(async r => {
    if (r.ok) {
      await cache.put(clave, r.clone());
      if (INICIO.includes(clave)) await limpiarVersiones(cache, await r.clone().text());
    }
    return r;
  });
  e.waitUntil(red.catch(() => {}));
  try { return await conTiempo(red, ESPERA_MS); } catch {
    const copia = await cache.match(clave) || await cache.match(INICIO[1]) || await cache.match(INICIO[0]);
    if (copia) return copia;
    try { return await red; } catch { return sinConexion(); }
  }
}

// Borra los JS y CSS de versiones que ya no usa la página de inicio recién bajada
async function limpiarVersiones(cache, html) {
  const v = html.match(/\?v=([\w-]+)/)?.[1];
  if (!v) return;
  for (const r of await cache.keys()) {
    const u = new URL(r.url);
    if (u.origin === location.origin && u.searchParams.has('v') && u.searchParams.get('v') !== v) await cache.delete(r);
  }
}

async function primeroCopia(e, req) {
  const cache = await caches.open(COPIA);
  const copia = await cache.match(req);
  if (copia) return copia;
  const r = await fetch(req);
  if (r.ok) e.waitUntil(cache.put(req, r.clone()));
  return r;
}

async function primeroRed(e, req) {
  const cache = await caches.open(COPIA);
  try {
    const r = await fetch(req);
    if (r.ok) e.waitUntil(cache.put(req, r.clone()));
    return r;
  } catch (err) {
    const copia = await cache.match(req, { ignoreSearch: true });
    if (copia) return copia;
    throw err;
  }
}

// Nunca se abrió con internet en este aparato (no hay copia): un aviso en vez de la página de error del navegador
const sinConexion = () => new Response(
  `<!doctype html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Sin conexión · Vendalia</title></head>
  <body style="margin:0;min-height:100vh;display:grid;place-items:center;background:#f5f6f8;color:#101828;font-family:system-ui,sans-serif;text-align:center;padding:24px">
  <div><h2 style="margin:0 0 .5rem">Sin conexión</h2><p style="color:#475467;margin:0 0 1.2rem">Para usarla sin internet, la app se tiene que haber abierto<br>al menos una vez con internet en este aparato.</p>
  <a href="" style="display:inline-block;padding:.7rem 1.4rem;border-radius:10px;background:#067647;color:#fff;text-decoration:none">Reintentar</a></div>
  </body></html>`,
  { headers: { 'Content-Type': 'text/html; charset=utf-8' } });
