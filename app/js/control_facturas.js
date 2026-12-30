// Control de facturas al vender (Ajustes → "Facturas al vender"; config control_facturas, apagado de fábrica). Con o sin factura electrónica.
// - Quien vende elige en cada venta: No se factura (siempre viene marcado), Pendiente de emitir, Emitida (por fuera de la app) o, con ARCA
//   activa, Emitir en ARCA. Nunca frena el cobro: la base deja toda venta como "no se factura" y lo que se eligió se manda después.
// - Lo elegido se anota en esta PC con la clave de la venta (localStorage) hasta que la base lo tiene: sirve también sin internet.
import { llamar } from './base.js';
import { $, $$, esc, aviso } from './ui.js';

export const ESTADOS = { no: 'No se factura', pendiente: 'Pendiente de emitir', emitida: 'Emitida', arca: 'Emitir en ARCA' };
export const activo = ctx => ctx.config?.control_facturas?.activo === true;
const REINTENTO_MS = 60 * 1000, VENCE_MS = 8 * 86400 * 1000;
const claveCola = ctx => `kioscos.cf-cola.${ctx.negocio.id}`;
const leer = ctx => { try { return JSON.parse(localStorage.getItem(claveCola(ctx))) ?? []; } catch { return []; } };
const escribir = (ctx, v) => { try { localStorage.setItem(claveCola(ctx), JSON.stringify(v)); return true; } catch { return false; } };
const quitar = (ctx, x) => escribir(ctx, leer(ctx).filter(y => y.clave !== x.clave));

// ---------- Los botones ----------
// x: { estado, numero }. Se dibuja en caja y avisa cada cambio. arca: si se ofrece emitir en ARCA.
export function elegirEstado(caja, x, { arca = false, alCambiar = () => {} } = {}) {
  const pintar = () => {
    caja.innerHTML = `<div class="cf-estados" role="group" aria-label="Factura">${Object.entries(ESTADOS).filter(([k]) => k !== 'arca' || arca).map(([k, t]) =>
        `<button type="button" class="chip ${x.estado === k ? 'elegido' : ''}" data-cf="${k}" aria-pressed="${x.estado === k}">${t}</button>`).join('')}</div>
      ${x.estado === 'emitida' ? `<input class="v-campo" id="cf-numero" maxlength="40" autocomplete="off" placeholder="N° de factura (opcional)" aria-label="Número de factura" value="${esc(x.numero)}">` : ''}
      ${x.estado === 'arca' ? '<p class="muted chico">Se confirma a nombre de quién va y se pide a ARCA. Si no sale en el momento, queda pendiente.</p>' : ''}`;
    $$('[data-cf]', caja).forEach(b => b.onclick = () => { x.estado = b.dataset.cf; pintar(); alCambiar(x); if (x.estado === 'emitida') $('#cf-numero', caja).focus(); });
    if ($('#cf-numero', caja)) $('#cf-numero', caja).oninput = e => { x.numero = e.target.value; };
  };
  pintar();
}

// ---------- Anotar y mandar ----------
// Al cobrar, antes de registrar la venta. "Emitir en ARCA" queda pendiente hasta que sale la factura.
export function anotar(ctx, clave, x) {
  if (!activo(ctx)) return;
  const cola = leer(ctx).filter(y => y.clave !== clave), estado = x.estado === 'arca' ? 'pendiente' : x.estado;
  if (estado !== 'no') cola.push({ clave, estado, numero: estado === 'emitida' ? String(x.numero || '').trim() : '', desde: Date.now() });
  if (!escribir(ctx, cola) && estado !== 'no') aviso('No se pudo anotar en esta PC cómo queda la factura: revisala después en la venta');
}
const enCurso = new Map();
// Manda lo anotado de una venta. false: la venta todavía no subió. Falla solo con lo que conviene reintentar (internet, sesión).
export function enviar(ctx, clave) {
  const x = leer(ctx).find(y => y.clave === clave);
  if (!x) return Promise.resolve(true);
  if (!enCurso.has(clave)) enCurso.set(clave, (async () => {
    try {
      const r = await llamar('facturacion_ventas', { p: { clave, estado: x.estado, numero: x.numero } });
      if (r?.estado === 'sin_venta') return false;
    } catch (e) {
      if (!['P0001', 'P0002', '22023'].includes(e.codigo)) throw e;   // anulada, ya facturada o apagado: no se arregla solo
    }
    quitar(ctx, x);
    return true;
  })().finally(() => enCurso.delete(clave)));
  return enCurso.get(clave);
}
export async function enviarTodo(ctx) {
  for (const x of leer(ctx)) {
    if (Date.now() - x.desde > VENCE_MS) { quitar(ctx, x); continue; }
    try { await enviar(ctx, x.clave); } catch { return; }
  }
}
let reloj = null, ctxActual = null;
export function preparar(ctx) {
  ctxActual = ctx;
  if (!activo(ctx) && !leer(ctx).length) return;
  enviarTodo(ctx);
  reloj ??= setInterval(() => enviarTodo(ctxActual), REINTENTO_MS);
}
