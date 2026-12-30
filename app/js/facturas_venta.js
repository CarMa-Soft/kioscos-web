// Facturas de las ventas (control de facturas al vender): la lista para controlar qué falta emitir, el detalle de la venta y el aviso de Hoy.
import { llamar } from './base.js';
import { $, $$, esc, plata, fecha, hoyDia, sumarDias, aviso, correr, modal, confirmar } from './ui.js';
import { activo, elegirEstado, enviarTodo, ESTADOS } from './control_facturas.js';
import * as fe from './factura.js';
import { armarFactura } from './pendientes.js';
import { verVenta } from './caja.js';

const RECIBO = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 3h12v18l-3-2-3 2-3-2-3 2z"/><path d="M9 8h6M9 12h6"/></svg>';
const LUPA = '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="6.5"/><path d="m20 20-4.2-4.2"/></svg>';
const FILTROS = [['pendiente', 'Pendientes de emitir'], ['emitida', 'Emitidas'], ['no', 'No se facturan'], ['', 'Todas']];
const COLOR = { pendiente: 'naranja', emitida: 'verde', no: 'gris' };
const MAXIMO = 300;
const f = { estado: 'pendiente', texto: '', desde: '', hasta: '' };   // lo elegido se mantiene al ir y volver

const marcar = (ids, estado, numero = '') => llamar('facturacion_ventas', { p: { ventas: ids, estado, numero } });
const etiqueta = v => v.estado === 'emitida' ? `<span class="etiqueta ok">Emitida</span>${v.factura ? ` ${esc(v.factura)}` : ''}${v.arca ? ' <span class="muted chico">ARCA</span>' : ''}`
  : v.estado === 'pendiente' ? `<span class="etiqueta pendiente">${v.arca === 'rechazado' ? 'Rechazada por ARCA' : v.arca ? 'Pedida a ARCA' : 'Pendiente'}</span>` : '<span class="muted">No se factura</span>';

