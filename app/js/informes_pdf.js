// PDF en A4 de dos pantallas:
// - El cierre de un turno de caja (📄 PDF en el resumen del turno, al lado de "Imprimir cierre", que es el ticket): lo mismo
//   que el ticket (ventas por forma de pago, efectivo esperado contra contado, conteo de billetes) más todos los movimientos
//   del turno y lugar para las firmas, para archivar o para que el dueño controle el cierre de un empleado.
// - La lista de Clientes como se ve (📄 PDF en los filtros: Todos o Deben, la búsqueda y el orden): con "Deben", una columna
//   en blanco para anotar lo cobrado, para salir a cobrar con la hoja.
import { plata, dia, hoyDia, fecha, hora, textoVence, textoPdf } from './ui.js';

const libs = () => Promise.all([import('https://cdn.jsdelivr.net/npm/jspdf@4.2.1/+esm'), import('https://cdn.jsdelivr.net/npm/jspdf-autotable@5.0.9/+esm')])
  .then(([{ jsPDF }, { autoTable }]) => ({ jsPDF, autoTable }));
const OSCURO = [31, 41, 51], CLARO = [245, 246, 248];
const diaLocal = iso => new Date(iso).toLocaleDateString('sv');   // AAAA-MM-DD en la hora de acá (para el nombre del archivo)

