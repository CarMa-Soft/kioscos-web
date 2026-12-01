// Comprobantes (módulo factura_electronica): todas las facturas y notas de crédito, de cualquier turno. Buscar, reimprimir, reintentar.
// La usan todos; los totales son solo del dueño.
import { llamar } from './base.js';
import { $, $$, esc, plata, cant, fecha, hoyDia, sumarDias, aviso, correr, modal, confirmar, subpantalla } from './ui.js';
import { verVenta } from './caja.js';
import { abrirCon, etiqueta, reintentar, tickets } from './factura.js';
import { armarFactura, pantallaPendientes } from './pendientes.js';
import { accionesNota, reporteFactura } from './notas_armadas.js';
import { historial, registroArca } from './registro_arca.js';
import { CONDICION_RECEPTOR, imprimirFactura, esNota, juntar } from './impresion_fe.js';

const LUPA = '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="6.5"/><path d="m20 20-4.2-4.2"/></svg>';
const RECIBO = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 3h12v18l-3-2-3 2-3-2-3 2z"/><path d="M9 8h6M9 12h6"/></svg>';
const CLASES = [['', 'Todos'], ['factura', 'Facturas'], ['nota', 'Notas de crédito']];
const ESTADOS = [['', 'Todos'], ['autorizado', 'Autorizados'], ['pendiente', 'Pendientes'], ['rechazado', 'Rechazados']];
const DOC = { 80: 'CUIT', 96: 'DNI' };
const dia = f => f ? f.split('-').reverse().join('/') : '';
// Lo elegido se mantiene al ir y volver
const f = { texto: '', clase: '', letra: '', estado: '', desde: '', hasta: '', cambiadas: false };

