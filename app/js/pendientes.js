// Comprobantes → Pendientes de facturar: las ventas que salieron con ticket. Se elige una o varias y se facturan juntas.
// El ticket manda en caja, stock, cuentas y reportes: facturar no cambia la venta.
import { llamar } from './base.js';
import { $, $$, esc, plata, cant, fecha, hoyDia, sumarDias, aviso, correr, modal } from './ui.js';
import { verVenta } from './caja.js';
import { cargarEstado, emitir, pasaTope, receptor, titulo } from './factura.js';
import { imprimirFactura, juntar } from './impresion_fe.js';

const LUPA = '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="6.5"/><path d="m20 20-4.2-4.2"/></svg>';
const MAXIMO = 300;                        // tickets por factura (el de la base)
const f = { cliente: '', texto: '', desde: '', hasta: '' };

export async function pantallaPendientes(el, ctx) {
  if (!f.desde) Object.assign(f, { desde: sumarDias(hoyDia(), -30), hasta: hoyDia() });
  await cargarEstado(ctx);
  el.innerHTML = `<p class="muted chico" id="tk-nota"></p>
    <div class="c-filtros"><label class="c-buscar">${LUPA}<input id="tk-texto" placeholder="Buscar por número de ticket o cliente…" maxlength="60" value="${esc(f.texto)}" autocomplete="off"></label>
      <label>Cliente <select class="input" id="tk-cliente"></select></label>
      <label>Desde <input class="input" type="date" id="tk-desde" value="${f.desde}"></label><label>Hasta <input class="input" type="date" id="tk-hasta" value="${f.hasta}"></label></div>
    <div class="fila"><span class="crece" id="tk-cuenta"></span><button type="button" class="btn primario" id="tk-facturar" disabled>Facturar</button></div>
    <div class="tabla-caja c-tabla"><table class="tabla" id="tk-tabla"></table></div>`;
  let r = null, pedido = 0, espera = null;
  const elegidos = new Map();              // id → ticket; se mantienen al cambiar el filtro
  function contar() {
    const l = [...elegidos.values()], n = l.length, clientes = new Set(l.filter(t => t.cliente_id).map(t => t.cliente_id)), b = $('#tk-facturar', el);
    const mal = clientes.size > 1 ? 'Hay tickets de distintos clientes: facturalos por separado.' : n > MAXIMO ? `Hasta ${MAXIMO} tickets por factura.` : '';
    $('#tk-cuenta', el).innerHTML = n ? `<b>${n}</b> elegido${n === 1 ? '' : 's'} · <b>${plata(l.reduce((s, t) => s + +t.importe, 0))}</b> · <button type="button" class="link" id="tk-ninguno">Ninguno</button>${mal ? ` <span class="mal">${mal}</span>` : ''}`
      : `${r.cantidad} pendiente${r.cantidad === 1 ? '' : 's'}${r.importe != null ? ` · ${plata(r.importe)}` : ''}`;
    if ($('#tk-ninguno', el)) $('#tk-ninguno', el).onclick = () => { elegidos.clear(); pintar(); };
    b.disabled = !n || !!mal || !r.activa;
    b.textContent = n > 1 ? `Facturar los ${n} juntos` : 'Facturar';
    const todos = $('#tk-todos', el);
    if (todos) { const si = r.tickets.filter(t => elegidos.has(t.id)).length; todos.checked = si > 0 && si === r.tickets.length; todos.indeterminate = si > 0 && si < r.tickets.length; }
  }
  function pintar() {
    $('#tk-tabla', el).innerHTML = r.tickets.length ? `<thead><tr><th><input type="checkbox" id="tk-todos" aria-label="Elegir todos los de la lista"></th><th>Ticket</th><th>Fecha</th><th>Cliente</th><th>Productos</th><th class="num">Total</th></tr></thead><tbody>
      ${r.tickets.map(t => `<tr><td><input type="checkbox" data-tk="${t.id}" ${elegidos.has(t.id) ? 'checked' : ''} aria-label="Ticket ${t.numero}"></td><td><button type="button" class="link" data-ver="${t.id}">#${t.numero}</button></td><td>${fecha(t.fecha)}</td>
        <td class="corto">${esc(t.cliente || '')}</td><td class="corto">${esc(t.resumen || '')}</td><td class="num">${plata(t.importe)}${+t.devuelto ? `<div class="aviso-chico">devuelto ${plata(t.devuelto)}</div>` : ''}</td></tr>`).join('')}</tbody>`
      : '<tbody><tr><td class="muted vacio">No hay tickets pendientes de facturar.</td></tr></tbody>';
    const poner = (t, si) => { if (si) elegidos.set(t.id, t); else elegidos.delete(t.id); };
    $$('[data-tk]', el).forEach(i => i.onchange = () => { poner(r.tickets.find(t => t.id === +i.dataset.tk), i.checked); contar(); });
    $$('[data-ver]', el).forEach(b => b.onclick = () => verVenta(+b.dataset.ver, ctx, recargar));
    if ($('#tk-todos', el)) $('#tk-todos', el).onchange = e => { const si = e.target.checked; r.tickets.forEach(t => poner(t, si)); pintar(); };
    contar();
  }
  async function cargar() {
    const n = ++pedido, x = await llamar('fe_tickets', { p: { ...f } });
    if (n !== pedido || !$('#tk-tabla', el)) return;
    r = x;
    $('#tk-nota', el).textContent = !r.activa ? 'La factura electrónica está apagada: se pueden ver, pero no facturar.'
      : `Ventas sin factura desde el ${fecha(r.desde)}. La factura sale con la fecha de hoy.${r.cantidad > r.tickets.length ? ` Se muestran ${r.tickets.length} de ${r.cantidad}: achicá las fechas o elegí un cliente.` : ''}`;
    const opciones = r.clientes.some(c => String(c.id) === f.cliente) || !/^\d/.test(f.cliente) ? r.clientes : [{ id: f.cliente, nombre: 'Cliente elegido', cantidad: 0 }, ...r.clientes];
    $('#tk-cliente', el).innerHTML = `<option value="">Todos</option><option value="sin" ${f.cliente === 'sin' ? 'selected' : ''}>Sin cliente (${r.sin_cliente})</option>
      ${opciones.map(c => `<option value="${c.id}" ${String(c.id) === f.cliente ? 'selected' : ''}>${esc(c.nombre)} (${c.cantidad})</option>`).join('')}`;
    pintar();
  }
  const recargar = () => correr(cargar);
  $('#tk-texto', el).oninput = e => { f.texto = e.target.value.trim(); clearTimeout(espera); espera = setTimeout(recargar, 350); };
  for (const k of ['cliente', 'desde', 'hasta']) $(`#tk-${k}`, el).onchange = e => { f[k] = e.target.value; recargar(); };
  $('#tk-facturar', el).onclick = () => correr(() => armarFactura(ctx, { ventas: [...elegidos.keys()] }, () => { elegidos.clear(); recargar(); }));
  await cargar();
}

