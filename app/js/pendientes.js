// Comprobantes → Pendientes de facturar: las ventas que salieron con ticket. Se elige una o varias y se facturan juntas.
// El ticket manda en caja, stock, cuentas y reportes: facturar no cambia la venta.
import { llamar } from './base.js';
import { $, $$, esc, plata, cant, fecha, hoyDia, sumarDias, numero, aviso, correr, modal, confirmar } from './ui.js';
import { verVenta } from './caja.js';
import { cargarEstado, emitir, pasaTope, receptor, titulo } from './factura.js';
import { imprimirFactura, juntar } from './impresion_fe.js';

const LUPA = '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="6.5"/><path d="m20 20-4.2-4.2"/></svg>';
const MAXIMO = 300;                        // tickets por factura (el de la base)
const f = { ver: '', cliente: '', texto: '', desde: '', hasta: '' };

export async function pantallaPendientes(el, ctx) {
  if (!f.desde) Object.assign(f, { desde: sumarDias(hoyDia(), -30), hasta: hoyDia() });
  const admin = ctx.yo.rol === 'admin';
  f.ver = '';
  await cargarEstado(ctx);
  el.innerHTML = `<p class="muted chico" id="tk-nota"></p>
    <div class="c-filtros"><label class="c-buscar">${LUPA}<input id="tk-texto" placeholder="Buscar por número de ticket o cliente…" maxlength="60" value="${esc(f.texto)}" autocomplete="off"></label>
      ${admin ? '<label>Ver <select class="input" id="tk-ver"><option value="">Pendientes</option><option value="descartados">No facturables</option></select></label>' : ''}
      <label>Cliente <select class="input" id="tk-cliente"></select></label>
      <label>Desde <input class="input" type="date" id="tk-desde" value="${f.desde}"></label><label>Hasta <input class="input" type="date" id="tk-hasta" value="${f.hasta}"></label></div>
    <div class="fila"><span class="crece" id="tk-cuenta"></span>${admin ? '<button type="button" class="btn" id="tk-descartar" disabled>No facturable</button>' : ''}<button type="button" class="btn primario" id="tk-facturar" disabled>Facturar</button></div>
    <div class="tabla-caja c-tabla"><table class="tabla" id="tk-tabla"></table></div>`;
  let r = null, pedido = 0, espera = null;
  const elegidos = new Map();              // id → ticket; se mantienen al cambiar el filtro
  function contar() {
    const l = [...elegidos.values()], n = l.length, clientes = new Set(l.filter(t => t.cliente_id).map(t => t.cliente_id)), b = $('#tk-facturar', el), x = $('#tk-descartar', el);
    const desc = f.ver === 'descartados', mal = desc ? '' : clientes.size > 1 ? 'Hay tickets de distintos clientes: facturalos por separado.' : n > MAXIMO ? `Hasta ${MAXIMO} tickets por factura.` : '';
    $('#tk-cuenta', el).innerHTML = n ? `<b>${n}</b> elegido${n === 1 ? '' : 's'} · <b>${plata(l.reduce((s, t) => s + +t.importe, 0))}</b> · <button type="button" class="link" id="tk-ninguno">Ninguno</button>${mal ? ` <span class="mal">${mal}</span>` : ''}`
      : `${r.cantidad} ${desc ? 'no facturable' : 'pendiente'}${r.cantidad === 1 ? '' : 's'}${r.importe != null ? ` · ${plata(r.importe)}` : ''}`;
    if ($('#tk-ninguno', el)) $('#tk-ninguno', el).onclick = () => { elegidos.clear(); pintar(); };
    b.hidden = desc;
    if (x) { x.disabled = !n || n > MAXIMO; x.textContent = desc ? 'Volver a pendientes' : n === 1 ? 'No facturable' : 'No facturables'; }
    b.disabled = !n || !!mal || !r.activa;
    b.textContent = n > 1 ? `Facturar los ${n} juntos` : 'Facturar';
    const todos = $('#tk-todos', el);
    if (todos) { const si = r.tickets.filter(t => elegidos.has(t.id)).length; todos.checked = si > 0 && si === r.tickets.length; todos.indeterminate = si > 0 && si < r.tickets.length; }
  }
  function pintar() {
    $('#tk-tabla', el).innerHTML = r.tickets.length ? `<thead><tr><th><input type="checkbox" id="tk-todos" aria-label="Elegir todos los de la lista"></th><th>Ticket</th><th>Fecha</th><th>Cliente</th><th>Productos</th><th class="num">Total</th></tr></thead><tbody>
      ${r.tickets.map(t => `<tr><td><input type="checkbox" data-tk="${t.id}" ${elegidos.has(t.id) ? 'checked' : ''} aria-label="Ticket ${t.numero}"></td><td><button type="button" class="link" data-ver="${t.id}">#${t.numero}</button></td><td>${fecha(t.fecha)}</td>
        <td class="corto">${esc(t.cliente || '')}</td><td class="corto">${esc(t.resumen || '')}</td><td class="num">${plata(t.importe)}${+t.devuelto ? `<div class="aviso-chico">devuelto ${plata(t.devuelto)}</div>` : ''}</td></tr>${t.descarte ? `<tr><td></td><td colspan="5" class="muted chico">${esc(t.descarte.usuario || '')} · ${fecha(t.descarte.fecha)}${t.descarte.motivo ? ` · ${esc(t.descarte.motivo)}` : ''}</td></tr>` : ''}`).join('')}</tbody>`
      : `<tbody><tr><td class="muted vacio">${f.ver ? 'No hay tickets marcados como no facturables.' : 'No hay tickets pendientes de facturar.'}</td></tr></tbody>`;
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
  if (admin) {
    $('#tk-ver', el).onchange = e => { f.ver = e.target.value; elegidos.clear(); recargar(); };
    $('#tk-descartar', el).onclick = () => {
      const ids = [...elegidos.keys()], listo = () => { elegidos.clear(); recargar(); };
      if (!f.ver) return descartar(ids, listo);
      correr(async () => { await llamar('fe_recuperar', { p_ventas: ids }); aviso('Volvieron a pendientes', 'ok'); listo(); });
    };
  }
  await cargar();
}

// La ventana para facturar los elegidos (ventas) o corregir una de varios tickets que ARCA rechazó (factura).
// El dueño puede cambiar los renglones; la cuenta que vale es la de la base.
const redondo = n => Math.round((n + Number.EPSILON) * 100) / 100;
export async function armarFactura(ctx, { ventas = null, factura = null }, alTerminar) {
  await cargarEstado(ctx);
  const d = await llamar('fe_para_armar', { p_ventas: ventas, p_factura: factura });
  const admin = ctx.yo.rol === 'admin', todos = d.tickets.flatMap(t => t.ticket.items), uno = d.tickets.length === 1 && !factura;
  // lo que se muestra de cada renglón (texto, como se escribe)
  const precioDe = i => redondo(i.importe / i.cantidad), texto = n => String(+n).replace('.', ',');
  const filas = todos.map(i => {
    const k = d.cambios?.[i.id] || {}, orig = { nombre: i.nombre, cantidad: texto(i.cantidad), precio: texto(precioDe(i)) };
    return { i, orig, nombre: k.nombre ?? orig.nombre, cantidad: k.cantidad != null ? texto(k.cantidad) : orig.cantidad, precio: k.precio != null ? texto(k.precio) : orig.precio, sacar: !!k.sacar };
  });
  const cambio = f => ({ ...(f.nombre.trim() !== f.orig.nombre ? { nombre: f.nombre.trim() } : {}), ...(numero(f.cantidad) !== numero(f.orig.cantidad) ? { cantidad: numero(f.cantidad) } : {}),
    ...(numero(f.precio) !== numero(f.orig.precio) ? { precio: numero(f.precio) } : {}) });
  const importe = f => { const k = cambio(f); return 'precio' in k ? redondo(numero(f.cantidad) * k.precio) : 'cantidad' in k ? redondo(f.i.importe * k.cantidad / f.i.cantidad) : +f.i.importe; };
  const mal = f => f.sacar ? '' : !f.nombre.trim() ? 'Falta el nombre de un renglón' : !(numero(f.cantidad) > 0) ? `Revisá la cantidad de ${f.nombre}` : !(numero(f.precio) > 0) ? `Revisá el precio de ${f.nombre}` : '';
  const cambios = () => Object.fromEntries(filas.map(f => [f.i.id, f.sacar ? { sacar: true } : cambio(f)]).filter(([, k]) => Object.keys(k).length));
  const total = () => redondo(filas.filter(f => !f.sacar).reduce((t, f) => t + importe(f), 0));
  let editando = Object.keys(d.cambios || {}).length > 0;
  const m = modal(uno ? `Facturar el ticket #${d.tickets[0].numero}` : `Facturar ${d.tickets.length} tickets juntos`, `<form id="tk-form">
    <p class="muted chico">${d.tickets.map(t => `#${t.numero}`).join(', ')}${d.cliente ? ` · ${esc(d.cliente)}` : ''}</p>
    <div id="tk-items"></div><p id="tk-total"></p><div id="tk-receptor"></div>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Pedir la factura</button></div></form>`, { ancho: true });
  function pintarTotal() {
    const n = total(), dif = redondo(n - d.importe);
    $('#tk-total', m.el).innerHTML = !admin && factura && d.importe_factura != null && redondo(d.importe_factura - d.importe) ? `<b>Total ${plata(d.importe_factura)}</b> <span class="muted chico">(con los cambios que hizo el dueño; los tickets suman ${plata(d.importe)})</span>`
      : `<b>Total ${Number.isFinite(n) ? plata(n) : '—'}</b>${Number.isFinite(dif) && dif ? ` <span class="aviso-chico">${plata(Math.abs(dif))} ${dif < 0 ? 'menos' : 'más'} que los tickets (${plata(d.importe)})</span>` : ''}`;
  }
  function pintar() {
    $('#tk-items', m.el).innerHTML = editando ? `<div class="pm-lista"><table class="tabla"><thead><tr><th>Ticket</th><th>Producto</th><th>Cantidad</th><th>Precio</th><th class="num">Importe</th><th>Facturar</th></tr></thead><tbody>
        ${filas.map((f, k) => `<tr data-k="${k}"><td>#${f.i.ticket}</td><td><input class="input" data-c="nombre" maxlength="120" value="${esc(f.nombre)}" autocomplete="off" aria-label="Producto"></td>
          <td><input class="input corto" data-c="cantidad" inputmode="decimal" value="${esc(f.cantidad)}" autocomplete="off" aria-label="Cantidad"></td><td><input class="input corto" data-c="precio" inputmode="decimal" value="${esc(f.precio)}" autocomplete="off" aria-label="Precio"></td>
          <td class="num" data-importe></td><td><input type="checkbox" data-c="sacar" ${f.sacar ? '' : 'checked'} aria-label="Facturar este renglón"></td></tr>`).join('')}</tbody></table></div>
      <p class="muted chico">Lo que no se tilda se da por no facturable. El IVA de cada renglón no cambia. La venta, la caja y el stock quedan como están.
        <button type="button" class="link" id="tk-original">Volver a como están los tickets</button></p>`
      : `<div class="pm-lista"><table class="tabla"><tbody>${juntar(todos).map(i => `<tr><td>${cant(i.cantidad)}${i.por_peso ? ' kg' : ''} x ${esc(i.nombre)}</td><td class="num">${plata(i.importe)}</td></tr>`).join('')}</tbody></table></div>
        ${admin ? '<p><button type="button" class="link" id="tk-editar">Cambiar renglones</button></p>' : ''}`;
    $$('[data-k]', m.el).forEach(tr => {
      const f = filas[+tr.dataset.k];
      const ver = () => { $('[data-importe]', tr).textContent = f.sacar ? '—' : mal(f) ? '—' : plata(importe(f)); tr.classList.toggle('anulada', f.sacar); };
      $$('[data-c]', tr).forEach(i => i.oninput = () => { const c = i.dataset.c; if (c === 'sacar') f.sacar = !i.checked; else f[c] = i.value; ver(); pintarTotal(); });
      tr.onkeydown = e => { if (e.key === 'Enter') e.preventDefault(); };      // Enter no pide la factura mientras se escribe
      ver();
    });
    if ($('#tk-editar', m.el)) $('#tk-editar', m.el).onclick = () => { editando = true; pintar(); };
    if ($('#tk-original', m.el)) $('#tk-original', m.el).onclick = () => { filas.forEach(f => Object.assign(f, f.orig, { sacar: false })); editando = false; pintar(); };
    pintarTotal();
  }
  pintar();
  const rec = receptor($('#tk-receptor', m.el), { datos: d.datos, obligatorio: pasaTope(+d.importe) });
  let pidiendo = false;
  $('#tk-form', m.el).onsubmit = async e => {
    e.preventDefault();
    const error = admin ? filas.map(mal).find(Boolean) || (filas.every(f => f.sacar) ? 'No queda nada para facturar' : '') : '';
    if (error) return aviso(error);
    const p = rec.problema();
    if (p) { aviso(p); return rec.foco(); }
    if (pidiendo) return;
    pidiendo = true;
    const boton = $('button.primario', e.target), k = admin ? cambios() : {}, hay = Object.keys(k).length > 0, dif = admin ? redondo(total() - d.importe) : 0;
    boton.disabled = true;
    try {
      if (dif && !await confirmar('La factura no coincide con los tickets', `Va a salir por ${plata(total())}: ${plata(Math.abs(dif))} ${dif < 0 ? 'menos' : 'más'} que los tickets. Los cambios quedan registrados.`, 'Pedirla igual')) return;
      await correr(async () => {
        let c = uno && !hay ? await llamar('fe_pedir_venta', { p_venta_id: d.tickets[0].id, p: rec.datos() })
          : await llamar('fe_armar', { p: { ventas, importe: d.importe, receptor: rec.datos(), ...(factura ? { reemplaza: factura } : {}), ...(admin ? { cambios: k } : {}) } });
        m.cerrar();
        aviso('Pidiendo la factura a ARCA…', 'info');
        c = await emitir(c).catch(err => { aviso(err.message); return c; });
        alTerminar();
        resultado(c, ctx);
      });
    } finally { pidiendo = false; boton.disabled = false; }
  };
}

// Marcar los elegidos como no facturables (dueño)
function descartar(ids, alTerminar) {
  const m = modal(`Marcar ${ids.length} ticket${ids.length === 1 ? '' : 's'} como no facturable${ids.length === 1 ? '' : 's'}`, `<form class="form" id="tk-desc">
    <p class="muted chico">Dejan de aparecer en los pendientes. La venta no cambia, queda registrado quién lo hizo y se pueden volver a pendientes.</p>
    <label>Motivo <span class="muted">(opcional)</span><input class="input" name="motivo" maxlength="200" autofocus autocomplete="off"></label>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Marcar</button></div></form>`);
  $('#tk-desc', m.el).onsubmit = e => {
    e.preventDefault();
    const motivo = e.target.motivo.value.trim();
    correr(async () => { await llamar('fe_descartar', { p_ventas: ids, p_motivo: motivo }); m.cerrar(); aviso('Marcados como no facturables', 'ok'); alTerminar(); });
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
