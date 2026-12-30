// Factura electrónica (dueño): la nota de crédito de una factura de varios tickets o con cambios, y el reporte de lo vendido y lo facturado.
import { llamar } from './base.js';
import { $, $$, esc, plata, cant, numero, hoyDia, sumarDias, aviso, correr, modal, confirmar } from './ui.js';
import { emitir, titulo } from './factura.js';
import { imprimirFactura } from './impresion_fe.js';

const redondo = n => Math.round((n + Number.EPSILON) * 100) / 100;
const texto = n => String(+n).replace('.', ',');

// Elegir renglones, cantidades e importes, hasta lo que queda de cada uno. De entrada, lo devuelto o anulado que falta.
export async function armarNota(ctx, id, alTerminar) {
  const c = await llamar('fe_para_acreditar', { p_factura: id });
  const filas = c.renglones.filter(r => +r.queda > 0.004).map(r => {
    const n = +r.propuesto > 0 ? +r.propuesto : +r.queda_cantidad || +r.cantidad;
    return { r, si: +r.propuesto > 0, cantidad: texto(n), importe: texto(deCantidad(r, n)) };
  });
  // el importe que le toca a una cantidad: si es toda la que queda, todo lo que queda
  function deCantidad(r, n) { return n >= +r.queda_cantidad ? +r.queda : Math.min(redondo(r.importe * n / r.cantidad), +r.queda); }
  const m = modal(`Nota de crédito de la ${titulo(c)}`, `<form id="na-form"><p class="muted chico">Quedan ${plata(c.queda)} sin acreditar.${c.cambiados.length ? ` Cambiaron los tickets ${c.cambiados.map(n => `#${n}`).join(', ')}: ya viene marcado lo devuelto o anulado.` : ''}</p>
    <div class="pm-lista"><table class="tabla"><thead><tr><th><input type="checkbox" id="na-todos" aria-label="Todo"></th><th>Ticket</th><th>Producto</th><th>Cantidad</th><th>Importe</th><th class="num">Queda</th></tr></thead><tbody>
      ${filas.map((f, k) => `<tr data-k="${k}"><td><input type="checkbox" data-c="si" ${f.si ? 'checked' : ''} aria-label="Acreditar este renglón"></td><td>#${f.r.ticket}</td><td class="corto">${cant(f.r.cantidad)} x ${esc(f.r.nombre)}</td>
        <td><input class="input corto" data-c="cantidad" inputmode="decimal" value="${esc(f.cantidad)}" autocomplete="off" aria-label="Cantidad"></td><td><input class="input corto" data-c="importe" inputmode="decimal" value="${esc(f.importe)}" autocomplete="off" aria-label="Importe"></td>
        <td class="num">${plata(f.r.queda)}</td></tr>`).join('') || '<tr><td colspan="6" class="muted vacio">No queda nada por acreditar.</td></tr>'}</tbody></table></div>
    <p id="na-total"></p><p class="muted chico">Sale al mismo cliente y con el IVA de la factura. La venta, la caja y el stock no cambian: eso ya lo hizo la devolución o la anulación.</p>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Pedir la nota de crédito</button></div></form>`, { ancho: true });
  const elegidas = () => filas.filter(f => f.si), total = () => redondo(elegidas().reduce((t, f) => t + numero(f.importe), 0));
  const pintarTotal = () => { const t = total(); $('#na-total', m.el).innerHTML = `<b>Nota de crédito por ${Number.isFinite(t) ? plata(t) : '—'}</b>`; $('#na-todos', m.el).checked = filas.length > 0 && filas.every(f => f.si); $('button.primario', m.el).disabled = !elegidas().length; };
  const filaDe = k => $(`[data-k="${k}"]`, m.el);
  filas.forEach((f, k) => {
    const tr = filaDe(k);
    tr.onkeydown = e => { if (e.key === 'Enter') e.preventDefault(); };
    $$('[data-c]', tr).forEach(i => i.oninput = () => {
      const que = i.dataset.c;
      if (que === 'si') f.si = i.checked;
      else {
        f[que] = i.value; f.si = $('[data-c=si]', tr).checked = true;
        if (que === 'cantidad' && numero(i.value) > 0) { f.importe = texto(deCantidad(f.r, numero(i.value))); $('[data-c=importe]', tr).value = f.importe; }
      }
      pintarTotal();
    });
  });
  $('#na-todos', m.el).onchange = e => { filas.forEach((f, k) => { f.si = $('[data-c=si]', filaDe(k)).checked = e.target.checked; }); pintarTotal(); };
  pintarTotal();
  let pidiendo = false;
  $('#na-form', m.el).onsubmit = e => {
    e.preventDefault();
    for (const f of elegidas()) {
      if (!(numero(f.cantidad) > 0)) return aviso(`Revisá la cantidad de ${f.r.nombre}`);
      if (!(numero(f.importe) > 0 && redondo(numero(f.importe)) <= +f.r.queda)) return aviso(`El importe de ${f.r.nombre} tiene que ser hasta ${plata(f.r.queda)}`);
    }
    if (pidiendo || !elegidas().length) return;
    pidiendo = true;
    const boton = $('button.primario', e.target);
    boton.disabled = true;
    correr(async () => {
      try {
        let n = await llamar('fe_acreditar_armada', { p: { factura: id, queda: c.queda, renglones: Object.fromEntries(elegidas().map(f => [f.r.id, { cantidad: numero(f.cantidad), importe: redondo(numero(f.importe)) }])) } });
        m.cerrar();
        aviso('Pidiendo la nota de crédito a ARCA…', 'info');
        n = await emitir(n).catch(err => { aviso(err.message); return n; });
        alTerminar();
        if (n.estado === 'autorizado') {
          const w = modal(titulo(n), `<p>Salió por ${plata(n.importe)}. CAE ${esc(n.cae)}</p><div class="fila fin"><button class="btn" id="na-imprimir">Imprimir</button><button class="btn primario" data-cerrar>Cerrar</button></div>`,
            { alCerrar: () => { if (redondo(c.queda - n.importe) <= 0) preguntarLiberar(id, alTerminar); } });
          $('#na-imprimir', w.el).onclick = () => correr(() => imprimirFactura(n, ctx.config));
        } else aviso(n.estado === 'rechazado' ? `ARCA la rechazó: ${n.error}. Está en Comprobantes.` : `Quedó pendiente${n.error ? `: ${n.error}` : ''}. Se reintenta sola.`, n.estado === 'rechazado' ? 'mal' : 'info');
      } finally { pidiendo = false; boton.disabled = false; }
    });
  };
}

