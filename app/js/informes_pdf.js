// PDF en A4 de dos pantallas:
// - El cierre de un turno de caja (📄 PDF en el resumen del turno, al lado de "Imprimir cierre", que es el ticket): lo mismo
//   que el ticket (ventas por forma de pago, efectivo esperado contra contado, conteo de billetes) más todos los movimientos
//   del turno y lugar para las firmas, para archivar o para que el dueño controle el cierre de un empleado.
// - La lista de Clientes como se ve (📄 PDF en los filtros: Todos o Deben, la búsqueda y el orden): con "Deben", una columna
//   en blanco para anotar lo cobrado, para salir a cobrar con la hoja.
import { plata, cant, dia, hoyDia, fecha, hora, textoVence, textoPdf, formaVisible, enBultos } from './ui.js';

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

// Compartir un PDF desde el celular (WhatsApp, mail…): el menú de compartir del teléfono, con el archivo adjunto.
// sePuedeCompartir: si este navegador deja compartir archivos. precargarPdf: baja las librerías antes de tocar el botón (el
// navegador solo abre el menú de compartir si es enseguida del toque).
export const sePuedeCompartir = () => { try { return !!navigator.canShare?.({ files: [new File([''], 'x.pdf', { type: 'application/pdf' })] }); } catch { return false; } };
export const precargarPdf = () => { libs().catch(() => {}); };
// Guarda el PDF o, con compartir, abre el menú de compartir; si no se puede (o el navegador no lo deja), lo guarda
async function entregar(doc, nombre, compartir) {
  const f = archivo(nombre);
  if (compartir) {
    const file = new File([doc.output('blob')], f, { type: 'application/pdf' });
    if (navigator.canShare?.({ files: [file] })) {
      try { await navigator.share({ files: [file], title: nombre }); return; }
      catch (e) { if (e.name === 'AbortError') return; }   // cerró el menú sin elegir: nada
    }
  }
  doc.save(f);
}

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
    ...Object.entries(r.por_forma || {}).map(([f, m]) => [{ content: formaVisible(f), styles: sangria }, plata(m)]),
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
    body: movs.length ? movs.map(m => [hora(m.fecha), m.concepto + (m.ajuste ? ' (ajuste)' : ''), formaVisible(m.forma || ''),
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

// ---------- Proveedores a pagar ----------
// r: lo que devuelve `vencimientos` (lo que vence hasta una fecha, por proveedor; lo de antes de hoy ya está vencido).
// nombreDeuda(d): el comprobante como se ve en la pantalla. Una columna en blanco para anotar lo pagado.
export async function pdfAPagar(r, ctx, nombreDeuda) {
  const { jsPDF, autoTable } = await libs();
  const doc = new jsPDF({ unit: 'mm', format: 'a4' });
  const { n, y } = encabezado(doc, ctx, 'Proveedores a pagar');
  const total = r.proveedores.reduce((s, p) => s + +p.total, 0);
  const vencido = r.proveedores.reduce((s, p) => s + p.deudas.filter(d => d.vencimiento < r.hoy).reduce((a, d) => a + +d.pendiente, 0), 0);
  doc.setFontSize(10);
  let d = textoPdf(doc, `Lo que vence hasta el ${dia(r.hasta)} · ${r.proveedores.length} proveedor${r.proveedores.length === 1 ? '' : 'es'} · emitido el ${dia(r.hoy)}`, 14, y);
  doc.setFontSize(11);
  d += textoPdf(doc, `A pagar: ${plata(total)}${vencido > 0.004 ? ` · ya vencido: ${plata(vencido)}` : ' · nada vencido'}`, 14, y + 6 + d);
  const rojo = [180, 40, 40];
  const estado = v => { const n = Math.round((new Date(v + 'T00:00') - new Date(r.hoy + 'T00:00')) / 864e5);
    return n < 0 ? `venció hace ${-n} día${n === -1 ? '' : 's'}` : n === 0 ? 'vence hoy' : `vence en ${n} día${n === 1 ? '' : 's'}`; };
  const body = [];
  for (const p of r.proveedores) {
    const cab = { fontStyle: 'bold', fillColor: [232, 238, 234] };
    body.push([{ content: p.nombre + (p.telefono ? `   ·   tel. ${p.telefono}` : '') + (+p.sin_aplicar > 0.004 ? `\nTiene ${plata(p.sin_aplicar)} a cuenta sin aplicar` : ''), colSpan: 3, styles: cab },
      { content: plata(p.total), styles: { ...cab, halign: 'right' } }, { content: '', styles: cab }]);
    for (const x of p.deudas) {
      const v = x.vencimiento < r.hoy, est = v || x.vencimiento === r.hoy ? { textColor: rojo } : {};
      body.push([{ content: nombreDeuda(x), styles: { cellPadding: { top: 1.4, bottom: 1.4, left: 6, right: 2 } } }, dia(x.vencimiento),
        { content: estado(x.vencimiento), styles: est }, { content: plata(x.pendiente), styles: { halign: 'right' } }, '']);
    }
  }
  autoTable(doc, {
    startY: y + d + 11, head: [['Comprobante', 'Vence', '', 'Pendiente', 'Pagado / notas']], body,
    foot: [[{ content: `TOTAL A PAGAR HASTA EL ${dia(r.hasta)}`, colSpan: 3 }, { content: plata(total), styles: { halign: 'right' } }, '']],
    theme: 'grid', styles: { fontSize: 9.5, cellPadding: 1.6, valign: 'top', lineColor: [190, 190, 190], lineWidth: 0.2 },
    headStyles: { fillColor: OSCURO, textColor: 255 }, footStyles: { fillColor: CLARO, textColor: 20, fontSize: 10 },
    columnStyles: { 1: { cellWidth: 24 }, 2: { cellWidth: 34 }, 3: { cellWidth: 30 }, 4: { cellWidth: 34 } },
    didParseCell: x => { if (x.section === 'head' && x.column.index === 3) x.cell.styles.halign = 'right'; },
    showHead: 'everyPage', margin: { left: 14, right: 14, bottom: 16 },
  });
  pieDeHojas(doc, `${n.nombre} · Proveedores a pagar hasta el ${dia(r.hasta)}`);
  doc.save(archivo(`proveedores a pagar hasta ${r.hasta}`));
}

// ---------- Ingresos y egresos (Reportes) ----------
// r: lo que devuelve `reporte_flujo`; periodo: el nombre del período elegido en Reportes ("Este mes", "7 días"; vacío con fechas elegidas).
export async function pdfFlujo(r, ctx, periodo) {
  const { jsPDF, autoTable } = await libs();
  const doc = new jsPDF({ unit: 'mm', format: 'a4' });
  const { n, y } = encabezado(doc, ctx, 'Ingresos y egresos');
  const ti = +r.total_ingresos, te = +r.total_egresos, saldo = ti - te;
  const conSigno = x => (x < -0.004 ? '-' : '') + plata(Math.abs(x));   // guion común: la letra del PDF no trae el signo menos
  const desde = dia(r.desde), hasta = dia(r.hasta);
  doc.setFontSize(10);
  let d = textoPdf(doc, `${desde === hasta ? 'El ' + desde : `Del ${desde} al ${hasta}`}${periodo ? ` (${periodo.toLowerCase()})` : ''} · emitido el ${dia(hoyDia())}`, 14, y);
  doc.setFontSize(12); doc.setFont('helvetica', 'bold');
  doc.text(`Ingresos ${plata(ti)}   ·   Egresos ${plata(te)}   ·   Saldo ${conSigno(saldo)}`, 14, y + 7 + d);
  doc.setFont('helvetica', 'normal'); doc.setFontSize(8.5); doc.setTextColor(90);
  d += textoPdf(doc, 'Saldo = lo que entró menos lo que salió en el período (no lo que hay en la caja o el banco). Las ventas a cuenta corriente cuentan cuando se cobran, las compras a cuenta de un proveedor cuando se pagan, y el retiro del cierre no es un egreso.'
    + (+r.fuera_de_caja ? ` Los egresos incluyen ${plata(r.fuera_de_caja)} pagados fuera de la caja.` : ''), 14, y + 12.5 + d);
  doc.setTextColor(20);
  const y0 = y + 12.5 + d + 6;
  const grupos = (xs, total, titulo, izq) => autoTable(doc, {
    startY: y0, head: [[titulo, '']], body: xs.length ? xs.map(x => [`${x.grupo} (${x.cantidad})`, plata(x.total)]) : [['Nada en este período', '']],
    foot: [['Total', plata(total)]], margin: { left: izq }, tableWidth: 89,
    styles: { fontSize: 9.5, cellPadding: 1.4 }, headStyles: { fillColor: OSCURO }, footStyles: { fillColor: CLARO, textColor: 20 },
    columnStyles: { 1: { halign: 'right', cellWidth: 30 } }, didParseCell: x => { if (x.section === 'foot' && x.column.index === 1) x.cell.styles.halign = 'right'; },
  });
  grupos(r.ingresos, ti, 'Ingresos', 14); let fin = doc.lastAutoTable.finalY;
  grupos(r.egresos, te, 'Egresos', 107); fin = Math.max(fin, doc.lastAutoTable.finalY);
  const derecha = x => { if (x.section !== 'body' && x.column.index >= 1) x.cell.styles.halign = 'right'; };
  autoTable(doc, {
    startY: fin + 7, head: [['Forma de pago', 'Ingresos', 'Egresos', 'Saldo']],
    body: r.por_forma.map(x => [formaVisible(x.forma), plata(x.ingresos), plata(x.egresos), conSigno(x.ingresos - x.egresos)]),
    styles: { fontSize: 9.5, cellPadding: 1.4 }, headStyles: { fillColor: OSCURO },
    columnStyles: { 1: { halign: 'right', cellWidth: 32 }, 2: { halign: 'right', cellWidth: 32 }, 3: { halign: 'right', cellWidth: 32 } }, didParseCell: derecha,
    margin: { left: 14, right: 14, bottom: 16 },
  });
  if (r.desde !== r.hasta && r.por_dia.length) {
    let acum = 0;
    autoTable(doc, {
      startY: doc.lastAutoTable.finalY + 7, head: [['Día', 'Ingresos', 'Egresos', 'Saldo del día', 'Acumulado']],
      body: r.por_dia.map(x => { acum += x.ingresos - x.egresos; return [`${new Date(x.dia + 'T12:00').toLocaleDateString('es-AR', { weekday: 'short' })} ${dia(x.dia)}`,
        plata(x.ingresos), plata(x.egresos), conSigno(x.ingresos - x.egresos), { content: conSigno(acum), styles: { fontStyle: 'bold' } }]; }),
      styles: { fontSize: 9, cellPadding: 1.2 }, headStyles: { fillColor: OSCURO },
      columnStyles: { 1: { halign: 'right', cellWidth: 30 }, 2: { halign: 'right', cellWidth: 30 }, 3: { halign: 'right', cellWidth: 30 }, 4: { halign: 'right', cellWidth: 32 } },
      didParseCell: derecha, showHead: 'everyPage', margin: { left: 14, right: 14, bottom: 16 },
    });
  }
  autoTable(doc, {
    startY: doc.lastAutoTable.finalY + 7, head: [['Fecha', 'Movimiento (sin las ventas, que van sumadas arriba)', 'Forma', 'Ingreso', 'Egreso']],
    body: r.movimientos.length ? r.movimientos.map(x => [new Date(x.fecha).toLocaleString('es-AR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }),
      `${x.concepto}\n${x.grupo}${x.de_caja ? '' : ' · fuera de la caja'}`, formaVisible(x.forma),
      x.tipo === 'ingreso' ? plata(x.monto) : '', x.tipo === 'egreso' ? plata(x.monto) : '']) : [[{ content: 'Sin movimientos aparte de las ventas.', colSpan: 5 }]],
    styles: { fontSize: 8.5, cellPadding: 1.2, valign: 'top' }, headStyles: { fillColor: OSCURO },
    columnStyles: { 0: { cellWidth: 24 }, 2: { cellWidth: 30 }, 3: { halign: 'right', cellWidth: 25 }, 4: { halign: 'right', cellWidth: 25 } },
    didParseCell: x => { if (x.section === 'head' && x.column.index >= 3) x.cell.styles.halign = 'right'; },
    showHead: 'everyPage', margin: { left: 14, right: 14, bottom: 16 },
  });
  if (+r.movimientos_total > r.movimientos.length) {
    doc.setFontSize(8.5); doc.setTextColor(110);
    textoPdf(doc, `Se muestran los primeros ${r.movimientos.length} movimientos de ${r.movimientos_total}: elegí un período más corto para verlos todos.`, 14, doc.lastAutoTable.finalY + 6);
  }
  pieDeHojas(doc, `${n.nombre} · Ingresos y egresos ${desde === hasta ? 'del ' + desde : `del ${desde} al ${hasta}`}`);
  doc.save(archivo(`ingresos y egresos ${r.desde}${r.hasta !== r.desde ? ' al ' + r.hasta : ''}`));
}

// ---------- Nota de pedido (Reparto: el pedido que levanta el preventista o se anota en el local) ----------
// p: un pedido de `pedidos_reparto` (número, cliente, renglones con precio y bulto, total, entrega, nota). Para el cliente o para
// armarlo en el depósito; no es una factura.
export async function pdfNotaPedido(p, ctx, compartir = false) {
  const { jsPDF, autoTable } = await libs();
  const doc = new jsPDF({ unit: 'mm', format: 'a4' });
  const { n, y } = encabezado(doc, ctx, `Nota de pedido N.º ${p.numero}`);
  doc.setFontSize(11);
  let d = textoPdf(doc, `Cliente: ${p.cliente}`, 14, y);
  doc.setFontSize(10);
  const lugar = [p.direccion, p.localidad].filter(Boolean).join(', ');
  if (lugar || p.telefono) d += textoPdf(doc, [lugar, p.telefono && 'tel. ' + p.telefono].filter(Boolean).join(' · '), 14, y + 6 + d);
  const entrega = p.fecha ? dia(p.fecha) : p.primero ? 'cuanto antes' : 'el próximo reparto';
  d += textoPdf(doc, `Pedido del ${fecha(p.creado)}${p.por ? ` · lo tomó ${p.por}` : ''} · entrega: ${entrega}${p.primero ? '' : ` (${p.recorrido})`}`, 14, y + (lugar || p.telefono ? 12 : 6) + d);
  const y0 = y + (lugar || p.telefono ? 18 : 12) + d;
  let fin = tablaConPrecios(doc, autoTable, p.items, y0) + 7;
  doc.setFontSize(10);
  fin += textoDescuentos(doc, p, fin);
  if (p.nota) fin += textoPdf(doc, `Nota: ${p.nota}`, 14, fin) + 6;
  if (fin > 260) { doc.addPage(); fin = 30; }
  doc.setDrawColor(150); doc.line(14, fin + 18, 84, fin + 18); doc.line(126, fin + 18, 196, fin + 18);
  doc.setFontSize(9); doc.setTextColor(90); doc.text('Firma del cliente', 14, fin + 23); doc.text('Entregó', 126, fin + 23); doc.setTextColor(0);
  pieDeHojas(doc, `${n.nombre} · Nota de pedido N.º ${p.numero} · no válido como factura`);
  return entregar(doc, `pedido ${p.numero} ${p.cliente}`, compartir);
}

// ---------- Hoja de carga (Reparto → la hoja de ruta → 📄 Hoja de carga) ----------
// Lo que hay que subir al vehículo, sumado de todas las paradas (en bultos y unidades, para tildar al cargar), y abajo qué
// lleva cada cliente. s: la salida, con carga y paradas; cada renglón con bulto y codigo (los pone reparto.js del catálogo).
const cantidadPdf = x => { const b = enBultos(x.cantidad, x.bulto); return b ? `${cant(x.cantidad)}\n${b}` : cant(x.cantidad); };
const nombrePdf = x => x.nombre + (x.codigo ? `\n${x.codigo}` : '');
const lineasPdf = (doc, y, abajo) => { doc.setDrawColor(150); doc.line(14, y, 84, y); doc.line(126, y, 196, y);
  doc.setFontSize(9); doc.setTextColor(90); doc.text(abajo[0], 14, y + 5); doc.text(abajo[1], 126, y + 5); doc.setTextColor(0); };
// La tabla de renglones con precio (nota de pedido y remito). Lo sin cargo dice "SIN CARGO". Si hubo descuentos o
// bonificaciones, cada renglón muestra su precio de lista y al pie va el subtotal a precio de lista y lo descontado.
// Devuelve dónde termina la tabla.
function tablaConPrecios(doc, autoTable, items, startY) {
  const lista = x => +x.lista > 0 ? Math.max(+x.lista, +x.precio) : +x.precio;
  const total = items.reduce((a, x) => a + x.cantidad * x.precio, 0), aLista = items.reduce((a, x) => a + x.cantidad * lista(x), 0);
  const fila = (t, v, normal) => [{ content: t, colSpan: 3, styles: normal ? { fontStyle: 'normal', fontSize: 10 } : {} },
    { content: v, styles: { halign: 'right', ...(normal ? { fontStyle: 'normal', fontSize: 10 } : {}) } }];
  autoTable(doc, { ...GRILLA, startY, head: [['Cantidad', 'Producto', 'Precio c/u', 'Importe']],
    body: items.map(x => [cantidadPdf(x), nombrePdf(x) + (x.sin_cargo ? '\nSIN CARGO' : ''),
      x.sin_cargo ? 'sin cargo' : plata(x.precio) + (lista(x) > +x.precio + 0.004 ? `\nlista ${plata(lista(x))}` : ''), plata(x.cantidad * x.precio)]),
    foot: [...(aLista - total > 0.004 ? [fila('Subtotal a precio de lista', plata(aLista), true), fila('Descuentos y bonificaciones', '- ' + plata(aLista - total), true)] : []),
      fila('TOTAL', plata(total))],
    columnStyles: { 0: { cellWidth: 28, halign: 'right' }, 2: { cellWidth: 30, halign: 'right' }, 3: { cellWidth: 32, halign: 'right' } },
    didParseCell: x => { if (x.section === 'head' && x.column.index !== 1) x.cell.styles.halign = 'right'; },
    margin: { left: 14, right: 14, bottom: 16 } });
  return doc.lastAutoTable.finalY;
}
// Debajo de la tabla: el descuento fijo del cliente y la bonificación del pedido. Devuelve cuánto bajó.
function textoDescuentos(doc, p, y) {
  const t = [+p.descuento && `Descuento del cliente: ${cant(p.descuento)}%.`, +p.bonif && `Bonificación del pedido: ${cant(p.bonif)}%.`,
    p.items.some(x => x.sin_cargo) && `Unidades sin cargo: ${p.items.filter(x => x.sin_cargo).map(x => `${cant(x.cantidad)} ${x.nombre}`).join(', ')}.`].filter(Boolean);
  return t.length ? textoPdf(doc, t.join(' '), 14, y) + 6 : 0;
}
const GRILLA = { theme: 'grid', styles: { fontSize: 10, cellPadding: 1.8, valign: 'top', lineColor: [190, 190, 190], lineWidth: 0.2 },
  headStyles: { fillColor: OSCURO, textColor: 255 }, footStyles: { fillColor: CLARO, textColor: 20, fontSize: 11 }, showHead: 'everyPage' };

export async function pdfHojaDeCarga(s, ctx) {
  const { jsPDF, autoTable } = await libs();
  const doc = new jsPDF({ unit: 'mm', format: 'a4' });
  const titulo = s.recorrido || 'Envío';
  const { n, y } = encabezado(doc, ctx, `Hoja de carga · ${titulo}`);
  const paradas = s.paradas.filter(p => p.items.length);
  doc.setFontSize(11);
  const d = textoPdf(doc, `${dia(s.fecha)}${s.repartidor ? ` · reparte ${s.repartidor}` : ''} · ${paradas.length} cliente${paradas.length === 1 ? '' : 's'}`, 14, y);
  autoTable(doc, { ...GRILLA, startY: y + 5 + d, head: [['OK', 'Cantidad', 'Producto']],
    body: s.carga.map(x => ['', cantidadPdf(x), nombrePdf(x)]),
    columnStyles: { 0: { cellWidth: 12 }, 1: { cellWidth: 34, halign: 'right' } },
    didParseCell: x => { if (x.section === 'head' && x.column.index === 1) x.cell.styles.halign = 'right'; },
    margin: { left: 14, right: 14, bottom: 16 } });
  let fin = doc.lastAutoTable.finalY + 10;
  if (fin > 250) { doc.addPage(); fin = 20; }
  doc.setFontSize(13); doc.text('Qué lleva cada cliente', 14, fin);
  const total = paradas.reduce((a, p) => a + p.items.reduce((b, x) => b + x.cantidad * x.precio, 0), 0);
  autoTable(doc, { ...GRILLA, startY: fin + 3, head: [['#', 'Cliente', 'Lleva', 'Importe']],
    body: paradas.map((p, k) => [k + 1, [p.cliente, [p.direccion, p.localidad].filter(Boolean).join(', ')].filter(Boolean).join('\n'),
      p.items.map(x => { const b = enBultos(x.cantidad, x.bulto); return `${b ? `${b} (${cant(x.cantidad)})` : cant(x.cantidad)} ${x.nombre}`; }).join('\n'),
      plata(p.items.reduce((b, x) => b + x.cantidad * x.precio, 0))]),
    foot: [[{ content: 'TOTAL', colSpan: 3 }, { content: plata(total), styles: { halign: 'right' } }]],
    styles: { ...GRILLA.styles, fontSize: 9 },
    columnStyles: { 0: { cellWidth: 8 }, 1: { cellWidth: 62 }, 3: { cellWidth: 28, halign: 'right' } },
    didParseCell: x => { if (x.section === 'head' && x.column.index === 3) x.cell.styles.halign = 'right'; },
    margin: { left: 14, right: 14, bottom: 16 } });
  fin = doc.lastAutoTable.finalY + 7;
  if (fin > 262) { doc.addPage(); fin = 20; }
  lineasPdf(doc, fin + 16, ['Cargó', 'Controló']);
  pieDeHojas(doc, `${n.nombre} · Hoja de carga · ${titulo} · ${dia(s.fecha)}`);
  doc.save(archivo(`hoja de carga ${s.fecha} ${titulo}`));
}

// ---------- Remitos (la hoja de ruta → 📄 Remitos, o 📄 en una parada) ----------
// Uno por cliente, cada uno en su hoja: lo que se le entrega, con el precio del pedido, y lugar para que firme "recibí
// conforme". paradas: las de la salida (con items, bulto y codigo, y los N.º de pedido); iva: el texto de su condición.
export async function pdfRemitos(s, paradas, ctx) {
  const { jsPDF, autoTable } = await libs();
  const doc = new jsPDF({ unit: 'mm', format: 'a4' });
  const nombre = ctx.negocio.nombre;
  const hojas = [];   // [primera, última] hoja de cada remito, para numerarlas aparte
  paradas.forEach((p, k) => {
    if (k) doc.addPage();
    const desde = doc.internal.getNumberOfPages();
    const nums = (p.pedidos || []).map(x => x.numero).filter(Boolean);
    const { y } = encabezado(doc, ctx, 'Remito');
    doc.setFontSize(10); doc.setTextColor(90);
    doc.text([dia(s.fecha), nums.length ? `Pedido${nums.length > 1 ? 's' : ''} N.º ${nums.join(', ')}` : ''].filter(Boolean), 196, y - 7, { align: 'right' });
    doc.setTextColor(0); doc.setFontSize(11);
    let d = textoPdf(doc, `Cliente: ${p.cliente}`, 14, y);
    doc.setFontSize(10);
    const datos = [p.documento && `${+p.doc_tipo === 80 ? 'CUIT' : 'DNI'} ${p.documento}`, p.iva, [p.direccion, p.localidad].filter(Boolean).join(', '), p.telefono && 'tel. ' + p.telefono].filter(Boolean);
    if (datos.length) d += textoPdf(doc, datos.join(' · '), 14, y + 6 + d) + 6;
    let fin = tablaConPrecios(doc, autoTable, p.items, y + 5 + d) + 7;
    doc.setFontSize(10);
    fin += textoDescuentos(doc, p, fin);
    const notas = [...(p.pedidos || []).map(x => x.nota), p.nota].filter(Boolean);
    if (notas.length) fin += textoPdf(doc, `Nota: ${notas.join(' · ')}`, 14, fin) + 6;
    if (fin > 255) { doc.addPage(); fin = 20; }
    doc.text('Recibí conforme la mercadería detallada.', 14, fin + 2);
    lineasPdf(doc, fin + 22, ['Firma y aclaración del cliente', 'Entregó']);
    hojas.push([desde, doc.internal.getNumberOfPages()]);
  });
  for (const [a, b] of hojas) for (let i = a; i <= b; i++) {
    doc.setPage(i); doc.setFontSize(8.5); doc.setTextColor(120);
    doc.text(`${nombre} · Remito · no válido como factura${b > a ? ` · hoja ${i - a + 1} de ${b - a + 1}` : ''}`, 14, 290);
  }
  doc.save(archivo(paradas.length === 1 ? `remito ${paradas[0].cliente}` : `remitos ${s.fecha} ${s.recorrido || 'envío'}`));
}
