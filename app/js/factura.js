// Factura electrónica en Vender y en el detalle de la venta (módulo factura_electronica, activada por el dueño).
// - Nunca frena el cobro: la venta se registra como siempre y la factura se pide después.
// - Lo elegido al cobrar se anota en esta PC con la clave de la venta (localStorage), hasta que la base tiene el pedido: si se
//   corta internet o la venta se hizo sin conexión, se pide cuando se pueda. La base no factura dos veces la misma venta.
// - Mientras la app está abierta, cada minuto se vuelve a intentar lo que quedó pendiente (la emisión la hace la función "arca").
import { llamar, funcion } from './base.js';
import { $, $$, esc, plata, aviso, correr, modal } from './ui.js';
import { imprimir, ticketVenta } from './impresion.js';
import * as control from './control_facturas.js';
import { CONDICION_RECEPTOR, esNota, imprimirFactura, numeroFactura } from './impresion_fe.js';

const MODULO = 'factura_electronica';
const REINTENTO_MS = 60 * 1000, IMPRESION_MS = 15 * 1000, VENCE_MS = 8 * 86400 * 1000;
let ctxActual = null, estado = null, reloj = null, trabajando = null, avisados = new Set();

const tieneModulo = ctx => (ctx.negocio.modulos || []).includes(MODULO);
const claveEstado = ctx => `kioscos.fe.${ctx.negocio.id}`;
const claveCola = ctx => `kioscos.fe-cola.${ctx.negocio.id}`;
const leer = (clave, nada) => { try { return JSON.parse(localStorage.getItem(clave)) ?? nada; } catch { return nada; } };
const escribir = (clave, v) => { try { localStorage.setItem(clave, JSON.stringify(v)); return true; } catch { return false; } };

// ---------- Al entrar ----------
export async function cargarEstado(ctx) {
  if (ctxActual?.negocio.id !== ctx.negocio.id) { estado = leer(claveEstado(ctx), null); avisados = new Set(); }
  ctxActual = ctx;
  try { estado = await llamar('fe_estado'); escribir(claveEstado(ctx), estado); } catch { /* sin conexión: lo último que se supo */ }
}
// Por el importe hay que identificar al cliente
export const pasaTope = total => total >= +estado?.tope;
export const activa = ctx => tieneModulo(ctx) && !!estado?.activa;

export async function cargarSiHace(ctx) { if (tieneModulo(ctx) && (ctxActual?.negocio.id !== ctx.negocio.id || !estado)) await cargarEstado(ctx); }

// Vender la llama al entrar (alListo: ya se sabe si está activa). No espera nada: sin el módulo no hace nada.
export function preparar(ctx, alListo) {
  if (!tieneModulo(ctx)) return;
  cargarEstado(ctx).then(() => { alListo?.(); trabajar(); });
  reloj ??= setInterval(() => trabajar(), REINTENTO_MS);
}