// Acreditada por el total: ¿los tickets vuelven a pendientes?
export async function preguntarLiberar(id, alTerminar) {
  if (!await confirmar('La factura quedó acreditada por el total', '¿Los tickets vuelven a quedar pendientes de facturar? Si no, se puede hacer después desde la factura, en Comprobantes.', 'Que vuelvan')) return;
  correr(async () => { await llamar('fe_liberar', { p_factura: id }); aviso('Los tickets quedaron pendientes de facturar', 'ok'); alTerminar(); });
}

// En el detalle de una factura de varios tickets (dueño): lo que se puede hacer. Devuelve HTML; activar(m) le pone las acciones.
export function accionesNota(c, ctx, alTerminar) {
  if (!c.armada) return { html: '', activar() {} };
  const queda = +c.queda;
  const html = c.asociado ? (['pendiente', 'rechazado'].includes(c.estado) ? '<p><button type="button" class="link" data-na="cancelar">Cancelar esta nota</button></p>' : '')
    : c.estado !== 'autorizado' ? '' : `${c.cambiados ? `<p class="aviso-chico">Cambiaron después de facturar: ${c.cambiados.map(n => `#${n}`).join(', ')} · <button type="button" class="link" data-na="sin">No hace falta nota</button></p>` : ''}
      ${c.liberada ? '<p class="muted chico">Acreditada por el total: sus tickets volvieron a pendientes.</p>' : queda > 0.004 ? `<p><button type="button" class="btn chico" data-na="armar">Hacer nota de crédito</button> <span class="muted chico">quedan ${plata(queda)}</span></p>`
        : '<p class="muted chico">Acreditada por el total · <button type="button" class="link" data-na="liberar">Volver los tickets a pendientes</button></p>'}`;
  return {
    html,
    activar(m) {
      const en = (k, fn) => { const b = $(`[data-na=${k}]`, m.el); if (b) b.onclick = fn; };
      en('armar', () => { m.cerrar(); correr(() => armarNota(ctx, c.id, alTerminar)); });
      en('liberar', () => { m.cerrar(); preguntarLiberar(c.id, alTerminar); });
      en('sin', async () => {
        if (!await confirmar('No hace falta nota de crédito', '¿Dejar de avisar por lo que cambió en esos tickets? La factura queda como está.', 'No hace falta')) return;
        correr(async () => { await llamar('fe_sin_nota', { p_factura: c.id }); m.cerrar(); alTerminar(); });
      });
      en('cancelar', async () => {
        if (!await confirmar('Cancelar la nota', '¿Cancelar esta nota de crédito, que no salió?', 'Cancelarla')) return;
        correr(async () => { await llamar('fe_cancelar_nota', { p_id: c.id }); m.cerrar(); aviso('Nota cancelada', 'ok'); alTerminar(); });
      });
    },
  };
}

