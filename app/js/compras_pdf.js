// PDF de Compras (📄 PDF, en los filtros de Compras): las compras que se ven en la pantalla (Todas o Factura pendiente, y la
// búsqueda), en un período, en A4. Con la tilde "Con el detalle", debajo de cada compra van sus productos (cantidad, costo e
// importe), para controlar lo que llegó contra la factura o el remito. Las anuladas van marcadas y no suman.
import { llamar } from './base.js';
import { plata, cant, dia, hoyDia, esc, modal, correr, aviso, $, textoPdf } from './ui.js';

const ELEGIDO = { desde: hoyDia().slice(0, 8) + '01', hasta: hoyDia(), detalle: false };   // se recuerda mientras la app está abierta

// o: { ctx, compras (las visibles), filtros (texto de lo filtrado), diaDe(c) (el día de la compra: la factura o cuándo se registró),
//      completa (true si la pantalla tiene todas las compras; si no, son las últimas 300) }
export function pdfComprasModal(o) {
  const m = modal('PDF de compras', `<form class="form" id="f-pdf-compras">
    <p class="muted">Las compras de la pantalla (${esc(o.filtros)}) en el período, en A4.</p>
    <div class="fila"><label class="crece">Desde<input class="input" type="date" name="desde" value="${ELEGIDO.desde}"></label>
      <label class="crece">Hasta<input class="input" type="date" name="hasta" value="${ELEGIDO.hasta}"></label></div>
    <label class="check"><input type="checkbox" name="detalle" ${ELEGIDO.detalle ? 'checked' : ''}> Con el detalle de cada compra <span class="muted">(los productos, con cantidad y costo)</span></label>
    <p class="muted chico" id="pdf-cuantas"></p>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">📄 Descargar PDF</button></div></form>`);
  const f = $('#f-pdf-compras', m.el);
  const elegidas = () => o.compras.filter(c => (!f.desde.value || o.diaDe(c) >= f.desde.value) && (!f.hasta.value || o.diaDe(c) <= f.hasta.value));
  const contar = () => { const n = elegidas().length; $('#pdf-cuantas', m.el).textContent = n ? `${n} compra${n === 1 ? '' : 's'}.` : 'No hay compras en ese período.'; };
  f.desde.oninput = contar; f.hasta.oninput = contar; contar();
  f.onsubmit = e => {
    e.preventDefault();
    const lista = elegidas();
    if (!lista.length) return aviso('No hay compras en ese período');
    Object.assign(ELEGIDO, { desde: f.desde.value, hasta: f.hasta.value, detalle: f.detalle.checked });
    correr(async () => { await pdfCompras(o, lista, ELEGIDO); m.cerrar(); });
  };
}

