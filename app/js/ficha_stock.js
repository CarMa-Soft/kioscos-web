// Ficha de stock de un producto (Productos → tocar el stock, o "📋 Movimientos" en la ficha del producto).
// Cada movimiento con su comprobante (venta, devolución, compra, entrada o salida, ajuste…), lo que entró, lo que salió y
// el stock después, en un período. Los números los arma la base (ficha_stock): el stock final es siempre el real.
// Solo comprobantes internos: la factura electrónica no entra. "Ajustar stock" (solo el dueño) pide el stock contado y el motivo.
import { llamar } from './base.js';
import * as cat from './catalogo.js';
import { $, $$, esc, cant, fechaAnio, numero, aviso, correr, modal, subpantalla } from './ui.js';
import { fijar, htmlPeriodo, activarPeriodo } from './periodo.js';
import { verVenta } from './caja.js';
import { verCompra } from './compras.js';
import { verRemito, salidaDe } from './remitos.js';
import { verRecuento } from './recuento.js';

// El período elegido se mantiene al pasar de un producto a otro
const rango = { tipo: 'mes', desde: '', hasta: '' };

// Cómo se llama cada tipo de movimiento (movimientos_stock.tipo)
const TIPOS = {
  inicial: 'Stock inicial', ajuste: 'Ajuste', venta: 'Venta', venta_anulada: 'Anulación de venta', devolucion: 'Devolución de venta',
  entrega: 'Entrega pendiente', compra: 'Compra', compra_anulada: 'Anulación de compra', devolucion_compra: 'Devolución a proveedor',
  entrada: 'Entrada', salida: 'Salida', entrada_anulada: 'Anulación de entrada', salida_anulada: 'Anulación de salida',
  recuento: 'Recuento', recuento_anulado: 'Anulación de ajuste', vehiculo: 'Vehículo',
};
// Ajustar stock es para corregir el número contado. Lo que se rompe, vence o falta va por Salida de mercadería (con comprobante).
const MOTIVOS = ['Conteo', 'Error de carga', 'Otro'];

const svg = d => `<svg viewBox="0 0 24 24" aria-hidden="true">${d}</svg>`;
const ICO = {
  inicio: svg('<path d="m12 3 8 4.5v9L12 21l-8-4.5v-9z"/><path d="m4 7.5 8 4.5 8-4.5M12 12v9"/>'),
  entra: svg('<path d="M12 4v13M6 11l6 6 6-6"/><path d="M4 20h16"/>'),
  sale: svg('<path d="M12 20V7M6 13l6-6 6 6"/><path d="M4 4h16"/>'),
  fin: svg('<path d="m12 3 8 4.5v9L12 21l-8-4.5v-9z"/><path d="m8.5 12 2.5 2.5 4.5-5"/>'),
  lista: svg('<path d="M8 6h12M8 12h12M8 18h12"/><circle cx="4" cy="6" r="1"/><circle cx="4" cy="12" r="1"/><circle cx="4" cy="18" r="1"/>'),
};