export async function pantallaFacturasVenta(vista, ctx) {
  if (!f.desde) Object.assign(f, { desde: sumarDias(hoyDia(), -30), hasta: hoyDia() });
  await Promise.all([enviarTodo(ctx), fe.cargarSiHace(ctx)]);
  const arca = fe.activa(ctx), elegidas = new Map();   // id → venta
  vista.innerHTML = `<div class="cabecera"><h2>Facturas</h2></div>
    <p class="muted chico">Para controlar qué ventas hay que facturar.${arca ? '' : ' Es un registro: no emite nada en ARCA.'}</p>
    <div id="fv-totales"></div>
    <div class="c-filtros"><label class="c-buscar">${LUPA}<input id="fv-texto" placeholder="Buscar por venta, cliente o N° de factura…" maxlength="60" value="${esc(f.texto)}" autocomplete="off"></label>
      <div class="chips">${FILTROS.map(([k, t]) => `<button type="button" class="chip" data-fv="${k}">${t}</button>`).join('')}</div>
      <label>Desde <input class="input" type="date" id="fv-desde" value="${f.desde}"></label><label>Hasta <input class="input" type="date" id="fv-hasta" value="${f.hasta}"></label></div>
    <p class="muted chico" id="fv-nota"></p>
    <div class="fila"><span class="crece" id="fv-cuenta"></span>
      <button type="button" class="btn" data-fv-pasar="pendiente">Volver a pendiente</button><button type="button" class="btn" data-fv-pasar="no">No se factura</button>
      <button type="button" class="btn ${arca ? '' : 'primario'}" data-fv-pasar="emitida">Marcar emitida</button>${arca ? '<button type="button" class="btn primario" id="fv-arca">Emitir en ARCA</button>' : ''}</div>
    <div class="tabla-caja c-tabla"><table class="tabla" id="fv-tabla"></table></div>`;
  let r = null, pedido = 0, espera = null;
  function contar() {
    const l = [...elegidas.values()], n = l.length, clientes = new Set(l.filter(v => v.cliente_id).map(v => v.cliente_id));
    $('#fv-cuenta', vista).innerHTML = n ? `<b>${n}</b> elegida${n === 1 ? '' : 's'} · <b>${plata(l.reduce((s, v) => s + +v.importe, 0))}</b>${n > MAXIMO ? ` <span class="mal">Hasta ${MAXIMO} por vez.</span>` : ''}` : `${r.cantidad} venta${r.cantidad === 1 ? '' : 's'}`;
    $$('[data-fv-pasar]', vista).forEach(b => { b.hidden = b.dataset.fvPasar === f.estado; b.disabled = !n || n > MAXIMO; });
    const a = $('#fv-arca', vista);
    if (a) {
      a.hidden = f.estado !== 'pendiente';   // lo demás, primero vuelve a pendiente: que no se emita dos veces
      a.disabled = !n || n > MAXIMO || clientes.size > 1;
      a.title = clientes.size > 1 ? 'Son de distintos clientes: facturalas por separado' : '';
    }
  }
  async function cargar() {
    const n = ++pedido, x = await llamar('control_facturas', { p: { ...f } });
    if (n !== pedido || !$('#fv-tabla', vista)) return;
    r = x;
    elegidas.clear();
    $$('[data-fv]', vista).forEach(b => b.classList.toggle('elegido', b.dataset.fv === f.estado));
    $('#fv-totales', vista).innerHTML = `<div class="c-tarjetas">${FILTROS.filter(([k]) => k).map(([k, t]) => { const g = r.grupos[k], c = g?.cantidad || 0;
      return `<div class="c-tarjeta ${c ? COLOR[k] : 'gris'}"><span class="c-ico">${RECIBO}</span><div><div class="etq">${t}</div><div class="valor">${ctx.yo.rol === 'admin' ? plata(g?.importe || 0) : c}</div><div class="c-sub">${c} venta${c === 1 ? '' : 's'}</div></div></div>`; }).join('')}</div>`;
    $('#fv-nota', vista).textContent = `Ventas desde el ${fecha(r.desde)}, cuando se activó. Las pendientes se muestran todas, sin importar las fechas.${r.cantidad > r.ventas.length ? ` Se ven ${r.ventas.length} de ${r.cantidad}: buscá o achicá las fechas.` : ''}`;
    $('#fv-tabla', vista).innerHTML = r.ventas.length ? `<thead><tr><th><input type="checkbox" id="fv-todas" aria-label="Elegir todas las de la lista"></th><th>Venta</th><th>Fecha</th><th>Cliente</th><th>Factura</th><th class="num">Total</th></tr></thead><tbody>
      ${r.ventas.map(v => `<tr><td>${v.arca ? '' : `<input type="checkbox" data-fv-id="${v.id}" aria-label="Venta ${v.numero}">`}</td><td><button type="button" class="link" data-fv-ver="${v.id}">#${v.numero}</button></td><td>${fecha(v.fecha)}</td>
        <td class="corto">${esc(v.cliente || '')}</td><td>${etiqueta(v)}</td><td class="num">${plata(v.importe)}</td></tr>`).join('')}</tbody>`
      : `<tbody><tr><td class="muted vacio">${f.estado === 'pendiente' ? 'No hay facturas pendientes de emitir.' : 'No hay ventas para mostrar.'}</td></tr></tbody>`;
    const poner = (v, si) => { if (si) elegidas.set(v.id, v); else elegidas.delete(v.id); };
    const casillas = $$('[data-fv-id]', vista);
    casillas.forEach(i => i.onchange = () => { poner(r.ventas.find(v => v.id === +i.dataset.fvId), i.checked); contar(); });
    if ($('#fv-todas', vista)) $('#fv-todas', vista).onchange = e => { casillas.forEach(i => { i.checked = e.target.checked; poner(r.ventas.find(v => v.id === +i.dataset.fvId), i.checked); }); contar(); };
    $$('[data-fv-ver]', vista).forEach(b => b.onclick = () => verVenta(+b.dataset.fvVer, ctx, recargar));
    contar();
  }
  const recargar = () => correr(cargar);
  // cambiada desde el detalle de la venta: se ve en la lista
  const alCambiarUna = () => { if ($('#fv-tabla', vista)) recargar(); else document.removeEventListener('factura-cambiada', alCambiarUna); };
  document.addEventListener('factura-cambiada', alCambiarUna);
  $$('[data-fv-pasar]', vista).forEach(b => b.onclick = () => {
    const ids = [...elegidas.keys()], estado = b.dataset.fvPasar;
    if (estado === 'emitida') return pedirNumero(ids, recargar);
    correr(async () => {
      if ([...elegidas.values()].some(v => v.estado === 'emitida') && !await confirmar('Ya figura emitida', 'Se borra el número de factura anotado. ¿Cambiarla igual?', 'Cambiarla')) return;
      await marcar(ids, estado); aviso(estado === 'no' ? 'Marcadas: no se facturan' : 'Volvieron a pendientes', 'ok'); await cargar();
    });
  });
  if ($('#fv-arca', vista)) $('#fv-arca', vista).onclick = () => correr(() => armarFactura(ctx, { ventas: [...elegidas.keys()] }, recargar));
  $('#fv-texto', vista).oninput = e => { f.texto = e.target.value.trim(); clearTimeout(espera); espera = setTimeout(recargar, 350); };
  $$('[data-fv]', vista).forEach(b => b.onclick = () => { f.estado = b.dataset.fv; recargar(); });
  for (const k of ['desde', 'hasta']) $(`#fv-${k}`, vista).onchange = e => { f[k] = e.target.value; recargar(); };
  await cargar();
}

