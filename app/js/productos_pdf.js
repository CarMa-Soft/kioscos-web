// PDF de Productos (📄 PDF, en los filtros de Productos): los productos que se ven en la pantalla, con sus filtros y su orden,
// en A4. Dos formatos:
// - Listado: para controlar en papel (lo que falta, lo de bajo stock…): stock, mínimo y, si se elige, costo y precio.
// - Planilla para contar: una columna "Contado" vacía para escribir con lapicera (un recuento completo de depósito). El stock
//   del sistema va solo si se elige (contar sin verlo es más confiable). Lo contado se carga después en Recuento de stock.
import { plata, cant, dia, hoyDia, esc, modal, correr, $, textoPdf } from './ui.js';

const ELEGIDO = { formato: 'lista', costo: true, precio: true, sistema: false };   // se recuerda mientras la app está abierta

// o: { ctx, productos (los visibles, ya ordenados), catNombre(id), filtros (texto de lo filtrado) }
export function pdfProductosModal(o) {
  if (!o.productos.length) return;
  const m = modal('PDF de productos', `<form class="form" id="f-pdf-prod">
    <p class="muted">${o.productos.length} producto${o.productos.length === 1 ? '' : 's'}: ${esc(o.filtros)}. Sale en A4, en el orden de la pantalla.</p>
    <label class="check"><input type="radio" name="formato" value="lista" ${ELEGIDO.formato === 'lista' ? 'checked' : ''}> <span><b>Listado</b><br><span class="muted chico">Para controlar: stock, stock mínimo y, si querés, costo y precio.</span></span></label>
    <div class="pdf-opciones" id="op-lista">
      <label class="check"><input type="checkbox" name="costo" ${ELEGIDO.costo ? 'checked' : ''}> Con el costo <span class="muted">(y la mercadería valorizada)</span></label>
      <label class="check"><input type="checkbox" name="precio" ${ELEGIDO.precio ? 'checked' : ''}> Con el precio de venta</label></div>
    <label class="check"><input type="radio" name="formato" value="contar" ${ELEGIDO.formato === 'contar' ? 'checked' : ''}> <span><b>Planilla para contar</b><br><span class="muted chico">Con una columna vacía para anotar lo contado. Después se carga en Recuento de stock.</span></span></label>
    <div class="pdf-opciones" id="op-contar">
      <label class="check"><input type="checkbox" name="sistema" ${ELEGIDO.sistema ? 'checked' : ''}> Con el stock del sistema <span class="muted">(sin él, se cuenta sin dejarse llevar por el número)</span></label></div>
    <div class="fila fin"><button type="button" class="btn" data-cerrar>Cancelar</button><button class="btn primario">📄 Descargar PDF</button></div></form>`);
  const f = $('#f-pdf-prod', m.el);
  const mostrar = () => { $('#op-lista', m.el).hidden = f.formato.value !== 'lista'; $('#op-contar', m.el).hidden = f.formato.value !== 'contar'; };
  f.querySelectorAll('[name=formato]').forEach(r => r.onchange = mostrar); mostrar();
  f.onsubmit = e => {
    e.preventDefault();
    Object.assign(ELEGIDO, { formato: f.formato.value, costo: f.costo.checked, precio: f.precio.checked, sistema: f.sistema.checked });
    correr(async () => { await pdfProductos(o, ELEGIDO); m.cerrar(); });
  };
}