// ---------- Reporte ----------
const GRUPOS = { facturado: ['Con factura', 'verde'], pendiente: ['Pendiente de facturar', 'naranja'], sin_salir: ['Factura pedida, sin salir', 'azul'], aparte: ['Emitida por fuera de la app', 'verde'], no_facturable: ['No facturable', 'gris'], antes: ['De antes de activar la factura', 'gris'] };
const ICO = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 3h12v18l-3-2-3 2-3-2-3 2z"/><path d="M9 8h6M9 12h6"/></svg>';
const f = { desde: '', hasta: '' };
export async function reporteFactura(el) {
  if (!f.desde) Object.assign(f, { desde: sumarDias(hoyDia(), -30), hasta: hoyDia() });
  el.innerHTML = `<div class="c-filtros"><label>Desde <input class="input" type="date" id="rf-desde" value="${f.desde}"></label><label>Hasta <input class="input" type="date" id="rf-hasta" value="${f.hasta}"></label></div><div id="rf-datos"></div>`;
  let pedido = 0;
  const tarjeta = (etq, valor, sub, color) => `<div class="c-tarjeta ${color}"><span class="c-ico">${ICO}</span><div><div class="etq">${etq}</div><div class="valor">${plata(valor)}</div><div class="c-sub">${sub}</div></div></div>`;
  const n = (k, uno, varios) => `${k} ${+k === 1 ? uno : varios}`;
  async function cargar() {
    const p = ++pedido, r = await llamar('fe_reporte', { p_desde: f.desde, p_hasta: f.hasta }), e = r.emitido, caja = $('#rf-datos', el);
    if (p !== pedido || !caja) return;
    const dif = redondo(e.editadas_importe - e.editadas_tickets);
    caja.innerHTML = `<div class="c-titulo">${ICO}<h3>Lo vendido en esos días: ${plata(r.vendido)}</h3></div>
      <p class="muted chico">Sale de los tickets (sin lo anulado ni lo devuelto), según cómo está hoy cada uno.</p>
      <div class="c-tarjetas">${Object.entries(GRUPOS).filter(([k]) => r.grupos[k] || ['facturado', 'pendiente'].includes(k)).map(([k, [t, color]]) => tarjeta(t, r.grupos[k]?.importe || 0, n(r.grupos[k]?.cantidad || 0, 'ticket', 'tickets'), r.grupos[k] ? color : 'gris')).join('')}</div>
      <div class="c-titulo">${ICO}<h3>Los comprobantes de esos días</h3></div>
      <p class="muted chico">Por la fecha del comprobante: pueden ser de ventas de otros días.</p>
      <div class="c-tarjetas">${tarjeta('Facturas', e.importe, n(e.facturas, 'factura', 'facturas'), 'verde')}${tarjeta('Notas de crédito', e.acreditado, n(e.notas, 'nota', 'notas'), +e.notas ? 'naranja' : 'gris')}
        ${tarjeta('Facturado neto de notas', redondo(e.importe - e.acreditado), +e.iva ? `IVA ${plata(e.iva)}` : '', 'azul')}
        ${+e.editadas ? tarjeta('Facturas editadas', e.editadas_importe, `${n(e.editadas, 'factura', 'facturas')} · los tickets sumaban ${plata(e.editadas_tickets)}${dif ? ` (${plata(Math.abs(dif))} ${dif < 0 ? 'menos' : 'más'})` : ''}`, 'violeta') : ''}</div>`;
  }
  for (const k of ['desde', 'hasta']) $(`#rf-${k}`, el).onchange = ev => { f[k] = ev.target.value; correr(cargar); };
  await cargar();
}