// ---------- Elegir al cobrar ----------
const digitos = s => String(s ?? '').replace(/\D/g, '');
function cuitValido(c) {
  if (!/^\d{11}$/.test(c)) return false;
  const s = [5, 4, 3, 2, 7, 6, 5, 4, 3, 2].reduce((t, p, k) => t + p * c[k], 0), r = 11 - s % 11;
  return (r === 11 ? 0 : r === 10 ? 9 : r) === +c[10];
}
// La letra que va a salir: un responsable inscripto hace A a los que discriminan IVA (con CUIT) y B a los demás; el resto, C. La decide la base.
const letraDe = d => !estado.ri ? estado.letra : +d.doc_tipo === 80 && [1, 6, 13, 16].includes(+d.condicion_iva) ? 'A' : 'B';
// Los datos del receptor: consumidor final, o DNI / CUIT. datos: lo que se muestra de entrada; obligatorio: hay que identificarlo.
export function receptor(caja, { datos = null, obligatorio = false }) {
  let abierto = obligatorio || !!datos, tocado = false;
  let d = { doc_tipo: 96, doc_nro: '', condicion_iva: 5, nombre: '', domicilio: '', ...datos };
  const leerForm = () => {
    if (!$('[data-fe=nro]', caja)) return;
    const v = k => $(`[data-fe=${k}]`, caja)?.value.trim() ?? '';
    d = { ...d, doc_tipo: +v('tipo'), doc_nro: digitos(v('nro')), nombre: v('nombre'), domicilio: v('domicilio'),
      condicion_iva: +v('tipo') === 96 ? 5 : +(v('condicion') || 1) };
  };
  function pintar() {
    if (!abierto) {
      caja.innerHTML = `<p class="muted">${estado.ri ? 'Factura B a consumidor final' : 'A consumidor final'} · <button type="button" class="link" data-fe="abrir">Poner DNI o CUIT</button></p>`;
      $('[data-fe=abrir]', caja).onclick = () => { abierto = tocado = true; pintar(); $('[data-fe=nro]', caja).focus(); };
      return;
    }
    caja.innerHTML = `<div class="form">${obligatorio ? '<p class="aviso-chico">Por el importe hay que identificar al cliente.</p>' : ''}
      <div class="fila"><label>Documento<select class="input" data-fe="tipo"><option value="96" ${d.doc_tipo === 96 ? 'selected' : ''}>DNI</option><option value="80" ${d.doc_tipo === 80 ? 'selected' : ''}>CUIT</option></select></label>
        <label class="crece">Número<input class="input" data-fe="nro" inputmode="numeric" maxlength="13" autocomplete="off" value="${esc(d.doc_nro)}"></label>
        ${d.doc_tipo === 80 ? `<label class="crece">Condición frente al IVA<select class="input" data-fe="condicion">${Object.entries(CONDICION_RECEPTOR).map(([k, t]) => `<option value="${k}" ${+k === +d.condicion_iva ? 'selected' : ''}>${esc(t)}</option>`).join('')}</select></label>` : ''}</div>
      <div class="fila"><label class="crece">Nombre o razón social<input class="input" data-fe="nombre" maxlength="120" autocomplete="off" value="${esc(d.nombre)}"></label>
        <label class="crece">Domicilio<input class="input" data-fe="domicilio" maxlength="120" autocomplete="off" value="${esc(d.domicilio)}"></label></div>
      ${estado.ri ? '<p class="muted chico" data-fe="letra"></p>' : ''}
      ${obligatorio ? '' : '<button type="button" class="link" data-fe="cerrar">Dejarla a consumidor final</button>'}</div>`;
    $('[data-fe=tipo]', caja).onchange = () => { leerForm(); d.condicion_iva = d.doc_tipo === 80 ? 1 : 5; pintar(); $('[data-fe=nro]', caja).focus(); };
    $$('input', caja).forEach(i => i.addEventListener('input', () => { tocado = true; }));
    const letra = () => { leerForm(); if ($('[data-fe=letra]', caja)) $('[data-fe=letra]', caja).textContent = `Sale Factura ${letraDe(d)}${letraDe(d) === 'A' ? ': lleva la razón social y el domicilio' : ''}`; };
    if ($('[data-fe=condicion]', caja)) $('[data-fe=condicion]', caja).onchange = letra;
    letra();
    if ($('[data-fe=cerrar]', caja)) $('[data-fe=cerrar]', caja).onclick = () => { abierto = false; tocado = true; pintar(); };
  }
  pintar();
  return {
    // los datos de la ficha del cliente llegan después: solo si todavía no se tocó nada
    poner(x) { if (!x || tocado) return; d = { ...d, ...x, doc_tipo: +x.doc_tipo, condicion_iva: +x.condicion_iva }; abierto = true; pintar(); },
    problema() {
      if (!abierto) return '';
      leerForm();
      if (d.doc_tipo === 96 && !/^\d{7,8}$/.test(d.doc_nro)) return 'El DNI tiene que tener 7 u 8 números';
      if (d.doc_tipo === 80 && !cuitValido(d.doc_nro)) return 'El CUIT no es válido: revisalo';
      if (letraDe(d) === 'A' && (!d.nombre || !d.domicilio)) return 'Para la Factura A hacen falta la razón social y el domicilio';
      return '';
    },
    foco() { $('[data-fe=nro]', caja)?.focus(); },
    datos() { if (!abierto) return { doc_tipo: 99 }; leerForm(); return { ...d }; },
  };
}