async function pdfProductos(o, op) {
  const [{ jsPDF }, { autoTable }] = await Promise.all([import('https://cdn.jsdelivr.net/npm/jspdf@4.2.1/+esm'),
    import('https://cdn.jsdelivr.net/npm/jspdf-autotable@5.0.9/+esm')]);
  const contar = op.formato === 'contar';
  const n = { nombre: o.ctx.negocio.nombre, ...(o.ctx.config?.negocio || {}) };
  const num = (x, p) => `${+x < 0 ? '-' : ''}${cant(Math.abs(+x))}${p.por_peso ? ' kg' : ''}`;   // guion común: la letra del PDF no trae el signo menos
  const nombre = p => `${p.nombre}${p.a_revisar ? ' (a revisar)' : ''}`;

  const doc = new jsPDF({ unit: 'mm', format: 'a4' });
  let d = 0;   // lo que se alargaron los renglones de arriba (unos filtros largos pasan al renglón de abajo)
  doc.setFontSize(11); d += textoPdf(doc, [n.nombre, n.cuit && 'CUIT ' + n.cuit, n.direccion].filter(Boolean).join(' · '), 14, 16);
  doc.setFontSize(18); doc.text(contar ? 'Planilla para contar stock' : 'Listado de productos', 14, 27 + d);
  doc.setFontSize(10); d += textoPdf(doc, `${o.productos.length} productos · ${o.filtros} · emitido el ${dia(hoyDia())}`, 14, 34 + d);
  let y = 42 + d;
  if (contar) { doc.text('Contó: ______________________________     Fecha: ____ / ____ / ________', 14, y); y += 6; }

  const cols = contar
    ? [['Producto', p => nombre(p)], ['Código', p => p.codigo || ''], ['Categoría', p => o.catNombre(p.categoria_id)],
       ...(op.sistema ? [['Sistema', p => num(p.stock, p)]] : []), ['Contado', () => ''], ['Diferencia', () => '']]
    : [['Producto', p => nombre(p)], ['Código', p => p.codigo || ''], ['Categoría', p => o.catNombre(p.categoria_id)],
       ['Stock', p => num(p.stock, p)], ['Mín.', p => +p.stock_min ? cant(p.stock_min) : ''],
       ...(op.costo ? [['Costo', p => plata(p.costo)]] : []), ...(op.precio ? [['Precio', p => plata(p.precio) + (p.por_peso ? '/kg' : '')]] : [])];
  const derecha = new Set(['Stock', 'Mín.', 'Costo', 'Precio', 'Sistema']);
  const columnStyles = {};
  cols.forEach(([t], i) => {
    if (derecha.has(t)) columnStyles[i] = { halign: 'right', cellWidth: t === 'Mín.' ? 12 : t === 'Stock' || t === 'Sistema' ? 18 : 23 };
    if (t === 'Código') columnStyles[i] = { cellWidth: 27, fontSize: 8.5 };
    if (t === 'Categoría') columnStyles[i] = { cellWidth: 24, fontSize: 8.5 };
    if (t === 'Contado' || t === 'Diferencia') columnStyles[i] = { cellWidth: t === 'Contado' ? 28 : 24 };
  });
  const valor = o.productos.reduce((s, p) => s + Math.max(0, +p.stock) * +p.costo, 0);
  autoTable(doc, {
    startY: y, head: [cols.map(c => c[0])], body: o.productos.map(p => cols.map(c => c[1](p))),
    ...(!contar && op.costo ? { foot: [[{ content: `Mercadería valorizada al costo (stock positivo): ${plata(valor)}`, colSpan: cols.length, styles: { halign: 'right' } }]] } : {}),
    styles: { fontSize: 9.5, cellPadding: contar ? 2.6 : 1.8, valign: 'middle' },
    headStyles: { fillColor: [31, 41, 51] }, footStyles: { fillColor: [245, 246, 248], textColor: 20 },
    // la planilla, con todas las líneas (para escribir); el listado, con renglones alternados
    theme: contar ? 'grid' : 'striped', ...(contar ? { styles: { fontSize: 9.5, cellPadding: 2.6, valign: 'middle', lineColor: 170, lineWidth: 0.15 } } : {}),
    alternateRowStyles: contar ? {} : { fillColor: [248, 249, 250] },
    // los títulos de las columnas de números, a la derecha como los números
    didParseCell: d => { if (d.section === 'head' && derecha.has(cols[d.column.index][0])) d.cell.styles.halign = 'right'; },
    columnStyles, showHead: 'everyPage', margin: { left: 14, right: 14, bottom: 16 },
  });
  // pie de cada hoja: número de página
  const total = doc.internal.getNumberOfPages();
  for (let i = 1; i <= total; i++) {
    doc.setPage(i); doc.setFontSize(8.5); doc.setTextColor(120);
    doc.text(`${n.nombre} · ${contar ? 'Planilla para contar' : 'Listado de productos'} · hoja ${i} de ${total}`, 14, 290);
  }
  doc.save(`${contar ? 'planilla para contar' : 'productos'} ${hoyDia()}.pdf`);
}
