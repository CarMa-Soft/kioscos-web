// PDF de los movimientos de una cuenta (cliente o proveedor) en el período elegido en la ficha: lo mismo que se ve en la tabla,
// del más viejo al más nuevo, con el saldo anterior, los totales y el saldo al cierre. Con la tilde "Con el detalle de cada
// compra", debajo de cada compra van sus productos (la misma consulta que abre la venta o la compra).
// Aparte del "📄 Estado de cuenta" del cliente, que es lo que debe hoy, compra por compra.
import { llamar } from './base.js';
import { plata, cant, dia, hoyDia, fechaAnio, aviso, textoPdf } from './ui.js';
import { resumenPeriodo } from './periodo.js';

// o: { ctx, titulo, quien ("Cliente: …"), movs, estado, suma, resta (títulos), texto(x) (el concepto en texto),
//      anulado(x)?, detalle: { campo: 'venta_id' | 'compra_id', funcion: 'venta' | 'compra' }, textoSaldo(saldo), pie?, archivo }
export async function pdfMovimientos(o) {
  const { ver, antes, anterior, suma, resta } = resumenPeriodo(o.movs, o.estado);
  if (!ver.length) return aviso('No hay movimientos en este período');
  const [{ jsPDF }, { autoTable }] = await Promise.all([import('https://cdn.jsdelivr.net/npm/jspdf@4.2.1/+esm'),
    import('https://cdn.jsdelivr.net/npm/jspdf-autotable@5.0.9/+esm')]);
  const filas = ver.slice().reverse();   // en el papel, del más viejo al más nuevo
  const productos = o.estado.detalle ? await detalles(filas, o.detalle) : new Map();
  const n = { nombre: o.ctx.negocio.nombre, ...(o.ctx.config?.negocio || {}) };
  const { desde, hasta } = o.estado;
  const periodo = desde && hasta ? (desde === hasta ? `del ${dia(desde)}` : `del ${dia(desde)} al ${dia(hasta)}`)
    : desde ? `desde el ${dia(desde)}` : hasta ? `hasta el ${dia(hasta)}` : 'todos';

  const doc = new jsPDF({ unit: 'mm', format: 'a4' });
  let d = 0;   // lo que se alargaron los renglones de arriba (un nombre largo pasa al renglón de abajo)
  doc.setFontSize(11); d += textoPdf(doc, [n.nombre, n.cuit && 'CUIT ' + n.cuit, n.direccion, n.telefono && 'Tel. ' + n.telefono].filter(Boolean).join(' · '), 14, 16);
  doc.setFontSize(18); d += textoPdf(doc, o.titulo, 14, 27 + d);
  doc.setFontSize(11); d += textoPdf(doc, `${o.quien} · movimientos ${periodo} · emitido el ${dia(hoyDia())}`, 14, 34 + d);
  const gris = [110, 110, 110];
  autoTable(doc, {
    startY: 40 + d, head: [['Fecha', 'Concepto', o.suma, o.resta, 'Saldo']],
    body: [
      ...(antes ? [[{ content: 'Saldo anterior', colSpan: 4, styles: { textColor: gris } }, plata(anterior)]] : []),
      ...filas.map(x => {
        const det = productos.get(x[o.detalle.campo]);
        const anulado = o.anulado && o.anulado(x);
        const estilo = anulado ? { textColor: gris } : {};
        return [{ content: fechaAnio(x.fecha), styles: estilo },
          { content: o.texto(x) + (anulado ? ' (anulado)' : '') + (det ? '\n' + det : ''), styles: estilo },
          { content: +x.monto > 0 ? plata(x.monto) : '', styles: estilo }, { content: +x.monto < 0 ? plata(-x.monto) : '', styles: estilo },
          { content: plata(x.saldo), styles: estilo }];
      }),
    ],
    foot: [['', desde || hasta ? 'TOTALES DEL PERÍODO' : 'TOTALES', plata(suma), plata(resta), plata(ver[0].saldo)]],
    styles: { fontSize: 9.5 }, headStyles: { fillColor: [31, 41, 51] }, footStyles: { fillColor: [245, 246, 248], textColor: 20, fontSize: 10 },
    columnStyles: { 0: { cellWidth: 30 }, 2: { halign: 'right', cellWidth: 28 }, 3: { halign: 'right', cellWidth: 28 }, 4: { halign: 'right', cellWidth: 30, fontStyle: 'bold' } },
    didParseCell: x => { if (x.section !== 'body' && x.column.index >= 2) x.cell.styles.halign = 'right'; },   // títulos y totales, alineados con los importes
  });
  const final = +ver[0].saldo;
  let y = doc.lastAutoTable.finalY + 8;
  doc.setFontSize(11); y += textoPdf(doc, o.textoSaldo(final), 14, y);
  if (o.pie) { doc.setFontSize(8.5); doc.setTextColor(90); textoPdf(doc, o.pie, 14, y + 8); }
  doc.save(`${o.archivo} ${desde || ''}${hasta && hasta !== desde ? ' al ' + hasta : ''}${!desde && !hasta ? hoyDia() : ''}`.replace(/[\\/:*?"<>|]/g, '-').trim() + '.pdf');
}

// Los productos de cada venta o compra de la lista, de a 6 consultas a la vez. Un comprobante que no se pudo leer queda sin detalle.
async function detalles(filas, { campo, funcion }) {
  const ids = [...new Set(filas.map(x => x[campo]).filter(Boolean))], m = new Map();
  for (let i = 0; i < ids.length; i += 6) {
    await Promise.all(ids.slice(i, i + 6).map(async id => {
      const c = await llamar(funcion, { p_id: id }).catch(() => null);
      const items = (c?.items || []).map(it => `${+it.cantidad !== 1 ? cant(it.cantidad) + ' × ' : ''}${it.nombre}`);
      if (items.length) m.set(id, items.join(' · '));
    }));
  }
  return m;
}