// El bloque de la ventana de cobro. null si la factura está apagada: la ventana queda como siempre.
// Sin campos de entrada, para no sacarle el foco al botón de la ventana. fija: ya se eligió Emitir en ARCA (control de facturas), sin Ticket / Factura.
export function enCobro(ctx, { total, pagos, cliente, fija = false }) {
  if (!activa(ctx) || !(total > 0)) return null;
  let factura = fija || estado.modo === 'factura' || (estado.modo === 'forma' && pagos.some(p => p.base > 0 && estado.formas_factura.includes(p.forma)));
  let caja, rec = null;
  const pintar = () => {
    $$('[data-fe-elegir]', caja).forEach(b => { b.classList.toggle('primario', (b.dataset.feElegir === '1') === factura); b.setAttribute('aria-pressed', String((b.dataset.feElegir === '1') === factura)); });
    $('#fe-receptor', caja).hidden = !factura;
  };
  return {
    html: fija ? `<div id="fe-cobro"><p><b>Factura ${estado.ri ? '' : esc(estado.letra)}</b> · se pide a ARCA al cobrar</p><div id="fe-receptor"></div></div>`
      : `<div id="fe-cobro"><div class="fila"><span>Comprobante</span><button type="button" class="btn chico" data-fe-elegir="0">Ticket</button>
      <button type="button" class="btn chico" data-fe-elegir="1">Factura ${estado.ri ? '' : esc(estado.letra)} <kbd>F</kbd></button></div><div id="fe-receptor" hidden></div></div>`,
    activar(el) {
      caja = $('#fe-cobro', el);
      rec = receptor($('#fe-receptor', caja), { obligatorio: total >= +estado.tope });
      $$('[data-fe-elegir]', caja).forEach(b => { b.onclick = () => { factura = b.dataset.feElegir === '1'; pintar(); b.blur(); }; });
      pintar();
      if (cliente) llamar('fe_cliente', { p_cliente_id: cliente.id }).then(x => rec.poner(x)).catch(() => {});
      // el foco queda donde siempre (el botón de la ventana), salvo que haya que cargar el documento
      setTimeout(() => { if (factura && total >= +estado.tope) rec.foco(); else $('.fila.fin .primario', el)?.focus(); }, 40);
    },
    // true = la tecla ya se usó acá (escribir en un campo, o F para cambiar)
    tecla(e) {
      if (e.ctrlKey || e.altKey || e.metaKey) return false;
      if (caja?.contains(e.target) && /^(INPUT|SELECT)$/.test(e.target.tagName)) return !['Enter', 'Escape', 'F2'].includes(e.key);
      if (fija || e.key.toLowerCase() !== 'f') return false;
      e.preventDefault(); e.stopPropagation();
      factura = !factura; pintar();
      return true;
    },
    listo() {
      const p = factura ? rec.problema() : '';
      if (p) { aviso(p); rec.foco(); }
      return !p;
    },
    pedido: () => factura ? rec.datos() : null,
  };
}

// ---------- Anotar y pedir ----------
// pedido null: en ese cobro se eligió Ticket (por si antes, con la misma venta, se había elegido Factura)
export function anotar(ctx, clave, pedido) {
  if (!tieneModulo(ctx)) return;
  const cola = leer(claveCola(ctx), []).filter(x => x.clave !== clave);
  if (pedido) cola.push({ clave, pedido, desde: Date.now() });
  else if (!leer(claveCola(ctx), []).some(x => x.clave === clave)) return;
  if (!escribir(claveCola(ctx), cola) && pedido) aviso('No se pudo anotar la factura en esta PC: si se corta internet, pedila después desde la venta');
}
const quitar = (ctx, clave) => escribir(claveCola(ctx), leer(claveCola(ctx), []).filter(x => x.clave !== clave));