// Abre la ficha de stock en la vista de la sección. alSalir: volver a la lista ("← Productos", "atrás" o Esc).
// volverA: el texto del botón de volver (por ejemplo, al producto si se abrió desde su ficha).
export function pantallaFichaStock(vista, ctx, producto, alSalir, volverA = 'Productos') {
  const admin = ctx.yo.rol === 'admin';
  const sub = subpantalla(alSalir);
  const unidad = producto.por_peso ? ' kg' : '';

  async function pintar() {
    fijar(rango);
    const f = await llamar('ficha_stock', { p_producto_id: producto.id, p_desde: rango.desde, p_hasta: rango.hasta });
    const p = f.producto;
    const tarjeta = (color, ico, etq, valor, subt = '') => `<div class="c-tarjeta ${color}"><span class="c-ico">${ico}</span><div><div class="etq">${etq}</div>
      <div class="valor">${valor}</div>${subt ? `<div class="c-sub">${subt}</div>` : ''}</div></div>`;
    const movs = f.movimientos;
    vista.innerHTML = `<div class="cabecera"><div><button class="link cf-volver" id="volver">← ${esc(volverA)}</button><h2>${esc(p.nombre)}</h2>
        <p class="muted">Ficha de stock${p.codigo ? ` · <span class="mono">${esc(p.codigo)}</span>` : ''}${p.activo === false ? ' · <span class="etiqueta">dado de baja</span>' : ''}
          · stock actual <b>${cant(p.stock)}${unidad}</b></p></div>
      ${admin ? '<div class="acciones"><button class="btn primario" id="ajustar">Ajustar stock</button></div>' : ''}</div>
      <div class="c-filtros">
        ${htmlPeriodo(rango, { sinTodo: true })}
      </div>
      <div class="c-tarjetas">
        ${tarjeta('gris', ICO.inicio, 'Stock al empezar', `${cant(f.inicial)}${unidad}`)}
        ${tarjeta(+f.entradas ? 'verde' : 'gris', ICO.entra, 'Entradas', `${cant(f.entradas)}${unidad}`)}
        ${tarjeta(+f.salidas ? 'naranja' : 'gris', ICO.sale, 'Salidas', `${cant(f.salidas)}${unidad}`)}
        ${tarjeta(+f.final < 0 ? 'rojo' : 'azul', ICO.fin, 'Stock al terminar', `${cant(f.final)}${unidad}`)}
      </div>
      <div class="c-titulo">${ICO.lista}<h3>Movimientos <span class="muted">(${f.cantidad})</span></h3></div>
      <div class="tabla-caja c-tabla"><table class="tabla">${movs.length ? `<thead><tr><th>Fecha</th><th>Tipo</th><th>Nro.</th><th>Cliente / proveedor</th>
          <th class="num">Entrada</th><th class="num">Salida</th><th class="num">Stock</th></tr></thead><tbody>
        <tr class="fs-saldo"><td colspan="6" class="muted">Stock al empezar</td><td class="num"><b>${cant(f.inicial)}</b></td></tr>
        ${movs.map((m, k) => {
          const abre = m.venta_id || m.compra_id || m.remito_id || (admin && m.recuento_id);
          return `<tr ${abre ? `class="clic" data-k="${k}" title="Ver el comprobante"` : ''}>
            <td class="nowrap">${fechaAnio(m.fecha)}</td>
            <td>${esc(TIPOS[m.tipo] || m.tipo)}${m.detalle ? `<div class="muted chico">${esc(m.detalle)}</div>` : ''}${m.usuario ? `<div class="muted chico">${esc(m.usuario)}</div>` : ''}</td>
            <td class="nowrap">${m.numero ? esc(m.numero) : '<span class="muted">—</span>'}</td>
            <td>${m.tercero ? esc(m.tercero) : ''}</td>
            <td class="num ok nowrap">${+m.cantidad > 0 ? cant(m.cantidad) : ''}</td>
            <td class="num nowrap">${+m.cantidad < 0 ? cant(-m.cantidad) : ''}</td>
            <td class="num nowrap ${+m.stock < 0 ? 'mal' : ''}"><b>${cant(m.stock)}</b></td></tr>`; }).join('')}</tbody>
        <tfoot><tr><th colspan="4">Totales del período</th><th class="num">${cant(f.entradas)}</th><th class="num">${cant(f.salidas)}</th><th class="num">${cant(f.final)}</th></tr></tfoot>`
        : `<tbody><tr><td class="muted vacio">Sin movimientos en este período. El stock fue ${cant(f.final)}${unidad} todo el tiempo.</td></tr></tbody>`}</table></div>
      ${f.cantidad > movs.length ? `<p class="muted chico">Se muestran los primeros ${movs.length} de ${f.cantidad}: elegí un período más corto para ver el resto.</p>` : ''}`;
    window.scrollTo(0, 0);
    $('#volver', vista).onclick = () => sub.cerrar();
    activarPeriodo(vista, rango, () => correr(pintar));
    // el comprobante: si se anula o devuelve desde ahí, se vuelve a armar la ficha
    const otraVez = () => correr(pintar);
    const ctxFicha = { ...ctx, recargar: otraVez };
    $$('tr[data-k]', vista).forEach(tr => tr.onclick = () => {
      const m = movs[+tr.dataset.k];
      if (m.venta_id) verVenta(m.venta_id, ctx, otraVez);
      else if (m.compra_id) verCompra(m.compra_id, ctxFicha);
      else if (m.remito_id) verRemito(m.remito_id, ctxFicha);
      else if (m.recuento_id && admin) verRecuento(m.recuento_id, ctx, otraVez);
    });
    if ($('#ajustar', vista)) $('#ajustar', vista).onclick = () => ajustarStock(p, otraVez);
  }

  return pintar();
}