// Línea del negocio y título; devuelve dónde sigue (un nombre largo pasa al renglón de abajo)
function encabezado(doc, ctx, titulo) {
  const n = { nombre: ctx.negocio.nombre, ...(ctx.config?.negocio || {}) };
  doc.setFontSize(11); const d = textoPdf(doc, [n.nombre, n.cuit && 'CUIT ' + n.cuit, n.direccion].filter(Boolean).join(' · '), 14, 16);
  doc.setFontSize(18); doc.text(titulo, 14, 27 + d);
  return { n, y: 34 + d };
}
function pieDeHojas(doc, texto) {
  const hojas = doc.internal.getNumberOfPages();
  for (let i = 1; i <= hojas; i++) { doc.setPage(i); doc.setFontSize(8.5); doc.setTextColor(120); doc.text(`${texto} · hoja ${i} de ${hojas}`, 14, 290); }
}
const archivo = s => s.replace(/[\\/:*?"<>|]/g, '-') + '.pdf';

// ---------- Cierre de caja ----------
// r: lo que devuelve `turno` / `cerrar_turno` (el mismo dato que el resumen y el ticket)
export async function pdfCierre(r, ctx) {
  const { jsPDF, autoTable } = await libs();
  const doc = new jsPDF({ unit: 'mm', format: 'a4' });
  const e = encabezado(doc, ctx, 'Cierre de caja'), n = e.n;
  let y = e.y;
  doc.setFontSize(11);
  y += textoPdf(doc, `Turno de ${r.usuario} · abrió ${fecha(r.apertura)} · cerró ${fecha(r.cierre)}${r.cerrado_por && r.cerrado_por !== r.usuario ? ' (cerró ' + r.cerrado_por + ')' : ''}`, 14, y);
  const movs = r.movimientos || [], dif = +r.diferencia;
  const negrita = { fontStyle: 'bold' }, sangria = { cellPadding: { top: 1.2, bottom: 1.2, left: 6, right: 2 } };
  // a la izquierda, las cuentas del turno (como el ticket); a la derecha, el conteo de billetes
  const resumen = [
    [{ content: `Ventas (${r.ventas})`, styles: negrita }, { content: plata(r.total_ventas), styles: negrita }],
    ...Object.entries(r.por_forma || {}).map(([f, m]) => [{ content: f, styles: sangria }, plata(m)]),
    [{ content: 'Efectivo inicial', styles: negrita }, plata(r.inicial)],
    ...movs.filter(m => !/^(Venta|Anulación venta|Devolución) /.test(m.concepto) && !m.ajuste)
      .map(m => [{ content: `${m.tipo === 'ingreso' ? '+' : '-'} ${m.concepto}`, styles: sangria }, plata(m.monto)]),
    ['Efectivo esperado', plata(r.esperado)],
    ['Efectivo contado', plata(r.contado)],
    [{ content: 'Diferencia', styles: negrita }, { content: Math.abs(dif) < 0.01 ? 'Justo' : `${dif > 0 ? 'Sobraron' : 'Faltaron'} ${plata(Math.abs(dif))}`,
      styles: { ...negrita, textColor: Math.abs(dif) < 0.01 ? [30, 110, 60] : [180, 40, 40] } }],
    ...(movs.some(m => m.ajuste) ? [[{ content: `${dif > 0 ? 'Sobrante' : 'Faltante'} registrado en la caja`, colSpan: 2, styles: { textColor: 110 } }]] : []),
    ...(+r.retiro ? [['Retirado', plata(r.retiro)], ['Queda en la caja', plata(r.contado - r.retiro)]] : []),
  ];
  const y0 = y + 3, b = r.billetes;
  autoTable(doc, {
    startY: y0, head: [['Resumen del turno', '']], body: resumen, tableWidth: b ? 108 : 'auto', margin: { left: 14 },
    styles: { fontSize: 10, cellPadding: 1.2 }, headStyles: { fillColor: OSCURO }, columnStyles: { 1: { halign: 'right' } },
  });
  let fin = doc.lastAutoTable.finalY;
  if (b) {
    const filas = Object.entries(b.detalle || {}).sort((x, z) => +z[0] - +x[0]).map(([v, q]) => [`${q} × ${plata(v)}`, plata(q * v)]);
    if (+b.otros) filas.push(['Monedas y otros', plata(b.otros)]);
    autoTable(doc, {
      startY: y0, head: [['Conteo de billetes', '']], body: filas, foot: [['Total contado', plata(r.contado)]], margin: { left: 128 }, tableWidth: 68,
      styles: { fontSize: 10, cellPadding: 1.2 }, headStyles: { fillColor: OSCURO }, footStyles: { fillColor: CLARO, textColor: 20 },
      columnStyles: { 1: { halign: 'right' } }, didParseCell: x => { if (x.section === 'foot' && x.column.index === 1) x.cell.styles.halign = 'right'; },
    });
    fin = Math.max(fin, doc.lastAutoTable.finalY);
  }
  y = fin + 6;
  if (r.notas) { doc.setFontSize(10); doc.setTextColor(20); y += textoPdf(doc, 'Notas: ' + r.notas, 14, y) + 4; }
  autoTable(doc, {
    startY: y, head: [['Hora', 'Movimiento', 'Forma', 'Entró', 'Salió']],
    body: movs.length ? movs.map(m => [hora(m.fecha), m.concepto + (m.ajuste ? ' (ajuste)' : ''), m.forma || '',
      m.tipo === 'egreso' ? '' : plata(m.monto), m.tipo === 'egreso' ? plata(m.monto) : '']) : [[{ content: 'Sin movimientos.', colSpan: 5 }]],
    styles: { fontSize: 9, cellPadding: 1.4 }, headStyles: { fillColor: OSCURO },
    columnStyles: { 0: { cellWidth: 16 }, 2: { cellWidth: 30 }, 3: { halign: 'right', cellWidth: 26 }, 4: { halign: 'right', cellWidth: 26 } },
    didParseCell: x => { if (x.section === 'head' && x.column.index >= 3) x.cell.styles.halign = 'right'; },
    showHead: 'everyPage', margin: { left: 14, right: 14, bottom: 16 },
  });
  y = doc.lastAutoTable.finalY + 22;
  if (y > 275) { doc.addPage(); y = 40; }
  doc.setFontSize(10); doc.setTextColor(20); doc.setDrawColor(120);
  doc.line(20, y, 85, y); doc.line(125, y, 190, y);
  doc.text(`Cerró: ${r.cerrado_por || r.usuario}`, 20, y + 5); doc.text('Controló', 125, y + 5);
  pieDeHojas(doc, `${n.nombre} · Cierre de caja de ${r.usuario} · ${fecha(r.cierre)}`);
  doc.save(archivo(`cierre de caja ${r.usuario} ${diaLocal(r.cierre)}`));
}

// ---------- Lista de clientes ----------
// o: { ctx, clientes (los que se ven, en el orden de la pantalla), filtros (texto), deben (true si la lista es "Deben") }
export async function pdfClientes(o) {
  const { jsPDF, autoTable } = await libs();
  const doc = new jsPDF({ unit: 'mm', format: 'a4' });
  const { n, y } = encabezado(doc, o.ctx, o.deben ? 'Clientes que deben' : 'Clientes');
  const deuda = o.clientes.filter(c => +c.saldo > 0.004).reduce((s, c) => s + +c.saldo, 0);
  doc.setFontSize(10);
  const d = textoPdf(doc, `${o.clientes.length} cliente${o.clientes.length === 1 ? '' : 's'} · ${o.filtros} · emitido el ${dia(hoyDia())}`, 14, y);
  const desde = c => {
    if (!(+c.saldo > 0.004) || !c.deuda_desde) return '';
    const dias = Math.max(0, Math.floor((Date.now() - new Date(c.deuda_desde)) / 864e5));
    return `${new Date(c.deuda_desde).toLocaleDateString('es-AR')} (${dias} día${dias === 1 ? '' : 's'})${c.vence ? '\n' + textoVence(c.vence).replace(/<[^>]+>/g, '') : ''}`;
  };
  const saldo = s => +s > 0.004 ? plata(s) : +s < -0.004 ? `a favor ${plata(-s)}` : 'al día';
  const cab = ['Cliente', 'Teléfono', 'Debe desde', 'Límite', 'Saldo', ...(o.deben ? ['Cobrado / notas'] : [])];
  autoTable(doc, {
    startY: y + d + 5, head: [cab],
    body: o.clientes.map(c => [c.nombre + (c.activo ? '' : ' (de baja)'), c.telefono || '', desde(c), +c.limite ? plata(c.limite) : '',
      { content: saldo(c.saldo), styles: +c.saldo > 0.004 ? { fontStyle: 'bold' } : { textColor: 110 } }, ...(o.deben ? [''] : [])]),
    foot: [[{ content: 'TOTAL QUE DEBEN', colSpan: 4 }, plata(deuda), ...(o.deben ? [''] : [])]],
    theme: o.deben ? 'grid' : 'striped',
    styles: { fontSize: 9.5, cellPadding: 1.8, valign: 'top', ...(o.deben ? { lineColor: [190, 190, 190], lineWidth: 0.2 } : {}) },
    headStyles: { fillColor: OSCURO, textColor: 255 }, footStyles: { fillColor: CLARO, textColor: 20, fontSize: 10 },
    columnStyles: { 1: { cellWidth: 28 }, 2: { cellWidth: 34 }, 3: { halign: 'right', cellWidth: 24 }, 4: { halign: 'right', cellWidth: 31 }, ...(o.deben ? { 5: { cellWidth: 32 } } : {}) },
    didParseCell: x => { if (x.section !== 'body' && (x.column.index === 3 || x.column.index === 4)) x.cell.styles.halign = 'right'; },
    showHead: 'everyPage', margin: { left: 14, right: 14, bottom: 16 },
  });
  pieDeHojas(doc, `${n.nombre} · ${o.deben ? 'Clientes que deben' : 'Clientes'} al ${dia(hoyDia())}`);
  doc.save(archivo(`${o.deben ? 'clientes que deben' : 'clientes'} ${hoyDia()}`));
}