const pedidosEnCurso = new Map();
// Pide y emite lo anotado. Devuelve la factura, o null si todavía no se puede (la venta no subió).
function pedirAnotada(ctx, x) {
  if (!pedidosEnCurso.has(x.clave)) {
    pedidosEnCurso.set(x.clave, (async () => {
      if (!await control.enviar(ctx, x.clave)) return null;   // primero queda pendiente: la que "no se factura" no se pide
      let c;
      try { c = await llamar('fe_pedir', { p_clave: x.clave, p: x.pedido }); } catch (e) {
        // datos que no sirven o venta anulada: no se arregla solo. Lo demás (internet, sesión, apagada) se reintenta.
        if (e.codigo === '22023' || /anulada|No queda nada|identificar al cliente|varios tickets|no facturable/.test(e.message)) quitar(ctx, x.clave);
        throw e;
      }
      if (c.estado === 'sin_venta') return null;
      quitar(ctx, x.clave);
      return emitir(c);
    })().finally(() => pedidosEnCurso.delete(x.clave)));
  }
  return pedidosEnCurso.get(x.clave);
}
export async function emitir(c) {
  if (c.estado !== 'pendiente' && c.estado !== 'enviando') return c;
  return await funcion('arca', { accion: 'emitir', id: c.id });
}
export const titulo = c => `${esNota(c) ? 'Nota de crédito' : 'Factura'} ${c.letra} ${numeroFactura(c)}`;
const cual = c => esNota(c) ? 'la nota de crédito' : 'la factura';

// Cómo va la factura de lo que se acaba de cobrar: un cartel abajo, por encima del ✓ de la venta. El aviso común no alcanza: sale
// atenuado detrás del ✓ y dura poco. Lo que salió bien se va solo; lo demás queda hasta cerrarlo.
let ocultar = null;
function cartel(texto, tipo, { imprimir: alImprimir = null, dura = 0 } = {}) {
  clearTimeout(ocultar);
  document.querySelector('#fe-cartel')?.remove();
  const el = document.createElement('div');
  el.id = 'fe-cartel'; el.className = `aviso flotante ${tipo}`; el.setAttribute('role', 'status');
  Object.assign(el.style, { top: 'auto', bottom: '1rem', zIndex: 60 });
  el.innerHTML = `<span>${esc(texto)}</span> ${alImprimir ? '<button type="button" class="btn chico" data-fe="imprimir">Imprimir</button> ' : ''}<button type="button" class="link" data-fe="cerrar" aria-label="Cerrar">✕</button>`;
  document.body.append(el);
  $('[data-fe=cerrar]', el).onclick = () => el.remove();
  if (alImprimir) $('[data-fe=imprimir]', el).onclick = () => { el.remove(); correr(alImprimir); };
  if (dura) ocultar = setTimeout(() => el.remove(), dura);
}