function pedirNumero(ids, alTerminar) {
  const varias = ids.length > 1;
  const m = modal(varias ? `Marcar ${ids.length} ventas como emitidas` : 'Marcar como emitida', `<form class="form" id="fv-form">
    <label>N° de factura (opcional)<input class="input" name="numero" maxlength="40" autocomplete="off"></label>
    ${varias ? '<p class="muted chico">Queda el mismo número en todas: sirve si las facturaste juntas.</p>' : ''}
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Marcar emitida${varias ? 's' : ''}</button></div></form>`);
  $('[name=numero]', m.el).focus();
  $('#fv-form', m.el).onsubmit = e => {
    e.preventDefault();
    const numero = new FormData(e.target).get('numero');
    correr(async () => { await marcar(ids, 'emitida', numero); m.cerrar(); aviso(varias ? 'Marcadas como emitidas' : 'Marcada como emitida', 'ok'); alTerminar(); });
  };
}

// ---------- Detalle de la venta (Caja) ----------
// Con el control activado, cómo está la factura y "Cambiar". Si la venta tiene factura de ARCA (o el control está apagado), lo de factura.js.
export function enVenta(v, ctx, el) {
  if (!el) return;
  if (!activo(ctx)) return fe.enVenta(v, ctx, el);
  (async () => {
    await Promise.all([enviarTodo(ctx), fe.cargarSiHace(ctx)]);
    const x = (await llamar('control_facturas', { p: { venta_id: v.id } })).ventas[0];
    if (!el.isConnected) return;
    if (!x || x.arca) return fe.enVenta(v, ctx, el);
    const viva = !v.anulada && +v.total - +v.devuelto > 0.004;
    if (!viva && x.estado !== 'emitida') { el.innerHTML = ''; return; }
    el.innerHTML = `<p>Factura: <b>${esc(ESTADOS[x.estado])}</b>${x.factura ? ` · ${esc(x.factura)}` : ''}${viva ? ' · <button type="button" class="btn chico" id="cf-cambiar">Cambiar</button>' : ''}</p>
      ${x.estado === 'emitida' && (v.anulada || +v.devuelto > 0) ? `<p class="aviso-chico">Se facturó por fuera de la app y ${v.anulada ? 'está anulada' : 'tiene una devolución'}: revisá si hay que hacer la nota de crédito.</p>` : ''}`;
    if ($('#cf-cambiar', el)) $('#cf-cambiar', el).onclick = () => cambiar(v, x, ctx, () => { document.dispatchEvent(new Event('factura-cambiada')); enVenta(v, ctx, el); });
  })().catch(() => { /* sin conexión: el detalle de la venta queda como siempre */ });
}

function cambiar(v, actual, ctx, alTerminar) {
  const x = { estado: actual.estado, numero: actual.factura || '' };
  const m = modal(`Factura de la venta #${v.numero}`, `<form class="form" id="cf-form"><div id="cf-elegir"></div>
    ${actual.usuario ? `<p class="muted chico">Lo último lo marcó ${esc(actual.usuario)} · ${fecha(actual.cambiado)}</p>` : ''}
    <p class="muted chico">Marcarla es solo un registro: no emite nada en ARCA${fe.activa(ctx) ? ', salvo que elijas "Emitir en ARCA"' : ''}.</p>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Guardar</button></div></form>`);
  elegirEstado($('#cf-elegir', m.el), x, { arca: fe.activa(ctx) });
  $('#cf-form', m.el).onsubmit = e => {
    e.preventDefault();
    correr(async () => {
      const arca = x.estado === 'arca';
      if (arca && actual.estado === 'emitida' && !await confirmar('Ya figura emitida', 'Esta venta está marcada como facturada por fuera de la app. Si la emitís en ARCA, puede quedar facturada dos veces. ¿Seguir?', 'Emitirla igual')) return;
      await marcar([v.id], arca ? 'pendiente' : x.estado, x.numero);
      m.cerrar();
      if (!arca) aviso('Guardado', 'ok');
      alTerminar();
      if (arca) fe.pedirDesdeVenta(v, ctx, null, alTerminar);
    });
  };
}

// ---------- Hoy ----------
export function enInicio(ctx, el) {
  if (!el || !activo(ctx)) return;
  llamar('control_facturas', { p: { estado: 'pendiente' } }).then(r => {
    if (!el.isConnected || !r.cantidad) return;
    el.innerHTML = `<div class="p-aviso">🧾 ${r.cantidad} venta${r.cantidad === 1 ? '' : 's'} con la factura pendiente de emitir · <button type="button" class="link">ver</button></div>`;
    $('button', el).onclick = () => { Object.assign(f, { estado: 'pendiente', texto: '' }); ctx.ir('#/facturas'); };
  }).catch(() => {});
}