// La ventana para facturar los elegidos (ventas) o corregir una de varios tickets que ARCA rechazó (factura)
export async function armarFactura(ctx, { ventas = null, factura = null }, alTerminar) {
  await cargarEstado(ctx);
  const d = await llamar('fe_para_armar', { p_ventas: ventas, p_factura: factura });
  const items = juntar(d.tickets.flatMap(t => t.ticket.items)), uno = d.tickets.length === 1 && !factura;
  const m = modal(uno ? `Facturar el ticket #${d.tickets[0].numero}` : `Facturar ${d.tickets.length} tickets juntos`, `<form id="tk-form">
    <p class="muted chico">${d.tickets.map(t => `#${t.numero}`).join(', ')}${d.cliente ? ` · ${esc(d.cliente)}` : ''}</p>
    <div class="pm-lista"><table class="tabla"><tbody>${items.map(i => `<tr><td>${cant(i.cantidad)}${i.por_peso ? ' kg' : ''} x ${esc(i.nombre)}</td><td class="num">${plata(i.importe)}</td></tr>`).join('')}</tbody></table></div>
    <p class="grande"><b>Total ${plata(d.importe)}</b></p><div id="tk-receptor"></div>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Pedir la factura</button></div></form>`, { ancho: true });
  const rec = receptor($('#tk-receptor', m.el), { datos: d.datos, obligatorio: pasaTope(+d.importe) });
  let pidiendo = false;
  $('#tk-form', m.el).onsubmit = e => {
    e.preventDefault();
    const p = rec.problema();
    if (p) { aviso(p); return rec.foco(); }
    if (pidiendo) return;
    pidiendo = true;
    const boton = $('button.primario', e.target);
    boton.disabled = true;
    correr(async () => {
      try {
        let c = uno ? await llamar('fe_pedir_venta', { p_venta_id: d.tickets[0].id, p: rec.datos() })
          : await llamar('fe_armar', { p: { ventas, importe: d.importe, receptor: rec.datos(), ...(factura ? { reemplaza: factura } : {}) } });
        m.cerrar();
        aviso('Pidiendo la factura a ARCA…', 'info');
        c = await emitir(c).catch(err => { aviso(err.message); return c; });
        alTerminar();
        resultado(c, ctx);
      } finally { pidiendo = false; boton.disabled = false; }
    });
  };
}

function resultado(c, ctx) {
  const ok = c.estado === 'autorizado';
  const m = modal(ok ? titulo(c) : c.estado === 'rechazado' ? 'ARCA la rechazó' : c.estado === 'cancelado' ? 'No se emitió' : 'Quedó pendiente', `<p class="${ok || c.estado !== 'rechazado' ? '' : 'mal'}">${ok ? `Salió por ${plata(c.importe)}. CAE ${esc(c.cae)}`
      : c.estado === 'rechazado' ? `${esc(c.error)}. ${c.armada ? 'Está en Comprobantes: ahí se corrige o se sueltan los tickets.' : 'Corregila desde la venta.'}`
      : c.estado === 'cancelado' ? esc(c.error || '') : `${c.error ? `${esc(c.error)}. ` : ''}Se reintenta sola.`}</p>
    <div class="fila fin">${ok ? '<button class="btn" id="tk-imprimir">Imprimir</button>' : ''}<button class="btn primario" data-cerrar>Cerrar</button></div>`);
  if (ok) $('#tk-imprimir', m.el).onclick = () => correr(() => imprimirFactura(c, ctx.config));
}