// Después de cobrar. No se espera: Vender sigue. Si el CAE llega enseguida se imprime la factura; si no, el ticket.
export async function facturar(ctx, clave, venta, imprimirYa) {
  const x = leer(claveCola(ctx), []).find(y => y.clave === clave);
  const ticket = () => { if (imprimirYa) imprimir(ticketVenta(venta, ctx.config)); };
  if (!x) return ticket();
  cartel('Pidiendo la factura a ARCA…', 'info');
  const p = pedirAnotada(ctx, x);
  const c = await Promise.race([p.catch(e => ({ falla: e })), new Promise(r => setTimeout(() => r({ tarda: true }), IMPRESION_MS))]);
  if (c?.tarda) {
    ticket();
    cartel(`ARCA está tardando: la factura de la venta #${venta.numero} queda pendiente`, 'info');
    p.then(y => { if (y?.estado === 'autorizado') cartel(`Salió la ${titulo(y)} de la venta #${venta.numero}`, 'ok', { imprimir: () => imprimirFactura(y, ctx.config) }); }).catch(() => {});
    return;
  }
  if (c?.estado === 'autorizado') {
    cartel(`${titulo(c)} · venta #${venta.numero}`, 'ok', { imprimir: () => imprimirFactura(c, ctx.config), dura: 12000 });
    if (imprimirYa) await imprimirFactura(c, ctx.config).catch(() => { ticket(); cartel(`${titulo(c)}: no se pudo armar el QR para imprimirla. Imprimila después desde la venta #${venta.numero}`, 'mal'); });
    return;
  }
  ticket();
  if (c?.estado === 'rechazado') { avisados.add(c.id); cartel(`ARCA rechazó la factura de la venta #${venta.numero}: ${c.error}. Corregila desde la venta, en Caja.`, 'mal'); }
  else if (c?.falla) cartel(`La venta #${venta.numero} se cobró, pero la factura no salió: ${c.falla.message}`, 'mal');
  else cartel(`La factura de la venta #${venta.numero} queda pendiente${c?.error ? `: ${c.error}` : ''}. Se reintenta sola.`, 'info');
}

// ---------- Reintentos ----------
// Lo anotado en esta PC y lo que quedó pendiente en la base. De a uno, sin molestar: solo avisa lo rechazado (una vez).
function trabajar() {
  trabajando ??= (async () => {
    const ctx = ctxActual;
    if (!ctx || !activa(ctx)) return;
    for (const x of leer(claveCola(ctx), [])) {
      if (Date.now() - x.desde > VENCE_MS) { quitar(ctx, x.clave); continue; }
      try { await pedirAnotada(ctx, x); } catch (e) { if (e.codigo === 'red' || e.codigo === 'sesion') return; }
    }
    await llamar('fe_revisar_notas');      // devoluciones y anulaciones de ventas facturadas: encola sus notas de crédito
    const lista = await llamar('fe_pendientes');
    for (const c of lista) {
      if (c.estado !== 'rechazado') { await emitir(c); continue; }
      if (!avisados.has(c.id)) { avisados.add(c.id); aviso(c.armada ? `ARCA rechazó ${cual(c)} de los tickets ${tickets(c)}: ${c.error}. Está en Comprobantes.` : `ARCA rechazó ${cual(c)} de la venta #${c.venta_numero}: ${c.error}. Está en la venta, en Caja.`); }
    }
  })().catch(() => {}).finally(() => { trabajando = null; });
  return trabajando;
}

// ---------- Notas de crédito ----------
// Caja la llama después de devolver o anular. No se espera: la devolución ya está hecha. La base compara lo facturado con lo que quedó
// de cada venta; si falta acreditar algo, encola la nota y acá se emite. Si algo falla, lo retoma el reintento de cada minuto.
export function revisarNotas(ctx) {
  if (!tieneModulo(ctx)) return;
  (async () => {
    if (ctxActual?.negocio.id !== ctx.negocio.id || !estado) await cargarEstado(ctx);
    if (!activa(ctx)) return;
    reloj ??= setInterval(() => trabajar(), REINTENTO_MS);
    for (const nueva of await llamar('fe_revisar_notas')) {
      cartel('Pidiendo la nota de crédito a ARCA…', 'info');
      let c;
      try { c = await emitir(nueva); } catch (e) { c = { ...nueva, error: e.message }; }
      const venta = `de la venta #${nueva.venta_numero}`;
      if (c.estado === 'autorizado') cartel(`${titulo(c)} ${venta}`, 'ok', { imprimir: () => imprimirFactura(c, ctx.config), dura: 12000 });
      else if (c.estado === 'rechazado') { avisados.add(c.id); cartel(`ARCA rechazó la nota de crédito ${venta}: ${c.error}. Está en la venta, en Caja.`, 'mal'); }
      else cartel(`La nota de crédito ${venta} queda pendiente${c.error ? `: ${c.error}` : ''}. Se reintenta sola.`, 'info');
    }
  })().catch(() => { /* sin conexión: queda para el reintento */ });
}

