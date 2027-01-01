/* ═══════════════════════════════════════════════════════════════════
   Service Worker de Bio-centralis — Fase 1 del plan de app móvil
   (22-dic-2026). No existía ninguno antes; este es el primero.

   Hace dos cosas:
   1) Cachea el "cascarón" de la app (el propio index.html, el manifest
      y los íconos) para que al abrir la app no se vea una pantalla en
      blanco con spinner mientras carga de la red — se sirve de caché
      al instante y, si hay internet, se actualiza en segundo plano.
      Los DATOS (Supabase) nunca se cachean aquí: siempre van a la red,
      para no mostrar información vieja de colaboradores/asistencias/etc.
   2) Recibe las notificaciones push reales (evento 'push') y las
      muestra como notificación del sistema operativo — esto es lo que
      permite que un aviso llegue aunque el teléfono esté bloqueado o
      la pestaña/app cerrada, y es lo mismo que usará la app de Android
      (TWA) sin necesitar código adicional.
   ═══════════════════════════════════════════════════════════════════ */

/* Sube este número cada vez que cambie este archivo (o el cascarón que
   cachea) para forzar a los navegadores a descartar la caché vieja. */
const VERSION = 'bc-shell-v1';
const CACHE_CASCARON = `cascaron-${VERSION}`;
const ARCHIVOS_CASCARON = ['./', './index.html', './manifest.webmanifest', './icon-192.png', './icon-512.png', './icon-180.png'];

self.addEventListener('install', (ev) => {
  // No espera a que se cierren las pestañas viejas: activa la versión nueva en cuanto termina de cachear.
  ev.waitUntil(
    caches.open(CACHE_CASCARON)
      .then((cache) => cache.addAll(ARCHIVOS_CASCARON))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (ev) => {
  // Borra cachés de versiones anteriores (si quedó alguna de un despliegue viejo).
  ev.waitUntil(
    caches.keys()
      .then((nombres) => Promise.all(nombres.filter((n) => n !== CACHE_CASCARON).map((n) => caches.delete(n))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', (ev) => {
  const req = ev.request;
  // Solo GET se cachea; y solo para navegación de páginas y los archivos del cascarón —
  // todo lo demás (llamadas a Supabase, Storage, APIs) siempre va directo a la red.
  if (req.method !== 'GET') return;
  const esNavegacion = req.mode === 'navigate';
  const esArchivoCascaron = ARCHIVOS_CASCARON.some((a) => req.url.endsWith(a.replace('./', '')));
  if (!esNavegacion && !esArchivoCascaron) return;

  ev.respondWith(
    caches.match(esNavegacion ? './index.html' : req).then((cacheado) => {
      // "Stale-while-revalidate": responde de inmediato con lo cacheado (si hay) y, en
      // paralelo, pide la versión fresca a la red para que la SIGUIENTE apertura ya esté
      // actualizada — así nunca se ve una pantalla en blanco, pero tampoco se queda
      // pegada en una versión vieja de la app para siempre.
      const frescoPromesa = fetch(req).then((resp) => {
        if (resp && resp.ok) caches.open(CACHE_CASCARON).then((cache) => cache.put(esNavegacion ? './index.html' : req, resp.clone()));
        return resp;
      }).catch(() => null);
      return cacheado || frescoPromesa;
    })
  );
});

/* ── Notificaciones push ── */
self.addEventListener('push', (ev) => {
  let datos = { titulo: 'Bio-centralis', cuerpo: 'Tienes un aviso nuevo', url: './' };
  try { if (ev.data) datos = { ...datos, ...ev.data.json() }; } catch (_e) { /* si no viene JSON, se usa el genérico de arriba */ }
  ev.waitUntil(
    self.registration.showNotification(datos.titulo, {
      body: datos.cuerpo,
      icon: './icon-192.png',
      badge: './icon-192.png',
      data: { url: datos.url || './' },
      vibrate: [80, 40, 80],
    })
  );
});

/* Al tocar la notificación: si ya hay una pestaña/ventana de la app abierta, la enfoca y
   navega ahí dentro (sin abrir una pestaña nueva); si no hay ninguna, abre una. */
self.addEventListener('notificationclick', (ev) => {
  ev.notification.close();
  // Lote 1 de seguridad (23-dic-2026): el aviso solo puede llevar a una pantalla de la propia
  // app ("#bandeja") o al inicio. "./miperfil" (como lo manda el recordatorio diario de
  // tickets de TI) se cambia a "#miperfil", que es la forma que entiende la app; antes abría
  // una dirección que no existe. Si llega cualquier otra cosa (un enlace a otro sitio,
  // "javascript:", etc.) se abre el inicio de Bio-centralis. Es la misma regla que aplica la
  // función push-enviar; aquí se repite porque el recordatorio diario no pasa por ella.
  // Ojo: si no hay ventana abierta, se abre "./#pagina" y no "#pagina" solo, porque una
  // dirección que empieza con "#" se toma relativa a este archivo (sw.js) y abriría sw.js.
  const m = /^(?:#|\.\/)([A-Za-z0-9_-]{1,40})$/.exec(String(ev.notification.data?.url || './'));
  const destino = m ? '#' + m[1] : './';
  const abrir = m ? './#' + m[1] : './';
  ev.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((lista) => {
      for (const cliente of lista) {
        if ('focus' in cliente) { cliente.postMessage({ tipo: 'push-click', url: destino }); return cliente.focus(); }
      }
      return self.clients.openWindow(abrir);
    })
  );
});