// Ajustar stock de un producto: el stock contado y el motivo (queda como movimiento "Ajuste" en la ficha de stock).
// También la abre la ficha del producto (productos.js). despues(producto) al guardar; antesDeSalida() si va a una Salida.
export function ajustarStock(p, despues, { antesDeSalida } = {}) {
  const unidad = p.por_peso ? ' kg' : '';
  const m = modal(`Ajustar stock · ${p.nombre}`, `<form class="form" id="f-ajuste">
    <p>Stock en el sistema: <b>${cant(p.stock)}${unidad}</b></p>
    <label>Stock contado<input class="input grande" name="nuevo" inputmode="decimal" required autofocus autocomplete="off"></label>
    <p class="chico" id="diferencia">&nbsp;</p>
    <label>Motivo<select class="input" name="motivo" required><option value="">Elegí el motivo…</option>${MOTIVOS.map(x => `<option>${x}</option>`).join('')}</select></label>
    <label>Detalle <span class="muted" id="detalle-ayuda">(opcional)</span><input class="input" name="detalle" maxlength="80" autocomplete="off"></label>
    <p class="muted chico">Queda un comprobante AJ con la diferencia al costo (Productos → Recuento de stock → Ajustes anteriores).</p>
    <p class="chico">¿Se rompió, venció o lo robaron? <button type="button" class="link" id="a-salida">Hacé una Salida de mercadería ›</button></p>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">Guardar el ajuste</button></div></form>`);
  const f = $('#f-ajuste', m.el);
  $('#a-salida', m.el).onclick = () => { m.cerrar(); antesDeSalida?.(); salidaDe(p); };
  const dif = () => {
    const v = numero(f.nuevo.value), d = Math.round((v - +p.stock) * 1000) / 1000;
    $('#diferencia', m.el).innerHTML = f.nuevo.value.trim() === '' || !Number.isFinite(v) ? '&nbsp;'
      : d === 0 ? 'Es el mismo stock: no hay nada que ajustar.'
      : d > 0 ? `Queda una <b class="ok">entrada de ${cant(d)}${unidad}</b>.` : `Queda una <b class="mal">salida de ${cant(-d)}${unidad}</b>.`;
  };
  f.nuevo.oninput = dif;
  f.motivo.onchange = () => { $('#detalle-ayuda', m.el).textContent = f.motivo.value === 'Otro' ? '(obligatorio: contá qué pasó)' : '(opcional)'; };
  f.onsubmit = e => {
    e.preventDefault();
    const v = numero(f.nuevo.value), det = f.detalle.value.trim();
    if (!Number.isFinite(v)) return aviso('Escribí el stock contado');
    if (Math.abs(v - +p.stock) < 0.0005) return aviso('Es el mismo stock: no hay nada que ajustar');
    if (!f.motivo.value) return aviso('Elegí el motivo');
    if (f.motivo.value === 'Otro' && !det) return aviso('Contá qué pasó en el detalle');
    const motivo = f.motivo.value === 'Otro' ? det : det ? `${f.motivo.value}: ${det}` : f.motivo.value;
    correr(async () => {
      const r = await llamar('ajustar_stock', { p_producto_id: p.id, p_nuevo: v, p_motivo: motivo });
      m.cerrar();
      aviso(`Stock de ${p.nombre}: ${cant(r.stock)}${unidad}${r.comprobante ? ` · ${r.comprobante.etiqueta}` : ''}`, 'ok');
      cat.actualizar().catch(() => {});
      despues(r);
    });
  };
}