// ---------- En las listas ----------
// Los tickets de una factura de varios: "#120, #123 y 4 más"
export const tickets = c => c.tickets.slice(0, 3).map(t => `#${t.numero}`).join(', ') + (c.tickets.length > 3 ? ` y ${c.tickets.length - 3} más` : '');
// "Factura B 00001-00000004", o cómo está. Devuelve HTML.
export function etiqueta(c) {
  const que = `${esNota(c) ? 'Nota de crédito' : 'Factura'} ${esc(c.letra)}`;
  if (c.estado === 'autorizado') return `<b>${que} ${numeroFactura(c)}</b>${c.editada ? ' <span class="etiqueta info" title="No es igual a los tickets">editada</span>' : ''}`;
  return c.estado === 'rechazado' ? `<span class="etiqueta alerta">${que} rechazada</span>` : `<span class="etiqueta pendiente">${que} pendiente</span>`;
}
// Un comprobante pendiente, o una nota rechazada (la factura rechazada se corrige desde la venta)
export async function reintentar(c) {
  return emitir(c.estado === 'rechazado' ? await llamar('fe_reintentar_nota', { p_id: c.id }) : c);
}

// Caja: la columna Comprobante en la lista de ventas (después de la hora). Sin el módulo, la lista queda como siempre.
export function enLista(vista, ctx, ventas) {
  if (!tieneModulo(ctx) || !ventas?.length) return;
  (async () => {
    if (ctxActual?.negocio.id !== ctx.negocio.id || !estado) await cargarEstado(ctx);
    const de = await llamar('fe_de_ventas', { p_ids: ventas.map(v => v.id) });
    const tabla = $('[data-venta]', vista)?.closest('table');
    if (!tabla || $('.fe-col', tabla) || (!activa(ctx) && !Object.keys(de).length)) return;
    const poner = (fila, etq, html) => { const x = document.createElement(etq); x.className = 'fe-col'; x.innerHTML = html; fila.children[1].after(x); };
    poner(tabla.tHead.rows[0], 'th', 'Comprobante');
    $$('[data-venta]', tabla).forEach(b => poner(b.closest('tr'), 'td', de[b.dataset.venta]?.map(c => `<div>${etiqueta(c)}</div>`).join('') || '<span class="muted">Ticket (no fiscal)</span>'));
  })().catch(() => { /* sin conexión: la lista queda como estaba */ });
}

// Hoy (dueño): un aviso, solo si hay algo para mirar. Al tocar "ver", Comprobantes abre con ese estado.
export const abrirCon = { estado: '', cambiadas: false };
export function enInicio(ctx, el) {
  if (!el || !tieneModulo(ctx) || ctx.yo.rol !== 'admin') return;
  llamar('fe_resumen').then(r => {
    if (!el.isConnected) return;
    const dias = r.certificado_vence ? Math.floor((Date.parse(r.certificado_vence) - Date.now()) / 86400000) : null, lineas = [];
    if (r.rechazados) lineas.push(`❌ ${r.rechazados} comprobante${r.rechazados === 1 ? '' : 's'} rechazado${r.rechazados === 1 ? '' : 's'} por ARCA · <button type="button" class="link" data-fe-ver="rechazado">ver</button>`);
    if (r.pendientes) lineas.push(`⏳ ${r.pendientes} comprobante${r.pendientes === 1 ? '' : 's'} sin emitir · <button type="button" class="link" data-fe-ver="pendiente">ver</button>`);
    if (r.por_acreditar) lineas.push(`↩️ ${r.por_acreditar} factura${r.por_acreditar === 1 ? '' : 's'} de varios tickets con alguno devuelto o anulado después: revisá si hace falta la nota de crédito · <button type="button" class="link" data-fe-ver="cambiadas">ver</button>`);
    if (r.activa && dias != null && dias < 30) lineas.push(dias < 0 ? '⚠️ El certificado de ARCA está vencido: no se puede facturar. Renovalo en Ajustes → Factura electrónica.' : `⚠️ El certificado de ARCA vence en ${dias} día${dias === 1 ? '' : 's'}: renovalo en Ajustes → Factura electrónica.`);
    el.innerHTML = lineas.length ? `<div class="p-aviso">${lineas.map(l => `<div>${l}</div>`).join('')}</div>` : '';
    $$('[data-fe-ver]', el).forEach(b => b.onclick = () => { if (b.dataset.feVer === 'cambiadas') abrirCon.cambiadas = true; else abrirCon.estado = b.dataset.feVer; ctx.ir('#/comprobantes'); });
  }).catch(() => {});
}