export async function pantallaComprobantes(vista, ctx) {
  const admin = ctx.yo.rol === 'admin';
  if (abrirCon.estado) {   // desde Hoy: ese estado, en todas las fechas
    Object.assign(f, { texto: '', clase: '', letra: '', estado: abrirCon.estado, desde: '2020-01-01', hasta: hoyDia() });
    abrirCon.estado = '';
  }
  if (!f.desde) Object.assign(f, { desde: sumarDias(hoyDia(), -30), hasta: hoyDia() });
  f.cambiadas = abrirCon.cambiadas;      // desde Hoy: solo las facturas con tickets que cambiaron
  abrirCon.cambiadas = false;
  if (f.cambiadas) Object.assign(f, { texto: '', clase: '', letra: '', estado: '', desde: '2020-01-01', hasta: hoyDia() });
  vista.innerHTML = `<div class="cabecera"><h2>Comprobantes</h2><div class="acciones"><button class="btn primario" id="co-pendientes">Pendientes de facturar</button>${admin ? '<button class="btn" id="co-reporte">Vendido y facturado</button><button class="btn" id="co-registro">Registro de ARCA</button>' : ''}</div></div>
    <div id="co-totales"></div>
    <div class="c-filtros"><label class="c-buscar">${LUPA}<input id="co-texto" placeholder="Buscar por número, cliente, DNI o CUIT, CAE o venta…" maxlength="60" value="${esc(f.texto)}" autocomplete="off"></label>
      <div class="chips" id="co-clases">${CLASES.map(([k, t]) => `<button type="button" class="chip" data-clase="${k}">${t}</button>`).join('')}</div>
      <label>Letra <select class="input" id="co-letra"><option value="">Todas</option>${['A', 'B', 'C'].map(l => `<option ${f.letra === l ? 'selected' : ''}>${l}</option>`).join('')}</select></label>
      <label>Estado <select class="input" id="co-estado">${ESTADOS.map(([k, t]) => `<option value="${k}" ${f.estado === k ? 'selected' : ''}>${t}</option>`).join('')}</select></label>
      <label>Desde <input class="input" type="date" id="co-desde" value="${f.desde}"></label><label>Hasta <input class="input" type="date" id="co-hasta" value="${f.hasta}"></label></div>
    <p class="muted chico" id="co-nota"></p>
    <div class="tabla-caja c-tabla"><table class="tabla" id="co-tabla"></table></div>`;
  let pedido = 0, espera = null;
  async function cargar() {
    const n = ++pedido;
    const r = await llamar('fe_listar', { p: { ...f } });
    if (n !== pedido || !$('#co-tabla')) return;      // llegó otra búsqueda después, o se cambió de sección
    $$('[data-clase]', vista).forEach(b => b.classList.toggle('elegido', b.dataset.clase === f.clase));
    $('#co-nota').textContent = [f.cambiadas ? 'Solo las facturas de varios tickets con alguno que cambió después.' : '', f.texto ? 'Buscando en todas las fechas.' : '', r.cantidad > r.comprobantes.length ? `Se muestran ${r.comprobantes.length} de ${r.cantidad}: achicá las fechas o buscá.` : ''].filter(Boolean).join(' ');
    $('#co-totales').innerHTML = r.totales?.length ? `<div class="c-tarjetas">${r.totales.map(t => `<div class="c-tarjeta ${[3, 8, 13].includes(t.tipo) ? 'naranja' : 'verde'}"><span class="c-ico">${RECIBO}</span><div>
        <div class="etq">${[3, 8, 13].includes(t.tipo) ? 'Notas de crédito' : 'Facturas'} ${esc(t.letra)}</div><div class="valor">${plata(t.importe)}</div><div class="c-sub">${t.cantidad}${+t.iva ? ` · IVA ${plata(t.iva)}` : ''}</div></div></div>`).join('')}</div>` : '';
    $('#co-tabla').innerHTML = r.comprobantes.length ? `<thead><tr><th>Fecha</th><th>Comprobante</th><th>Cliente</th><th>Venta</th><th class="num">Total</th></tr></thead><tbody>
      ${r.comprobantes.map(c => `<tr class="clic" data-id="${c.id}" tabindex="0"><td>${dia(c.dia)}</td><td>${etiqueta(c)}${c.estado !== 'autorizado' && c.error ? `<div class="muted chico">${esc(c.error)}</div>` : ''}</td>
        <td class="corto">${esc(c.receptor) || (+c.doc_tipo === 99 ? 'Consumidor final' : '')}${+c.doc_tipo !== 99 ? `<div class="muted chico">${DOC[c.doc_tipo]} ${esc(c.doc_nro)}</div>` : ''}</td><td>${c.armada ? esc(tickets(c)) : `#${c.venta_numero}`}</td><td class="num">${esNota(c) ? '−' : ''}${plata(c.importe)}</td></tr>`).join('')}</tbody>`
      : '<tbody><tr><td class="muted vacio">No hay comprobantes.</td></tr></tbody>';
    $$('[data-id]', $('#co-tabla')).forEach(tr => {
      tr.onclick = () => correr(() => ver(+tr.dataset.id));
      tr.onkeydown = e => { if (e.key === 'Enter') tr.onclick(); };
    });
  }
  const recargar = () => correr(cargar);

  async function ver(id) {
    const c = await llamar('fe_comprobante', { p_id: id });
    const ok = c.estado === 'autorizado', nota = accionesNota(admin ? c : {}, ctx, recargar);
    const m = modal(`${esNota(c) ? 'Nota de crédito' : 'Factura'} ${c.letra}`, `<p>${etiqueta(c)}</p>
      <dl class="kv"><dt>${ok ? 'Fecha' : 'Pedida'}</dt><dd>${ok ? dia(c.fecha) : fecha(c.creado)} · ${esc(c.usuario)}</dd>
        <dt>Cliente</dt><dd>${esc(c.receptor) || (+c.doc_tipo === 99 ? 'Consumidor final' : '')}${+c.doc_tipo !== 99 ? ` · ${DOC[c.doc_tipo]} ${esc(c.doc_nro)}` : ''}${+c.condicion_iva !== 5 ? ` · ${esc(CONDICION_RECEPTOR[c.condicion_iva] || '')}` : ''}</dd>
        <dt>${c.armada ? 'Tickets' : 'Venta'}</dt><dd>${c.armada ? c.tickets.map(t => `<button type="button" class="link" data-ticket="${t.id}">#${t.numero}</button>`).join(', ') : `#${c.venta_numero}`}</dd>${c.detalle.neto != null ? `<dt>Neto · IVA</dt><dd>${plata(c.detalle.neto)} · ${plata(c.detalle.iva_total)}</dd>` : ''}<dt>Total</dt><dd><b>${plata(c.importe)}</b></dd>
        ${ok ? `<dt>CAE</dt><dd>${esc(c.cae)} · vence ${dia(c.cae_vence)}</dd>` : ''}</dl>
      ${c.error ? `<p class="mal">${esc(c.error)}</p>` : ''}${c.observaciones ? `<p class="muted chico">ARCA: ${esc(c.observaciones)}</p>` : ''}
      <table class="tabla"><tbody>${(c.armada ? juntar(c.detalle.items) : c.detalle.items).map(i => `<tr><td>${c.armada ? `${cant(i.cantidad)} x ` : ''}${esc(i.nombre)}</td><td class="num">${plata(i.importe)}</td></tr>`).join('')}</tbody></table>
      ${c.cambios ? `<details><summary>Cambios respecto de los tickets (${c.cambios.renglones.length})</summary><p class="muted chico">${esc(c.cambios.usuario || '')} · ${fecha(c.cambios.fecha)} · los tickets sumaban ${plata(c.cambios.tickets)}</p>
        <table class="tabla"><thead><tr><th>Ticket</th><th>Decía</th><th>Se facturó</th></tr></thead><tbody>${c.cambios.renglones.map(x => `<tr><td>#${x.ticket}</td><td>${cant(x.antes.cantidad)} x ${esc(x.antes.nombre)} · ${plata(x.antes.importe)}</td>
          <td>${x.despues ? `${cant(x.despues.cantidad)} x ${esc(x.despues.nombre)} · ${plata(x.despues.importe)}` : '<span class="muted">no facturable</span>'}</td></tr>`).join('')}</tbody></table></details>` : ''}
      ${nota.html}${c.relacionados.length ? `<h3>Relacionados</h3>${c.relacionados.map(x => `<p><button type="button" class="link" data-rel="${x.id}">${etiqueta(x)}</button> · ${plata(x.importe)}</p>`).join('')}` : ''}
      <div class="fila fin">${c.armada ? (ok || c.estado === 'enviando' || esNota(c) ? '' : '<button class="btn izq" id="co-soltar">Soltar los tickets</button>') : '<button class="btn izq" id="co-venta">Ver la venta</button>'}${admin ? '<button class="btn" id="co-historial">Historial con ARCA</button>' : ''}${ok ? '' : `<button class="btn" id="co-reintentar">${c.estado === 'rechazado' && !esNota(c) ? 'Corregir' : 'Reintentar'}</button>`}
        ${ok ? '<button class="btn" id="co-imprimir">Imprimir</button>' : ''}<button class="btn primario" data-cerrar>Cerrar</button></div>`, { ancho: true });
    if ($('#co-venta', m.el)) $('#co-venta', m.el).onclick = () => { m.cerrar(); verVenta(c.venta_id, ctx, recargar); };
    $$('[data-ticket]', m.el).forEach(b => b.onclick = () => { m.cerrar(); verVenta(+b.dataset.ticket, ctx, recargar); });
    if ($('#co-soltar', m.el)) $('#co-soltar', m.el).onclick = async () => {
      if (!await confirmar('Soltar los tickets', '¿Cancelar esta factura, que no salió? Sus tickets vuelven a quedar pendientes de facturar.', 'Soltar')) return;
      correr(async () => { await llamar('fe_soltar', { p_id: c.id }); m.cerrar(); aviso('Los tickets quedaron pendientes de facturar', 'ok'); recargar(); });
    };
    nota.activar(m);
    if (admin) $('#co-historial', m.el).onclick = () => correr(() => historial(c));
    $$('[data-rel]', m.el).forEach(b => b.onclick = () => { m.cerrar(); correr(() => ver(+b.dataset.rel)); });
    if ($('#co-imprimir', m.el)) $('#co-imprimir', m.el).onclick = () => correr(() => imprimirFactura(c, ctx.config));
    if ($('#co-reintentar', m.el)) $('#co-reintentar', m.el).onclick = e => {
      // una factura rechazada se corrige desde la venta (puede hacer falta otro documento)
      if (c.estado === 'rechazado' && !esNota(c) && c.armada) { m.cerrar(); return correr(() => armarFactura(ctx, { factura: c.id }, recargar)); }
      if (c.estado === 'rechazado' && !esNota(c)) { m.cerrar(); return verVenta(c.venta_id, ctx, recargar); }
      const b = e.currentTarget;
      b.disabled = true;
      correr(async () => {
        try {
          const r = await reintentar(c);
          m.cerrar(); recargar();
          if (r.estado === 'autorizado') aviso('Autorizado', 'ok'); else aviso(r.error || 'Sigue pendiente', r.estado === 'rechazado' ? 'mal' : 'info');
        } finally { b.disabled = false; }
      });
    };
  }

  $('#co-pendientes').onclick = () => correr(async () => {
    vista.innerHTML = '<div class="cabecera"><h2>Pendientes de facturar</h2><div class="acciones"><button class="btn" id="co-volver">← Comprobantes</button></div></div><div id="co-cuerpo"></div>';
    const sub = subpantalla(() => correr(() => pantallaComprobantes(vista, ctx)));
    $('#co-volver').onclick = () => sub.cerrar();
    await pantallaPendientes($('#co-cuerpo'), ctx);
  });
  if (admin) $('#co-reporte').onclick = () => correr(async () => {
    vista.innerHTML = '<div class="cabecera"><h2>Vendido y facturado</h2><div class="acciones"><button class="btn" id="co-volver">← Comprobantes</button></div></div><div id="co-cuerpo"></div>';
    const sub = subpantalla(() => correr(() => pantallaComprobantes(vista, ctx)));
    $('#co-volver').onclick = () => sub.cerrar();
    await reporteFactura($('#co-cuerpo'));
  });
  if (admin) $('#co-registro').onclick = () => correr(async () => {
    vista.innerHTML = '<div class="cabecera"><h2>Registro de ARCA</h2><div class="acciones"><button class="btn" id="co-volver">← Comprobantes</button></div></div><div id="co-cuerpo"></div>';
    const sub = subpantalla(() => correr(() => pantallaComprobantes(vista, ctx)));
    $('#co-volver').onclick = () => sub.cerrar();
    await registroArca($('#co-cuerpo'));
  });
  $('#co-texto').oninput = e => { f.texto = e.target.value.trim(); f.cambiadas = false; clearTimeout(espera); espera = setTimeout(recargar, 350); };
  $$('[data-clase]', vista).forEach(b => b.onclick = () => { f.clase = b.dataset.clase; f.cambiadas = false; recargar(); });
  for (const k of ['letra', 'estado', 'desde', 'hasta']) $(`#co-${k}`).onchange = e => { f[k] = e.target.value; f.cambiadas = false; recargar(); };
  await cargar();
}