async function pdfCompras(o, lista, op) {
  const [{ jsPDF }, { autoTable }] = await Promise.all([import('https://cdn.jsdelivr.net/npm/jspdf@4.2.1/+esm'),
    import('https://cdn.jsdelivr.net/npm/jspdf-autotable@5.0.9/+esm')]);
  const filas = lista.slice().sort((a, b) => o.diaDe(a).localeCompare(o.diaDe(b)) || a.id - b.id);   // en el papel, de la más vieja a la más nueva
  const detalle = op.detalle ? await detalles(filas.map(c => c.id)) : new Map();
  const n = { nombre: o.ctx.negocio.nombre, ...(o.ctx.config?.negocio || {}) };
  const periodo = op.desde && op.hasta ? (op.desde === op.hasta ? `del ${dia(op.desde)}` : `del ${dia(op.desde)} al ${dia(op.hasta)}`)
    : op.desde ? `desde el ${dia(op.desde)}` : op.hasta ? `hasta el ${dia(op.hasta)}` : 'todas';
  const neto = c => +c.total - +(c.devuelto || 0);
  const validas = filas.filter(c => !c.anulada);
  const total = validas.reduce((s, c) => s + neto(c), 0);
  const deCaja = validas.filter(c => c.pagada_caja).reduce((s, c) => s + neto(c), 0);
  const aCuenta = validas.filter(c => !c.pagada_caja && c.proveedor).reduce((s, c) => s + neto(c), 0);
  const gris = [110, 110, 110];
  const pago = c => c.anulada ? 'Anulada' : c.pagada_caja ? `De la caja (${c.forma})` : c.proveedor ? `A cuenta${c.vencimiento ? ' · vence ' + dia(c.vencimiento) : ''}` : 'Aparte';
  const comprobante = c => c.factura_pendiente && !c.anulada ? `Factura pendiente${c.remito ? ' · remito ' + c.remito : ''}` : (c.comprobante || '');

  const doc = new jsPDF({ unit: 'mm', format: 'a4' });
  let d = 0;   // lo que se alargaron los renglones de arriba (unos filtros largos pasan al renglón de abajo)
  doc.setFontSize(11); d += textoPdf(doc, [n.nombre, n.cuit && 'CUIT ' + n.cuit, n.direccion].filter(Boolean).join(' · '), 14, 16);
  doc.setFontSize(18); doc.text(op.detalle ? 'Compras con el detalle' : 'Compras', 14, 27 + d);
  doc.setFontSize(10); d += textoPdf(doc, `${validas.length} compra${validas.length === 1 ? '' : 's'} ${periodo} · ${o.filtros} · emitido el ${dia(hoyDia())}`, 14, 34 + d);
  const body = [];
  for (const c of filas) {
    const est = c.anulada ? { textColor: gris } : {};
    body.push([{ content: dia(o.diaDe(c)), styles: est }, { content: c.proveedor || '—', styles: { ...est, fontStyle: op.detalle ? 'bold' : 'normal' } },
      { content: comprobante(c), styles: est }, { content: String(c.items), styles: { ...est, halign: 'right' } },
      { content: (c.anulada ? '' : plata(neto(c))) + (+c.devuelto && !c.anulada ? `\n(devuelto ${plata(c.devuelto)})` : ''), styles: { ...est, halign: 'right', fontStyle: 'bold' } },
      { content: pago(c), styles: est }]);
    for (const i of detalle.get(c.id) || []) {
      const d = { fontSize: 8.5, textColor: [70, 70, 70], cellPadding: { top: 0.6, bottom: 0.6, left: 2, right: 2 } };
      body.push([{ content: '', styles: d }, { content: `${cant(i.cantidad)} × ${i.nombre}${+i.devuelto ? ` (devuelto ${cant(i.devuelto)})` : ''}`, colSpan: 2, styles: d },
        { content: plata(i.costo), styles: { ...d, halign: 'right' } }, { content: plata(i.cantidad * i.costo), styles: { ...d, halign: 'right' } }, { content: '', styles: d }]);
    }
  }
  autoTable(doc, {
    startY: 40 + d, head: [['Fecha', 'Proveedor', 'Comprobante', op.detalle ? 'Productos / costo' : 'Productos', 'Total', 'Pago']], body,
    foot: [[{ content: 'TOTAL', colSpan: 4 }, { content: plata(total), styles: { halign: 'right' } }, '']],
    styles: { fontSize: 9.5, cellPadding: 1.8, valign: 'top' }, headStyles: { fillColor: [31, 41, 51] }, footStyles: { fillColor: [245, 246, 248], textColor: 20, fontSize: 10 },
    columnStyles: { 0: { cellWidth: 22 }, 3: { halign: 'right', cellWidth: op.detalle ? 26 : 20 }, 4: { halign: 'right', cellWidth: 28 }, 5: { cellWidth: 36 } },
    didParseCell: d => { if (d.section === 'head' && (d.column.index === 3 || d.column.index === 4)) d.cell.styles.halign = 'right'; },
    showHead: 'everyPage', margin: { left: 14, right: 14, bottom: 16 },
  });
  let y = doc.lastAutoTable.finalY + 7;
  if (y > 275) { doc.addPage(); y = 20; }
  doc.setFontSize(10); doc.setTextColor(20);
  y += textoPdf(doc, `Pagado con la caja: ${plata(deCaja)} · a cuenta de proveedores: ${plata(aCuenta)}${total - deCaja - aCuenta > 0.004 ? ` · pagado aparte: ${plata(total - deCaja - aCuenta)}` : ''}`, 14, y);
  if (!o.completa && op.desde) { doc.setFontSize(8.5); doc.setTextColor(110); textoPdf(doc, 'La pantalla de Compras trae las últimas 300 compras: si el período es muy largo, puede faltar alguna de las más viejas.', 14, y + 6); }
  const hojas = doc.internal.getNumberOfPages();
  for (let i = 1; i <= hojas; i++) { doc.setPage(i); doc.setFontSize(8.5); doc.setTextColor(120); doc.text(`${n.nombre} · Compras ${periodo} · hoja ${i} de ${hojas}`, 14, 290); }
  doc.save(`compras ${op.desde || ''}${op.hasta && op.hasta !== op.desde ? ' al ' + op.hasta : ''}`.trim() + '.pdf');
}

// Los productos de cada compra, de a 6 consultas a la vez. Una compra que no se pudo leer queda sin detalle.
async function detalles(ids) {
  const m = new Map();
  for (let i = 0; i < ids.length; i += 6) {
    await Promise.all(ids.slice(i, i + 6).map(async id => {
      const c = await llamar('compra', { p_id: id }).catch(() => null);
      if (c?.items?.length) m.set(id, c.items);
    }));
  }
  return m;
}