// ---------- Detalle de la venta (Caja) ----------
export function enVenta(v, ctx, el) {
  if (!el || !tieneModulo(ctx)) return;
  const admin = () => ctx.yo.rol === 'admin';
  // la misma cuenta que la base (fe_falta_acreditar)
  const sinAcreditar = c => c.armada ? 0 : +c.importe - (c.notas || []).reduce((s, n) => s + +n.importe, 0) - (v.anulada ? 0 : Math.max(+v.total - +v.devuelto, 0));
  async function pintar(c) {
    const puede = activa(ctx) && !v.anulada && +v.total - +v.devuelto > 0.004;
    if (!c) {
      el.innerHTML = puede ? `<p>Sin factura · <button type="button" class="btn chico" id="fe-hacer">Facturar</button></p>` : '';
    } else if (c.estado === 'autorizado') {
      el.innerHTML = `<p><b>${esc(titulo(c))}</b> por ${plata(c.importe)} · CAE ${esc(c.cae)} <button type="button" class="btn chico" id="fe-imprimir">Imprimir factura</button></p>
        ${c.armada ? `<p class="muted chico">Es una factura de varios tickets (${esc(tickets(c))}). Su nota de crédito no sale sola: la hace el dueño desde Comprobantes.</p>${c.cambiado ? '<p class="aviso-chico">Este ticket cambió después de facturado y falta revisar la nota de crédito.</p>' : ''}` : ''}
        ${c.observaciones && admin() ? `<p class="muted chico">ARCA: ${esc(c.observaciones)}</p>` : ''}
        ${(c.notas || []).map((n, k) => `<p>${n.estado === 'autorizado' ? `<b>${esc(titulo(n))}</b> por ${plata(n.importe)} · CAE ${esc(n.cae)} <button type="button" class="btn chico" data-fe-nota="${k}" data-fe-hacer="imprimir">Imprimir</button>`
          : n.estado === 'rechazado' ? `<span class="mal">ARCA rechazó la nota de crédito por ${plata(n.importe)}: ${esc(n.error)}</span> <button type="button" class="btn chico" data-fe-nota="${k}" data-fe-hacer="reintentar">Reintentar</button>`
          : `Nota de crédito por ${plata(n.importe)} pendiente${n.error ? ` <span class="muted chico">(${esc(n.error)})</span>` : ''} · <button type="button" class="btn chico" data-fe-nota="${k}" data-fe-hacer="reintentar">Reintentar</button>`}</p>`).join('')}
        ${sinAcreditar(c) > 0.004 ? `<p class="aviso-chico">Falta la nota de crédito por ${plata(sinAcreditar(c))}${activa(ctx) ? ' · <button type="button" class="btn chico" id="fe-acreditar">Emitirla</button>' : ': la factura electrónica está apagada'}</p>` : ''}`;
    } else if (c.estado === 'rechazado') {
      el.innerHTML = `<p class="mal">ARCA rechazó la factura: ${esc(c.error)} ${c.armada ? 'Es de varios tickets: corregila en Comprobantes.' : puede ? '<button type="button" class="btn chico" id="fe-hacer">Corregir y volver a pedir</button>' : ''}</p>`;
    } else {
      el.innerHTML = `<p>Factura pendiente${c.error ? ` <span class="muted chico">(${esc(c.error)})</span>` : ''} · <button type="button" class="btn chico" id="fe-reintentar">Reintentar</button></p>`;
    }
    const releer = async () => pintar(await llamar('fe_de_venta', { p_venta_id: v.id }));
    $$('[data-fe-nota]', el).forEach(b => {
      const n = c.notas[+b.dataset.feNota];
      b.onclick = () => correr(async () => {
        if (b.dataset.feHacer === 'imprimir') return imprimirFactura(n, ctx.config);
        b.disabled = true;
        try {
          const r = await emitir(n.estado === 'rechazado' ? await llamar('fe_reintentar_nota', { p_id: n.id }) : n);
          if (r.estado === 'autorizado') aviso(titulo(r), 'ok');
        } finally { await releer(); }
      });
    });
    if ($('#fe-acreditar', el)) $('#fe-acreditar', el).onclick = e => {
      e.currentTarget.disabled = true;
      correr(async () => { try { for (const n of await llamar('fe_revisar_notas')) await emitir(n); } finally { await releer(); } });
    };
    if ($('#fe-imprimir', el)) $('#fe-imprimir', el).onclick = () => correr(() => imprimirFactura(c, ctx.config));
    if ($('#fe-hacer', el)) $('#fe-hacer', el).onclick = () => pedirDesdeVenta(v, ctx, c, n => pintar(n));
    if ($('#fe-reintentar', el)) $('#fe-reintentar', el).onclick = e => {
      e.currentTarget.disabled = true;
      correr(async () => {
        const n = await emitir(c).catch(async err => { aviso(err.message); return await llamar('fe_de_venta', { p_venta_id: v.id }); });
        if (n?.estado === 'autorizado') aviso(titulo(n), 'ok');
        await pintar(n);
      });
    };
  }
  (async () => {
    if (ctxActual?.negocio.id !== ctx.negocio.id || !estado) await cargarEstado(ctx);
    await pintar(await llamar('fe_de_venta', { p_venta_id: v.id }));
  })().catch(() => { /* sin conexión: el detalle de la venta queda como siempre */ });
}

export function pedirDesdeVenta(v, ctx, anterior, alTerminar) {
  const importe = +v.total - +v.devuelto;
  const m = modal(`Facturar la venta #${v.numero}`, `<form id="fe-form"><p>Factura ${estado.ri ? '' : esc(estado.letra)} por <b>${plata(importe)}</b>, con fecha de hoy.</p><div id="fe-receptor-venta"></div>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Pedir la factura</button></div></form>`);
  const datos = anterior && +anterior.doc_tipo !== 99 ? { doc_tipo: +anterior.doc_tipo, doc_nro: anterior.doc_nro, condicion_iva: +anterior.condicion_iva, nombre: anterior.receptor, domicilio: anterior.domicilio } : null;
  const rec = receptor($('#fe-receptor-venta', m.el), { datos, obligatorio: importe >= +estado.tope });
  if (v.cliente && !datos) llamar('fe_cliente', { p_cliente_id: v.cliente.id }).then(x => rec.poner(x)).catch(() => {});
  let pidiendo = false;
  $('#fe-form', m.el).onsubmit = e => {
    e.preventDefault();
    const p = rec.problema();
    if (p) { aviso(p); return rec.foco(); }
    if (pidiendo) return;
    pidiendo = true;
    const boton = $('button.primario', e.target);
    boton.disabled = true;
    correr(async () => {
      try {
        let c = await llamar('fe_pedir_venta', { p_venta_id: v.id, p: rec.datos() });
        m.cerrar();
        aviso('Pidiendo la factura a ARCA…', 'info');
        c = await emitir(c).catch(err => { aviso(err.message); return c; });
        if (c.estado === 'autorizado') aviso(titulo(c), 'ok');
        else if (c.estado === 'rechazado') aviso(`ARCA la rechazó: ${c.error}`);
        alTerminar(c);
      } finally { pidiendo = false; boton.disabled = false; }
    });
  };
}
